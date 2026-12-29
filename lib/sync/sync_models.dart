import 'dart:convert';

import '../models/learn_session_progress.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/sentence_record.dart';

/// クラウド同期スキーマバージョン・教材互換性定数。
/// 既存の `Progress.currentVersion`（v6）とは独立して管理する。
class SyncSchemaVersion {
  SyncSchemaVersion._();

  static const int current = 1;
  static const String contentVersion = '1.4.0-550w-1617f';
  static const int firestoreMaxDocumentBytes = 1048576; // 1 MiB
  static const int safeChunkTargetBytes = 750000;
}

/// 同期の現在状態（ホーム画面アイコン・設定画面で共有）。
enum SyncStatus {
  notConfigured('未設定（ローカル）'),
  notSignedIn('ログインなし'),
  synced('同期済み'),
  syncing('同期中'),
  pendingUpload('未同期データあり'),
  offline('オフライン'),
  error('同期エラー'),
  quotaExceeded('無料枠上限のため一時停止'),
  incompatibleVersion('バージョン非互換のため停止');

  const SyncStatus(this.labelJa);

  final String labelJa;
}

/// 送信待ちキュー（Outbox）に永続化する同期操作の種類。
enum SyncOperationKind {
  answer,
  learnSession,
  completeLearnWord,
  markKnown,
  restoreItem,
  setExcluded,
  importBackup,
  fullSnapshot,
  reset,
}

/// 冪等性を保証する同期操作レコード。
class SyncOperation {
  const SyncOperation({
    required this.operationId,
    required this.deviceId,
    required this.clientTimestamp,
    required this.baseRevision,
    required this.kind,
    this.affectedFormIds = const [],
    this.affectedItemIds = const [],
    this.affectedQuestionIds = const [],
    this.payload = const {},
    this.attemptCount = 0,
  });

  factory SyncOperation.fromJson(Map<String, dynamic> json) {
    return SyncOperation(
      operationId: json['operationId'] as String,
      deviceId: json['deviceId'] as String,
      clientTimestamp: DateTime.parse(json['clientTimestamp'] as String),
      baseRevision: (json['baseRevision'] as int?) ?? 0,
      kind: SyncOperationKind.values.firstWhere(
        (e) => e.name == json['kind'],
        orElse: () => SyncOperationKind.fullSnapshot,
      ),
      affectedFormIds: ((json['affectedFormIds'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
      affectedItemIds: ((json['affectedItemIds'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
      affectedQuestionIds:
          ((json['affectedQuestionIds'] as List<dynamic>?) ?? const [])
              .whereType<String>()
              .toList(growable: false),
      payload: Map<String, dynamic>.from(
        (json['payload'] as Map<String, dynamic>?) ?? const {},
      ),
      attemptCount: (json['attemptCount'] as int?) ?? 0,
    );
  }

  final String operationId;
  final String deviceId;
  final DateTime clientTimestamp;
  final int baseRevision;
  final SyncOperationKind kind;
  final List<String> affectedFormIds;
  final List<String> affectedItemIds;
  final List<String> affectedQuestionIds;
  final Map<String, dynamic> payload;
  final int attemptCount;

  SyncOperation copyWith({int? attemptCount}) => SyncOperation(
        operationId: operationId,
        deviceId: deviceId,
        clientTimestamp: clientTimestamp,
        baseRevision: baseRevision,
        kind: kind,
        affectedFormIds: affectedFormIds,
        affectedItemIds: affectedItemIds,
        affectedQuestionIds: affectedQuestionIds,
        payload: payload,
        attemptCount: attemptCount ?? this.attemptCount,
      );

  Map<String, dynamic> toJson() => {
        'operationId': operationId,
        'deviceId': deviceId,
        'clientTimestamp': clientTimestamp.toUtc().toIso8601String(),
        'baseRevision': baseRevision,
        'kind': kind.name,
        if (affectedFormIds.isNotEmpty) 'affectedFormIds': affectedFormIds,
        if (affectedItemIds.isNotEmpty) 'affectedItemIds': affectedItemIds,
        if (affectedQuestionIds.isNotEmpty)
          'affectedQuestionIds': affectedQuestionIds,
        if (payload.isNotEmpty) 'payload': payload,
        if (attemptCount > 0) 'attemptCount': attemptCount,
      };
}

enum SyncConflictEntityKind {
  formState,
  wordState,
  excluded,
  learnSession,
}

/// 自動解決できない競合情報（推測で合成せず保持してユーザー解決を待つ）。
class SyncConflict {
  const SyncConflict({
    required this.conflictId,
    required this.entityKind,
    required this.entityId,
    required this.reasonJa,
    required this.detectedAt,
    this.localData,
    this.remoteData,
  });

  factory SyncConflict.fromJson(Map<String, dynamic> json) {
    return SyncConflict(
      conflictId: json['conflictId'] as String,
      entityKind: SyncConflictEntityKind.values.firstWhere(
        (e) => e.name == json['entityKind'],
        orElse: () => SyncConflictEntityKind.formState,
      ),
      entityId: json['entityId'] as String,
      reasonJa: json['reasonJa'] as String,
      detectedAt: DateTime.parse(json['detectedAt'] as String),
      localData: json['localData'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['localData'] as Map<String, dynamic>)
          : null,
      remoteData: json['remoteData'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(
              json['remoteData'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  final String conflictId;
  final SyncConflictEntityKind entityKind;
  final String entityId;
  final String reasonJa;
  final DateTime detectedAt;
  final Map<String, dynamic>? localData;
  final Map<String, dynamic>? remoteData;

  Map<String, dynamic> toJson() => {
        'conflictId': conflictId,
        'entityKind': entityKind.name,
        'entityId': entityId,
        'reasonJa': reasonJa,
        'detectedAt': detectedAt.toUtc().toIso8601String(),
        if (localData != null) 'localData': localData,
        if (remoteData != null) 'remoteData': remoteData,
      };
}

/// アプリ内推定の同期診断カウンタ（Firebase Console の実測値とは区別する）。
class SyncDiagnostics {
  const SyncDiagnostics({
    this.syncCount = 0,
    this.estimatedReads = 0,
    this.estimatedWrites = 0,
    this.estimatedBytesTransferred = 0,
    this.errorCount = 0,
    this.lastSyncAt,
    this.quotaPaused = false,
  });

  factory SyncDiagnostics.fromJson(Map<String, dynamic> json) {
    final rawLast = json['lastSyncAt'];
    return SyncDiagnostics(
      syncCount: (json['syncCount'] as int?) ?? 0,
      estimatedReads: (json['estimatedReads'] as int?) ?? 0,
      estimatedWrites: (json['estimatedWrites'] as int?) ?? 0,
      estimatedBytesTransferred:
          (json['estimatedBytesTransferred'] as int?) ?? 0,
      errorCount: (json['errorCount'] as int?) ?? 0,
      lastSyncAt: rawLast is String ? DateTime.tryParse(rawLast) : null,
      quotaPaused: (json['quotaPaused'] as bool?) ?? false,
    );
  }

  final int syncCount;
  final int estimatedReads;
  final int estimatedWrites;
  final int estimatedBytesTransferred;
  final int errorCount;
  final DateTime? lastSyncAt;
  final bool quotaPaused;

  SyncDiagnostics copyWith({
    int? syncCount,
    int? estimatedReads,
    int? estimatedWrites,
    int? estimatedBytesTransferred,
    int? errorCount,
    DateTime? Function()? lastSyncAt,
    bool? quotaPaused,
  }) {
    return SyncDiagnostics(
      syncCount: syncCount ?? this.syncCount,
      estimatedReads: estimatedReads ?? this.estimatedReads,
      estimatedWrites: estimatedWrites ?? this.estimatedWrites,
      estimatedBytesTransferred:
          estimatedBytesTransferred ?? this.estimatedBytesTransferred,
      errorCount: errorCount ?? this.errorCount,
      lastSyncAt: lastSyncAt != null ? lastSyncAt() : this.lastSyncAt,
      quotaPaused: quotaPaused ?? this.quotaPaused,
    );
  }

  Map<String, dynamic> toJson() => {
        'syncCount': syncCount,
        'estimatedReads': estimatedReads,
        'estimatedWrites': estimatedWrites,
        'estimatedBytesTransferred': estimatedBytesTransferred,
        'errorCount': errorCount,
        if (lastSyncAt != null)
          'lastSyncAt': lastSyncAt!.toUtc().toIso8601String(),
        'quotaPaused': quotaPaused,
      };
}

/// Firestore `users/{uid}/meta/profile` に保存するメタ情報。
class CloudProfileMeta {
  const CloudProfileMeta({
    required this.schemaVersion,
    required this.contentVersion,
    required this.revision,
    required this.unlockedLevel,
    required this.lastDeviceId,
    required this.updatedAt,
    this.excludedItemIds = const {},
    this.genderErrorCounts = const {},
    this.genderReviewPending = const {},
    this.recentQuestionIds = const [],
    this.recentPatterns = const [],
    this.lastFormByItem = const {},
    this.activeSessionId,
    this.entitlementMap,
    this.progressVersion = Progress.currentVersion,
  });

  factory CloudProfileMeta.fromMap(Map<String, dynamic> map) {
    final rawUpdated = map['updatedAt'];
    return CloudProfileMeta(
      schemaVersion: (map['schemaVersion'] as int?) ?? 1,
      contentVersion:
          (map['contentVersion'] as String?) ?? SyncSchemaVersion.contentVersion,
      revision: (map['revision'] as int?) ?? 0,
      unlockedLevel: (map['unlockedLevel'] as int?) ?? 1,
      lastDeviceId: (map['lastDeviceId'] as String?) ?? '',
      updatedAt: rawUpdated is String
          ? (DateTime.tryParse(rawUpdated) ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
          : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      excludedItemIds: Set<String>.unmodifiable(
        ((map['excludedItemIds'] as List<dynamic>?) ?? const [])
            .whereType<String>(),
      ),
      genderErrorCounts: Map<String, int>.unmodifiable({
        for (final e
            in ((map['genderErrorCounts'] as Map<String, dynamic>?) ?? const {})
                .entries)
          if (e.value is int) e.key: e.value as int,
      }),
      genderReviewPending: Set<String>.unmodifiable(
        ((map['genderReviewPending'] as List<dynamic>?) ?? const [])
            .whereType<String>(),
      ),
      recentQuestionIds: List<String>.unmodifiable(
        ((map['recentQuestionIds'] as List<dynamic>?) ?? const [])
            .whereType<String>(),
      ),
      recentPatterns: List<String>.unmodifiable(
        ((map['recentPatterns'] as List<dynamic>?) ?? const [])
            .whereType<String>(),
      ),
      lastFormByItem: Map<String, String>.unmodifiable({
        for (final e
            in ((map['lastFormByItem'] as Map<String, dynamic>?) ?? const {})
                .entries)
          if (e.value is String) e.key: e.value as String,
      }),
      activeSessionId: map['activeSessionId'] as String?,
      entitlementMap: map['entitlement'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(
              map['entitlement'] as Map<String, dynamic>,
            )
          : null,
      progressVersion: (map['progressVersion'] as int?) ?? Progress.currentVersion,
    );
  }

  final int schemaVersion;
  final String contentVersion;
  final int revision;
  final int unlockedLevel;
  final String lastDeviceId;
  final DateTime updatedAt;
  final Set<String> excludedItemIds;
  final Map<String, int> genderErrorCounts;
  final Set<String> genderReviewPending;
  final List<String> recentQuestionIds;
  final List<String> recentPatterns;
  final Map<String, String> lastFormByItem;
  final String? activeSessionId;
  final Map<String, dynamic>? entitlementMap;
  final int progressVersion;

  /// クライアント書き込み用マップ（`entitlement` は Security Rules で書込禁止のため除外）。
  Map<String, dynamic> toClientWriteMap() => {
        'schemaVersion': schemaVersion,
        'contentVersion': contentVersion,
        'progressVersion': progressVersion,
        'revision': revision,
        'unlockedLevel': unlockedLevel,
        'lastDeviceId': lastDeviceId,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'excludedItemIds': excludedItemIds.toList(),
        'genderErrorCounts': genderErrorCounts,
        'genderReviewPending': genderReviewPending.toList(),
        'recentQuestionIds': recentQuestionIds,
        'recentPatterns': recentPatterns,
        'lastFormByItem': lastFormByItem,
        if (activeSessionId != null) 'activeSessionId': activeSessionId,
      };
}

/// 分割保存されたチャンクドキュメント（`users/{uid}/chunks/{chunkId}`）。
class CloudChunkDoc {
  const CloudChunkDoc({
    required this.chunkId,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAt,
    required this.entries,
  });

  factory CloudChunkDoc.fromMap(String chunkId, Map<String, dynamic> map) {
    final rawUpdated = map['updatedAt'];
    return CloudChunkDoc(
      chunkId: chunkId,
      schemaVersion: (map['schemaVersion'] as int?) ?? 1,
      revision: (map['revision'] as int?) ?? 0,
      updatedAt: rawUpdated is String
          ? (DateTime.tryParse(rawUpdated) ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
          : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      entries: Map<String, dynamic>.from(
        (map['entries'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }

  final String chunkId;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAt;
  final Map<String, dynamic> entries;

  Map<String, dynamic> toMap() => {
        'schemaVersion': schemaVersion,
        'revision': revision,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'entries': entries,
      };

  int estimateUtf8Bytes() => utf8.encode(jsonEncode(toMap())).length;
}

/// クラウド上に格納された全学習データのスナップショット（初回比較・復元用）。
class CloudUserSnapshot {
  const CloudUserSnapshot({
    required this.profile,
    required this.progress,
    this.learnSessions = const {},
  });

  final CloudProfileMeta? profile;
  final Progress progress;
  final Map<String, LearnSessionProgress> learnSessions;

  bool get isEmpty =>
      profile == null &&
      progress.states.isEmpty &&
      progress.formStates.isEmpty &&
      progress.sentenceRecords.isEmpty &&
      progress.activeLearnSession == null;
}

/// 10,000語・30,000形態規模でも Firestore の単一ドキュメント上限（1 MiB）に
/// 抵触させないための決定的な FNV-1a ハッシュチャンク分割器。
class SyncChunker {
  SyncChunker._();

  static const int formChunkCount = 64;
  static const int wordChunkCount = 32;
  static const int questionChunkCount = 32;

  static int _fnv1a32(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  static String _pad2(int n) => n.toString().padLeft(2, '0');

  static String formChunkId(String formId) =>
      'f_${_pad2(_fnv1a32(formId) % formChunkCount)}';

  static String wordChunkId(String itemId) =>
      'w_${_pad2(_fnv1a32(itemId) % wordChunkCount)}';

  static String questionChunkId(String questionId) =>
      'q_${_pad2(_fnv1a32(questionId) % questionChunkCount)}';

  /// [Progress] をチャンク ID → entries マップへ分割する。
  static Map<String, Map<String, dynamic>> splitProgress(Progress progress) {
    final chunks = <String, Map<String, dynamic>>{};

    for (final entry in progress.formStates.entries) {
      final cid = formChunkId(entry.key);
      chunks.putIfAbsent(cid, () => <String, dynamic>{})[entry.key] =
          entry.value.toJson();
    }

    for (final entry in progress.states.entries) {
      final cid = wordChunkId(entry.key);
      chunks.putIfAbsent(cid, () => <String, dynamic>{})[entry.key] =
          entry.value.toJson();
    }

    final qIds = <String>{
      ...progress.questionLastSeen.keys,
      ...progress.questionSeenCounts.keys,
      ...progress.sentenceRecords.keys,
    };
    for (final qid in qIds) {
      final cid = questionChunkId(qid);
      final rec = <String, dynamic>{};
      final lastSeen = progress.questionLastSeen[qid];
      if (lastSeen != null) {
        rec['ls'] = lastSeen.toUtc().toIso8601String();
      }
      final count = progress.questionSeenCounts[qid];
      if (count != null) {
        rec['sc'] = count;
      }
      final sr = progress.sentenceRecords[qid];
      if (sr != null) {
        rec['sr'] = sr.toJson();
      }
      chunks.putIfAbsent(cid, () => <String, dynamic>{})[qid] = rec;
    }

    return chunks;
  }

  /// チャンク群＋プロフィールメタ＋学習セッションから [Progress] を復元する。
  /// 未知の単語 ID・形態 ID も一切削除せずにそのまま保持する。
  static Progress assembleProgress({
    required CloudProfileMeta? profile,
    required Iterable<CloudChunkDoc> chunks,
    LearnSessionProgress? activeSession,
  }) {
    final states = <String, MemoryState>{};
    final formStates = <String, MemoryState>{};
    final questionLastSeen = <String, DateTime>{};
    final questionSeenCounts = <String, int>{};
    final sentenceRecords = <String, SentenceRecord>{};

    for (final chunk in chunks) {
      if (chunk.chunkId.startsWith('f_')) {
        for (final entry in chunk.entries.entries) {
          if (entry.value is Map<String, dynamic>) {
            formStates[entry.key] =
                MemoryState.fromJson(entry.value as Map<String, dynamic>);
          }
        }
      } else if (chunk.chunkId.startsWith('w_')) {
        for (final entry in chunk.entries.entries) {
          if (entry.value is Map<String, dynamic>) {
            states[entry.key] =
                MemoryState.fromJson(entry.value as Map<String, dynamic>);
          }
        }
      } else if (chunk.chunkId.startsWith('q_')) {
        for (final entry in chunk.entries.entries) {
          final v = entry.value;
          if (v is! Map<String, dynamic>) continue;
          final ls = v['ls'];
          if (ls is String) {
            final parsed = DateTime.tryParse(ls);
            if (parsed != null) {
              questionLastSeen[entry.key] = parsed;
            }
          }
          final sc = v['sc'];
          if (sc is int) {
            questionSeenCounts[entry.key] = sc;
          }
          final sr = v['sr'];
          if (sr is Map<String, dynamic>) {
            sentenceRecords[entry.key] = SentenceRecord.fromJson(sr);
          }
        }
      }
    }

    return Progress(
      states: Map.unmodifiable(states),
      formStates: Map.unmodifiable(formStates),
      questionLastSeen: Map.unmodifiable(questionLastSeen),
      questionSeenCounts: Map.unmodifiable(questionSeenCounts),
      recentQuestionIds: profile?.recentQuestionIds ?? const [],
      recentPatterns: profile?.recentPatterns ?? const [],
      sentenceRecords: Map.unmodifiable(sentenceRecords),
      unlockedLevel: profile?.unlockedLevel ?? 1,
      genderErrorCounts: profile?.genderErrorCounts ?? const {},
      genderReviewPending: profile?.genderReviewPending ?? const {},
      excludedItemIds: profile?.excludedItemIds ?? const {},
      activeLearnSession: activeSession,
      lastFormByItem: profile?.lastFormByItem ?? const {},
    );
  }
}
