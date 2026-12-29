import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/learn_session_progress.dart';
import '../models/progress.dart';
import 'sync_models.dart';

class CloudBackendException implements Exception {
  const CloudBackendException(
    this.code,
    this.messageJa, {
    this.isQuotaExceeded = false,
    this.isOffline = false,
    this.isPermissionDenied = false,
  });

  final String code;
  final String messageJa;
  final bool isQuotaExceeded;
  final bool isOffline;
  final bool isPermissionDenied;

  @override
  String toString() => 'CloudBackendException($code): $messageJa';
}

class CloudBatchWriteResult {
  const CloudBatchWriteResult({
    required this.newRevision,
    required this.appliedOperationIds,
    required this.skippedOperationIds,
    required this.estimatedReads,
    required this.estimatedWrites,
    required this.estimatedBytes,
  });

  final int newRevision;
  final List<String> appliedOperationIds;
  final List<String> skippedOperationIds;
  final int estimatedReads;
  final int estimatedWrites;
  final int estimatedBytes;
}

class CloudFetchChangesResult {
  const CloudFetchChangesResult({
    required this.profile,
    required this.changedChunks,
    required this.learnSessions,
    required this.estimatedReads,
    required this.estimatedBytes,
  });

  final CloudProfileMeta? profile;
  final List<CloudChunkDoc> changedChunks;
  final Map<String, LearnSessionProgress> learnSessions;
  final int estimatedReads;
  final int estimatedBytes;
}

/// Firestore / インメモリ双方で同じ同期契約を提供するバックエンド抽象。
abstract class CloudSyncBackend {
  bool get isConfigured;

  Future<CloudProfileMeta?> fetchProfile(String uid);

  Future<CloudFetchChangesResult> fetchChangedChunks(
    String uid, {
    required int sinceRevision,
  });

  Future<CloudUserSnapshot> fetchAllUserData(String uid);

  Future<CloudBatchWriteResult> writeChunksAndProfile({
    required String uid,
    required CloudProfileMeta profile,
    required Map<String, Map<String, dynamic>> chunksToWrite,
    required List<SyncOperation> operations,
    Map<String, LearnSessionProgress> learnSessions = const {},
    bool replaceAllChunks = false,
  });

  /// フォアグラウンド中のみ `meta/profile` のリビジョン変更を最小コストで監視する。
  Stream<int> watchProfileRevision(String uid);

  Future<void> pushDailyStats(
    String uid,
    Map<String, Map<String, dynamic>> dailyStatsByDateKey, {
    required int revision,
  });

  Future<Map<String, Map<String, dynamic>>> fetchDailyStats(
    String uid, {
    required int sinceRevision,
  });

  void dispose() {}
}

/// Firebase 未設定時に使用するスタブ。
class UnconfiguredCloudSyncBackend implements CloudSyncBackend {
  const UnconfiguredCloudSyncBackend();

  @override
  bool get isConfigured => false;

  @override
  Future<CloudProfileMeta?> fetchProfile(String uid) async => null;

  @override
  Future<CloudFetchChangesResult> fetchChangedChunks(
    String uid, {
    required int sinceRevision,
  }) async {
    return const CloudFetchChangesResult(
      profile: null,
      changedChunks: [],
      learnSessions: {},
      estimatedReads: 0,
      estimatedBytes: 0,
    );
  }

  @override
  Future<CloudUserSnapshot> fetchAllUserData(String uid) async {
    return const CloudUserSnapshot(
      profile: null,
      progress: Progress.empty,
    );
  }

  @override
  Future<CloudBatchWriteResult> writeChunksAndProfile({
    required String uid,
    required CloudProfileMeta profile,
    required Map<String, Map<String, dynamic>> chunksToWrite,
    required List<SyncOperation> operations,
    Map<String, LearnSessionProgress> learnSessions = const {},
    bool replaceAllChunks = false,
  }) async {
    throw const CloudBackendException(
      'not-configured',
      'Firebase が未設定のためクラウド書き込みを実行できません',
    );
  }

  @override
  Stream<int> watchProfileRevision(String uid) => const Stream<int>.empty();

  @override
  Future<void> pushDailyStats(
    String uid,
    Map<String, Map<String, dynamic>> dailyStatsByDateKey, {
    required int revision,
  }) async {}

  @override
  Future<Map<String, Map<String, dynamic>>> fetchDailyStats(
    String uid, {
    required int sinceRevision,
  }) async =>
      const {};

  @override
  void dispose() {}
}

/// Cloud Firestore 実装（Spark プラン向けに差分クエリとチャンク分割を徹底）。
class FirestoreSyncBackend implements CloudSyncBackend {
  FirestoreSyncBackend({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  DocumentReference<Map<String, dynamic>> _profileRef(String uid) =>
      _firestore.collection('users').doc(uid).collection('meta').doc('profile');

  CollectionReference<Map<String, dynamic>> _chunksRef(String uid) =>
      _firestore.collection('users').doc(uid).collection('chunks');

  CollectionReference<Map<String, dynamic>> _sessionsRef(String uid) =>
      _firestore.collection('users').doc(uid).collection('learningSessions');

  CollectionReference<Map<String, dynamic>> _opsRef(String uid) =>
      _firestore.collection('users').doc(uid).collection('syncOperations');

  CollectionReference<Map<String, dynamic>> _dailyStatsRef(String uid) =>
      _firestore.collection('users').doc(uid).collection('dailyStats');

  CloudBackendException _mapError(Object e) {
    if (e is FirebaseException) {
      final isQuota = e.code == 'resource-exhausted';
      final isOffline =
          e.code == 'unavailable' || e.code == 'deadline-exceeded';
      final isPerm = e.code == 'permission-denied' ||
          e.code == 'unauthenticated';
      return CloudBackendException(
        e.code,
        isQuota
            ? 'Firestore の無料枠上限に到達したため同期を一時停止しました。'
            : isOffline
                ? 'オフラインまたはサーバーに接続できません。端末内で学習を継続できます。'
                : isPerm
                    ? 'アクセス権限がありません。再ログインしてください。'
                    : '同期エラーが発生しました（${e.code}）。',
        isQuotaExceeded: isQuota,
        isOffline: isOffline,
        isPermissionDenied: isPerm,
      );
    }
    return const CloudBackendException(
      'unknown',
      'クラウド同期中に予期しないエラーが発生しました。',
    );
  }

  @override
  bool get isConfigured => true;

  @override
  Future<CloudProfileMeta?> fetchProfile(String uid) async {
    try {
      final snap = await _profileRef(uid).get();
      if (!snap.exists || snap.data() == null) {
        return null;
      }
      return CloudProfileMeta.fromMap(snap.data()!);
    } catch (e) {
      throw _mapError(e);
    }
  }

  @override
  Future<CloudFetchChangesResult> fetchChangedChunks(
    String uid, {
    required int sinceRevision,
  }) async {
    try {
      var reads = 0;
      var bytes = 0;

      final profileSnap = await _profileRef(uid).get();
      reads += 1;
      if (!profileSnap.exists || profileSnap.data() == null) {
        return CloudFetchChangesResult(
          profile: null,
          changedChunks: const [],
          learnSessions: const {},
          estimatedReads: reads,
          estimatedBytes: bytes,
        );
      }
      final profile = CloudProfileMeta.fromMap(profileSnap.data()!);
      if (profile.revision <= sinceRevision && sinceRevision > 0) {
        return CloudFetchChangesResult(
          profile: profile,
          changedChunks: const [],
          learnSessions: const {},
          estimatedReads: reads,
          estimatedBytes: bytes,
        );
      }

      final chunkQuery = sinceRevision > 0
          ? await _chunksRef(uid)
              .where('revision', isGreaterThan: sinceRevision)
              .get()
          : await _chunksRef(uid).get();
      reads += chunkQuery.docs.length;
      final chunks = <CloudChunkDoc>[];
      for (final doc in chunkQuery.docs) {
        final chunk = CloudChunkDoc.fromMap(doc.id, doc.data());
        bytes += chunk.estimateUtf8Bytes();
        chunks.add(chunk);
      }

      final sessionQuery = await _sessionsRef(uid).get();
      reads += sessionQuery.docs.length;
      final sessions = <String, LearnSessionProgress>{};
      for (final doc in sessionQuery.docs) {
        sessions[doc.id] = LearnSessionProgress.fromJson(doc.data());
      }

      return CloudFetchChangesResult(
        profile: profile,
        changedChunks: chunks,
        learnSessions: sessions,
        estimatedReads: reads,
        estimatedBytes: bytes,
      );
    } catch (e) {
      throw _mapError(e);
    }
  }

  @override
  Future<CloudUserSnapshot> fetchAllUserData(String uid) async {
    final res = await fetchChangedChunks(uid, sinceRevision: 0);
    if (res.profile == null && res.changedChunks.isEmpty) {
      return const CloudUserSnapshot(
        profile: null,
        progress: Progress.empty,
      );
    }
    final activeId = res.profile?.activeSessionId;
    final activeSession = activeId != null ? res.learnSessions[activeId] : null;
    final progress = SyncChunker.assembleProgress(
      profile: res.profile,
      chunks: res.changedChunks,
      activeSession: activeSession,
    );
    return CloudUserSnapshot(
      profile: res.profile,
      progress: progress,
      learnSessions: res.learnSessions,
    );
  }

  @override
  Future<CloudBatchWriteResult> writeChunksAndProfile({
    required String uid,
    required CloudProfileMeta profile,
    required Map<String, Map<String, dynamic>> chunksToWrite,
    required List<SyncOperation> operations,
    Map<String, LearnSessionProgress> learnSessions = const {},
    bool replaceAllChunks = false,
  }) async {
    try {
      var reads = 0;
      var writes = 0;
      var bytes = 0;
      final applied = <String>[];
      final skipped = <String>[];

      // operationId の重複適用を事前確認
      final opsToApply = <SyncOperation>[];
      for (final op in operations) {
        final opSnap = await _opsRef(uid).doc(op.operationId).get();
        reads += 1;
        if (opSnap.exists) {
          skipped.add(op.operationId);
        } else {
          opsToApply.add(op);
        }
      }

      final nextRevision = await _firestore.runTransaction<int>((tx) async {
        final pRef = _profileRef(uid);
        final pSnap = await tx.get(pRef);
        reads += 1;
        final currentRev = pSnap.exists
            ? ((pSnap.data()?['revision'] as int?) ?? 0)
            : 0;
        final targetRev = currentRev + 1;

        final profileToSave = CloudProfileMeta(
          schemaVersion: profile.schemaVersion,
          contentVersion: profile.contentVersion,
          revision: targetRev,
          unlockedLevel: pSnap.exists
              ? (profile.unlockedLevel >
                      ((pSnap.data()?['unlockedLevel'] as int?) ?? 1)
                  ? profile.unlockedLevel
                  : ((pSnap.data()?['unlockedLevel'] as int?) ?? 1))
              : profile.unlockedLevel,
          lastDeviceId: profile.lastDeviceId,
          updatedAt: profile.updatedAt,
          excludedItemIds: profile.excludedItemIds,
          genderErrorCounts: profile.genderErrorCounts,
          genderReviewPending: profile.genderReviewPending,
          recentQuestionIds: profile.recentQuestionIds,
          recentPatterns: profile.recentPatterns,
          lastFormByItem: profile.lastFormByItem,
          activeSessionId: profile.activeSessionId,
          progressVersion: profile.progressVersion,
        );
        tx.set(pRef, profileToSave.toClientWriteMap(), SetOptions(merge: true));
        writes += 1;

        for (final entry in chunksToWrite.entries) {
          final doc = CloudChunkDoc(
            chunkId: entry.key,
            schemaVersion: SyncSchemaVersion.current,
            revision: targetRev,
            updatedAt: profile.updatedAt,
            entries: entry.value,
          );
          final map = doc.toMap();
          bytes += doc.estimateUtf8Bytes();
          if (replaceAllChunks) {
            tx.set(_chunksRef(uid).doc(entry.key), map);
          } else {
            tx.set(
              _chunksRef(uid).doc(entry.key),
              {
                'schemaVersion': SyncSchemaVersion.current,
                'revision': targetRev,
                'updatedAt': profile.updatedAt.toUtc().toIso8601String(),
                'entries': entry.value,
              },
              SetOptions(merge: true),
            );
          }
          writes += 1;
        }

        for (final sEntry in learnSessions.entries) {
          final sMap = <String, dynamic>{
            ...sEntry.value.toJson(),
            'revision': targetRev,
          };
          tx.set(_sessionsRef(uid).doc(sEntry.key), sMap);
          writes += 1;
        }

        for (final op in opsToApply) {
          tx.set(_opsRef(uid).doc(op.operationId), {
            'operationId': op.operationId,
            'deviceId': op.deviceId,
            'kind': op.kind.name,
            'clientTimestamp': op.clientTimestamp.toUtc().toIso8601String(),
            'appliedRevision': targetRev,
          });
          applied.add(op.operationId);
          writes += 1;
        }

        return targetRev;
      });

      return CloudBatchWriteResult(
        newRevision: nextRevision,
        appliedOperationIds: applied,
        skippedOperationIds: skipped,
        estimatedReads: reads,
        estimatedWrites: writes,
        estimatedBytes: bytes,
      );
    } catch (e) {
      throw _mapError(e);
    }
  }

  @override
  Stream<int> watchProfileRevision(String uid) {
    return _profileRef(uid).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) {
        return 0;
      }
      return (snap.data()!['revision'] as int?) ?? 0;
    });
  }

  @override
  Future<void> pushDailyStats(
    String uid,
    Map<String, Map<String, dynamic>> dailyStatsByDateKey, {
    required int revision,
  }) async {
    try {
      final batch = _firestore.batch();
      for (final entry in dailyStatsByDateKey.entries) {
        batch.set(
          _dailyStatsRef(uid).doc(entry.key),
          {
            ...entry.value,
            'revision': revision,
          },
          SetOptions(merge: true),
        );
      }
      await batch.commit();
    } catch (e) {
      throw _mapError(e);
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> fetchDailyStats(
    String uid, {
    required int sinceRevision,
  }) async {
    try {
      final snap = sinceRevision > 0
          ? await _dailyStatsRef(uid)
              .where('revision', isGreaterThan: sinceRevision)
              .get()
          : await _dailyStatsRef(uid).get();
      return {
        for (final doc in snap.docs) doc.id: doc.data(),
      };
    } catch (e) {
      throw _mapError(e);
    }
  }

  @override
  void dispose() {}
}

/// テスト・オフライン検証・パフォーマンステスト用のインメモリバックエンド。
///
/// 実際の Security Rules と同じ所有者チェック・entitlement 変更禁止・
/// チャンク単位のリビジョン差分取得・operationId 冪等性を模擬する。
class InMemoryCloudSyncBackend implements CloudSyncBackend {
  InMemoryCloudSyncBackend({
    this.isConfigured = true,
    this.currentAuthUid,
    this.simulateOffline = false,
    this.simulateQuotaExceeded = false,
    this.failNextWrites = 0,
  });

  @override
  final bool isConfigured;
  String? currentAuthUid;
  bool simulateOffline;
  bool simulateQuotaExceeded;
  int failNextWrites;

  final Map<String, Map<String, dynamic>> _profiles = {};
  final Map<String, Map<String, CloudChunkDoc>> _chunks = {};
  final Map<String, Map<String, LearnSessionProgress>> _sessions = {};
  final Map<String, Set<String>> _appliedOps = {};
  final Map<String, Map<String, Map<String, dynamic>>> _dailyStats = {};
  final Map<String, StreamController<int>> _revControllers = {};

  int totalReads = 0;
  int totalWrites = 0;
  int totalBytesWritten = 0;

  void _checkAccess(String targetUid) {
    if (simulateOffline) {
      throw const CloudBackendException(
        'unavailable',
        'オフラインです',
        isOffline: true,
      );
    }
    if (simulateQuotaExceeded) {
      throw const CloudBackendException(
        'resource-exhausted',
        '無料枠上限のため一時停止しました',
        isQuotaExceeded: true,
      );
    }
    if (currentAuthUid == null || currentAuthUid != targetUid) {
      throw const CloudBackendException(
        'permission-denied',
        '他ユーザーまたは未認証アクセスは拒否されました',
        isPermissionDenied: true,
      );
    }
  }

  /// テスト用：サーバー管理の entitlement を直接設定する。
  void setServerEntitlement(String uid, Map<String, dynamic> entitlement) {
    final p = _profiles.putIfAbsent(uid, () => <String, dynamic>{});
    p['entitlement'] = Map<String, dynamic>.from(entitlement);
  }

  /// テスト用：他ユーザーのデータが直接存在するか確認する。
  bool hasUserData(String uid) =>
      _profiles.containsKey(uid) || (_chunks[uid]?.isNotEmpty ?? false);

  @override
  Future<CloudProfileMeta?> fetchProfile(String uid) async {
    _checkAccess(uid);
    totalReads += 1;
    final map = _profiles[uid];
    if (map == null) return null;
    return CloudProfileMeta.fromMap(map);
  }

  @override
  Future<CloudFetchChangesResult> fetchChangedChunks(
    String uid, {
    required int sinceRevision,
  }) async {
    _checkAccess(uid);
    totalReads += 1;
    final pMap = _profiles[uid];
    if (pMap == null) {
      return const CloudFetchChangesResult(
        profile: null,
        changedChunks: [],
        learnSessions: {},
        estimatedReads: 1,
        estimatedBytes: 0,
      );
    }
    final profile = CloudProfileMeta.fromMap(pMap);
    if (sinceRevision > 0 && profile.revision <= sinceRevision) {
      return CloudFetchChangesResult(
        profile: profile,
        changedChunks: const [],
        learnSessions: const {},
        estimatedReads: 1,
        estimatedBytes: 0,
      );
    }
    final userChunks = _chunks[uid] ?? const {};
    final changed = <CloudChunkDoc>[];
    var bytes = 0;
    for (final c in userChunks.values) {
      if (sinceRevision <= 0 || c.revision > sinceRevision) {
        changed.add(c);
        bytes += c.estimateUtf8Bytes();
      }
    }
    final userSessions = Map<String, LearnSessionProgress>.from(
      _sessions[uid] ?? const {},
    );
    final reads = 1 + changed.length + userSessions.length;
    totalReads += changed.length + userSessions.length;
    return CloudFetchChangesResult(
      profile: profile,
      changedChunks: changed,
      learnSessions: userSessions,
      estimatedReads: reads,
      estimatedBytes: bytes,
    );
  }

  @override
  Future<CloudUserSnapshot> fetchAllUserData(String uid) async {
    final res = await fetchChangedChunks(uid, sinceRevision: 0);
    if (res.profile == null && res.changedChunks.isEmpty) {
      return const CloudUserSnapshot(
        profile: null,
        progress: Progress.empty,
      );
    }
    final activeId = res.profile?.activeSessionId;
    final activeSession = activeId != null ? res.learnSessions[activeId] : null;
    final progress = SyncChunker.assembleProgress(
      profile: res.profile,
      chunks: res.changedChunks,
      activeSession: activeSession,
    );
    return CloudUserSnapshot(
      profile: res.profile,
      progress: progress,
      learnSessions: res.learnSessions,
    );
  }

  @override
  Future<CloudBatchWriteResult> writeChunksAndProfile({
    required String uid,
    required CloudProfileMeta profile,
    required Map<String, Map<String, dynamic>> chunksToWrite,
    required List<SyncOperation> operations,
    Map<String, LearnSessionProgress> learnSessions = const {},
    bool replaceAllChunks = false,
  }) async {
    _checkAccess(uid);
    if (failNextWrites > 0) {
      failNextWrites--;
      throw const CloudBackendException(
        'unavailable',
        '一時的な書き込み失敗を模擬しました',
        isOffline: true,
      );
    }

    final opSet = _appliedOps.putIfAbsent(uid, () => <String>{});
    final applied = <String>[];
    final skipped = <String>[];
    var reads = 0;
    var writes = 0;
    var bytes = 0;

    final opsToApply = <SyncOperation>[];
    for (final op in operations) {
      reads += 1;
      if (opSet.contains(op.operationId)) {
        skipped.add(op.operationId);
      } else {
        opsToApply.add(op);
      }
    }

    final existingProfile = _profiles[uid];
    final prevRev = existingProfile == null
        ? 0
        : ((existingProfile['revision'] as int?) ?? 0);
    final nextRev = prevRev + 1;
    final prevEntitlement = existingProfile?['entitlement'];
    final prevLevel = existingProfile == null
        ? 1
        : ((existingProfile['unlockedLevel'] as int?) ?? 1);

    final nextProfileMap = profile.toClientWriteMap()
      ..['revision'] = nextRev
      ..['unlockedLevel'] =
          profile.unlockedLevel > prevLevel ? profile.unlockedLevel : prevLevel;
    if (prevEntitlement != null) {
      nextProfileMap['entitlement'] = prevEntitlement;
    }
    _profiles[uid] = nextProfileMap;
    writes += 1;

    final userChunks = _chunks.putIfAbsent(uid, () => <String, CloudChunkDoc>{});
    if (replaceAllChunks) {
      userChunks.clear();
    }
    for (final entry in chunksToWrite.entries) {
      final existing = userChunks[entry.key];
      final mergedEntries = replaceAllChunks || existing == null
          ? Map<String, dynamic>.from(entry.value)
          : (Map<String, dynamic>.from(existing.entries)..addAll(entry.value));
      final doc = CloudChunkDoc(
        chunkId: entry.key,
        schemaVersion: SyncSchemaVersion.current,
        revision: nextRev,
        updatedAt: profile.updatedAt,
        entries: mergedEntries,
      );
      final docBytes = doc.estimateUtf8Bytes();
      if (docBytes > SyncSchemaVersion.firestoreMaxDocumentBytes) {
        throw CloudBackendException(
          'document-too-large',
          'チャンク ${entry.key} が Firestore 上限 1 MiB を超えました ($docBytes bytes)',
        );
      }
      userChunks[entry.key] = doc;
      bytes += docBytes;
      writes += 1;
    }

    final userSessions =
        _sessions.putIfAbsent(uid, () => <String, LearnSessionProgress>{});
    for (final s in learnSessions.entries) {
      userSessions[s.key] = s.value;
      writes += 1;
    }

    for (final op in opsToApply) {
      opSet.add(op.operationId);
      applied.add(op.operationId);
      writes += 1;
    }

    totalReads += reads;
    totalWrites += writes;
    totalBytesWritten += bytes;

    _revControllers[uid]?.add(nextRev);

    return CloudBatchWriteResult(
      newRevision: nextRev,
      appliedOperationIds: applied,
      skippedOperationIds: skipped,
      estimatedReads: reads,
      estimatedWrites: writes,
      estimatedBytes: bytes,
    );
  }

  @override
  Stream<int> watchProfileRevision(String uid) {
    return _revControllers
        .putIfAbsent(uid, () => StreamController<int>.broadcast())
        .stream;
  }

  @override
  Future<void> pushDailyStats(
    String uid,
    Map<String, Map<String, dynamic>> dailyStatsByDateKey, {
    required int revision,
  }) async {
    _checkAccess(uid);
    final map = _dailyStats.putIfAbsent(
      uid,
      () => <String, Map<String, dynamic>>{},
    );
    for (final e in dailyStatsByDateKey.entries) {
      map[e.key] = {...e.value, 'revision': revision};
      totalWrites += 1;
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> fetchDailyStats(
    String uid, {
    required int sinceRevision,
  }) async {
    _checkAccess(uid);
    final map = _dailyStats[uid] ?? const {};
    final out = <String, Map<String, dynamic>>{};
    for (final e in map.entries) {
      final rev = (e.value['revision'] as int?) ?? 0;
      if (sinceRevision <= 0 || rev > sinceRevision) {
        out[e.key] = Map<String, dynamic>.from(e.value);
        totalReads += 1;
      }
    }
    return out;
  }

  @override
  void dispose() {
    for (final c in _revControllers.values) {
      c.close();
    }
    _revControllers.clear();
  }
}
