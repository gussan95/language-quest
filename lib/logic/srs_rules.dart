import 'dart:math' as math;

import '../models/memory_state.dart';

/// アプリ内での定着段階の分類（医学的・心理学的な分類ではなく学習形式の段階区分）。
enum RetentionTier {
  shortTerm('短期定着'),
  midTerm('中期定着'),
  longTerm('長期定着');

  const RetentionTier(this.label);

  final String label;
}

/// 定着段階に応じた標準の出題形式。
enum AnswerFormat {
  /// 単語4択（短期：段階1〜4）
  wordChoice('単語選択'),

  /// 1文字ずつの4択スペル入力（中期：段階5・7）
  letterChoice('文字選択'),

  /// 文章の単語位置選択式（中期：段階6・8）
  sentenceChoice('文章選択'),

  /// キーボード入力式（長期：段階9〜15は強制）
  typing('入力式');

  const AnswerFormat(this.label);

  final String label;

  bool get isChoice => this != AnswerFormat.typing;
}

/// 15段階SRS・誤答時15秒再出題・定着段階ごとの出題形式制約のルール。
///
/// 復習間隔（全15段階）：
/// - 短期定着（段階 1〜4）：15秒 → 30秒 → 1分 → 3分
/// - 中期定着（段階 5〜8）：10分 → 30分 → 1時間 → 3時間
/// - 長期定着（段階 9〜15）：8時間 → 1日 → 3日 → 7日 → 14日 → 30日 → 90日
///
/// 主なルール：
/// - 学習完了・SRS未開始の単語が定着モードで初めて回答された時点でSRSを開始し、
///   正誤にかかわらず定着段階1（15秒後）に設定する。
/// - 復習期限到来後の正解で1段階進み、期限前の正解では上昇しない。
/// - 段階9以上の長期定着では入力式を強制し、選択式での正解では昇格しない。
/// - 段階15到達後も復習から除外せず、90日間隔で維持する。
/// - SRS開始済みの誤答：即復習キューには入れず段階を1つ下げ（最低は段階1）、
///   15秒後に再出題する。段階2以上への降格後は15秒後の再確認正解で
///   その段階本来の間隔へ戻る。
class SrsRules {
  SrsRules._();

  static const int minLevel = 1;
  static const int maxLevel = 7;

  /// SRS開始済みの単語を誤答したときの再出題間隔（即復習を廃止し15秒後に再出題）。
  static const Duration mistakeRetryInterval = Duration(seconds: 15);

  /// 文章問題の解放・標準出題を始める定着段階の添字（0始まり：index 4 ＝ 定着段階5・10分）。
  static const int sentenceMinStage = 4;

  /// 入力式を強制する長期定着段階の開始添字（0始まり：index 8 ＝ 定着段階9・8時間）。
  static const int typingRequiredMinStage = 8;

  /// 15段階の復習間隔。
  static const List<Duration> stageIntervals = [
    Duration(seconds: 15), // 1: 15秒
    Duration(seconds: 30), // 2: 30秒
    Duration(minutes: 1), // 3: 1分
    Duration(minutes: 3), // 4: 3分
    Duration(minutes: 10), // 5: 10分
    Duration(minutes: 30), // 6: 30分
    Duration(hours: 1), // 7: 1時間
    Duration(hours: 3), // 8: 3時間
    Duration(hours: 8), // 9: 8時間
    Duration(days: 1), // 10: 1日
    Duration(days: 3), // 11: 3日
    Duration(days: 7), // 12: 7日
    Duration(days: 14), // 13: 14日
    Duration(days: 30), // 14: 30日
    Duration(days: 90), // 15: 90日
  ];

  static int get lastStage => stageIntervals.length - 1;

  static Duration intervalForStage(int stage) => stageIntervals[stage];

  /// 添字 [stage]（0〜14）に対応する学習段階分類を返す。
  static RetentionTier tierForStage(int stage) {
    if (stage < sentenceMinStage) {
      return RetentionTier.shortTerm;
    }
    if (stage < typingRequiredMinStage) {
      return RetentionTier.midTerm;
    }
    return RetentionTier.longTerm;
  }

  /// 文章問題を出題・解放できる定着段階（段階5以上）に達しているか。
  static bool prefersSentence(MemoryState state) =>
      state.isSrsStarted && state.reviewStage >= sentenceMinStage;

  /// 入力式を強制する長期定着段階（段階9以上）に達しているか。
  static bool requiresTyping(MemoryState state) =>
      state.isSrsStarted && state.reviewStage >= typingRequiredMinStage;

  /// 定着段階の添字（0〜14）に応じた標準出題形式を返す。
  ///
  /// - 段階1〜4（0〜3）：単語選択
  /// - 段階5, 7（4, 6）：文字選択
  /// - 段階6, 8（5, 7）：文章選択
  /// - 段階9〜15（8〜14）：文章入力（入力式強制）
  static AnswerFormat standardFormatForStage(int stage) {
    if (stage < sentenceMinStage) {
      return AnswerFormat.wordChoice;
    }
    if (stage >= typingRequiredMinStage) {
      return AnswerFormat.typing;
    }
    // 中期（段階5〜8 = 添字 4〜7）：奇数（5, 7 = 4, 6）は文字選択、偶数（6, 8 = 5, 7）は文章選択
    return (stage == 4 || stage == 6)
        ? AnswerFormat.letterChoice
        : AnswerFormat.sentenceChoice;
  }

  /// 誤答したときの段階：1つだけ下げる（最低は定着段階1 ＝ 添字 0）。
  static int stageAfterMistake(int stage) =>
      stage <= 0 ? 0 : math.min(stage, lastStage) - 1;

  /// 「覚えてる」：定着段階を最大（段階15・90日）にして、即復習から外す。
  /// 次の復習は [at] の90日後。正解・不正解の回数は変えない。
  static MemoryState markKnown(MemoryState state, DateTime at) {
    return state.copyWith(
      level: maxLevel,
      lastAnsweredAt: at,
      nextReviewAt: () => at.add(intervalForStage(lastStage)),
      learned: true,
      srsStarted: true,
      reviewStage: lastStage,
      inImmediateQueue: false,
      queuedAt: () => null,
    );
  }

  /// すでに最大段階（段階15・90日・即復習なし）か
  static bool isMaxed(MemoryState state) =>
      state.isSrsStarted &&
      !state.inImmediateQueue &&
      state.reviewStage >= lastStage;

  static MemoryState applyAnswer(
    MemoryState state, {
    required bool correct,
    required DateTime answeredAt,
    bool answeredByChoice = false,
  }) {
    // 学習完了済み・SRS未開始（または未開始相当）の初回回答：
    // 正解・不正解にかかわらず定着段階1に設定し、次回復習期限を15秒後にする。
    if (!state.srsStarted && !state.inImmediateQueue) {
      return state.copyWith(
        level: correct
            ? math.min(state.level + 1, maxLevel)
            : math.max(state.level - 1, minLevel),
        lastAnsweredAt: answeredAt,
        nextReviewAt: () => answeredAt.add(intervalForStage(0)),
        correctCount: correct ? state.correctCount + 1 : state.correctCount,
        incorrectCount:
            correct ? state.incorrectCount : state.incorrectCount + 1,
        learned: true,
        srsStarted: true,
        reviewStage: 0,
        inImmediateQueue: false,
        queuedAt: () => null,
        consecutiveCorrect: correct ? 1 : 0,
      );
    }

    if (!correct) {
      return state.copyWith(
        level: math.max(state.level - 1, minLevel),
        lastAnsweredAt: answeredAt,
        nextReviewAt: () => answeredAt.add(mistakeRetryInterval),
        incorrectCount: state.incorrectCount + 1,
        learned: true,
        srsStarted: true,
        reviewStage: stageAfterMistake(state.reviewStage),
        inImmediateQueue: false,
        queuedAt: () => null,
        consecutiveCorrect: 0,
      );
    }

    final int stage;
    final DateTime? next;
    final currentStage =
        state.reviewStage < 0 ? 0 : math.min(state.reviewStage, lastStage);
    if (state.inImmediateQueue) {
      // 旧即復習データの互換フォールバック：段階維持で本来の間隔へ予約する
      stage = currentStage;
      next = answeredAt.add(intervalForStage(stage));
    } else if (state.isDue(answeredAt)) {
      if (answeredByChoice && currentStage >= typingRequiredMinStage) {
        // 長期定着段階（段階9以上）は選択式の正解では昇格させず、期限も維持して入力式で確認する
        stage = currentStage;
        next = state.nextReviewAt;
      } else if (currentStage > 0 && state.consecutiveCorrect == 0) {
        // 段階2以上へ誤答降格したあとの15秒後再確認での正解：
        // 15秒前に答えを見た直後の1回だけで元段階へ即復帰せず、降格先段階の本来の間隔へ移る
        stage = currentStage;
        next = answeredAt.add(intervalForStage(stage));
      } else {
        stage = math.min(currentStage + 1, lastStage);
        next = answeredAt.add(intervalForStage(stage));
      }
    } else {
      stage = currentStage;
      next = state.nextReviewAt;
    }

    return state.copyWith(
      level: math.min(state.level + 1, maxLevel),
      lastAnsweredAt: answeredAt,
      nextReviewAt: () => next,
      correctCount: state.correctCount + 1,
      learned: true,
      srsStarted: true,
      reviewStage: stage,
      inImmediateQueue: false,
      queuedAt: () => null,
      consecutiveCorrect: state.consecutiveCorrect + 1,
    );
  }
}
