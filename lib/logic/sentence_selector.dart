import 'dart:math';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../models/memory_state.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'choice_question_builder.dart';
import 'morphology_engine.dart';
import 'srs_rules.dart';

/// 文章問題が回答に必要な全単語・活用形を安全にカバーしているかの検査結果。
class SentenceCoverageAnalysis {
  const SentenceCoverageAnalysis({
    required this.requiredItemIds,
    required this.missingTargetItemIds,
    required this.unregisteredTokens,
    required this.ambiguousTokens,
  });

  /// 回答に必要と判定されたすべての学習対象 ID（targetItemIds ＋ 検出された不足分）。
  final Set<String> requiredItemIds;

  /// 文中に出現する既存単語のうち、question.targetItemIds に登録が不足していた ID。
  final Set<String> missingTargetItemIds;

  /// 辞書（items）に未登録の回答必須トークン（固有名詞・冠詞を除く）。
  final List<String> unregisteredTokens;

  /// targetItemIds 未登録かつ複数アイテムに同形語が存在するため特定不能なトークン。
  final List<String> ambiguousTokens;

  /// 未登録語・紐付け不足・曖昧語が一切なく、全対象語が解決できているか。
  bool get isComplete =>
      requiredItemIds.isNotEmpty &&
      missingTargetItemIds.isEmpty &&
      unregisteredTokens.isEmpty &&
      ambiguousTokens.isEmpty;
}

class _ContentFormIndex {
  _ContentFormIndex(ContentRepository content) {
    final nounTokens = <String>{};
    final nonVerbTokens = <String>{};
    final verbInflectedTokens = <String>{};

    void addToken(String raw, String itemId, {required bool isPhraseFallback}) {
      final toks = AnswerChecker.tokenize(raw, foldAccents: false);
      if (toks.isEmpty) {
        return;
      }
      phraseTokensByItem.putIfAbsent(itemId, () => []).add(toks);
      if (toks.length == 1 && !isPhraseFallback) {
        tokenToItemIds.putIfAbsent(toks.first, () => <String>{}).add(itemId);
      }
    }

    for (final item in content.items) {
      addToken(item.word, item.itemId, isPhraseFallback: false);
      for (final f in item.forms) {
        addToken(f, item.itemId, isPhraseFallback: false);
      }

      final paradigm = MorphologyEngine.verbParadigmFor(item);
      if (paradigm != null) {
        for (final row in paradigm.rows) {
          addToken(row.form, item.itemId, isPhraseFallback: false);
        }
        for (final sf in paradigm.specialForms) {
          addToken(sf.formEs, item.itemId, isPhraseFallback: false);
        }
      }

      final nounInf = MorphologyEngine.nounInflectionFor(item);
      if (nounInf != null) {
        addToken(nounInf.singular, item.itemId, isPhraseFallback: false);
        if (nounInf.plural != null) {
          addToken(nounInf.plural!, item.itemId, isPhraseFallback: false);
        }
      }

      final adjInf = MorphologyEngine.adjectiveInflectionFor(item);
      if (adjInf != null) {
        addToken(adjInf.mascSg, item.itemId, isPhraseFallback: false);
        if (adjInf.femSg != null) {
          addToken(adjInf.femSg!, item.itemId, isPhraseFallback: false);
        }
        addToken(adjInf.mascPl, item.itemId, isPhraseFallback: false);
        if (adjInf.femPl != null) {
          addToken(adjInf.femPl!, item.itemId, isPhraseFallback: false);
        }
      }

      final simpleInf = MorphologyEngine.simpleInflectionFor(item);
      if (simpleInf != null) {
        for (final entry in simpleInf.entries) {
          addToken(entry.formEs, item.itemId, isPhraseFallback: false);
        }
      }

      // 目的格代名詞 la の判定用（名詞でない活用動詞トークンを収集）
      final infTokens =
          AnswerChecker.tokenize(item.word, foldAccents: false);
      for (final f in item.forms) {
        final fToks = AnswerChecker.tokenize(f, foldAccents: false);
        if (fToks.length != 1) continue;
        final tok = fToks.first;
        if (item.type == 'noun') {
          nounTokens.add(tok);
        }
        if (item.type != 'verb') {
          nonVerbTokens.add(tok);
        } else if (infTokens.length != 1 || tok != infTokens.first) {
          verbInflectedTokens.add(tok);
        }
      }
      if (paradigm != null) {
        for (final row in paradigm.rows) {
          final rToks = AnswerChecker.tokenize(row.form, foldAccents: false);
          if (rToks.length == 1 &&
              (infTokens.length != 1 || rToks.first != infTokens.first)) {
            verbInflectedTokens.add(rToks.first);
          }
        }
      }
    }

    // 名詞・非動詞と同形および無主語型（gustar 等）を除いた活用動詞トークン
    const gustarOnly = {
      'gusta',
      'gustan',
      'encanta',
      'encantan',
      'importa',
      'importan',
      'interesa',
      'interesan',
      'molesta',
      'molestan',
      'cuesta',
      'cuestan',
      'ocurre',
      'ocurren',
      'resulta',
      'resultan',
    };
    for (final tok in verbInflectedTokens) {
      if (!nounTokens.contains(tok) &&
          !nonVerbTokens.contains(tok) &&
          !gustarOnly.contains(tok)) {
        verbOnlyNonInfinitiveTokens.add(tok);
      }
    }

    for (final entry in phraseTokensByItem.entries) {
      // 最長フレーズ優先で照合するため降順に並べる
      entry.value.sort((a, b) => b.length.compareTo(a.length));
    }
  }

  final Map<String, Set<String>> tokenToItemIds = {};
  final Map<String, List<List<String>>> phraseTokensByItem = {};
  final Set<String> verbOnlyNonInfinitiveTokens = {};
}

/// 定着モードにおける文章問題の解放判定と例文の選び方。
///
/// 従来の習熟度％による判定を廃止し、SRS の定着段階に一本化している：
/// - 未学習・学習途中・初回復習待ち・定着段階 1〜4（15秒〜3分）：単語問題のみ。
/// - 定着段階 5〜15（10分〜90日）：文章内の回答に必要な全学習対象が定着段階 5 以上
///   （「覚えてる」含む）かつ未登録語・紐付け不足がない場合のみ文章問題を出題候補とする。
class SentenceSelector {
  SentenceSelector._();

  static final Expando<_ContentFormIndex> _indexCache =
      Expando<_ContentFormIndex>();

  /// 既存単語に紐づく縮約形・語尾省略形・前置詞格のマッピング。
  static const Map<String, List<String>> _extraFormTargets = {
    'al': ['prep_a'],
    'del': ['prep_de'],
    'buen': ['adj_bueno'],
    'gran': ['adj_grande'],
    'ti': ['pron_tu'],
    'mí': ['pron_yo'],
    'contigo': ['prep_con', 'pron_tu'],
    'conmigo': ['prep_con', 'pron_yo'],
  };

  static _ContentFormIndex _indexFor(ContentRepository content) {
    var idx = _indexCache[content];
    if (idx == null) {
      idx = _ContentFormIndex(content);
      _indexCache[content] = idx;
    }
    return idx;
  }

  /// 文章問題を出題・解放できる定着段階（段階5以上 ＝ 10分間隔以上）か
  static bool prefersSentence(MemoryState state) =>
      SrsRules.prefersSentence(state);

  /// 単語 1 つが文章問題で使用できる状態か。
  /// 未学習・学習途中・初回復習待ち・段階 1〜4 は不可。段階 5〜15（覚えてる含む）のみ可。
  /// 「出題しない」の単語は既存仕様どおり他単語の出題をブロックしない。
  static bool isItemReadyForSentence(String itemId, Progress progress) {
    if (progress.isExcluded(itemId)) {
      return true;
    }
    if (progress.learningStatusOf(itemId) != WordLearningStatus.inSrs) {
      return false;
    }
    return prefersSentence(progress.stateFor(itemId));
  }

  /// 問題 [q] の正解文に含まれる回答必須単語と `targetItemIds` の整合性を検証する。
  static SentenceCoverageAnalysis analyzeQuestion(
    Question q,
    ContentRepository content,
  ) {
    final toks = AnswerChecker.tokenize(q.answerEs, foldAccents: false);
    if (toks.isEmpty || q.targetItemIds.isEmpty) {
      return const SentenceCoverageAnalysis(
        requiredItemIds: {},
        missingTargetItemIds: {},
        unregisteredTokens: [],
        ambiguousTokens: [],
      );
    }

    final targetSet = q.targetItemIds.toSet();
    for (final id in targetSet) {
      if (content.itemById(id) == null) {
        return SentenceCoverageAnalysis(
          requiredItemIds: targetSet,
          missingTargetItemIds: {id},
          unregisteredTokens: const [],
          ambiguousTokens: const [],
        );
      }
    }

    final index = _indexFor(content);
    final covered = List<bool>.filled(toks.length, false);

    void markSequence(List<String> seq) {
      if (seq.isEmpty || seq.length > toks.length) {
        return;
      }
      for (var i = 0; i <= toks.length - seq.length; i++) {
        var ok = true;
        for (var j = 0; j < seq.length; j++) {
          if (toks[i + j] != seq[j]) {
            ok = false;
            break;
          }
        }
        if (ok) {
          for (var j = 0; j < seq.length; j++) {
            covered[i + j] = true;
          }
        }
      }
    }

    // 1. 明示登録された targetWordForms と、登録済みアイテム自身の既知活用・変化形をカバー扱いとする
    for (final id in targetSet) {
      for (final f in q.targetWordForms[id] ?? const <String>[]) {
        markSequence(AnswerChecker.tokenize(f, foldAccents: false));
      }
      for (final seq in index.phraseTokensByItem[id] ?? const <List<String>>[]) {
        markSequence(seq);
      }
    }

    final required = <String>{...targetSet};
    final missing = <String>{};
    final unregistered = <String>[];
    final ambiguous = <String>[];

    // 2. 未カバーの各トークンを検査し、不足単語・未登録語・曖昧語を検出する
    for (var i = 0; i < toks.length; i++) {
      if (covered[i]) {
        continue;
      }
      final tok = toks[i];

      // 固有名詞例外（問題文に明示され暗記不要な人名・地名等）
      if (ChoiceQuestionBuilder.properNounTokens.contains(tok)) {
        continue;
      }

      // 縮約形・語尾省略形・前置詞格の特殊語形（al, del, buen, gran, ti, mí, contigo, conmigo）
      final extraMapped = _extraFormTargets[tok];
      if (extraMapped != null) {
        final allExistInContent =
            extraMapped.every((id) => content.itemById(id) != null);
        if (!allExistInContent) {
          if (!unregistered.contains(tok)) {
            unregistered.add(tok);
          }
          continue;
        }
        for (final mappedId in extraMapped) {
          required.add(mappedId);
          if (!targetSet.contains(mappedId)) {
            missing.add(mappedId);
          }
        }
        continue;
      }

      // 冠詞（el/la/los/las/un/una/unos/unas）：ただし動詞直前の la は目的格代名詞 pron_la として判定
      if (NounInfo.isArticle(tok)) {
        if (tok == 'la' &&
            content.itemById('pron_la') != null &&
            i + 1 < toks.length &&
            index.verbOnlyNonInfinitiveTokens.contains(toks[i + 1])) {
          required.add('pron_la');
          if (!targetSet.contains('pron_la')) {
            missing.add('pron_la');
          }
        }
        continue;
      }

      final candidates = index.tokenToItemIds[tok];
      if (candidates == null || candidates.isEmpty) {
        if (!unregistered.contains(tok)) {
          unregistered.add(tok);
        }
        continue;
      }
      if (candidates.any(targetSet.contains)) {
        continue;
      }
      if (candidates.length == 1) {
        final onlyId = candidates.first;
        required.add(onlyId);
        missing.add(onlyId);
      } else {
        if (!ambiguous.contains(tok)) {
          ambiguous.add(tok);
        }
      }
    }

    return SentenceCoverageAnalysis(
      requiredItemIds: Set<String>.unmodifiable(required),
      missingTargetItemIds: Set<String>.unmodifiable(missing),
      unregisteredTokens: List<String>.unmodifiable(unregistered),
      ambiguousTokens: List<String>.unmodifiable(ambiguous),
    );
  }

  /// 文章問題に含まれる回答必須単語がすべて定着段階5以上か。
  /// [content] を渡した場合は未登録語・targetItemIds の不足・活用形元単語の紐付けも検証する。
  static bool isSentenceUnlocked(
    Question q,
    Progress progress, {
    ContentRepository? content,
  }) {
    if (q.targetItemIds.isEmpty) {
      return false;
    }
    if (content != null) {
      final analysis = analyzeQuestion(q, content);
      if (!analysis.isComplete) {
        return false;
      }
      return analysis.requiredItemIds
          .every((id) => isItemReadyForSentence(id, progress));
    }
    return q.targetItemIds.every((id) => isItemReadyForSentence(id, progress));
  }

  /// 定着モードの出題候補として安全に出題できる問題か（全出題経路の共通判定）。
  static bool isEligibleForRetention(
    Question q, {
    required ContentRepository content,
    required Progress progress,
  }) {
    if (q.questionType == QuestionType.sentence) {
      return isSentenceUnlocked(q, progress, content: content);
    }
    if (WordQuestionGenerator.isGeneratedId(q.questionId)) {
      return true;
    }
    return analyzeQuestion(q, content).isComplete;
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
