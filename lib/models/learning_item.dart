import 'noun_gender.dart';

/// 学習対象（単語・フレーズなど）。記憶状態はこの単位で管理する。
class LearningItem {
  const LearningItem({
    required this.itemId,
    required this.type,
    required this.word,
    required this.meaningJa,
    this.difficultyLevel = 1,
    this.forms = const [],
    this.gender,
    this.article,
  });

  factory LearningItem.fromJson(Map<String, dynamic> json) {
    return LearningItem(
      itemId: json['itemId'] as String,
      type: json['type'] as String,
      word: json['word'] as String,
      meaningJa: json['meaningJa'] as String,
      difficultyLevel: (json['difficultyLevel'] as int?) ?? 1,
      forms: List.unmodifiable(
        (json['forms'] as List<dynamic>? ?? const []).cast<String>(),
      ),
      gender: NounGender.parse(json['gender'] as String?),
      article: json['article'] as String?,
    );
  }

  final String itemId;
  final String type;

  /// 基本形
  final String word;
  final String meaningJa;

  /// 単語の難易度（文章の難易度とは別管理）
  final int difficultyLevel;

  /// 関連する語形・活用形
  final List<String> forms;

  /// 名詞の性（名詞以外は null）
  final NounGender? gender;

  /// 名詞の単数形の定冠詞（el / la）
  final String? article;

  /// 名詞なら性と冠詞の情報
  NounInfo? get noun {
    final g = gender;
    final a = article;
    if (g == null || a == null) {
      return null;
    }
    return NounInfo(word: word, gender: g, article: a, forms: forms);
  }

  static final RegExp _parenthetical = RegExp(r'（[^）]*）|\([^)]*\)');
  static final RegExp _latinToken =
      RegExp(r'[a-záéíóúüñ]+', caseSensitive: false);

  static String _fold(String s) {
    const map = {'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u'};
    final buffer = StringBuffer();
    for (final rune in s.toLowerCase().runes) {
      final c = String.fromCharCode(rune);
      buffer.write(map[c] ?? c);
    }
    return buffer.toString();
  }

  /// 答えとなるスペイン語（基本形・語形）のトークン（アクセントを区別しない）
  Set<String> get _answerTokens => {
        for (final text in [word, ...forms])
          for (final m in _latinToken.allMatches(text)) _fold(m.group(0)!),
      };

  /// 回答前の問題文・選択肢として表示する日本語訳。
  ///
  /// 括弧内の補足にこの単語の答え（基本形・語形）のスペイン語が含まれている場合
  /// （例：暑さ／熱（hacer calor ＝ 暑い））、その括弧だけを除く。
  /// 答えを含まない補足（「友達（男性）」など意味の区別に必要なもの）は残す。
  /// 完全な [meaningJa] は回答後の学習情報として表示する。
  String get quizMeaningJa {
    final answer = _answerTokens;
    final quiz = meaningJa.replaceAllMapped(_parenthetical, (m) {
      final tokens =
          _latinToken.allMatches(m.group(0)!).map((t) => _fold(t.group(0)!));
      return tokens.any(answer.contains) ? '' : m.group(0)!;
    }).trim();
    return quiz.isEmpty ? meaningJa : quiz;
  }
}
