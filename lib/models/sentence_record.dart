/// 文章（問題ID）ごとの学習履歴。単語の記憶状態とは別に管理する。
class SentenceRecord {
  const SentenceRecord({
    required this.correctCount,
    required this.incorrectCount,
    required this.lastCorrect,
    required this.lastAnsweredAt,
  });

  factory SentenceRecord.fromJson(Map<String, dynamic> json) {
    return SentenceRecord(
      correctCount: json['correctCount'] as int,
      incorrectCount: json['incorrectCount'] as int,
      lastCorrect: json['lastCorrect'] as bool,
      lastAnsweredAt: DateTime.parse(json['lastAnsweredAt'] as String),
    );
  }

  final int correctCount;
  final int incorrectCount;

  /// 直近の回答で文全体が正解だったか
  final bool lastCorrect;
  final DateTime lastAnsweredAt;

  /// 習得済み（直近の回答で文全体が正解）か
  bool get mastered => lastCorrect;

  SentenceRecord record({required bool correct, required DateTime at}) {
    return SentenceRecord(
      correctCount: correctCount + (correct ? 1 : 0),
      incorrectCount: incorrectCount + (correct ? 0 : 1),
      lastCorrect: correct,
      lastAnsweredAt: at,
    );
  }

  static SentenceRecord first({required bool correct, required DateTime at}) {
    return SentenceRecord(
      correctCount: correct ? 1 : 0,
      incorrectCount: correct ? 0 : 1,
      lastCorrect: correct,
      lastAnsweredAt: at,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'correctCount': correctCount,
      'incorrectCount': incorrectCount,
      'lastCorrect': lastCorrect,
      'lastAnsweredAt': lastAnsweredAt.toUtc().toIso8601String(),
    };
  }
}
