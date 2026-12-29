import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/learn_session_progress.dart';
import 'sync_models.dart';

/// 端末内に永続化する同期状態・送信待ちキュー（Outbox）。
class SyncOutboxState {
  const SyncOutboxState({
    required this.deviceId,
    this.autoSyncEnabled = true,
    this.lastSyncedUid,
    this.lastSyncedRevision = 0,
    this.initialMergeCompletedForUid,
    this.pendingOperations = const [],
    this.pendingConflicts = const [],
    this.shelvedLearnSessions = const {},
    this.appliedOperationIds = const [],
    this.diagnostics = const SyncDiagnostics(),
    this.preSyncCloudBackupJson,
  });

  factory SyncOutboxState.initial(String deviceId) =>
      SyncOutboxState(deviceId: deviceId);

  factory SyncOutboxState.fromJson(Map<String, dynamic> json) {
    final rawOps = (json['pendingOperations'] as List<dynamic>?) ?? const [];
    final rawConflicts =
        (json['pendingConflicts'] as List<dynamic>?) ?? const [];
    final rawShelved =
        (json['shelvedLearnSessions'] as Map<String, dynamic>?) ?? const {};
    final rawApplied =
        (json['appliedOperationIds'] as List<dynamic>?) ?? const [];
    final rawDiag = json['diagnostics'];

    return SyncOutboxState(
      deviceId: (json['deviceId'] as String?) ?? generateDeviceId(),
      autoSyncEnabled: (json['autoSyncEnabled'] as bool?) ?? true,
      lastSyncedUid: json['lastSyncedUid'] as String?,
      lastSyncedRevision: (json['lastSyncedRevision'] as int?) ?? 0,
      initialMergeCompletedForUid:
          json['initialMergeCompletedForUid'] as String?,
      pendingOperations: List.unmodifiable([
        for (final item in rawOps)
          if (item is Map<String, dynamic>) SyncOperation.fromJson(item),
      ]),
      pendingConflicts: List.unmodifiable([
        for (final item in rawConflicts)
          if (item is Map<String, dynamic>) SyncConflict.fromJson(item),
      ]),
      shelvedLearnSessions: Map.unmodifiable({
        for (final entry in rawShelved.entries)
          if (entry.value is Map<String, dynamic>)
            entry.key: LearnSessionProgress.fromJson(
              entry.value as Map<String, dynamic>,
            ),
      }),
      appliedOperationIds:
          List.unmodifiable(rawApplied.whereType<String>()),
      diagnostics: rawDiag is Map<String, dynamic>
          ? SyncDiagnostics.fromJson(rawDiag)
          : const SyncDiagnostics(),
      preSyncCloudBackupJson: json['preSyncCloudBackupJson'] as String?,
    );
  }

  static const int maxAppliedOperationIds = 500;

  static String generateDeviceId() {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'dev_${DateTime.now().toUtc().millisecondsSinceEpoch}_$hex';
  }

  static String generateOperationId(String deviceId) {
    final rng = Random.secure();
    final nonce = rng.nextInt(0x7fffffff).toRadixString(36);
    return '${deviceId}_${DateTime.now().toUtc().microsecondsSinceEpoch}_$nonce';
  }

  final String deviceId;
  final bool autoSyncEnabled;
  final String? lastSyncedUid;
  final int lastSyncedRevision;
  final String? initialMergeCompletedForUid;
  final List<SyncOperation> pendingOperations;
  final List<SyncConflict> pendingConflicts;
  final Map<String, LearnSessionProgress> shelvedLearnSessions;
  final List<String> appliedOperationIds;
  final SyncDiagnostics diagnostics;
  final String? preSyncCloudBackupJson;

  SyncOutboxState copyWith({
    String? deviceId,
    bool? autoSyncEnabled,
    String? Function()? lastSyncedUid,
    int? lastSyncedRevision,
    String? Function()? initialMergeCompletedForUid,
    List<SyncOperation>? pendingOperations,
    List<SyncConflict>? pendingConflicts,
    Map<String, LearnSessionProgress>? shelvedLearnSessions,
    List<String>? appliedOperationIds,
    SyncDiagnostics? diagnostics,
    String? Function()? preSyncCloudBackupJson,
  }) {
    return SyncOutboxState(
      deviceId: deviceId ?? this.deviceId,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      lastSyncedUid:
          lastSyncedUid != null ? lastSyncedUid() : this.lastSyncedUid,
      lastSyncedRevision: lastSyncedRevision ?? this.lastSyncedRevision,
      initialMergeCompletedForUid: initialMergeCompletedForUid != null
          ? initialMergeCompletedForUid()
          : this.initialMergeCompletedForUid,
      pendingOperations: pendingOperations ?? this.pendingOperations,
      pendingConflicts: pendingConflicts ?? this.pendingConflicts,
      shelvedLearnSessions: shelvedLearnSessions ?? this.shelvedLearnSessions,
      appliedOperationIds: appliedOperationIds ?? this.appliedOperationIds,
      diagnostics: diagnostics ?? this.diagnostics,
      preSyncCloudBackupJson: preSyncCloudBackupJson != null
          ? preSyncCloudBackupJson()
          : this.preSyncCloudBackupJson,
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'autoSyncEnabled': autoSyncEnabled,
        if (lastSyncedUid != null) 'lastSyncedUid': lastSyncedUid,
        'lastSyncedRevision': lastSyncedRevision,
        if (initialMergeCompletedForUid != null)
          'initialMergeCompletedForUid': initialMergeCompletedForUid,
        'pendingOperations': [
          for (final op in pendingOperations) op.toJson(),
        ],
        'pendingConflicts': [
          for (final c in pendingConflicts) c.toJson(),
        ],
        if (shelvedLearnSessions.isNotEmpty)
          'shelvedLearnSessions': {
            for (final e in shelvedLearnSessions.entries)
              e.key: e.value.toJson(),
          },
        if (appliedOperationIds.isNotEmpty)
          'appliedOperationIds': appliedOperationIds,
        'diagnostics': diagnostics.toJson(),
        if (preSyncCloudBackupJson != null)
          'preSyncCloudBackupJson': preSyncCloudBackupJson,
      };
}

/// 送信待ちキューの永続化インターフェース。
abstract class SyncOutboxStore {
  Future<SyncOutboxState> load();

  Future<void> save(SyncOutboxState state);
}

class SharedPreferencesSyncOutboxStore implements SyncOutboxStore {
  static const String storageKey = 'language_quest.sync_outbox.v1';

  @override
  Future<SyncOutboxState> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      final created =
          SyncOutboxState.initial(SyncOutboxState.generateDeviceId());
      await save(created);
      return created;
    }
    try {
      return SyncOutboxState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      final recovered =
          SyncOutboxState.initial(SyncOutboxState.generateDeviceId());
      await save(recovered);
      return recovered;
    }
  }

  @override
  Future<void> save(SyncOutboxState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(state.toJson()));
  }
}

class InMemorySyncOutboxStore implements SyncOutboxStore {
  InMemorySyncOutboxStore({SyncOutboxState? initial})
      : _state = initial ??
            SyncOutboxState.initial(SyncOutboxState.generateDeviceId());

  SyncOutboxState _state;

  SyncOutboxState get currentState => _state;

  @override
  Future<SyncOutboxState> load() async => _state;

  @override
  Future<void> save(SyncOutboxState state) async {
    _state = state;
  }
}
