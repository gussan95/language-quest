import 'package:flutter/material.dart';

import '../logic/noun_highlighter.dart';
import '../models/noun_gender.dart';

/// 色のルール
/// - 正解：緑　不正解：赤
/// - 男性名詞：青　女性名詞：ピンク（冠詞も名詞と同じ色：la leche は両方ピンク）
Color genderColor(BuildContext context, NounGender gender) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (gender) {
    NounGender.masculine =>
      dark ? Colors.lightBlue.shade300 : Colors.blue.shade700,
    NounGender.feminine => dark ? Colors.pink.shade200 : Colors.pink.shade500,
  };
}

Color correctColor(BuildContext context) => Colors.green.shade700;

Color incorrectColor(BuildContext context) => Colors.red.shade700;

/// 文中の名詞とその冠詞を、名詞の性の色（青・ピンク）で表示するテキスト。
class GenderText extends StatelessWidget {
  const GenderText(
    this.text, {
    super.key,
    required this.highlighter,
    this.style,
  });

  final String text;
  final NounHighlighter highlighter;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          for (final seg in highlighter.split(text))
            TextSpan(
              text: seg.text,
              style: switch (seg.kind) {
                SegmentKind.plain => null,
                SegmentKind.article ||
                SegmentKind.noun =>
                  TextStyle(color: genderColor(context, seg.gender!)),
              },
            ),
        ],
      ),
    );
  }
}

/// 「el libro」「la leche」：単語一覧等では [colored] が true で冠詞・名詞を性の色で表示し、
/// 回答解説などでは [colored] を false にして色分けしない。
class NounWithArticle extends StatelessWidget {
  const NounWithArticle(
    this.noun, {
    super.key,
    this.form,
    this.style,
    this.colored = true,
  });

  final NounInfo noun;

  /// 表示する語形（省略時は単数形）
  final String? form;
  final TextStyle? style;

  /// 性による青・ピンクの色付けを行うか（単語一覧のみ true）
  final bool colored;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final displayForm = form ?? noun.word;
    if (!colored) {
      return Text(
        '${noun.article} $displayForm',
        style: base,
        semanticsLabel: noun.withArticle,
      );
    }
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(
            text: noun.article,
            style: TextStyle(color: genderColor(context, noun.gender)),
          ),
          const TextSpan(text: ' '),
          TextSpan(
            text: displayForm,
            style: TextStyle(color: genderColor(context, noun.gender)),
          ),
        ],
      ),
      semanticsLabel: noun.withArticle,
    );
  }
}

/// 「男性名詞」「女性名詞」の小さなラベル（色だけに頼らないため）
class GenderLabel extends StatelessWidget {
  const GenderLabel(
    this.gender, {
    super.key,
    this.colored = true,
  });

  final NounGender gender;

  /// 性による青・ピンクの色付けを行うか（単語一覧のみ true）
  final bool colored;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor =
        colored ? genderColor(context, gender) : theme.colorScheme.outline;
    final textColor =
        colored ? borderColor : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        gender == NounGender.masculine ? '男性名詞 ♂' : '女性名詞 ♀',
        style: TextStyle(color: textColor, fontSize: 11),
      ),
    );
  }
}
