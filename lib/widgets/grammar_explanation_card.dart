import 'package:flutter/material.dart';

import '../logic/grammar_explainer.dart';

/// 回答後にのみ表示する文法解説カード。
///
/// - 誤答形態は赤色＋×アイコン＋ラベル、正解形態は緑色＋✓アイコン＋ラベルで区別。
/// - 小型画面（[compact]）では活用形一覧を折りたたみ表示にして省スペース化する。
class GrammarExplanationCard extends StatelessWidget {
  const GrammarExplanationCard({
    super.key,
    required this.explanation,
    this.compact = false,
  });

  final GrammarExplanation explanation;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exp = explanation;
    final isNote = exp.isSpecialCharOmissionNote;
    final borderColor = isNote ? Colors.amber.shade700 : scheme.outlineVariant;
    final headerColor = isNote ? Colors.amber.shade900 : scheme.primary;

    return Card(
      key: Key(
        isNote
            ? 'specialCharOmissionCard'
            : 'grammarExplanation_${exp.itemId}',
      ),
      margin: EdgeInsets.only(top: compact ? 8 : 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 10 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isNote ? Icons.info_outline : Icons.school_outlined,
                  size: 18,
                  color: headerColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isNote ? '正式なスペルの確認' : '文法解説：${exp.mistakeKind.labelJa}',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: headerColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (exp.lemma.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                exp.meaningJa.isEmpty
                    ? '原形：${exp.lemma}'
                    : '原形：${exp.lemma}（${exp.meaningJa}）',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (exp.userForm != null) ...[
              const SizedBox(height: 6),
              _diffRow(
                context,
                icon: isNote ? Icons.edit_outlined : Icons.close,
                color: isNote ? Colors.amber.shade900 : Colors.red.shade700,
                prefix: isNote ? 'あなたの回答：' : '誤答：',
                form: exp.userForm!,
                label: exp.userLabelJa,
              ),
            ],
            const SizedBox(height: 4),
            _diffRow(
              context,
              icon: Icons.check,
              color: Colors.green.shade700,
              prefix: isNote ? '正式なスペル：' : '正解：',
              form: exp.correctForm,
              label: exp.correctLabelJa,
            ),
            if (exp.reasonJa != null && exp.reasonJa!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(exp.reasonJa!, style: theme.textTheme.bodySmall),
            ],
            if (exp.paradigmRows.isNotEmpty) ...[
              const SizedBox(height: 6),
              if (compact)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 4),
                  title: Text(
                    exp.paradigmTitleJa ?? '活用形・変化形一覧',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  children: [_buildTable(context, exp)],
                )
              else ...[
                Text(
                  exp.paradigmTitleJa ?? '活用形・変化形一覧',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                _buildTable(context, exp),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _diffRow(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String prefix,
    required String form,
    String? label,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            label == null ? '$prefix$form' : '$prefix$form（$label）',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildTable(BuildContext context, GrammarExplanation exp) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final row in exp.paradigmRows)
          Container(
            margin: const EdgeInsets.only(bottom: 3),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: row.isCorrect
                  ? Colors.green.withValues(alpha: 0.14)
                  : (row.isWrong
                      ? Colors.red.withValues(alpha: 0.14)
                      : scheme.surfaceContainerLow),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: row.isCorrect
                    ? Colors.green.shade700
                    : (row.isWrong
                        ? Colors.red.shade700
                        : scheme.outlineVariant),
                width: (row.isCorrect || row.isWrong) ? 1.5 : 0.7,
              ),
            ),
            child: Row(
              children: [
                if (row.isCorrect)
                  Icon(Icons.check, size: 14, color: Colors.green.shade800)
                else if (row.isWrong)
                  Icon(Icons.close, size: 14, color: Colors.red.shade800)
                else
                  const SizedBox(width: 14),
                const SizedBox(width: 4),
                Expanded(
                  flex: 2,
                  child: Text(
                    row.subLabelJa == null
                        ? row.labelJa
                        : '${row.labelJa}（${row.subLabelJa}）',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Text(
                  row.isCorrect
                      ? '${row.formEs}（正解）'
                      : (row.isWrong ? '${row.formEs}（誤答）' : row.formEs),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: row.isCorrect
                            ? Colors.green.shade900
                            : (row.isWrong ? Colors.red.shade900 : null),
                      ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
