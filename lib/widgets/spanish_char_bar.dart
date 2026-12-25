import 'package:flutter/material.dart';

/// キーボード入力画面用のコンパクトなスペイン語特殊文字入力補助バー。
/// タップすると [controller] の現在カーソル位置（選択中は置換）に文字を挿入する。
class SpanishCharBar extends StatelessWidget {
  const SpanishCharBar({
    super.key = const Key('spanishCharBar'),
    required this.controller,
    this.focusNode,
    this.onInserted,
    this.compact = false,
  });

  static const List<String> chars = ['á', 'é', 'í', 'ó', 'ú', 'ü', 'ñ'];

  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onInserted;
  final bool compact;

  void _insert(String ch) {
    final text = controller.text;
    final selection = controller.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final clampedStart = start.clamp(0, text.length);
    final clampedEnd = end.clamp(0, text.length);
    final nextText = text.replaceRange(clampedStart, clampedEnd, ch);
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: clampedStart + ch.length),
    );
    focusNode?.requestFocus();
    onInserted?.call(ch);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: compact ? 4 : 6,
      runSpacing: compact ? 4 : 6,
      alignment: WrapAlignment.center,
      children: [
        for (final ch in chars)
          SizedBox(
            height: compact ? 32 : 36,
            width: compact ? 36 : 42,
            child: OutlinedButton(
              key: Key('spanishChar_$ch'),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                side: BorderSide(color: scheme.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () => _insert(ch),
              child: Text(
                ch,
                style: TextStyle(
                  fontSize: compact ? 15 : 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
