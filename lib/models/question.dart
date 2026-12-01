enum QuestionType { word, sentence }

/// 問題。1つの問題に複数の学習対象を含められ、学習対象ごとに評価する。
/// 1つの学習対象に複数の問題（例文）を紐づけられる。
class Question {
  const Question({
    required this.questionId,
    required this.promptJa,
    required this.answerEs,
    required this.explanationJa,
    required this.targetItemIds,
    required this.targetWordForms,
    this.acceptedAnswers = const [],
    this.sentenceLevel = 1,
    this.questionType = QuestionType.sentence,
  });

  factory Question.fromJson(Map<String, dynamic> json) {
    final targetIds = (json['targetItemIds'] as List<dynamic>).cast<String>();
    final rawForms =
        (json['targetWordForms'] as Map<String, dynamic>?) ?? const {};
    return Question(
      questionId: json['questionId'] as String,
      promptJa: json['promptJa'] as String,
      answerEs: json['answerEs'] as String,
      explanationJa: json['explanationJa'] as String,
      targetItemIds: List.unmodifiable(targetIds),
      targetWordForms: Map.unmodifiable({
        for (final id in targetIds)
          id: List<String>.unmodifiable(
            (rawForms[id] as List<dynamic>? ?? const []).cast<String>(),
          ),
      }),
      acceptedAnswers: List.unmodifiable(
        (json['acceptedAnswers'] as List<dynamic>? ?? const []).cast<String>(),
      ),
      sentenceLevel: (json['sentenceLevel'] as int?) ?? 1,
      questionType: json['questionType'] == 'word'
          ? QuestionType.word
          : QuestionType.sentence,
    );
  }

  final String questionId;
  final String promptJa;

  /// スペイン語の正解文
  final String answerEs;

  /// 許容する別解
  final List<String> acceptedAnswers;
  final String explanationJa;

  /// この問題で評価する学習対象
  final List<String> targetItemIds;

  /// 学習対象ごとの、この文で正解となる語形
  final Map<String, List<String>> targetWordForms;

  /// 文章の難易度（単語の難易度とは別管理）
  final int sentenceLevel;
  final QuestionType questionType;
}
