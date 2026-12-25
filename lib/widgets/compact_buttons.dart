import 'package:flutter/material.dart';

/// ボタン内テキストを原則1行で表示し、横幅が足りない場合のみ自動縮小する共通部品。
///
/// - 通常時は指定された [style] の文字サイズをそのまま維持する。
/// - 途中改行や省略記号（...）による文字欠落を防ぐ。
class SingleLineButtonText extends StatelessWidget {
  const SingleLineButtonText(
    this.text, {
    super.key,
    this.style,
    this.alignment = Alignment.center,
    this.textAlign = TextAlign.center,
  });

  final String text;
  final TextStyle? style;
  final AlignmentGeometry alignment;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: style,
      ),
    );
  }
}

/// 「覚えてる」「出題しない」を1行均等幅・高さ統一（最小48dp）で横並び配置する共通部品。
class KnownExcludeActionRow extends StatelessWidget {
  const KnownExcludeActionRow({
    super.key,
    this.knownKey,
    this.excludeKey,
    this.knownLabel = '覚えてる',
    this.excludeLabel = '出題しない',
    this.knownSelected = false,
    this.excludeSelected = false,
    this.knownTooltip,
    this.excludeTooltip,
    this.onKnown,
    this.onExclude,
    this.showKnown = true,
    this.showExclude = true,
    this.minHeight = 48,
    this.spacing = 8,
  });

  final Key? knownKey;
  final Key? excludeKey;
  final String knownLabel;
  final String excludeLabel;
  final bool knownSelected;
  final bool excludeSelected;
  final String? knownTooltip;
  final String? excludeTooltip;
  final VoidCallback? onKnown;
  final VoidCallback? onExclude;
  final bool showKnown;
  final bool showExclude;
  final double minHeight;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (!showKnown && !showExclude) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final knownButton = showKnown
        ? _buildButton(
            context,
            buttonKey: knownKey,
            icon: knownSelected
                ? Icons.check_circle
                : Icons.check_circle_outline,
            label: knownLabel,
            selected: knownSelected,
            tooltip: knownTooltip,
            selectedBg: scheme.primaryContainer,
            selectedFg: scheme.onPrimaryContainer,
            selectedBorder: scheme.primary,
            onPressed: onKnown,
          )
        : null;
    final excludeButton = showExclude
        ? _buildButton(
            context,
            buttonKey: excludeKey,
            icon: excludeSelected ? Icons.replay : Icons.block,
            label: excludeLabel,
            selected: excludeSelected,
            tooltip: excludeTooltip,
            selectedBg: scheme.errorContainer,
            selectedFg: scheme.onErrorContainer,
            selectedBorder: scheme.error,
            onPressed: onExclude,
          )
        : null;

    if (knownButton != null && excludeButton != null) {
      return Row(
        children: [
          Expanded(child: knownButton),
          SizedBox(width: spacing),
          Expanded(child: excludeButton),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: knownButton ?? excludeButton!),
      ],
    );
  }

  Widget _buildButton(
    BuildContext context, {
    required Key? buttonKey,
    required IconData icon,
    required String label,
    required bool selected,
    required String? tooltip,
    required Color selectedBg,
    required Color selectedFg,
    required Color selectedBorder,
    required VoidCallback? onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final button = OutlinedButton(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(0, minHeight),
        maximumSize: Size(double.infinity, maxHeightFor(minHeight)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        backgroundColor: selected ? selectedBg : null,
        foregroundColor: selected ? selectedFg : scheme.onSurface,
        side: BorderSide(
          color: selected ? selectedBorder : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.max,
        children: [
          Icon(icon, size: 17),
          const SizedBox(width: 4),
          Flexible(
            child: SingleLineButtonText(
              label,
              alignment: Alignment.centerLeft,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    if (tooltip == null || tooltip.isEmpty) {
      return button;
    }
    return Tooltip(message: tooltip, child: button);
  }

  static double maxHeightFor(double minHeight) => minHeight;
}
