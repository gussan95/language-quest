import 'dart:math';

import '../models/learn_session_progress.dart';

/// 学習モード専用の SRS ベース優先順位付きランダムスケジューラ。
///
/// 正式な15段階形態別SRSとは完全に分離し、最大5単語の並行学習セッション内でのみ
/// 出題タイミングの目安と重み付きランダム抽選を行う。
class LearnScheduler {
  LearnScheduler._();

  /// 一時記憶段階（0〜4）に応じた次回出題目安間隔（短期SRS周期をセッション向けに調整）
  static const List<Duration> tempStageIntervals = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 120),
    Duration(seconds: 180),
  ];

  /// 不正解後の再出題目安間隔
  static const Duration mistakeRetryDelay = Duration(seconds: 10);

  /// 低優先度候補が永久に枯渇しないための最小重み
  static const double minWeight = 0.25;

  /// 未出題候補の初期重み
  static const double baseUnseenWeight = 3.0;

  /// 出題目安に到達している候補への加算重み
  static const double overdueBonus = 5.0;

  /// 直近不正解かつ出題目安到達時の追加ボーナス
  static const double mistakeOverdueBonus = 4.5;

  /// 経過時間1秒あたりの重み上昇率（上限 [maxElapsedBonus]）
  static const double elapsedSlopePerSec = 0.04;
  static const double maxElapsedBonus = 4.0;

  /// 正解直後の重み係数（対象期間：[recentCorrectWindow]）
  static const Duration recentCorrectWindow = Duration(seconds: 15);
  static const double recentCorrectMultiplier = 0.35;

  /// 出題目安未到達候補の重み係数
  static const double notDueMultiplier = 0.30;

  /// 直前に出題した単語と同一の場合の重み係数（連続は許容しつつ分散を促す）
  static const double immediateRepeatFactor = 0.45;

  /// 出題時刻を記録した新しい状態を返す。
  static LearnWordTempState markShown(LearnWordTempState state, DateTime now) {
    return state.copyWith(lastShownAt: () => now);
  }

  /// 学習カード閲覧完了時の一時記憶状態を返す（正式SRSには影響しない）。
  static LearnWordTempState applyCardCompleted(
    LearnWordTempState state, {
    required DateTime now,
    required String completedStepId,
    required int nextStage,
  }) {
    final nextCompleted = [
      ...state.completedStepIds,
      if (!state.completedStepIds.contains(completedStepId)) completedStepId,
    ];
    final nextTempStage = state.tempMemoryStage.clamp(0, tempStageIntervals.length - 1);
    return state.copyWith(
      stage: nextStage.clamp(1, 6),
      completedStepIds: nextCompleted,
      lastShownAt: () => state.lastShownAt ?? now,
      lastAnsweredAt: () => now,
      nextDueAt: () => now.add(tempStageIntervals[nextTempStage]),
      lastAttemptIncorrect: false,
    );
  }

  /// 選択式・入力式ステップの回答結果を反映した一時記憶状態を返す。
  ///
  /// - 正解時：[completedStepId] を完了記録し、一時記憶段階を +1（上限4）、次回目安を延長する。
  /// - 不正解時：[completedStepId] は未完了のまま保持し、一時記憶段階を -1（下限0）、
  ///   次回目安を [mistakeRetryDelay] に短縮して再出題優先度を高める。
  static LearnWordTempState applyAnswer(
    LearnWordTempState state, {
    required bool correct,
    required DateTime now,
    required String completedStepId,
    required int nextStage,
    bool isWordCompleted = false,
  }) {
    if (correct) {
      final nextCompleted = [
        ...state.completedStepIds,
        if (!state.completedStepIds.contains(completedStepId)) completedStepId,
      ];
      final nextTempStage = min(
        tempStageIntervals.length - 1,
        state.tempMemoryStage + 1,
      );
      return state.copyWith(
        stage: nextStage.clamp(1, 6),
        completedStepIds: nextCompleted,
        tempMemoryStage: nextTempStage,
        correctCount: state.correctCount + 1,
        consecutiveCorrect: state.consecutiveCorrect + 1,
        lastAnsweredAt: () => now,
        nextDueAt: () =>
            isWordCompleted ? null : now.add(tempStageIntervals[nextTempStage]),
        lastAttemptIncorrect: false,
        completed: isWordCompleted,
      );
    }

    final nextTempStage = max(0, state.tempMemoryStage - 1);
    return state.copyWith(
      stage: nextStage.clamp(1, 6),
      tempMemoryStage: nextTempStage,
      incorrectCount: state.incorrectCount + 1,
      consecutiveCorrect: 0,
      lastAnsweredAt: () => now,
      nextDueAt: () => now.add(mistakeRetryDelay),
      lastAttemptIncorrect: true,
      completed: false,
    );
  }

  /// 候補単語の出題優先度重みを算出する。
  static double computePriorityWeight(
    LearnWordTempState state, {
    required DateTime now,
    bool isLastShownItem = false,
  }) {
    if (state.completed) {
      return 0.0;
    }

    double weight;
    if (state.lastShownAt == null) {
      weight = baseUnseenWeight;
    } else {
      final elapsedSec =
          max(0.0, now.difference(state.lastShownAt!).inMilliseconds / 1000.0);
      final due = state.nextDueAt == null || !now.isBefore(state.nextDueAt!);
      if (due) {
        final elapsedBonus = min(maxElapsedBonus, elapsedSec * elapsedSlopePerSec);
        weight = 1.0 +
            overdueBonus +
            (state.lastAttemptIncorrect ? mistakeOverdueBonus : 0.0) +
            elapsedBonus;
      } else {
        final elapsedBonus = min(1.5, elapsedSec * 0.02);
        weight = 1.0 * notDueMultiplier + elapsedBonus;
      }
    }

    if (!state.lastAttemptIncorrect && state.lastAnsweredAt != null) {
      final sinceAnswer = now.difference(state.lastAnsweredAt!);
      if (!sinceAnswer.isNegative && sinceAnswer < recentCorrectWindow) {
        weight *= recentCorrectMultiplier;
      }
    }

    if (isLastShownItem) {
      weight *= immediateRepeatFactor;
    }

    return max(minWeight, weight);
  }

  /// 未到達フォールバック時の重み（残り時間が短い候補ほど高確率で選ばれる）。
  static double computeFallbackWeight(
    LearnWordTempState state, {
    required DateTime now,
    bool isLastShownItem = false,
  }) {
    if (state.completed) {
      return 0.0;
    }
    final remainingSec = state.nextDueAt == null
        ? 0.0
        : max(0.0, state.nextDueAt!.difference(now).inMilliseconds / 1000.0);
    var weight = 1.0 / (1.0 + remainingSec / 15.0);
    if (state.lastAttemptIncorrect) {
      weight *= 1.5;
    }
    if (isLastShownItem) {
      weight *= immediateRepeatFactor;
    }
    return max(minWeight, weight);
  }

  /// 未完了候補の中から SRS 優先度に基づく重み付きランダム抽選で1語を選ぶ。
  ///
  /// - 他に出題可能な親単語（[lastItemId] 以外）が存在する場合は、直前の親単語を
  ///   今回の抽選候補から一時除外する（同一原形の連続出題防止）。
  /// - 同一原形しか残っていない場合のみ連続出題を許容する（フォールバック）。
  /// - すべての候補が次回出題目安に未到達の場合でも待機させず、
  ///   残り時間が近い候補ほど高確率になるフォールバック抽選で必ず1語を返す。
  static LearnWordTempState? pickWeightedNext(
    List<LearnWordTempState> candidates, {
    required DateTime now,
    required Random random,
    String? lastItemId,
  }) {
    final active = [
      for (final c in candidates)
        if (!c.completed) c,
    ];
    if (active.isEmpty) {
      return null;
    }
    if (active.length == 1) {
      return active.first;
    }

    // 他に未完了の親単語が存在する場合は、直前と同じ親単語を一時的に除外する
    final nonRepeating = lastItemId == null
        ? active
        : [
            for (final c in active)
              if (c.itemId != lastItemId) c,
          ];
    final pool = nonRepeating.isNotEmpty ? nonRepeating : active;
    if (pool.length == 1) {
      return pool.first;
    }

    final anyDueOrUnseen = pool.any(
      (c) =>
          c.lastShownAt == null ||
          c.nextDueAt == null ||
          !now.isBefore(c.nextDueAt!),
    );

    final weights = <double>[
      for (final c in pool)
        anyDueOrUnseen
            ? computePriorityWeight(c, now: now, isLastShownItem: false)
            : computeFallbackWeight(c, now: now, isLastShownItem: false),
    ];

    final total = weights.fold<double>(0.0, (sum, w) => sum + w);
    if (total <= 0) {
      return pool[random.nextInt(pool.length)];
    }

    final target = random.nextDouble() * total;
    var acc = 0.0;
    for (var i = 0; i < pool.length; i++) {
      acc += weights[i];
      if (target <= acc) {
        return pool[i];
      }
    }
    return pool.last;
  }
}
