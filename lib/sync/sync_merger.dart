import '../models/learn_session_progress.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/sentence_record.dart';
import 'sync_models.dart';

/// 端末内データとクラウドデータの比較サマリー（初回統合画面用）。
class SyncComparisonSummary {
  const SyncComparisonSummary({
    required this.localLearnedWords,
    required this.localLearnedForms,
    required this.localLastAnsweredAt,
    required this.localUnlockedLevel,
    required this.localHasActiveSession,
    required this.remoteLearnedWords,
    required this.remoteLearnedForms,
    required this.remoteLastAnsweredAt,
    required this.remoteUnlockedLevel,
    required this.remoteHasActiveSession,
    required this.autoMergedCount,
    required this.conflictCount,
    required this.hasDifferentSessions,
  });

  final int localLearnedWords;
  final int localLearnedForms;
  final DateTime? localLastAnsweredAt;
  final int localUnlockedLevel;
  final bool localHasActiveSession;
  final int remoteLearnedWords;
  final int remoteLearnedForms;
  final DateTime? remoteLastAnsweredAt;
  final int remoteUnlockedLevel;
  final bool remoteHasActiveSession;
  final int autoMergedCount;
  final int conflictCount;
  final bool hasDifferentSessions;
}

class SyncMergeResult {
  const SyncMergeResult({
    required this.mergedProgress,
    required this.conflicts,
    required this.shelvedLearnSessions,
    required this.summary,
  });

  final Progress mergedProgress;
  final List<SyncConflict> conflicts;
  final Map<String, LearnSessionProgress> shelvedLearnSessions;
  final SyncComparisonSummary summary;

  bool get hasConflicts => conflicts.isNotEmpty;
}

/// 初回統合および並行更新時の安全なマージロジック。
///
/// - 片方にのみ存在するデータ（未知の単語 ID・形態 ID 含む）はすべて保持する。
/// - 単純に定着段階が高い方を採用しない（不正解による段階低下も正当な後続更新として採用）。
/// - 明確な前後関係を判断できない競合は推測で合成せず [SyncConflict] として保留する。
/// - 異なる学習途中セッションは無条件に統合せず両方を退避する。
/// - 端末時計ずれを考慮し、未来時刻の異常値による永久先送りを防止する。
class SyncMerger {
  SyncMerger._();

  static const Duration maxFutureClockSkew = Duration(minutes: 10);

  /// 端末内 [local] とクラウド [remote] を比較・統合する。
  static SyncMergeResult analyzeAndMerge({
    required Progress local,
    required Progress remote,
    required DateTime now,
    String localLabel = 'local',
    String remoteLabel = 'remote',
  }) {
    final conflicts = <SyncConflict>[];
    final shelvedSessions = <String, LearnSessionProgress>{};
    var autoMergedCount = 0;

    // 1. formStates 統合
    final mergedForms = <String, MemoryState>{};
    final allFormIds = <String>{
      ...local.formStates.keys,
      ...remote.formStates.keys,
    };
    for (final fid in allFormIds) {
      final l = local.formStates[fid];
      final r = remote.formStates[fid];
      if (l != null && r == null) {
        mergedForms[fid] = _clampFutureTimestamps(l, now);
        autoMergedCount++;
      } else if (l == null && r != null) {
        mergedForms[fid] = _clampFutureTimestamps(r, now);
        autoMergedCount++;
      } else if (l != null && r != null) {
        final resolution = _resolveMemoryState(
          l,
          r,
          now: now,
          entityKind: SyncConflictEntityKind.formState,
          entityId: fid,
        );
        mergedForms[fid] = resolution.state;
        if (resolution.conflict != null) {
          conflicts.add(resolution.conflict!);
        } else {
          autoMergedCount++;
        }
      }
    }

    // 2. states 統合
    final mergedStates = <String, MemoryState>{};
    final allItemIds = <String>{
      ...local.states.keys,
      ...remote.states.keys,
    };
    for (final id in allItemIds) {
      final l = local.states[id];
      final r = remote.states[id];
      if (l != null && r == null) {
        mergedStates[id] = _clampFutureTimestamps(l, now);
      } else if (l == null && r != null) {
        mergedStates[id] = _clampFutureTimestamps(r, now);
      } else if (l != null && r != null) {
        final resolution = _resolveMemoryState(
          l,
          r,
          now: now,
          entityKind: SyncConflictEntityKind.wordState,
          entityId: id,
        );
        mergedStates[id] = resolution.state;
        if (resolution.conflict != null) {
          conflicts.add(resolution.conflict!);
        }
      }
    }

    // 3. 問題履歴・文章履歴
    final mergedSeen = <String, DateTime>{...remote.questionLastSeen};
    for (final e in local.questionLastSeen.entries) {
      final prev = mergedSeen[e.key];
      final safe = _clampDate(e.value, now);
      if (prev == null || safe.isAfter(prev)) {
        mergedSeen[e.key] = safe;
      }
    }

    final mergedSeenCounts = <String, int>{...remote.questionSeenCounts};
    for (final e in local.questionSeenCounts.entries) {
      final prev = mergedSeenCounts[e.key] ?? 0;
      if (e.value > prev) {
        mergedSeenCounts[e.key] = e.value;
      }
    }

    final mergedSentences = <String, SentenceRecord>{};
    final allQIds = <String>{
      ...local.sentenceRecords.keys,
      ...remote.sentenceRecords.keys,
    };
    for (final qid in allQIds) {
      final l = local.sentenceRecords[qid];
      final r = remote.sentenceRecords[qid];
      if (l != null && r == null) {
        mergedSentences[qid] = l;
      } else if (l == null && r != null) {
        mergedSentences[qid] = r;
      } else if (l != null && r != null) {
        mergedSentences[qid] = _mergeSentenceRecord(l, r);
      }
    }

    // 4. 冠詞誤り・優先復習・出題しない
    final mergedGenderCounts = <String, int>{...remote.genderErrorCounts};
    for (final e in local.genderErrorCounts.entries) {
      final prev = mergedGenderCounts[e.key] ?? 0;
      if (e.value > prev) {
        mergedGenderCounts[e.key] = e.value;
      }
    }

    final mergedGenderPending = <String>{};
    final pendingIds = <String>{
      ...local.genderReviewPending,
      ...remote.genderReviewPending,
    };
    for (final id in pendingIds) {
      final lHas = local.genderReviewPending.contains(id);
      final rHas = remote.genderReviewPending.contains(id);
      if (lHas && rHas) {
        mergedGenderPending.add(id);
      } else {
        final lAt = local.states[id]?.lastAnsweredAt;
        final rAt = remote.states[id]?.lastAnsweredAt;
        if (lAt != null && rAt != null) {
          mergedGenderPending.add(id);
          // 直近回答側で解除済みなら解除を尊重
          if (lAt.isAfter(rAt) && !lHas) {
            mergedGenderPending.remove(id);
          } else if (rAt.isAfter(lAt) && !rHas) {
            mergedGenderPending.remove(id);
          }
        } else {
          mergedGenderPending.add(id);
        }
      }
    }

    // 出題しない設定はどちらかで設定されていれば一時保持（競合があれば安全側に残す）
    final mergedExcluded = <String>{
      ...local.excludedItemIds,
      ...remote.excludedItemIds,
    };

    // 5. 直近履歴
    final mergedRecentIds = _mergeTailUnique(
      remote.recentQuestionIds,
      local.recentQuestionIds,
      Progress.maxRecentQuestionIds,
    );
    final mergedRecentPatterns = _mergeTailUnique(
      remote.recentPatterns,
      local.recentPatterns,
      Progress.maxRecentPatterns,
    );
    final mergedLastForms = <String, String>{
      ...remote.lastFormByItem,
      ...local.lastFormByItem,
    };

    // 6. 学習途中セッション（同一セッションのみ安全統合、異なれば両方退避）
    LearnSessionProgress? mergedSession;
    var hasDifferentSessions = false;
    final ls = local.activeLearnSession;
    final rs = remote.activeLearnSession;
    if (ls != null && rs == null) {
      mergedSession = ls;
    } else if (ls == null && rs != null) {
      mergedSession = rs;
    } else if (ls != null && rs != null) {
      if (ls.effectiveSessionId == rs.effectiveSessionId) {
        mergedSession = _mergeSameLearnSession(ls, rs);
      } else {
        hasDifferentSessions = true;
        final lKey = '${localLabel}_${ls.effectiveSessionId}';
        final rKey = '${remoteLabel}_${rs.effectiveSessionId}';
        shelvedSessions[lKey] = ls;
        shelvedSessions[rKey] = rs;
        // データを失わないよう一旦より新しい方を active に置きつつ、両方を退避保存・競合通知
        final lTime = ls.updatedAt;
        final rTime = rs.updatedAt;
        if (rTime != null && (lTime == null || rTime.isAfter(lTime))) {
          mergedSession = rs;
        } else {
          mergedSession = ls;
        }
        conflicts.add(SyncConflict(
          conflictId: 'learn_session_${ls.effectiveSessionId}_${rs.effectiveSessionId}',
          entityKind: SyncConflictEntityKind.learnSession,
          entityId: 'activeLearnSession',
          reasonJa: '端末内とクラウドで異なる学習途中セッションがあります。両方退避しましたので、継続するセッションを選択してください。',
          detectedAt: now,
          localData: ls.toJson(),
          remoteData: rs.toJson(),
        ));
      }
    }

    // 解放済みレベルは下げない
    final unlockedLevel = local.unlockedLevel >= remote.unlockedLevel
        ? local.unlockedLevel
        : remote.unlockedLevel;

    final merged = Progress(
      states: Map.unmodifiable(mergedStates),
      formStates: Map.unmodifiable(mergedForms),
      questionLastSeen: Map.unmodifiable(mergedSeen),
      questionSeenCounts: Map.unmodifiable(mergedSeenCounts),
      recentQuestionIds: List.unmodifiable(mergedRecentIds),
      recentPatterns: List.unmodifiable(mergedRecentPatterns),
      sentenceRecords: Map.unmodifiable(mergedSentences),
      unlockedLevel: unlockedLevel,
      genderErrorCounts: Map.unmodifiable(mergedGenderCounts),
      genderReviewPending: Set.unmodifiable(mergedGenderPending),
      excludedItemIds: Set.unmodifiable(mergedExcluded),
      activeLearnSession: mergedSession,
      lastFormByItem: Map.unmodifiable(mergedLastForms),
    );

    final summary = SyncComparisonSummary(
      localLearnedWords:
          local.states.values.where((s) => s.learned).length,
      localLearnedForms:
          local.formStates.values.where((s) => s.learned).length,
      localLastAnsweredAt: _latestAnsweredAt(local),
      localUnlockedLevel: local.unlockedLevel,
      localHasActiveSession: local.activeLearnSession != null,
      remoteLearnedWords:
          remote.states.values.where((s) => s.learned).length,
      remoteLearnedForms:
          remote.formStates.values.where((s) => s.learned).length,
      remoteLastAnsweredAt: _latestAnsweredAt(remote),
      remoteUnlockedLevel: remote.unlockedLevel,
      remoteHasActiveSession: remote.activeLearnSession != null,
      autoMergedCount: autoMergedCount,
      conflictCount: conflicts.length,
      hasDifferentSessions: hasDifferentSessions,
    );

    return SyncMergeResult(
      mergedProgress: merged,
      conflicts: List.unmodifiable(conflicts),
      shelvedLearnSessions: Map.unmodifiable(shelvedSessions),
      summary: summary,
    );
  }

  static ({MemoryState state, SyncConflict? conflict}) _resolveMemoryState(
    MemoryState a,
    MemoryState b, {
    required DateTime now,
    required SyncConflictEntityKind entityKind,
    required String entityId,
  }) {
    final safeA = _clampFutureTimestamps(a, now);
    final safeB = _clampFutureTimestamps(b, now);

    // 同一内容なら競合なし
    if (_sameMemoryState(safeA, safeB)) {
      return (state: safeA, conflict: null);
    }

    // 片方が未学習・片方が学習済みなら学習済みを採用
    if (safeA.learned != safeB.learned) {
      return (state: safeA.learned ? safeA : safeB, conflict: null);
    }

    // 片方が初回復習待ち（SRS未開始）、もう片方がSRS開始済みなら開始済みを採用
    if (safeA.isSrsStarted != safeB.isSrsStarted) {
      return (state: safeA.isSrsStarted ? safeA : safeB, conflict: null);
    }

    final totalA = safeA.correctCount + safeA.incorrectCount;
    final totalB = safeB.correctCount + safeB.incorrectCount;
    final ta = safeA.lastAnsweredAt;
    final tb = safeB.lastAnsweredAt;

    // 明確な直列更新（回答数も最終回答日時も片方が真に後）
    // → 不正解による定着段階低下も正当な後続更新としてそのまま採用する。
    if (ta != null && tb != null) {
      if (totalA > totalB && !ta.isBefore(tb)) {
        return (state: safeA, conflict: null);
      }
      if (totalB > totalA && !tb.isBefore(ta)) {
        return (state: safeB, conflict: null);
      }
      // 同一回答数・同一時刻だが中身が異なる場合や、回答数と時刻が逆転する並行更新は競合保留
      if (totalA == totalB && ta.isAtSameMomentAs(tb)) {
        return (
          state: safeA,
          conflict: SyncConflict(
            conflictId: '${entityKind.name}_$entityId',
            entityKind: entityKind,
            entityId: entityId,
            reasonJa: '同一タイミングに異なる学習結果が記録されたため、自動統合せず保留しました。',
            detectedAt: now,
            localData: safeA.toJson(),
            remoteData: safeB.toJson(),
          ),
        );
      }
      if ((totalA > totalB && ta.isBefore(tb)) ||
          (totalB > totalA && tb.isBefore(ta))) {
        return (
          state: totalA >= totalB ? safeA : safeB,
          conflict: SyncConflict(
            conflictId: '${entityKind.name}_$entityId',
            entityKind: entityKind,
            entityId: entityId,
            reasonJa: '両端末で並行して回答が行われたため（時計ずれの可能性あり）、推測で合成せず保留しました。',
            detectedAt: now,
            localData: safeA.toJson(),
            remoteData: safeB.toJson(),
          ),
        );
      }
      // totalA == totalB かつ時刻が異なる（例：「覚えてる」登録後の更新など）
      if (ta.isAfter(tb)) {
        return (state: safeA, conflict: null);
      }
      if (tb.isAfter(ta)) {
        return (state: safeB, conflict: null);
      }
    } else if (ta != null || tb != null) {
      return (state: ta != null ? safeA : safeB, conflict: null);
    }

    return (
      state: safeA,
      conflict: SyncConflict(
        conflictId: '${entityKind.name}_$entityId',
        entityKind: entityKind,
        entityId: entityId,
        reasonJa: '更新順序を特定できないため、自動統合せず保留しました。',
        detectedAt: now,
        localData: safeA.toJson(),
        remoteData: safeB.toJson(),
      ),
    );
  }

  static bool _sameMemoryState(MemoryState a, MemoryState b) {
    return a.learned == b.learned &&
        a.srsStarted == b.srsStarted &&
        a.reviewStage == b.reviewStage &&
        a.correctCount == b.correctCount &&
        a.incorrectCount == b.incorrectCount &&
        a.consecutiveCorrect == b.consecutiveCorrect &&
        a.inImmediateQueue == b.inImmediateQueue &&
        _sameDate(a.lastAnsweredAt, b.lastAnsweredAt) &&
        _sameDate(a.nextReviewAt, b.nextReviewAt);
  }

  static bool _sameDate(DateTime? a, DateTime? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return a.isAtSameMomentAs(b);
  }

  static DateTime _clampDate(DateTime value, DateTime now) {
    final maxAllowed = now.add(maxFutureClockSkew);
    if (value.isAfter(maxAllowed)) {
      return now;
    }
    return value;
  }

  /// 端末時計が未来へ大きくずれている場合のみ `lastAnsweredAt` を安全クランプする。
  /// 正当な復習期限（最大90日先など）は一切変更しない。
  static MemoryState _clampFutureTimestamps(MemoryState s, DateTime now) {
    final last = s.lastAnsweredAt;
    if (last == null) return s;
    final maxAllowed = now.add(maxFutureClockSkew);
    if (!last.isAfter(maxAllowed)) {
      return s;
    }
    return s.copyWith(lastAnsweredAt: now);
  }

  static SentenceRecord _mergeSentenceRecord(
    SentenceRecord a,
    SentenceRecord b,
  ) {
    final aNewer = !a.lastAnsweredAt.isBefore(b.lastAnsweredAt);
    final newer = aNewer ? a : b;
    final maxCorrect =
        a.correctCount >= b.correctCount ? a.correctCount : b.correctCount;
    final maxIncorrect = a.incorrectCount >= b.incorrectCount
        ? a.incorrectCount
        : b.incorrectCount;
    return SentenceRecord(
      correctCount: maxCorrect,
      incorrectCount: maxIncorrect,
      lastCorrect: newer.lastCorrect,
      lastAnsweredAt: newer.lastAnsweredAt,
    );
  }

  static LearnSessionProgress _mergeSameLearnSession(
    LearnSessionProgress a,
    LearnSessionProgress b,
  ) {
    final completed = <String>[
      ...a.completedItemIds,
      for (final id in b.completedItemIds)
        if (!a.completedItemIds.contains(id)) id,
    ];
    final wordStates = <String, LearnWordTempState>{};
    final allIds = <String>{...a.wordStates.keys, ...b.wordStates.keys};
    for (final id in allIds) {
      final wa = a.wordStates[id];
      final wb = b.wordStates[id];
      if (wa != null && wb == null) {
        wordStates[id] = wa;
      } else if (wa == null && wb != null) {
        wordStates[id] = wb;
      } else if (wa != null && wb != null) {
        final mergedSteps = <String>[
          ...wa.completedStepIds,
          for (final s in wb.completedStepIds)
            if (!wa.completedStepIds.contains(s)) s,
        ];
        final aNewer = (wa.lastAnsweredAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .isAfter(wb.lastAnsweredAt ?? DateTime.fromMillisecondsSinceEpoch(0));
        final base = aNewer ? wa : wb;
        wordStates[id] = base.copyWith(
          stage: wa.stage >= wb.stage ? wa.stage : wb.stage,
          completedStepIds: mergedSteps,
          correctCount:
              wa.correctCount >= wb.correctCount ? wa.correctCount : wb.correctCount,
          incorrectCount: wa.incorrectCount >= wb.incorrectCount
              ? wa.incorrectCount
              : wb.incorrectCount,
          completed: wa.completed || wb.completed,
        );
      }
    }
    final aNewer = (a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
        .isAfter(b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0));
    final newer = aNewer ? a : b;
    return newer.copyWith(
      completedItemIds: completed,
      wordStates: wordStates,
      updatedAt: () => newer.updatedAt,
    );
  }

  static List<String> _mergeTailUnique(
    List<String> older,
    List<String> newer,
    int maxLen,
  ) {
    final result = <String>[...older];
    for (final item in newer) {
      result.remove(item);
      result.add(item);
    }
    if (result.length > maxLen) {
      return result.sublist(result.length - maxLen);
    }
    return result;
  }

  static DateTime? _latestAnsweredAt(Progress p) {
    DateTime? latest;
    for (final s in p.formStates.values) {
      final at = s.lastAnsweredAt;
      if (at != null && (latest == null || at.isAfter(latest))) {
        latest = at;
      }
    }
    for (final s in p.states.values) {
      final at = s.lastAnsweredAt;
      if (at != null && (latest == null || at.isAfter(latest))) {
        latest = at;
      }
    }
    return latest;
  }
}
