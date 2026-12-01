import 'dart:math' as math;

import '../data/content_repository.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'srs_rules.dart';

/// 1つのレベルの習得状況
class LevelProgress {
  const LevelProgress({
    required this.level,
    required this.itemsMet,
    required this.itemsTotal,
    required this.sentencesMet,
    required this.sentencesTotal,
  });

  final int level;
  final int itemsMet;
  final int itemsTotal;
  final int sentencesMet;
  final int sentencesTotal;

  int get met => itemsMet + sentencesMet;

  int get total => itemsTotal + sentencesTotal;

  /// 解放に必要な単語数（そのレベルの単語の [LevelRules.unlockRatioPercent]%、切り上げ）
  int get itemsRequired => LevelRules.required(itemsTotal);

  /// 解放に必要な文章数（そのレベルの文章の [LevelRules.unlockRatioPercent]%、切り上げ）
  int get sentencesRequired => LevelRules.required(sentencesTotal);

  /// 単語・文章ともに必要数に達したか
  bool get complete =>
      itemsMet >= itemsRequired && sentencesMet >= sentencesRequired;

  /// 解放条件に対する達成度（%、切り捨て）。必要数を超えた分は数えない。
  int get percent {
    final need = itemsRequired + sentencesRequired;
    if (need == 0) {
      return 100;
    }
    final done = math.min(itemsMet, itemsRequired) +
        math.min(sentencesMet, sentencesRequired);
    return done * 100 ~/ need;
  }
}

/// プレイヤーレベル（出題範囲）と次のレベルの解放条件。
///
/// - 問題の出題レベル ＝ max(文章レベル, 含まれる単語の難易度)。
/// - プレイヤーLv.N では、出題レベルが N 以下の問題だけを出題する。
///   ただし、すでに学習済みの単語は難易度が N を超えていても含めてよい
///   （以前のバージョンで学習した単語の復習を止めないため）。
/// - Lv.N → Lv.N+1 の解放条件（分母はそのレベルに登録された単語・文章）：
///   ・難易度 N の学習対象の 80% 以上が「1日」以上の復習段階に到達し、即復習キューにない。
///   ・出題レベル N の文章の 80% 以上が習得済み（直近の回答で文全体が正解）。
///   ・「出題しない」単語は達成扱い。一度解放したレベルは下げない。
class LevelRules {
  LevelRules._();

  /// 解放に必要な割合（%）。単語・文章とも同じ値。
  static const int unlockRatioPercent = 80;

  /// [total] 件のうち解放に必要な件数（切り上げ。0 件なら 0）
  static int required(int total) => (total * unlockRatioPercent + 99) ~/ 100;

  /// 解放条件に必要な復習間隔
  static const Duration masteryInterval = Duration(days: 1);

  /// 「1日」以上の最初の復習段階
  static int get masteryStage =>
      SrsRules.stageIntervals.indexWhere((d) => d >= masteryInterval);

  static int questionLevel(ContentRepository content, Question q) {
    var level = q.sentenceLevel;
    for (final id in q.targetItemIds) {
      level = math.max(level, content.itemById(id)?.difficultyLevel ?? 1);
    }
    return level;
  }

  static int maxLevel(ContentRepository content) {
    var level = 1;
    for (final q in content.questions) {
      level = math.max(level, questionLevel(content, q));
    }
    for (final item in content.items) {
      level = math.max(level, item.difficultyLevel);
    }
    return level;
  }

  /// プレイヤーレベル [level] で出題できる問題か
  static bool isEligible(
    ContentRepository content,
    Progress progress,
    Question q,
    int level,
  ) {
    if (q.sentenceLevel > level) {
      return false;
    }
    for (final id in q.targetItemIds) {
      final difficulty = content.itemById(id)?.difficultyLevel ?? 1;
      if (difficulty > level && !progress.stateFor(id).learned) {
        return false;
      }
    }
    return true;
  }

  /// 学習対象が解放条件（1日以上の段階＝段階10以上・即復習キューにない）を満たすか。
  /// 復習期限が過ぎたかどうかではなく、到達した定着段階で判定する。
  static bool itemMastered(MemoryState state) {
    return state.isSrsStarted &&
        !state.inImmediateQueue &&
        state.reviewStage >= masteryStage;
  }

  /// 文章の習得：直近の回答で文全体が正解。
  /// 対象の単語がすべて「出題しない」の文章は出題されないので、習得済みとして扱う。
  static bool sentenceMastered(Progress progress, Question q) {
    if (q.targetItemIds.isNotEmpty &&
        q.targetItemIds.every(progress.isExcluded)) {
      return true;
    }
    return progress.sentenceRecords[q.questionId]?.mastered ?? false;
  }

  /// 単語がレベル解放条件を満たすか（「出題しない」単語は満たしたものとして扱う）
  static bool itemMet(Progress progress, String itemId) =>
      progress.isExcluded(itemId) || itemMastered(progress.stateFor(itemId));

  static LevelProgress progressFor(
    ContentRepository content,
    Progress progress,
    int level,
  ) {
    final items =
        content.items.where((i) => i.difficultyLevel == level).toList();
    final sentences = content.questions
        .where((q) => questionLevel(content, q) == level)
        .toList();
    return LevelProgress(
      level: level,
      itemsMet: items.where((i) => itemMet(progress, i.itemId)).length,
      itemsTotal: items.length,
      sentencesMet:
          sentences.where((q) => sentenceMastered(progress, q)).length,
      sentencesTotal: sentences.length,
    );
  }

  /// 解放条件を満たしている限りレベルを上げる（下げることはない）。
  static int resolveUnlockedLevel(
    ContentRepository content,
    Progress progress,
  ) {
    final max = maxLevel(content);
    var level = math.min(math.max(progress.unlockedLevel, 1), max);
    while (level < max && progressFor(content, progress, level).complete) {
      level++;
    }
    return level;
  }

  static bool isMaxLevel(ContentRepository content, int level) =>
      level >= maxLevel(content);
}
