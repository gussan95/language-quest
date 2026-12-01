import '../models/noun_gender.dart';

/// 色分けの種類
enum SegmentKind {
  /// 色を付けない部分
  plain,

  /// 名詞（性で色分け）
  noun,

  /// 名詞の直前の冠詞（el, la, un, una, los, las, al, del など）。名詞と同じ色
  article,
}

/// 文を「名詞」「冠詞」「それ以外」に分けた断片
class TextSegment {
  const TextSegment(this.text, {this.kind = SegmentKind.plain, this.gender});

  final String text;
  final SegmentKind kind;

  /// 名詞とその冠詞なら名詞の性。それ以外は null
  final NounGender? gender;

  @override
  String toString() => switch (kind) {
        SegmentKind.plain => text,
        SegmentKind.article => '[$text:article:${gender!.name}]',
        SegmentKind.noun => '[$text:${gender!.name}]',
      };
}

/// 文中の名詞と冠詞を色分けするための分割処理。
/// 表示専用で、正誤判定や復習のロジックからは使わない。
///
/// - 名詞は語形（単数・複数）の完全一致で見つける（アクセント記号も区別：té と te）。
///   性は冠詞の文字ではなく名詞データで決める（el agua は女性名詞）。
/// - 名詞の直前の冠詞（el, la, un, una, los, las, unos, unas, al, del）は
///   その名詞と同じ色にする（el agua の el もピンク）。名詞に付いていない冠詞は色なし。
class NounHighlighter {
  NounHighlighter(Iterable<NounInfo> nouns)
      : _formToGender = {
          for (final noun in nouns)
            for (final form in {noun.word, ...noun.forms})
              form.toLowerCase(): noun.gender,
        };

  final Map<String, NounGender> _formToGender;

  static final RegExp _wordPattern = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  NounGender? genderOf(String word) => _formToGender[word.toLowerCase()];

  List<TextSegment> split(String text) {
    final matches = _wordPattern.allMatches(text).toList();
    final colored = List<TextSegment?>.filled(matches.length, null);
    for (var i = 0; i < matches.length; i++) {
      final word = matches[i].group(0)!;
      final gender = genderOf(word);
      if (gender == null) {
        continue;
      }
      colored[i] = TextSegment(word, kind: SegmentKind.noun, gender: gender);
      // 直前が冠詞（間に空白だけ）なら、名詞と同じ色にする
      if (i > 0 && colored[i - 1] == null) {
        final prev = matches[i - 1].group(0)!;
        final between = text.substring(matches[i - 1].end, matches[i].start);
        if (NounInfo.isArticle(prev.toLowerCase()) && between.trim().isEmpty) {
          colored[i - 1] =
              TextSegment(prev, kind: SegmentKind.article, gender: gender);
        }
      }
    }

    final segments = <TextSegment>[];
    var pos = 0;
    for (var i = 0; i < matches.length; i++) {
      final seg = colored[i];
      if (seg == null) {
        continue;
      }
      final m = matches[i];
      if (m.start > pos) {
        segments.add(TextSegment(text.substring(pos, m.start)));
      }
      segments.add(seg);
      pos = m.end;
    }
    if (pos < text.length) {
      segments.add(TextSegment(text.substring(pos)));
    }
    return segments;
  }
}
