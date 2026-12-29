import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../data/content_repository.dart';
import '../logic/progress_service.dart';
import '../models/learn_session_progress.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/progress_backup.dart';
import 'cloud_auth_provider.dart';
import 'cloud_sync_backend.dart';
import 'sync_entitlement.dart';
import 'sync_merger.dart';
import 'sync_models.dart';
import 'sync_outbox_store.dart';

enum InitialMergeChoice {
  safeMerge,
  useLocal,
  useRemote,
  cancel,
}

class PendingInitialMerge {
  const PendingInitialMerge({
    required this.user,
    required this.localProgress,
    required this.remoteSnapshot,
    required this.mergeResult,
  });

  final CloudUser user;
  final Progress localProgress;
  final CloudUserSnapshot remoteSnapshot;
  final SyncMergeResult mergeResult;
}

/// クラウド同期を一元管理するコーディネーター（ローカルファースト設計）。
///
/// - 回答確定時は `ProgressService` のローカル保存完了後、直ちに永続 Outbox へ記録する。
/// - クラウド通信を待って UI をブロックすることは一切ない。
/// - 多重起動防止・指数バックオフ・無料枠超過一時停止・アカウント切替保護を備える。
class SyncCoordinator extends ChangeNotifier {
  SyncCoordinator({
    required this.content,
    required this.progressService,
    required this.authProvider,
    required this.backend,
    required this.outboxStore,
    this.entitlementService = const SyncEntitlementService(),
    this.debounceDuration = const Duration(seconds: 2),
    this.autoStart = true,
  }) {
    _status = authProvider.isConfigured
        ? SyncStatus.notSignedIn
        : SyncStatus.notConfigured;
    progressService.onMutationRecorded = _handleLocalMutation;
    if (autoStart) {
      unawaited(initialize());
    }
  }

  final ContentRepository content;
  final ProgressService progressService;
  final CloudAuthProvider authProvider;
  final CloudSyncBackend backend;
  final SyncOutboxStore outboxStore;
  final SyncEntitlementService entitlementService;
  final Duration debounceDuration;
  final bool autoStart;

  SyncOutboxState _outbox = SyncOutboxState.initial('pending_init');
  SyncStatus _status = SyncStatus.notConfigured;
  String? _lastErrorMessage;
  bool _initialized = false;
  bool _disposed = false;
  bool _syncInFlight = false;
  int _consecutiveFailures = 0;
  DateTime? _nextRetryAt;
  Timer? _debounceTimer;
  StreamSubscription<CloudUser?>? _authSub;
  StreamSubscription<int>? _profileRevSub;
  PendingInitialMerge? _pendingInitialMerge;
  SyncEntitlement _entitlement = SyncEntitlement.personalDefault;

  bool get isConfigured => authProvider.isConfigured && backend.isConfigured;

  bool get isInitialized => _initialized;

  CloudUser? get currentUser => authProvider.currentUser;

  bool get isSignedIn => currentUser != null;

  SyncStatus get status => _status;

  String? get lastErrorMessage => _lastErrorMessage;

  bool get autoSyncEnabled => _outbox.autoSyncEnabled;

  String get deviceId => _outbox.deviceId;

  int get pendingOperationCount => _outbox.pendingOperations.length;

  int get pendingConflictCount => _outbox.pendingConflicts.length;

  List<SyncConflict> get pendingConflicts => _outbox.pendingConflicts;

  Map<String, LearnSessionProgress> get shelvedLearnSessions =>
      _outbox.shelvedLearnSessions;

  SyncDiagnostics get diagnostics => _outbox.diagnostics;

  DateTime? get lastSyncAt => _outbox.diagnostics.lastSyncAt;

  SyncEntitlement get entitlement => _entitlement;

  PendingInitialMerge? get pendingInitialMerge => _pendingInitialMerge;

  /// 初期化：永続化 Outbox 復元・認証監視開始。
  Future<void> initialize() async {
    if (_initialized || _disposed) {
      return;
    }
    _outbox = await outboxStore.load();
    _initialized = true;
    _refreshStatusFromState();

    _authSub = authProvider.authStateChanges.listen((user) {
      unawaited(_onAuthStateChanged(user));
    });

    final user = authProvider.currentUser;
    if (isConfigured && user != null) {
      await _onAuthStateChanged(user);
    } else {
      _safeNotify();
    }
  }

  Future<void> _onAuthStateChanged(CloudUser? user) async {
    if (_disposed) return;
    await _profileRevSub?.cancel();
    _profileRevSub = null;

    if (user == null) {
      _pendingInitialMerge = null;
      _entitlement = SyncEntitlement.personalDefault;
      _refreshStatusFromState();
      _safeNotify();
      return;
    }

    if (!isConfigured) {
      _status = SyncStatus.notConfigured;
      _safeNotify();
      return;
    }

    // アカウント切替時は以前のアカウントのデータを新アカウントへ自動送信しない。
    final needsInitialMerge =
        _outbox.initialMergeCompletedForUid != user.uid ||
            (_outbox.lastSyncedUid != null &&
                _outbox.lastSyncedUid != user.uid);
    if (needsInitialMerge) {
      await prepareInitialMerge(user);
      return;
    }

    _subscribeProfileRevision(user.uid);
    if (_outbox.autoSyncEnabled && !_outbox.diagnostics.quotaPaused) {
      await syncNow();
    } else {
      _refreshStatusFromState();
      _safeNotify();
    }
  }

  void _subscribeProfileRevision(String uid) {
    _profileRevSub?.cancel();
    _profileRevSub = backend.watchProfileRevision(uid).listen((remoteRev) {
      if (_disposed || !_outbox.autoSyncEnabled) return;
      if (remoteRev > _outbox.lastSyncedRevision && !_syncInFlight) {
        _scheduleDebouncedSync();
      }
    }, onError: (_) {
      // 監視エラーでも学習を止めない
    });
  }

  /// Google ログインを実行する。成功時は初回統合チェックを自動起動する。
  Future<CloudSignInResult> signInWithGoogle() async {
    final res = await authProvider.signInWithGoogle();
    if (res.isSuccess && res.user != null) {
      await _onAuthStateChanged(res.user);
    } else if (res.status == CloudSignInStatus.notConfigured) {
      _status = SyncStatus.notConfigured;
      _lastErrorMessage = res.messageJa;
      _safeNotify();
    }
    return res;
  }

  /// ログアウトする。端末内の学習データは一切削除しない。
  Future<void> signOut() async {
    _debounceTimer?.cancel();
    await _profileRevSub?.cancel();
    _profileRevSub = null;
    _pendingInitialMerge = null;
    await authProvider.signOut();
    _refreshStatusFromState();
    _safeNotify();
  }

  /// 自動同期 ON/OFF を切り替える（OFF でもローカルデータは削除しない）。
  Future<void> setAutoSyncEnabled(bool enabled) async {
    _outbox = _outbox.copyWith(autoSyncEnabled: enabled);
    await outboxStore.save(_outbox);
    if (enabled && isSignedIn && isConfigured) {
      await syncNow();
    } else {
      _debounceTimer?.cancel();
      _refreshStatusFromState();
      _safeNotify();
    }
  }

  /// 無料枠一時停止を手動で解除する（ユーザーが状況確認後に再試行したい場合）。
  Future<void> clearQuotaPause() async {
    _outbox = _outbox.copyWith(
      diagnostics: _outbox.diagnostics.copyWith(quotaPaused: false),
    );
    await outboxStore.save(_outbox);
    _refreshStatusFromState();
    _safeNotify();
  }

  /// フォアグラウンド復帰時の差分確認。
  Future<void> onAppResumed() async {
    if (_disposed || !isConfigured || !isSignedIn) return;
    if (!_outbox.autoSyncEnabled || _outbox.diagnostics.quotaPaused) return;
    if (_pendingInitialMerge != null) return;
    _subscribeProfileRevision(currentUser!.uid);
    await syncNow();
  }

  /// バックグラウンド移行時：不要な Firestore リスナーを解除してコストを削減する。
  Future<void> onAppPaused() async {
    await _profileRevSub?.cancel();
    _profileRevSub = null;
  }

  /// 初回ログイン・アカウント切替時に、既存データの上書きを防いで比較結果を作成する。
  Future<PendingInitialMerge?> prepareInitialMerge(CloudUser user) async {
    if (!isConfigured) return null;
    try {
      _status = SyncStatus.syncing;
      _safeNotify();
      final remote = await backend.fetchAllUserData(user.uid);
      final local = progressService.progress;
      final now = progressService.now();
      final mergeResult = SyncMerger.analyzeAndMerge(
        local: local,
        remote: remote.progress,
        now: now,
        localLabel: _outbox.deviceId,
        remoteLabel: 'cloud',
      );

      // クラウド側に既存データがない・端末側も空の場合はそのまま確認対象を作成
      final pending = PendingInitialMerge(
        user: user,
        localProgress: local,
        remoteSnapshot: remote,
        mergeResult: mergeResult,
      );
      _pendingInitialMerge = pending;
      _status = SyncStatus.pendingUpload;
      _lastErrorMessage = null;
      _safeNotify();
      return pending;
    } on CloudBackendException catch (e) {
      _handleBackendError(e);
      return null;
    }
  }

  /// 初回統合ダイアログでのユーザー選択を適用する。
  /// 実行前にローカル既存 JSON バックアップおよびクラウド退避データを保存する。
  Future<bool> applyInitialMergeChoice(InitialMergeChoice choice) async {
    final pending = _pendingInitialMerge;
    if (pending == null) return false;
    if (choice == InitialMergeChoice.cancel) {
      await signOut();
      return false;
    }

    _status = SyncStatus.syncing;
    _safeNotify();

    try {
      final now = progressService.now();
      // 1. 端末内データの事前バックアップ退避（既存 JSON 形式互換）
      await progressService.createAndSavePreSyncBackup();

      // 2. クラウドに既存データがある場合は退避スナップショットを保存
      String? cloudBackupJson;
      if (!pending.remoteSnapshot.isEmpty) {
        cloudBackupJson = ProgressBackup.create(
          pending.remoteSnapshot.progress,
          exportedAt: now,
        ).toJsonString();
      }

      final Progress chosen;
      final List<SyncConflict> nextConflicts;
      final Map<String, LearnSessionProgress> nextShelved;
      final bool replaceAllChunks;

      switch (choice) {
        case InitialMergeChoice.safeMerge:
          chosen = pending.mergeResult.mergedProgress;
          nextConflicts = pending.mergeResult.conflicts;
          nextShelved = pending.mergeResult.shelvedLearnSessions;
          replaceAllChunks = false;
        case InitialMergeChoice.useLocal:
          chosen = pending.localProgress;
          nextConflicts = const [];
          nextShelved = const {};
          replaceAllChunks = true;
        case InitialMergeChoice.useRemote:
          chosen = pending.remoteSnapshot.progress;
          nextConflicts = const [];
          nextShelved = const {};
          replaceAllChunks = false;
        case InitialMergeChoice.cancel:
          return false;
      }

      final chunksToWrite = choice == InitialMergeChoice.useRemote
          ? const <String, Map<String, dynamic>>{}
          : SyncChunker.splitProgress(chosen);

      final op = SyncOperation(
        operationId: SyncOutboxState.generateOperationId(_outbox.deviceId),
        deviceId: _outbox.deviceId,
        clientTimestamp: now,
        baseRevision: pending.remoteSnapshot.profile?.revision ?? 0,
        kind: SyncOperationKind.fullSnapshot,
        affectedFormIds: chosen.formStates.keys.toList(growable: false),
        affectedItemIds: chosen.states.keys.toList(growable: false),
      );

      final sessionsToWrite = <String, LearnSessionProgress>{
        if (chosen.activeLearnSession != null)
          chosen.activeLearnSession!.effectiveSessionId:
              chosen.activeLearnSession!,
        ...nextShelved,
      };

      final profile = CloudProfileMeta(
        schemaVersion: SyncSchemaVersion.current,
        contentVersion: SyncSchemaVersion.contentVersion,
        revision: pending.remoteSnapshot.profile?.revision ?? 0,
        unlockedLevel: chosen.unlockedLevel,
        lastDeviceId: _outbox.deviceId,
        updatedAt: now,
        excludedItemIds: chosen.excludedItemIds,
        genderErrorCounts: chosen.genderErrorCounts,
        genderReviewPending: chosen.genderReviewPending,
        recentQuestionIds: chosen.recentQuestionIds,
        recentPatterns: chosen.recentPatterns,
        lastFormByItem: chosen.lastFormByItem,
        activeSessionId: chosen.activeLearnSession?.effectiveSessionId,
      );

      int nextRev = pending.remoteSnapshot.profile?.revision ?? 0;
      var reads = 0;
      var writes = 0;
      var bytes = 0;

      if (choice != InitialMergeChoice.useRemote) {
        final writeRes = await backend.writeChunksAndProfile(
          uid: pending.user.uid,
          profile: profile,
          chunksToWrite: chunksToWrite,
          operations: [op],
          learnSessions: sessionsToWrite,
          replaceAllChunks: replaceAllChunks,
        );
        nextRev = writeRes.newRevision;
        reads = writeRes.estimatedReads;
        writes = writeRes.estimatedWrites;
        bytes = writeRes.estimatedBytes;
      }

      // 3. ローカルへ反映（通知・ウィジェットも自動再計算）
      await progressService.applySyncedProgress(chosen);

      _pendingInitialMerge = null;
      _outbox = _outbox.copyWith(
        lastSyncedUid: () => pending.user.uid,
        lastSyncedRevision: nextRev,
        initialMergeCompletedForUid: () => pending.user.uid,
        pendingOperations: const [],
        pendingConflicts: nextConflicts,
        shelvedLearnSessions: nextShelved,
        preSyncCloudBackupJson: () => cloudBackupJson,
        diagnostics: _outbox.diagnostics.copyWith(
          syncCount: _outbox.diagnostics.syncCount + 1,
          estimatedReads: _outbox.diagnostics.estimatedReads + reads,
          estimatedWrites: _outbox.diagnostics.estimatedWrites + writes,
          estimatedBytesTransferred:
              _outbox.diagnostics.estimatedBytesTransferred + bytes,
          lastSyncAt: () => now,
        ),
      );
      await outboxStore.save(_outbox);
      _consecutiveFailures = 0;
      _nextRetryAt = null;
      _subscribeProfileRevision(pending.user.uid);
      _status = SyncStatus.synced;
      _lastErrorMessage = null;
      _safeNotify();
      return true;
    } on CloudBackendException catch (e) {
      _handleBackendError(e);
      return false;
    } catch (_) {
      _status = SyncStatus.error;
      _lastErrorMessage = '初回データ統合に失敗しました。元の学習データは保護されています。';
      _safeNotify();
      return false;
    }
  }

  /// 未解決競合に対してユーザーの選択（端末内 or クラウド）を適用する。
  Future<bool> resolveConflict(
    String conflictId, {
    required bool useLocal,
  }) async {
    final idx =
        _outbox.pendingConflicts.indexWhere((c) => c.conflictId == conflictId);
    if (idx < 0) return false;
    final conflict = _outbox.pendingConflicts[idx];
    final chosenMap = useLocal ? conflict.localData : conflict.remoteData;
    final current = progressService.progress;

    if (chosenMap != null) {
      switch (conflict.entityKind) {
        case SyncConflictEntityKind.formState:
          final nextState = MemoryState.fromJson(chosenMap);
          final nextForms = Map<String, MemoryState>.of(current.formStates)
            ..[conflict.entityId] = nextState;
          await progressService.applySyncedProgress(
            current.copyWith(formStates: Map.unmodifiable(nextForms)),
          );
          _enqueueOperation(
            SyncOperationKind.answer,
            affectedFormIds: [conflict.entityId],
          );
        case SyncConflictEntityKind.wordState:
          final nextState = MemoryState.fromJson(chosenMap);
          final nextStates = Map<String, MemoryState>.of(current.states)
            ..[conflict.entityId] = nextState;
          await progressService.applySyncedProgress(
            current.copyWith(states: Map.unmodifiable(nextStates)),
          );
          _enqueueOperation(
            SyncOperationKind.answer,
            affectedItemIds: [conflict.entityId],
          );
        case SyncConflictEntityKind.learnSession:
          final nextSession = LearnSessionProgress.fromJson(chosenMap);
          await progressService.applySyncedProgress(
            current.copyWith(activeLearnSession: () => nextSession),
          );
          _enqueueOperation(SyncOperationKind.learnSession);
        case SyncConflictEntityKind.excluded:
          break;
      }
    }

    final remaining = List<SyncConflict>.of(_outbox.pendingConflicts)
      ..removeAt(idx);
    _outbox = _outbox.copyWith(pendingConflicts: List.unmodifiable(remaining));
    await outboxStore.save(_outbox);
    _safeNotify();
    if (isSignedIn && isConfigured) {
      unawaited(syncNow());
    }
    return true;
  }

  /// 退避されている学習途中セッションから継続対象を選択する。
  Future<bool> resumeShelvedSession(String key) async {
    final chosen = _outbox.shelvedLearnSessions[key];
    if (chosen == null) return false;
    final nextShelved =
        Map<String, LearnSessionProgress>.of(_outbox.shelvedLearnSessions)
          ..remove(key);
    final current = progressService.progress;
    if (current.activeLearnSession != null &&
        current.activeLearnSession!.effectiveSessionId !=
            chosen.effectiveSessionId) {
      nextShelved['prev_${current.activeLearnSession!.effectiveSessionId}'] =
          current.activeLearnSession!;
    }
    _outbox = _outbox.copyWith(
      shelvedLearnSessions: Map.unmodifiable(nextShelved),
    );
    await outboxStore.save(_outbox);
    await progressService.applySyncedProgress(
      current.copyWith(activeLearnSession: () => chosen),
    );
    _enqueueOperation(SyncOperationKind.learnSession);
    _safeNotify();
    return true;
  }

  void _handleLocalMutation(ProgressMutation mutation) {
    if (_disposed) return;
    final kind = switch (mutation.kind) {
      ProgressMutationKind.answer => SyncOperationKind.answer,
      ProgressMutationKind.learnSession => SyncOperationKind.learnSession,
      ProgressMutationKind.completeLearnWord =>
        SyncOperationKind.completeLearnWord,
      ProgressMutationKind.markKnown => SyncOperationKind.markKnown,
      ProgressMutationKind.restoreItem => SyncOperationKind.restoreItem,
      ProgressMutationKind.setExcluded => SyncOperationKind.setExcluded,
      ProgressMutationKind.importBackup => SyncOperationKind.importBackup,
      ProgressMutationKind.reset => SyncOperationKind.reset,
      ProgressMutationKind.remoteSync => null,
    };
    if (kind == null) return;

    _enqueueOperation(
      kind,
      affectedFormIds: mutation.affectedFormIds,
      affectedItemIds: mutation.affectedItemIds,
      affectedQuestionIds: mutation.affectedQuestionIds,
    );
  }

  void _enqueueOperation(
    SyncOperationKind kind, {
    List<String> affectedFormIds = const [],
    List<String> affectedItemIds = const [],
    List<String> affectedQuestionIds = const [],
  }) {
    final op = SyncOperation(
      operationId: SyncOutboxState.generateOperationId(_outbox.deviceId),
      deviceId: _outbox.deviceId,
      clientTimestamp: progressService.now(),
      baseRevision: _outbox.lastSyncedRevision,
      kind: kind,
      affectedFormIds: affectedFormIds,
      affectedItemIds: affectedItemIds,
      affectedQuestionIds: affectedQuestionIds,
    );
    final ops = <SyncOperation>[..._outbox.pendingOperations, op];
    _outbox = _outbox.copyWith(pendingOperations: List.unmodifiable(ops));
    // UI をブロックせず永続化（テスト時やクラッシュ耐性のため即時非同期保存）
    unawaited(outboxStore.save(_outbox));
    _refreshStatusFromState();
    _safeNotify();

    if (isConfigured &&
        isSignedIn &&
        _outbox.autoSyncEnabled &&
        !_outbox.diagnostics.quotaPaused &&
        _pendingInitialMerge == null) {
      _scheduleDebouncedSync();
    }
  }

  void _scheduleDebouncedSync() {
    _debounceTimer?.cancel();
    if (_nextRetryAt != null) {
      final remaining = _nextRetryAt!.difference(DateTime.now());
      if (!remaining.isNegative) {
        _debounceTimer = Timer(remaining, () => unawaited(syncNow()));
        return;
      }
    }
    _debounceTimer = Timer(debounceDuration, () => unawaited(syncNow()));
  }

  /// 差分同期を実行する（多重起動防止・指数バックオフ・冪等性）。
  Future<bool> syncNow() async {
    if (_disposed) return false;
    if (!isConfigured) {
      _status = SyncStatus.notConfigured;
      _safeNotify();
      return false;
    }
    final user = currentUser;
    if (user == null) {
      _status = SyncStatus.notSignedIn;
      _safeNotify();
      return false;
    }
    if (_pendingInitialMerge != null) {
      return false;
    }
    if (_outbox.diagnostics.quotaPaused) {
      _status = SyncStatus.quotaExceeded;
      _safeNotify();
      return false;
    }
    if (_syncInFlight) {
      return false;
    }

    _syncInFlight = true;
    _debounceTimer?.cancel();
    _status = SyncStatus.syncing;
    _safeNotify();

    try {
      final now = progressService.now();
      var reads = 0;
      var writes = 0;
      var bytes = 0;

      // 1. 変更されたリモートチャンクのみ取得（全件取得を回避）
      final fetched = await backend.fetchChangedChunks(
        user.uid,
        sinceRevision: _outbox.lastSyncedRevision,
      );
      reads += fetched.estimatedReads;
      bytes += fetched.estimatedBytes;

      final remoteProfile = fetched.profile;
      if (remoteProfile != null) {
        // 新しいスキーマバージョンからのデータ破壊を防ぐ
        if (remoteProfile.schemaVersion > SyncSchemaVersion.current) {
          _status = SyncStatus.incompatibleVersion;
          _lastErrorMessage =
              'クラウドのデータ形式が新しいバージョンのため、安全のため同期を停止しました。アプリを更新してください。';
          _safeNotify();
          return false;
        }
        _entitlement =
            entitlementService.resolve(remoteProfile.entitlementMap);
        if (!entitlementService.canUseCloudSync(_entitlement)) {
          _status = SyncStatus.error;
          _lastErrorMessage =
              _entitlement.reasonJa ?? 'このアカウントではクラウド同期を利用できません。';
          _safeNotify();
          return false;
        }
      }

      var mergedProgress = progressService.progress;
      var nextConflicts = _outbox.pendingConflicts;
      var nextShelved = _outbox.shelvedLearnSessions;
      var latestRev = math.max(
        _outbox.lastSyncedRevision,
        remoteProfile?.revision ?? 0,
      );

      // リモート差分がある場合のみマージ適用
      if (fetched.changedChunks.isNotEmpty ||
          (remoteProfile != null &&
              remoteProfile.revision > _outbox.lastSyncedRevision)) {
        final activeId = remoteProfile?.activeSessionId;
        final remotePartial = SyncChunker.assembleProgress(
          profile: remoteProfile,
          chunks: fetched.changedChunks,
          activeSession:
              activeId != null ? fetched.learnSessions[activeId] : null,
        );
        // 差分チャンクで取得できなかった既存ローカルデータも完全に維持する
        final mergeRes = SyncMerger.analyzeAndMerge(
          local: mergedProgress,
          remote: remotePartial,
          now: now,
          localLabel: _outbox.deviceId,
          remoteLabel: 'cloud',
        );
        mergedProgress = mergeRes.mergedProgress;
        if (mergeRes.conflicts.isNotEmpty) {
          final existingIds = {
            for (final c in nextConflicts) c.conflictId,
          };
          nextConflicts = List.unmodifiable([
            ...nextConflicts,
            for (final c in mergeRes.conflicts)
              if (!existingIds.contains(c.conflictId)) c,
          ]);
        }
        if (mergeRes.shelvedLearnSessions.isNotEmpty) {
          nextShelved = Map.unmodifiable({
            ...nextShelved,
            ...mergeRes.shelvedLearnSessions,
          });
        }
        await progressService.applySyncedProgress(mergedProgress);
      }

      // 2. ローカル未送信操作に該当するチャンクのみ送信（全件再送信しない）
      final ops = List<SyncOperation>.of(_outbox.pendingOperations);
      if (ops.isNotEmpty) {
        final chunksToWrite = _buildChangedChunks(mergedProgress, ops);
        final isReset = ops.any((o) => o.kind == SyncOperationKind.reset);
        final sessionsToWrite = <String, LearnSessionProgress>{
          if (ops.any((o) =>
                  o.kind == SyncOperationKind.learnSession ||
                  o.kind == SyncOperationKind.completeLearnWord ||
                  o.kind == SyncOperationKind.fullSnapshot) &&
              mergedProgress.activeLearnSession != null)
            mergedProgress.activeLearnSession!.effectiveSessionId:
                mergedProgress.activeLearnSession!,
        };

        final profile = CloudProfileMeta(
          schemaVersion: SyncSchemaVersion.current,
          contentVersion: SyncSchemaVersion.contentVersion,
          revision: latestRev,
          unlockedLevel: mergedProgress.unlockedLevel,
          lastDeviceId: _outbox.deviceId,
          updatedAt: now,
          excludedItemIds: mergedProgress.excludedItemIds,
          genderErrorCounts: mergedProgress.genderErrorCounts,
          genderReviewPending: mergedProgress.genderReviewPending,
          recentQuestionIds: mergedProgress.recentQuestionIds,
          recentPatterns: mergedProgress.recentPatterns,
          lastFormByItem: mergedProgress.lastFormByItem,
          activeSessionId:
              mergedProgress.activeLearnSession?.effectiveSessionId,
        );

        final writeRes = await backend.writeChunksAndProfile(
          uid: user.uid,
          profile: profile,
          chunksToWrite: chunksToWrite,
          operations: ops,
          learnSessions: sessionsToWrite,
          replaceAllChunks: isReset,
        );
        reads += writeRes.estimatedReads;
        writes += writeRes.estimatedWrites;
        bytes += writeRes.estimatedBytes;
        latestRev = writeRes.newRevision;

        final doneIds = <String>{
          ...writeRes.appliedOperationIds,
          ...writeRes.skippedOperationIds,
        };
        final remainingOps = [
          for (final o in _outbox.pendingOperations)
            if (!doneIds.contains(o.operationId)) o,
        ];
        final appliedHistory = <String>[
          ..._outbox.appliedOperationIds,
          ...doneIds,
        ];
        final trimmedApplied =
            appliedHistory.length > SyncOutboxState.maxAppliedOperationIds
                ? appliedHistory.sublist(
                    appliedHistory.length -
                        SyncOutboxState.maxAppliedOperationIds,
                  )
                : appliedHistory;

        _outbox = _outbox.copyWith(
          lastSyncedUid: () => user.uid,
          lastSyncedRevision: latestRev,
          pendingOperations: List.unmodifiable(remainingOps),
          pendingConflicts: nextConflicts,
          shelvedLearnSessions: nextShelved,
          appliedOperationIds: List.unmodifiable(trimmedApplied),
          diagnostics: _outbox.diagnostics.copyWith(
            syncCount: _outbox.diagnostics.syncCount + 1,
            estimatedReads: _outbox.diagnostics.estimatedReads + reads,
            estimatedWrites: _outbox.diagnostics.estimatedWrites + writes,
            estimatedBytesTransferred:
                _outbox.diagnostics.estimatedBytesTransferred + bytes,
            lastSyncAt: () => now,
          ),
        );
      } else {
        _outbox = _outbox.copyWith(
          lastSyncedUid: () => user.uid,
          lastSyncedRevision: latestRev,
          pendingConflicts: nextConflicts,
          shelvedLearnSessions: nextShelved,
          diagnostics: _outbox.diagnostics.copyWith(
            syncCount: _outbox.diagnostics.syncCount + 1,
            estimatedReads: _outbox.diagnostics.estimatedReads + reads,
            estimatedBytesTransferred:
                _outbox.diagnostics.estimatedBytesTransferred + bytes,
            lastSyncAt: () => now,
          ),
        );
      }

      await outboxStore.save(_outbox);
      _consecutiveFailures = 0;
      _nextRetryAt = null;
      _lastErrorMessage = null;
      _refreshStatusFromState();
      _safeNotify();
      return true;
    } on CloudBackendException catch (e) {
      _handleBackendError(e);
      return false;
    } catch (_) {
      _consecutiveFailures++;
      _outbox = _outbox.copyWith(
        diagnostics: _outbox.diagnostics.copyWith(
          errorCount: _outbox.diagnostics.errorCount + 1,
        ),
      );
      await outboxStore.save(_outbox);
      _status = SyncStatus.error;
      _lastErrorMessage = '同期中にエラーが発生しました。端末内で学習を継続できます。';
      _safeNotify();
      return false;
    } finally {
      _syncInFlight = false;
    }
  }

  Map<String, Map<String, dynamic>> _buildChangedChunks(
    Progress progress,
    List<SyncOperation> ops,
  ) {
    final full = ops.any((o) =>
        o.kind == SyncOperationKind.fullSnapshot ||
        o.kind == SyncOperationKind.importBackup ||
        o.kind == SyncOperationKind.reset);
    if (full) {
      return SyncChunker.splitProgress(progress);
    }

    final chunks = <String, Map<String, dynamic>>{};
    for (final op in ops) {
      for (final fid in op.affectedFormIds) {
        final state = progress.formStates[fid];
        if (state == null) continue;
        final cid = SyncChunker.formChunkId(fid);
        chunks.putIfAbsent(cid, () => <String, dynamic>{})[fid] = state.toJson();
      }
      for (final id in op.affectedItemIds) {
        final state = progress.states[id];
        if (state == null) continue;
        final cid = SyncChunker.wordChunkId(id);
        chunks.putIfAbsent(cid, () => <String, dynamic>{})[id] = state.toJson();
      }
      for (final qid in op.affectedQuestionIds) {
        final cid = SyncChunker.questionChunkId(qid);
        final rec = <String, dynamic>{};
        final ls = progress.questionLastSeen[qid];
        if (ls != null) rec['ls'] = ls.toUtc().toIso8601String();
        final sc = progress.questionSeenCounts[qid];
        if (sc != null) rec['sc'] = sc;
        final sr = progress.sentenceRecords[qid];
        if (sr != null) rec['sr'] = sr.toJson();
        if (rec.isNotEmpty) {
          chunks.putIfAbsent(cid, () => <String, dynamic>{})[qid] = rec;
        }
      }
    }
    return chunks;
  }

  void _handleBackendError(CloudBackendException e) {
    _consecutiveFailures++;
    _lastErrorMessage = e.messageJa;
    if (e.isQuotaExceeded) {
      _status = SyncStatus.quotaExceeded;
      _outbox = _outbox.copyWith(
        diagnostics: _outbox.diagnostics.copyWith(
          errorCount: _outbox.diagnostics.errorCount + 1,
          quotaPaused: true,
        ),
      );
      unawaited(outboxStore.save(_outbox));
      _safeNotify();
      return;
    }

    if (e.isOffline) {
      _status = SyncStatus.offline;
    } else {
      _status = SyncStatus.error;
    }
    _outbox = _outbox.copyWith(
      diagnostics: _outbox.diagnostics.copyWith(
        errorCount: _outbox.diagnostics.errorCount + 1,
      ),
    );
    unawaited(outboxStore.save(_outbox));

    // 指数バックオフ（最大5回まで自動再試行、上限15分。無限再試行を防止）
    if (_consecutiveFailures <= 5 &&
        !e.isPermissionDenied &&
        _outbox.autoSyncEnabled) {
      final delaySec = math.min(900, 10 * (1 << (_consecutiveFailures - 1)));
      _nextRetryAt = DateTime.now().add(Duration(seconds: delaySec));
      _debounceTimer?.cancel();
      _debounceTimer = Timer(Duration(seconds: delaySec), () {
        if (!_disposed && isSignedIn && isConfigured) {
          unawaited(syncNow());
        }
      });
    }
    _safeNotify();
  }

  void _refreshStatusFromState() {
    if (!isConfigured) {
      _status = SyncStatus.notConfigured;
    } else if (!isSignedIn) {
      _status = SyncStatus.notSignedIn;
    } else if (_outbox.diagnostics.quotaPaused) {
      _status = SyncStatus.quotaExceeded;
    } else if (_outbox.pendingOperations.isNotEmpty) {
      _status = SyncStatus.pendingUpload;
    } else {
      _status = SyncStatus.synced;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (progressService.onMutationRecorded == _handleLocalMutation) {
      progressService.onMutationRecorded = null;
    }
    _debounceTimer?.cancel();
    _authSub?.cancel();
    _profileRevSub?.cancel();
    super.dispose();
  }
}

/// 画面から [SyncCoordinator] を参照する InheritedWidget。
class SyncScope extends InheritedWidget {
  const SyncScope({
    super.key,
    required this.coordinator,
    required super.child,
  });

  final SyncCoordinator coordinator;

  static SyncCoordinator? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SyncScope>()?.coordinator;

  @override
  bool updateShouldNotify(SyncScope oldWidget) =>
      coordinator != oldWidget.coordinator;
}
