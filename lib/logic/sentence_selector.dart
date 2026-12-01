import 'dart:math';

import '../data/word_question_generator.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'srs_rules.dart';

/// 定着モードにおける文章問題の解放判定と例文の選び方。
///
/// 従来の習熟度％による判定を廃止し、SRS の定着段階に一本化している：
/// - 未学習・学習途中・初回復習待ち・定着段階 1〜4（15秒〜3分）：単語問題のみ。
/// - 定着段階 5〜15（10分〜90日）：文章内の学習対象単語がすべて定着段階 5 以上なら
///   文章問題を出題候補とする（復習期限到来語を最多に含み、直前と同じ文章は回避）。
class SentenceSelector {
  SentenceSelector._();

  /// 文章問題を出題・解放できる定着段階（段階5以上 ＝ 10分間隔以上）か
  static bool prefersSentence(MemoryState state) =>
      SrsRules.prefersSentence(state);

  /// 文章問題に含まれる学習対象単語がすべて定着段階5以上か。
  /// 「覚えてる」の単語は段階15（90日）のため true、
  /// 「出題しない」の単語は学習対象外のためブロックしない。
  /// 未学習・学習途中・SRS未開始・段階1〜4の単語が含まれる場合は false。
  static bool isSentenceUnlocked(Question q, Progress progress) {
    return q.targetItemIds.every(
      (id) => progress.isExcluded(id) || prefersSentence(progress.stateFor(id)),
    );
  }

  /// 最後に出した登録問題（なければ null）。自動生成の単語・活用・変化問題は除く。
  static String? lastQuestionId(Progress progress) {
    String? last;
    DateTime? lastAt;
    progress.questionLastSeen.forEach((id, at) {
      if (WordQuestionGenerator.isGeneratedId(id)) {
        return;
      }
      if (lastAt == null || at.isAfter(lastAt!)) {
        last = id;
        lastAt = at;
      }
    });
    return last;
  }

  /// 例文に含まれる「復習期限が来ている／即復習の対象単語」の数（同じ単語は1回だけ数える）。
  /// すでに評価済みの単語（[covered]）は数えない。
  static int reviewCount(
    Question q, {
    required Set<String> reviewable,
    required Set<String> covered,
  }) {
    return q.targetItemIds
        .toSet()
        .where((id) => reviewable.contains(id) && !covered.contains(id))
        .length;
  }

  /// 復習期限が来ている単語を最も多く含む例文を選ぶ。
  /// [prefer] を指定すると、最多件数の候補の中から条件に合う例文を優先する。
  /// [candidates] は空でないこと。
  static Question pickSentence(
    List<Question> candidates, {
    required Set<String> reviewable,
    required Set<String> covered,
    required String? lastQuestionId,
    required Random random,
    bool Function(Question q)? prefer,
  }) {
    // 直前と同じ例文は、ほかに候補があれば避ける
    final filtered = candidates.length > 1
        ? candidates.where((q) => q.questionId != lastQuestionId).toList()
        : candidates;
    final pool = filtered.isNotEmpty ? filtered : candidates;
    var best = <Question>[];
    var bestCount = -1;
    for (final q in pool) {
      final count = reviewCount(q, reviewable: reviewable, covered: covered);
      if (count > bestCount) {
        best = [q];
        bestCount = count;
      } else if (count == bestCount) {
        best.add(q);
      }
    }
    if (prefer != null) {
      final preferred = best.where(prefer).toList();
      if (preferred.isNotEmpty) {
        return preferred[random.nextInt(preferred.length)];
      }
    }
    return best[random.nextInt(best.length)];
  }
}
