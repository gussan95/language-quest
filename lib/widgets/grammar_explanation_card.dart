import 'package:flutter/material.dart';

import '../logic/grammar_explainer.dart';

/// 回答後にのみ表示するコンパクトな文法解説カード。
///
/// - 誤答形態は赤色＋×アイコン＋ラベル、正解形態は緑色＋✓アイコン＋ラベルで区別。
/// - 短いラベルと内容を同じ行にまとめ、重複表示や過剰な余白を削減する。
/// - 通常画面では活用形一覧を直接コンパクト表示し、小型画面・[compact]・複数解説時のみ
///   一覧部分を折りたたみ表示する（誤答理由は常に展開表示）。
class GrammarExplanationCard extends StatelessWidget {
  const GrammarExplanationCard({
    super.key,
    required this.explanation,
    this.compact = false,
    this.collapseParadigm,
  });

  final GrammarExplanation explanation;
  final bool compact;

  /// 明示指定があれば優先。null のときは画面高・[compact] から自動判定する。
  final bool? collapseParadigm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exp = explanation;
    final isNote = exp.isSpecialCharOmissionNote;
    final borderColor = isNote ? Colors.amber.shade700 : scheme.outlineVariant;
    final headerColor = isNote ? Colors.amber.shade900 : scheme.primary;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final shouldCollapse =
        collapseParadigm ?? (compact || viewportHeight < 640);

    final headerText = exp.lemma.isNotEmpty
        ? (exp.meaningJa.isEmpty
            ? '${exp.mistakeKind.labelJa}｜${exp.lemma}'
            : '${exp.mistakeKind.labelJa}｜${exp.lemma}（${exp.meaningJa}）')
        : (isNote ? '正式なスペルの確認' : '文法解説：${exp.mistakeKind.labelJa}');

    return Container(
      key: Key(
        isNote
            ? 'specialCharOmissionCard'
            : 'grammarExplanation_${exp.itemId}',
      ),
      margin: const EdgeInsets.only(top: 6),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isNote ? Icons.info_outline : Icons.school_outlined,
                size: 16,
                color: headerColor,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  isNote && exp.lemma.isEmpty ? '正式なスペルの確認' : headerText,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: headerColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          if (exp.userForm != null)
            Wrap(
              spacing: 10,
              runSpacing: 2,
              children: [
                _inlineDiff(
                  context,
                  icon: isNote ? Icons.edit_outlined : Icons.close,
                  color: isNote ? Colors.amber.shade900 : Colors.red.shade700,
                  prefix: isNote ? '回答：' : '誤答：',
                  form: exp.userForm!,
                  label: exp.userLabelJa,
                ),
                _inlineDiff(
                  context,
                  icon: Icons.check,
                  color: Colors.green.shade700,
                  prefix: isNote ? '正式：' : '正解：',
                  form: exp.correctForm,
                  label: exp.correctLabelJa,
                ),
              ],
            )
          else
            _inlineDiff(
              context,
              icon: Icons.check,
              color: Colors.green.shade700,
              prefix: isNote ? '正式なスペル：' : '正解：',
              form: exp.correctForm,
              label: exp.correctLabelJa,
            ),
          if (exp.reasonJa != null && exp.reasonJa!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              exp.reasonJa!,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.25),
            ),
          ],
          if (exp.paradigmRows.isNotEmpty) ...[
            const SizedBox(height: 4),
            if (shouldCollapse)
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 2),
                  visualDensity: const VisualDensity(vertical: -4),
                  dense: true,
                  title: Text(
                    exp.paradigmTitleJa ?? '活用形・変化形一覧',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  children: [_buildTable(context, exp)],
                ),
              )
            else ...[
              Text(
                exp.paradigmTitleJa ?? '活用形・変化形一覧',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              _buildTable(context, exp),
            ],
          ],
        ],
      ),
    );
  }

  Widget _inlineDiff(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String prefix,
    required String form,
    String? label,
  }) {
    final shortLabel = label == null ? null : _shortenLabel(label);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 2),
        Flexible(
          child: Text(
            shortLabel == null ? '$prefix$form' : '$prefix$form（$shortLabel）',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
          ),
        ),
      ],
    );
  }

  static String _shortenLabel(String label) =>
      label.replaceAll('・現在形', '');

  Widget _buildTable(BuildContext context, GrammarExplanation exp) {
    final rows = exp.paradigmRows;
    // 2〜4行の短い変化表は2列グリッドで縦占有を半分にする
    if (rows.length >= 2 && rows.length <= 4) {
      final pairs = <Widget>[];
      for (var i = 0; i < rows.length; i += 2) {
        if (i > 0) pairs.add(const SizedBox(height: 3));
        final hasSecond = i + 1 < rows.length;
        pairs.add(
          Row(
            children: [
              Expanded(child: _buildCompactRow(context, rows[i])),
              if (hasSecond) ...[
                const SizedBox(width: 4),
                Expanded(child: _buildCompactRow(context, rows[i + 1])),
              ],
            ],
          ),
        );
      }
      return Column(children: pairs);
    }

    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          _buildCompactRow(context, rows[i]),
        ],
      ],
    );
  }

  Widget _buildCompactRow(BuildContext context, GrammarParadigmRow row) {
    final scheme = Theme.of(context).colorScheme;
    final bg = row.isCorrect
        ? Colors.green.withValues(alpha: 0.14)
        : (row.isWrong
            ? Colors.red.withValues(alpha: 0.14)
            : scheme.surface);
    final border = row.isCorrect
        ? Colors.green.shade700
        : (row.isWrong ? Colors.red.shade700 : scheme.outlineVariant);
    final textColor = row.isCorrect
        ? Colors.green.shade900
        : (row.isWrong ? Colors.red.shade900 : scheme.onSurface);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: border,
          width: (row.isCorrect || row.isWrong) ? 1.3 : 0.6,
        ),
      ),
      child: Row(
        children: [
          if (row.isCorrect)
            Icon(Icons.check, size: 12, color: Colors.green.shade800)
          else if (row.isWrong)
            Icon(Icons.close, size: 12, color: Colors.red.shade800)
          else
            const SizedBox(width: 12),
          const SizedBox(width: 3),
          Expanded(
            child: Text(
              row.labelJa,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    height: 1.15,
                  ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            row.isCorrect
                ? '${row.formEs}（正）'
                : (row.isWrong ? '${row.formEs}（誤）' : row.formEs),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                  height: 1.15,
                ),
          ),
        ],
      ),
    );
  }
}
