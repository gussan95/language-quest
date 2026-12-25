import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../logic/answer_checker.dart';
import '../logic/choice_evaluator.dart';
import '../logic/noun_highlighter.dart';
import '../logic/study_session.dart';
import '../models/choice_question.dart';
import '../models/question.dart';
import 'compact_buttons.dart';
import 'speech_widgets.dart';
import 'study_feedback_section.dart';

/// スマートフォン向けの片手操作に最適化した選択式学習パネル。
class ChoiceStudyPanel extends StatefulWidget {
  const ChoiceStudyPanel({
    super.key,
    required this.choiceQuestion,
    required this.session,
    this.highlighter,
    required this.content,
    required this.autoAdvanceOnCorrect,
    required this.onSubmitted,
    required this.onConfirm,
    required this.feedbackBuilder,
    this.onPendingChanged,
    this.onUserInteraction,
    this.autoAdvanceDelay = const Duration(milliseconds: 1100),
  });

  final ChoiceQuestion choiceQuestion;
  final StudySession session;
  final NounHighlighter? highlighter;
  final ContentRepository content;
  final bool autoAdvanceOnCorrect;
  final ValueChanged<ChoiceEvaluation> onSubmitted;
  final VoidCallback onConfirm;
  final List<Widget> Function(BuildContext context) feedbackBuilder;
  final ValueChanged<bool>? onPendingChanged;
  final VoidCallback? onUserInteraction;
  final Duration autoAdvanceDelay;

  @override
  State<ChoiceStudyPanel> createState() => _ChoiceStudyPanelState();
}

class _ChoiceStudyPanelState extends State<ChoiceStudyPanel> {
  late List<String?> _selections;
  final List<int> _selectionHistory = [];
  int? _activeSlotIndex;
  ChoiceEvaluation? _evaluation;
  Timer? _autoAdvanceTimer;
  bool _autoAdvancePending = false;
  bool _autoAdvanceCancelled = false;

  ChoiceQuestion get _cq => widget.choiceQuestion;

  @override
  void initState() {
    super.initState();
    _resetForQuestion();
  }

  @override
  void didUpdateWidget(covariant ChoiceStudyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.choiceQuestion, widget.choiceQuestion)) {
      _resetForQuestion();
    } else if (!widget.session.isChecked && _evaluation != null) {
      // セッション側で未解答状態に戻った場合のみローカル評価状態を同期リセットする
      _resetForQuestion();
    }
  }

  @override
  void dispose() {
    _cancelAutoAdvance(updateState: false);
    super.dispose();
  }

  void _resetForQuestion() {
    _cancelAutoAdvance(updateState: false);
    _selections = List<String?>.filled(_cq.slots.length, null);
    for (final slot in _cq.slots) {
      if (slot.isFixed) {
        _selections[slot.index] = slot.correctOption;
      }
    }
    _selectionHistory.clear();
    _activeSlotIndex = _firstUnfilledInteractiveSlot();
    _evaluation = null;
    _autoAdvanceCancelled = false;
  }

  bool get _hasAnySelection => _cq.interactiveSlotIndices
      .any((i) => _selections[i] != null && _selections[i]!.isNotEmpty);

  bool get _allInteractiveFilled => _cq.interactiveSlotIndices
      .every((i) => _selections[i] != null && _selections[i]!.isNotEmpty);

  int? _firstUnfilledInteractiveSlot({int? afterSlotIndex}) {
    final indices = _cq.interactiveSlotIndices;
    if (indices.isEmpty) {
      return null;
    }
    if (afterSlotIndex != null) {
      for (final idx in indices) {
        if (idx > afterSlotIndex && _selections[idx] == null) {
          return idx;
        }
      }
    }
    for (final idx in indices) {
      if (_selections[idx] == null) {
        return idx;
      }
    }
    return null;
  }

  void _notifyPendingChanged() {
    widget.onPendingChanged?.call(
      _evaluation == null && _hasAnySelection,
    );
  }

  void _selectOption(String option) {
    final slotIndex = _activeSlotIndex;
    if (slotIndex == null || _evaluation != null || widget.session.isBusy) {
      return;
    }
    widget.onUserInteraction?.call();

    if (_cq.isSingleStepWord) {
      _selections[slotIndex] = option;
      _evaluateAndSubmit();
      return;
    }

    setState(() {
      _selections[slotIndex] = option;
      _selectionHistory.remove(slotIndex);
      _selectionHistory.add(slotIndex);
      _activeSlotIndex =
          _firstUnfilledInteractiveSlot(afterSlotIndex: slotIndex);
    });
    _notifyPendingChanged();
  }

  void _editSlot(int slotIndex) {
    if (_evaluation != null || widget.session.isBusy) {
      return;
    }
    if (_cq.slots[slotIndex].isFixed) {
      return;
    }
    widget.onUserInteraction?.call();
    setState(() {
      _activeSlotIndex = slotIndex;
    });
  }

  void _goBackOneStep() {
    if (_evaluation != null || widget.session.isBusy) {
      return;
    }
    widget.onUserInteraction?.call();

    int? targetSlot;
    if (_selectionHistory.isNotEmpty) {
      targetSlot = _selectionHistory.removeLast();
    } else if (_activeSlotIndex != null) {
      final interactive = _cq.interactiveSlotIndices;
      final pos = interactive.indexOf(_activeSlotIndex!);
      if (pos > 0) {
        targetSlot = interactive[pos - 1];
      }
    }
    if (targetSlot == null) {
      return;
    }

    setState(() {
      _selections[targetSlot!] = null;
      _activeSlotIndex = targetSlot;
    });
    _notifyPendingChanged();
  }

  void _submitMultiSlot() {
    if (_evaluation != null ||
        !_allInteractiveFilled ||
        widget.session.isBusy) {
      return;
    }
    widget.onUserInteraction?.call();
    _evaluateAndSubmit();
  }

  void _evaluateAndSubmit() {
    final evaluation = ChoiceEvaluator.evaluate(
      choiceQuestion: _cq,
      selections: _selections,
      nouns: widget.content.nouns,
    );
    setState(() {
      _evaluation = evaluation;
      _activeSlotIndex = null;
    });
    widget.onPendingChanged?.call(false);
    widget.onSubmitted(evaluation);

    if (widget.autoAdvanceOnCorrect &&
        evaluation.checkResult.verdict == SentenceVerdict.correct) {
      _startAutoAdvance();
    }
  }

  void _startAutoAdvance() {
    _cancelAutoAdvance(updateState: false);
    if (!mounted) {
      return;
    }
    setState(() {
      _autoAdvancePending = true;
      _autoAdvanceCancelled = false;
    });
    _autoAdvanceTimer = Timer(widget.autoAdvanceDelay, () {
      if (!mounted || !_autoAdvancePending || _autoAdvanceCancelled) {
        return;
      }
      if (!widget.session.isChecked || widget.session.isBusy) {
        return;
      }
      setState(() => _autoAdvancePending = false);
      widget.onConfirm();
    });
  }

  void _cancelAutoAdvance({bool updateState = true}) {
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
    if (_autoAdvancePending) {
      _autoAdvanceCancelled = true;
      _autoAdvancePending = false;
      if (updateState && mounted) {
        setState(() {});
      }
    }
  }

  String _instructionText() {
    final question = _cq.question;
    if (_cq.direction == ChoiceDirection.esToJa) {
      return '次のスペイン語の意味を選択してください。';
    }
    if (_cq.isSingleStepWord) {
      if (WordQuestionGenerator.isConjugationId(question.questionId)) {
        return '空欄に入る正しい活用形を選んでください。';
      }
      if (WordQuestionGenerator.isInflectionId(question.questionId)) {
        return '条件に合う正しい形を選んでください。';
      }
      final item = question.targetItemIds.length == 1
          ? widget.content.itemById(question.targetItemIds.first)
          : null;
      if (item?.type == 'verb') {
        return '次の意味に合うスペイン語（動詞の原形）を選んでください。';
      }
      return '次の意味に合うスペイン語を選んでください。';
    }
    if (question.questionType == QuestionType.word &&
        _cq.interactiveSlotIndices.length == 2) {
      return '冠詞と名詞を左から順番に選んでください。';
    }
    return '次の日本語に合うように単語を左から順番に選んでください。';
  }

  String _slotHintLabel(ChoiceSlot slot) {
    final interactive = _cq.interactiveSlotIndices;
    final stepNum = interactive.indexOf(slot.index) + 1;
    final stepTag = '（$stepNum/${interactive.length}）';
    return switch (slot.kind) {
      ChoiceSlotKind.article => '冠詞を選択 $stepTag',
      ChoiceSlotKind.target => '単語を選択 $stepTag',
      ChoiceSlotKind.helper => '語句を選択 $stepTag',
      ChoiceSlotKind.fixed => '固定表示',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = _cq.question;
    final checked = _evaluation != null || widget.session.isChecked;
    final activeSlot =
        _activeSlotIndex != null ? _cq.slots[_activeSlotIndex!] : null;
    final canGoBack = !checked &&
        !_cq.isSingleStepWord &&
        (_selectionHistory.isNotEmpty ||
            (_activeSlotIndex != null &&
                _cq.interactiveSlotIndices.indexOf(_activeSlotIndex!) > 0));

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _cancelAutoAdvance(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                children: [
                  Text(
                    _instructionText(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildPromptCard(theme, question),
                  if (!_cq.isSingleStepWord) ...[
                    const SizedBox(height: 12),
                    _buildSentenceConstructionArea(theme, checked),
                  ],
                  if (checked && _evaluation != null) ...[
                    if (!_cq.isSingleStepWord &&
                        _evaluation!.wrongCorrections.isNotEmpty)
                      _buildWrongSlotCorrections(theme, _evaluation!),
                    ...widget.feedbackBuilder(context),
                  ],
                ],
              ),
            ),
            _buildBottomControlArea(
              theme: theme,
              checked: checked,
              activeSlot: activeSlot,
              canGoBack: canGoBack,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPromptCard(ThemeData theme, Question question) {
    final isEsToJa = _cq.direction == ChoiceDirection.esToJa;
    final promptText = isEsToJa ? question.answerEs : question.promptJa;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                promptText,
                key: const Key('choicePromptText'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 18,
                  height: 1.35,
                ),
              ),
            ),
            if (isEsToJa)
              SpeakButton(
                key: const Key('speakPromptEs'),
                text: question.answerEs,
                label: '問題文',
                iconSize: 26,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSentenceConstructionArea(ThemeData theme, bool checked) {
    final eval = _evaluation;
    final filledCount = _cq.interactiveSlotIndices
        .where((i) => _selections[i] != null && _selections[i]!.isNotEmpty)
        .length;
    final totalInteractive = _cq.interactiveSlotIndices.length;

    return Container(
      key: const Key('choiceConstructionArea'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                checked
                    ? '組み立てた文（各位置で正誤を表示）'
                    : _allInteractiveFilled
                        ? 'すべて選択済み（タップで位置を修正できます）'
                        : '作成中：$filledCount / $totalInteractive 語を選択済み',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final slot in _cq.slots)
                _buildSlotTokenChip(theme, slot, checked, eval),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSlotTokenChip(
    ThemeData theme,
    ChoiceSlot slot,
    bool checked,
    ChoiceEvaluation? eval,
  ) {
    final lead = slot.leadingText.trim();
    final trail = slot.trailingText.trim();
    final selected = _selections[slot.index];
    final isActive = !checked && _activeSlotIndex == slot.index;

    if (slot.isFixed) {
      return Container(
        key: Key('choiceSlotFixed_${slot.index}'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '$lead${slot.correctOption}$trail',
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    Color bgColor;
    Color borderColor;
    Color textColor;
    IconData? statusIcon;
    TextDecoration? decoration;

    if (checked && eval != null) {
      final isCorrect = eval.slotCorrect[slot.index];
      if (isCorrect) {
        bgColor = Colors.green.shade50;
        borderColor = Colors.green.shade700;
        textColor = Colors.green.shade900;
        statusIcon = Icons.check_circle;
      } else {
        bgColor = Colors.red.shade50;
        borderColor = Colors.red.shade700;
        textColor = Colors.red.shade900;
        statusIcon = Icons.cancel;
        decoration = TextDecoration.underline;
      }
    } else if (isActive) {
      bgColor = theme.colorScheme.primaryContainer;
      borderColor = theme.colorScheme.primary;
      textColor = theme.colorScheme.onPrimaryContainer;
    } else if (selected != null) {
      bgColor = theme.colorScheme.secondaryContainer;
      borderColor = theme.colorScheme.outline;
      textColor = theme.colorScheme.onSecondaryContainer;
    } else {
      bgColor = theme.colorScheme.surface;
      borderColor = theme.colorScheme.outlineVariant;
      textColor = theme.colorScheme.onSurfaceVariant;
    }

    final displayWord = selected ?? '＿＿＿';
    final displayText = '$lead$displayWord$trail';

    return InkWell(
      key: Key('choiceSlotChip_${slot.index}'),
      onTap: checked ? null : () => _editSlot(slot.index),
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: isActive || checked ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (statusIcon != null) ...[
                Icon(statusIcon, size: 16, color: textColor),
                const SizedBox(width: 4),
              ],
              Text(
                displayText,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: textColor,
                  fontWeight:
                      isActive || selected != null ? FontWeight.w600 : null,
                  decoration: decoration,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWrongSlotCorrections(
    ThemeData theme,
    ChoiceEvaluation evaluation,
  ) {
    final entries = evaluation.wrongCorrections.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return Container(
      key: const Key('choiceWrongCorrections'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '誤答箇所の確認',
            style: theme.textTheme.labelMedium?.copyWith(
              color: Colors.red.shade900,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          for (final entry in entries)
            Text(
              '・選んだ語「${evaluation.selectedOptions[entry.key] ?? ""}」 → 正解「${entry.value}」',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: Colors.red.shade900,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomControlArea({
    required ThemeData theme,
    required bool checked,
    required ChoiceSlot? activeSlot,
    required bool canGoBack,
  }) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final bottomActions = checked
        ? buildBottomKnownExcludeRow(
            context,
            session: widget.session,
            onStateChanged: () => setState(() {}),
          )
        : null;
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      constraints: BoxConstraints(
        maxHeight: max(220.0, viewportHeight * 0.56),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: SingleChildScrollView(
            child: checked
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_autoAdvancePending)
                        Container(
                          key: const Key('autoAdvanceBanner'),
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.green.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.green.shade300),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.bolt,
                                  size: 16, color: Colors.green.shade800),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  '正解！まもなく次の問題へ進みます（タップで停止）',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: Colors.green.shade900,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (bottomActions != null) ...[
                        bottomActions,
                        const SizedBox(height: 6),
                      ],
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          key: const Key('choiceConfirmButton'),
                          onPressed: widget.session.isBusy
                              ? null
                              : () {
                                  _cancelAutoAdvance();
                                  widget.onConfirm();
                                },
                          child: SingleLineButtonText(
                            widget.session.isDynamic
                                ? '確定して次へ'
                                : (widget.session.currentIndex + 1 ==
                                        widget.session.totalCount
                                    ? '確定して結果へ'
                                    : '確定して次の問題へ'),
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (activeSlot != null) ...[
                        if (!_cq.isSingleStepWord)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              _slotHintLabel(activeSlot),
                              key: const Key('choiceActiveSlotLabel'),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        _buildOptionsGrid(theme, activeSlot),
                      ],
                      if (!_cq.isSingleStepWord) ...[
                        if (activeSlot != null) const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: OutlinedButton(
                                  key: const Key('choiceBackButton'),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed: canGoBack ? _goBackOneStep : null,
                                  child: const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.undo, size: 17),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: SingleLineButtonText('1つ戻る'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: SizedBox(
                                height: 48,
                                child: FilledButton(
                                  key: const Key('choiceSubmitButton'),
                                  onPressed: _allInteractiveFilled &&
                                          !widget.session.isBusy
                                      ? _submitMultiSlot
                                      : null,
                                  child: const SingleLineButtonText(
                                    '回答する',
                                    style: TextStyle(fontSize: 16),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildOptionsGrid(ThemeData theme, ChoiceSlot slot) {
    final options = slot.options;
    final currentSelected = _selections[slot.index];

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxRunes = options.fold<int>(
          0,
          (best, o) => max(best, o.runes.length),
        );
        final singleColumn =
            options.length <= 1 || maxRunes >= 14 || constraints.maxWidth < 320;

        if (singleColumn) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _buildOptionButton(
                  theme: theme,
                  index: i,
                  option: options[i],
                  isCurrentlySelected: currentSelected == options[i],
                ),
              ],
            ],
          );
        }

        final rows = <Widget>[];
        for (var i = 0; i < options.length; i += 2) {
          final hasSecond = i + 1 < options.length;
          if (rows.isNotEmpty) {
            rows.add(const SizedBox(height: 8));
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildOptionButton(
                      theme: theme,
                      index: i,
                      option: options[i],
                      isCurrentlySelected: currentSelected == options[i],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: hasSecond
                        ? _buildOptionButton(
                            theme: theme,
                            index: i + 1,
                            option: options[i + 1],
                            isCurrentlySelected:
                                currentSelected == options[i + 1],
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }

  Widget _buildOptionButton({
    required ThemeData theme,
    required int index,
    required String option,
    required bool isCurrentlySelected,
  }) {
    final bgColor = isCurrentlySelected
        ? theme.colorScheme.primaryContainer
        : theme.colorScheme.surfaceContainerHighest;
    final fgColor = isCurrentlySelected
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurface;
    final borderColor = isCurrentlySelected
        ? theme.colorScheme.primary
        : theme.colorScheme.outlineVariant;

    return OutlinedButton(
      key: Key('choiceOption_$index'),
      onPressed: () => _selectOption(option),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        backgroundColor: bgColor,
        foregroundColor: fgColor,
        side: BorderSide(
          color: borderColor,
          width: isCurrentlySelected ? 2 : 1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      child: option.runes.length <= 14
          ? SingleLineButtonText(
              option,
              style: theme.textTheme.titleMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w600,
              ),
            )
          : Text(
              option,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }
}
