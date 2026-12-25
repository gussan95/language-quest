import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../logic/answer_checker.dart';
import '../logic/letter_choice_builder.dart';
import '../logic/study_session.dart';
import '../models/question.dart';
import 'compact_buttons.dart';
import 'speech_widgets.dart';
import 'study_feedback_section.dart';

/// 1文字ずつ4択から選んでスペイン語を完成させる文字選択式パネル。
///
/// - 回答確定前は正誤を表示しない。
/// - 前の文字に戻って修正できる（戻るボタンまたは入力済みマスのタップ）。
/// - 確定時は `AnswerChecker.check(..., allowSpecialCharOmission: false)` で厳密に判定する。
/// - 下部操作領域を固定し、解説が長い場合でも次へボタンを画面内に維持する。
class LetterChoicePanel extends StatefulWidget {
  const LetterChoicePanel({
    super.key,
    required this.question,
    required this.session,
    required this.content,
    required this.autoAdvanceOnCorrect,
    required this.onSubmitted,
    required this.onConfirm,
    required this.feedbackBuilder,
    this.preferredSurface,
    this.onPendingChanged,
    this.onUserInteraction,
    this.compact = false,
    this.autoAdvanceDelay = const Duration(milliseconds: 1100),
  });

  final Question question;
  final StudySession session;
  final ContentRepository content;
  final bool autoAdvanceOnCorrect;
  final ValueChanged<({String answer, AnswerCheckResult result})> onSubmitted;
  final VoidCallback onConfirm;
  final List<Widget> Function(BuildContext context) feedbackBuilder;
  final String? preferredSurface;
  final ValueChanged<bool>? onPendingChanged;
  final VoidCallback? onUserInteraction;
  final bool compact;
  final Duration autoAdvanceDelay;

  @override
  State<LetterChoicePanel> createState() => _LetterChoicePanelState();
}

class _LetterChoicePanelState extends State<LetterChoicePanel> {
  late LetterChoicePlan _plan;
  late List<String?> _chosen;
  int _activeSlot = 0;
  bool _submitted = false;
  AnswerCheckResult? _result;
  Timer? _autoAdvanceTimer;
  bool _autoAdvancePending = false;
  bool _autoAdvanceCancelled = false;

  @override
  void initState() {
    super.initState();
    _initPlan();
  }

  @override
  void didUpdateWidget(covariant LetterChoicePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.question.questionId != widget.question.questionId ||
        oldWidget.preferredSurface != widget.preferredSurface) {
      _initPlan();
    } else if (!widget.session.isChecked && _submitted) {
      _initPlan();
    }
  }

  @override
  void dispose() {
    _cancelAutoAdvance(updateState: false);
    super.dispose();
  }

  void _initPlan() {
    _cancelAutoAdvance(updateState: false);
    final seed = widget.question.questionId.hashCode ^
        (widget.preferredSurface?.hashCode ?? 0) ^
        DateTime.now().microsecondsSinceEpoch;
    _plan = LetterChoiceBuilder.buildForQuestion(
      widget.question,
      preferredSurface: widget.preferredSurface,
      random: Random(seed),
    );
    _chosen = List<String?>.filled(_plan.slotCount, null);
    _activeSlot = 0;
    _submitted = false;
    _result = null;
    _autoAdvanceCancelled = false;
  }

  bool get _allFilled => _chosen.every((c) => c != null && c.isNotEmpty);

  bool get _hasAnyFilled => _chosen.any((c) => c != null && c.isNotEmpty);

  int _nextEmptySlotAfter(int current) {
    for (var i = current + 1; i < _plan.slotCount; i++) {
      if (_chosen[i] == null) return i;
    }
    for (var i = 0; i < _plan.slotCount; i++) {
      if (_chosen[i] == null) return i;
    }
    return (_plan.slotCount - 1).clamp(0, _plan.slotCount);
  }

  void _selectOption(String ch) {
    if (_submitted || widget.session.isBusy || _plan.slotCount == 0) return;
    widget.onUserInteraction?.call();
    setState(() {
      _chosen[_activeSlot] = ch;
      if (!_allFilled) {
        _activeSlot = _nextEmptySlotAfter(_activeSlot);
      }
    });
    widget.onPendingChanged?.call(_hasAnyFilled && !_submitted);
  }

  void _goBack() {
    if (_submitted || widget.session.isBusy || _plan.slotCount == 0) return;
    widget.onUserInteraction?.call();
    setState(() {
      if (_chosen[_activeSlot] != null) {
        _chosen[_activeSlot] = null;
      } else if (_activeSlot > 0) {
        _activeSlot--;
        _chosen[_activeSlot] = null;
      }
    });
    widget.onPendingChanged?.call(_hasAnyFilled && !_submitted);
  }

  void _editSlot(int slotIndex) {
    if (_submitted || widget.session.isBusy) return;
    widget.onUserInteraction?.call();
    setState(() {
      _activeSlot = slotIndex;
    });
  }

  void _submit() {
    if (_submitted || !_allFilled || widget.session.isBusy) return;
    widget.onUserInteraction?.call();
    final answer = _plan.assemble(_chosen);
    final targetQuestion = Question(
      questionId: widget.question.questionId,
      promptJa: widget.question.promptJa,
      answerEs: _plan.targetText,
      acceptedAnswers: widget.question.acceptedAnswers,
      explanationJa: widget.question.explanationJa,
      targetItemIds: widget.question.targetItemIds,
      targetWordForms: widget.question.targetWordForms,
      sentenceLevel: widget.question.sentenceLevel,
      questionType: widget.question.questionType,
    );
    final result = AnswerChecker.check(
      targetQuestion,
      answer,
      nouns: widget.content.nouns,
      allowSpecialCharOmission: false,
    );
    setState(() {
      _submitted = true;
      _result = result;
    });
    widget.onPendingChanged?.call(false);
    widget.onSubmitted((answer: answer, result: result));
    if (widget.autoAdvanceOnCorrect &&
        result.verdict == SentenceVerdict.correct) {
      _startAutoAdvance();
    }
  }

  void _startAutoAdvance() {
    _cancelAutoAdvance(updateState: false);
    if (!mounted) return;
    setState(() {
      _autoAdvancePending = true;
      _autoAdvanceCancelled = false;
    });
    _autoAdvanceTimer = Timer(widget.autoAdvanceDelay, () {
      if (!mounted || !_autoAdvancePending || _autoAdvanceCancelled) return;
      if (!widget.session.isChecked || widget.session.isBusy) return;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = widget.compact;
    final activeOptions =
        (!_submitted && _activeSlot >= 0 && _activeSlot < _plan.slotCount)
            ? _plan.slots[_activeSlot].options
            : const <String>[];
    final chars = _plan.targetText.runes.toList(growable: false);
    final bottomActions = _submitted
        ? buildBottomKnownExcludeRow(
            context,
            session: widget.session,
            onStateChanged: () => setState(() {}),
          )
        : null;

    final scrollContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 8 : 10,
          ),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '1文字ずつ選んで完成させてください',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SpeakButton(
                    text: _plan.targetText,
                    label: '回答',
                    iconSize: compact ? 20 : 22,
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                widget.question.promptJa,
                key: const Key('prompt'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: compact ? 16 : 17.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? 8 : 12),
        Wrap(
          spacing: 4,
          runSpacing: 5,
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < chars.length; i++)
              if (_plan.charSlotIndices[i] == null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    String.fromCharCode(chars[i]),
                    style: theme.textTheme.titleLarge,
                  ),
                )
              else
                _buildSlotBox(
                  context,
                  slotIdx: _plan.charSlotIndices[i]!,
                  compact: compact,
                ),
          ],
        ),
        if (_submitted) ...[
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'あなたの回答：${_plan.assemble(_chosen)}',
                key: const Key('letterSubmittedAnswer'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ...widget.feedbackBuilder(context),
        ],
      ],
    );

    final bottomBar = Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 10 : 14,
            compact ? 6 : 8,
            compact ? 10 : 14,
            compact ? 6 : 8,
          ),
          child: !_submitted
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _buildLetterButton(
                            context,
                            index: 0,
                            options: activeOptions,
                            compact: compact,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildLetterButton(
                            context,
                            index: 1,
                            options: activeOptions,
                            compact: compact,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _buildLetterButton(
                            context,
                            index: 2,
                            options: activeOptions,
                            compact: compact,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildLetterButton(
                            context,
                            index: 3,
                            options: activeOptions,
                            compact: compact,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const Key('letterBackButton'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: (_hasAnyFilled || _activeSlot > 0) &&
                                    !widget.session.isBusy
                                ? _goBack
                                : null,
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.backspace_outlined, size: 17),
                                SizedBox(width: 4),
                                Flexible(
                                  child: SingleLineButtonText('1文字戻す'),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            key: const Key('letterSubmitButton'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            onPressed: _allFilled && !widget.session.isBusy
                                ? _submit
                                : null,
                            child: const SingleLineButtonText('回答を確定'),
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (bottomActions != null) ...[
                      bottomActions,
                      const SizedBox(height: 6),
                    ],
                    FilledButton(
                      key: const Key('letterConfirmButton'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: widget.session.isBusy
                          ? null
                          : () {
                              _cancelAutoAdvance();
                              widget.onConfirm();
                            },
                      child: SingleLineButtonText(
                        _autoAdvancePending
                            ? '次へ進みます…（タップで進む）'
                            : '次へ',
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 10 : 14,
                  compact ? 8 : 10,
                  compact ? 10 : 14,
                  8,
                ),
                child: scrollContent,
              ),
              bottomBar,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  compact ? 10 : 14,
                  compact ? 8 : 10,
                  compact ? 10 : 14,
                  8,
                ),
                child: scrollContent,
              ),
            ),
            // 下部固定操作領域（スクロール不要で常に押せる）
            bottomBar,
          ],
        );
      },
    );
  }

  Widget _buildLetterButton(
    BuildContext context, {
    required int index,
    required List<String> options,
    required bool compact,
  }) {
    final text = index < options.length ? options[index] : '';
    return FilledButton.tonal(
      key: Key('letterOption_$index'),
      style: FilledButton.styleFrom(
        minimumSize: Size(0, compact ? 48 : 52),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      onPressed: widget.session.isBusy || text.isEmpty
          ? null
          : () => _selectOption(text),
      child: SingleLineButtonText(
        text,
        style: TextStyle(
          fontSize: compact ? 21 : 24,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildSlotBox(
    BuildContext context, {
    required int slotIdx,
    required bool compact,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final value = _chosen[slotIdx];
    final isActive = !_submitted && slotIdx == _activeSlot;
    Color bg = scheme.surfaceContainerHighest;
    Color border = scheme.outlineVariant;
    Color fg = scheme.onSurface;

    if (_submitted && _result != null) {
      final expected = _plan.slots[slotIdx].targetChar;
      final ok = value == expected;
      bg = ok
          ? Colors.green.withValues(alpha: 0.16)
          : Colors.red.withValues(alpha: 0.16);
      border = ok ? Colors.green.shade700 : Colors.red.shade700;
      fg = ok ? Colors.green.shade900 : Colors.red.shade900;
    } else if (isActive) {
      bg = scheme.primaryContainer;
      border = scheme.primary;
      fg = scheme.onPrimaryContainer;
    } else if (value != null) {
      bg = scheme.surface;
      border = scheme.outline;
    }

    return InkWell(
      key: Key('letterSlot_$slotIdx'),
      onTap: _submitted ? null : () => _editSlot(slotIdx),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: compact ? 29 : 32,
        height: compact ? 36 : 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border, width: isActive ? 2 : 1),
        ),
        child: Text(
          value ?? '',
          style: TextStyle(
            fontSize: compact ? 17 : 19,
            fontWeight: FontWeight.bold,
            color: fg,
          ),
        ),
      ),
    );
  }
}
