import '../logic/morphology_engine.dart';
import '../models/learning_item.dart';
import '../models/question.dart';

/// 単語単体の問題がない単語のために、単語データから単語問題を作る。
///
/// - 問題：日本語訳（quizMeaningJa。答えを含む括弧の補足は回答前は出さず、解説で表示する）、
///   正解：スペイン語の基本形（動詞は原形、通常名詞は定冠詞付き）
/// - 名詞は性・数・例外規則に応じた定冠詞（el hermano / la hermana / el agua / las vacaciones 等）を必須回答とする。
/// - 問題IDは itemId から決まる（[idFor]）。再起動しても同じID。
/// - 活用形・品詞変化などの自動生成問題（[conjIdPrefix] / [inflIdPrefix]）も
///   [isGeneratedId] で識別し、問題データ（questions.json）の文章数には含めない。
class WordQuestionGenerator {
  WordQuestionGenerator._();

  static const String idPrefix = 'auto_word_';
  static const String conjIdPrefix = 'auto_conj_';
  static const String inflIdPrefix = 'auto_infl_';
  static const String tplIdPrefix = 'tpl_';

  static String idFor(String itemId) => '$idPrefix$itemId';

  static bool isGeneratedId(String questionId) =>
      questionId.startsWith(idPrefix) ||
      questionId.startsWith(conjIdPrefix) ||
      questionId.startsWith(inflIdPrefix) ||
      questionId.startsWith(tplIdPrefix);

  /// ルールベース生成文章（[tplIdPrefix]）か
  static bool isTemplateSentenceId(String questionId) =>
      questionId.startsWith(tplIdPrefix);

  /// 活用形問題（[conjIdPrefix]）か
  static bool isConjugationId(String questionId) =>
      questionId.startsWith(conjIdPrefix);

  /// 名詞・形容詞・決定詞などの変化問題（[inflIdPrefix]）か
  static bool isInflectionId(String questionId) =>
      questionId.startsWith(inflIdPrefix);

  /// 単語データから単語問題を作れるか（「tener ... años」のような形は作らない）
  static bool canGenerate(LearningItem item) =>
      item.word.trim().isNotEmpty &&
      item.meaningJa.trim().isNotEmpty &&
      !item.word.contains('...') &&
      !item.word.contains('…');

  static Question generate(LearningItem item) {
    final word = item.word.trim();
    final noun = item.noun;
    final needsDefinite = MorphologyEngine.requiresDefiniteArticle(item);
    final answerForm =
        needsDefinite ? MorphologyEngine.definiteNounDisplay(item) : word;
    final String explanation;
    if (noun == null) {
      explanation = '$word = ${item.meaningJa}';
    } else if (noun.usesMasculineSingularArticle) {
      explanation =
          '$word = ${item.meaningJa}［${noun.gender.label}・${noun.article} $word（発音上、単数冠詞は el）］';
    } else {
      explanation =
          '$word = ${item.meaningJa}［${noun.gender.label}・${noun.article} $word］';
    }
    return Question(
      questionId: idFor(item.itemId),
      promptJa: needsDefinite
          ? MorphologyEngine.formatDefiniteArticlePrompt(item)
          : item.quizMeaningJa,
      answerEs: '${_capitalize(answerForm)}.',
      acceptedAnswers: const [],
      explanationJa: explanation,
      targetItemIds: List.unmodifiable([item.itemId]),
      targetWordForms: Map.unmodifiable({
        item.itemId: List<String>.unmodifiable([answerForm]),
      }),
      sentenceLevel: item.difficultyLevel,
      questionType: QuestionType.word,
    );
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
