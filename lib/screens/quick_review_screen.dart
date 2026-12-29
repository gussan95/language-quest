import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analytics/analytics_models.dart';
import '../analytics/analytics_service.dart';
import '../data/content_repository.dart';
import '../data/reminder_settings_store.dart';
import '../data/study_settings_store.dart';
import '../logic/choice_question_builder.dart';
import '../logic/form_catalog.dart';
import '../logic/progress_service.dart';
import '../logic/session_builder.dart';
import '../logic/srs_rules.dart';
import '../logic/study_session.dart';
import '../models/choice_question.dart';
import '../models/question.dart';
import '../models/study_settings.dart';
import '../reminder/reminder_bridge.dart';
import '../reminder/reminder_models.dart';
import '../speech/speech_services.dart';
import '../widgets/choice_study_panel.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/letter_choice_panel.dart';
import '../widgets/spanish_char_bar.dart';
import '../widgets/speech_widgets.dart';
import '../widgets/study_feedback_section.dart';
import 'settings_screen.dart';

/// ウィジェットタップ・通知タップ・努力コースの自動ポップアップの
/// 3 経路で共通利用するクイック復習画面。
///
/// 既存の [StudySession.dynamic]・[SessionBuilder.pickNextRetentionEntry]・
/// [ChoiceStudyPanel]・[buildStudyFeedbackWidgets] をそのまま再利用し、
/// 復習開始後は 15分通知制限を解除して全定着対象（即復習・期限到達・初回復習待ち）を扱う。
class QuickReviewScreen extends StatefulWidget {
  const QuickReviewScreen({
    super.key,
    required this.content,
    required this.progressService,
    required this.studySettingsService,
    required this.reminderSettingsService,
    this.source = QuickReviewLaunchSource.inApp,
    this.random,
    this.choiceDirection = ChoiceDirection.jaToEs,
    this.choicePositionHistory,
    this.onCloseHost,
    this.onProgressChanged,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final StudySettingsService studySettingsService;
  final ReminderSettingsService reminderSettingsService;
  final QuickReviewLaunchSource source;
  final Random? random;
  final ChoiceDirection choiceDirection;
  final ChoicePositionHistory? choicePositionHistory;
  final Future<void> Function()? onCloseHost;
  final VoidCallback? onProgressChanged;

  @override
  State<QuickReviewScreen> createState() => _QuickReviewScreenState();
}

class _QuickReviewScreenState extends State<QuickReviewScreen> {
  final TextEditingController _input = TextEditingController();
  FocusNode _inputFocus = FocusNode();
  DateTime _shownAt = DateTime.now();

  late final Random _random = widget.random ?? Random();
  late final ChoicePositionHistory _choicePositionHistory =
      widget.choicePositionHistory ?? ChoicePositionHistory();
  late StudySession _session;
  late StudyMode _activeMode = widget.studySettingsService.mode;
  final Map<int, ChoiceQuestion> _choiceQuestions = {};
  bool _expanded = false;
  bool _closing = false;
  SpeechServices? _speech;
  AnalyticsService? _analytics;

  bool get _isTypingForced =>
      !_session.isFinished && _session.current.forceTyping;

  StudyMode get _effectiveMode =>
      _isTypingForced ? StudyMode.typing : _activeMode;

  bool get _useLetterChoice =>
      !_session.isFinished &&
      !_isTypingForced &&
      _effectiveMode == StudyMode.choice &&
      _session.current.answerFormat == AnswerFormat.letterChoice;

  @override
  void initState() {
    super.initState();
    _session = _createDynamicSession();
    widget.progressService.addListener(_onExternalProgressChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ReminderScope.maybeOf(context)?.setQuickReviewOpen(true);
      if (_effectiveMode == StudyMode.typing && !_session.isFinished) {
        _focusInput();
      }
    });
  }

  StudySession _createDynamicSession() {
    return StudySession.dynamic(
      nextEntryWithContextProvider: (now, lastEntry) =>
          SessionBuilder.pickNextRetentionEntry(
        content: widget.content,
        progress: widget.progressService.progress,
        now: now,
        random: _random,
        userPrefersTyping:
            widget.studySettingsService.mode == StudyMode.typing,
        lastQuestionId: lastEntry?.question.questionId,
        lastAnchorItemId: lastEntry?.anchorItemId,
        lastPrimaryItemIds: lastEntry?.effectivePrimaryItemIds.toSet(),
      ),
      progressService: widget.progressService,
      nouns: widget.content.nouns,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speech = SpeechScope.maybeOf(context);
    final a = AnalyticsScope.maybeOf(context);
    if (a != null && _analytics == null) {
      _analytics = a;
      a.timeTracker.startSession(
        mode: AnalyticsMode.quickReview,
        deviceId: a.deviceId,
      );
    }
  }

  @override
  void dispose() {
    _analytics?.recordTimeSpan(_analytics?.timeTracker.stopSession());
    widget.progressService.removeListener(_onExternalProgressChanged);
    _stopSpeech();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onExternalProgressChanged() {
    if (!mounted || _session.isBusy) {
      return;
    }
    if (_session.isStale) {
      if (_session.refreshCurrentIfStale()) {
        _input.clear();
        _choiceQuestions.clear();
      }
      setState(() {});
    }
  }

  void _stopSpeech() {
    _speech?.recognition.cancel();
    _speech?.tts.stop();
  }

  void _focusInputIfTyping() {
    if (_effectiveMode != StudyMode.typing) {
      return;
    }
    _inputFocus.requestFocus();
  }

  void _focusInput() {
    if (_effectiveMode != StudyMode.typing || _session.isFinished) {
      return;
    }
    _inputFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_session.isFinished &&
          _effectiveMode == StudyMode.typing) {
        _inputFocus.requestFocus();
      }
    });
  }

  void _nextInput() {
    final old = _inputFocus;
    _inputFocus = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  ChoiceQuestion _choiceQuestionForCurrent() {
    return _choiceQuestions.putIfAbsent(
      _session.currentIndex,
      () => ChoiceQuestionBuilder.build(
        question: _session.current.question,
        content: widget.content,
        progress: _session.progress,
        random: _random,
        direction: widget.choiceDirection,
        positionHistory: _choicePositionHistory,
      ),
    );
  }

  void _check({bool fromKeyboard = false}) {
    if (_session.isFinished || _session.isChecked) {
      return;
    }
    if (fromKeyboard &&
        _input.text.trim().isEmpty &&
        DateTime.now().difference(_shownAt) <
            const Duration(milliseconds: 400)) {
      return;
    }
    _speech?.recognition.cancel();
    setState(() => _session.check(_input.text));
    // 回答確定後は不要なソフトキーボードを閉じる
    FocusManager.instance.primaryFocus?.unfocus();
  }

  Future<void> _startVoice() async {
    final speech = _speech;
    if (speech == null || _session.isChecked || _session.isFinished) {
      return;
    }
    final recognition = speech.recognition;
    speech.tts.stop();
    if (recognition.isSupported && !recognition.noticeAcknowledged) {
      final ok = await showMicNotice(context, recognition.activeLocale);
      if (!mounted) {
        return;
      }
      if (!ok) {
        _focusInput();
        return;
      }
      recognition.noticeAcknowledged = true;
    }
    final index = _session.currentIndex;
    await recognition.start((text) {
      if (!mounted || _session.isChecked || _session.currentIndex != index) {
        return;
      }
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _inputFocus.requestFocus();
    });
    if (mounted && !recognition.isActive) {
      _focusInput();
    }
  }

  Future<void> _confirm() async {
    final answeredByChoice = _effectiveMode == StudyMode.choice;
    final entrySnapshot = _session.isFinished ? null : _session.current;
    final checkSnapshot = _session.checkResult;
    final judgmentsSnapshot = Map<String, bool>.of(_session.judgments);
    final formJudgmentsSnapshot = Map<String, bool>.of(_session.formJudgments);
    final questionCorrectSnapshot = _session.questionCorrect;
    final beforeForms = entrySnapshot == null
        ? const {}
        : {
            for (final fid in formJudgmentsSnapshot.keys)
              fid: _session.progressService.formStateFor(fid),
          };
    final formatSnapshot = entrySnapshot == null
        ? null
        : (_effectiveMode == StudyMode.typing
            ? (entrySnapshot.question.questionType == QuestionType.sentence
                ? AnalyticsAnswerFormat.sentenceTyping
                : AnalyticsAnswerFormat.wordTyping)
            : (_useLetterChoice
                ? AnalyticsAnswerFormat.letterChoice
                : (entrySnapshot.question.questionType == QuestionType.sentence
                    ? AnalyticsAnswerFormat.sentenceChoice
                    : AnalyticsAnswerFormat.wordChoice)));
    final future = _session.confirm(answeredByChoice: answeredByChoice);
    setState(() {});
    final status = await future;
    if (!mounted || status == ConfirmStatus.ignored) {
      return;
    }
    if (status == ConfirmStatus.saved &&
        entrySnapshot != null &&
        formatSnapshot != null &&
        _analytics != null) {
      _analytics!.recordRetentionAnswer(
        mode: AnalyticsMode.quickReview,
        question: entrySnapshot.question,
        anchorItemId: entrySnapshot.anchorItemId,
        answerFormat: formatSnapshot,
        questionCorrect: questionCorrectSnapshot,
        itemJudgments: judgmentsSnapshot,
        formJudgments: formJudgmentsSnapshot,
        beforeFormStates: Map.unmodifiable(beforeForms),
        progressService: _session.progressService,
        content: widget.content,
        checkResult: checkSnapshot,
        isRetry: entrySnapshot.reason == EntryReason.immediate,
      );
      _analytics!.timeTracker.markQuestionShown();
    }
    if (status == ConfirmStatus.stale) {
      _input.clear();
      _nextInput();
      _choiceQuestions.clear();
      _shownAt = DateTime.now();
      setState(() {});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('最新の学習データで問題を更新しました')),
        );
      _focusInput();
      return;
    }
    if (status == ConfirmStatus.saveFailed) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('採点結果を保存できませんでした。もう一度お試しください')),
        );
      setState(() {});
      return;
    }
    widget.onProgressChanged?.call();
    _stopSpeech();
    _input.clear();
    _nextInput();
    _activeMode = widget.studySettingsService.mode;
    if (_session.isFinished || _effectiveMode == StudyMode.choice) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    _shownAt = DateTime.now();
    setState(() {});
    _focusInput();
  }

  Future<void> _close({bool recordDeferredPrompt = false}) async {
    if (_closing) {
      return;
    }
    _closing = true;
    _stopSpeech();
    if (recordDeferredPrompt &&
        (widget.source == QuickReviewLaunchSource.autoPopup ||
            widget.source == QuickReviewLaunchSource.notification)) {
      await widget.reminderSettingsService
          .recordActivePrompt(widget.progressService.now());
    }
    final coordinator = mounted ? ReminderScope.maybeOf(context) : null;
    await coordinator?.setQuickReviewOpen(false);
    if (widget.onCloseHost != null) {
      await widget.onCloseHost!();
    } else if (widget.source != QuickReviewLaunchSource.inApp) {
      await coordinator?.bridge.finishQuickReviewHost();
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openPauseMenu() async {
    final paused = await showPauseDurationSheet(
      context,
      settingsService: widget.reminderSettingsService,
      now: widget.progressService.now(),
    );
    if (paused && mounted) {
      await _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = widget.progressService.now();
    final breakdown = SessionBuilder.retentionBreakdown(
      content: widget.content,
      progress: widget.progressService.progress,
      now: now,
    );
    final remainingLabel =
        '復習待ち ${breakdown.allDueWords}単語・${breakdown.allDueForms}形態';
    final screenSize = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final useExpanded = _expanded || screenSize.height < 520;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _close();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black54,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.fromLTRB(
              useExpanded ? 0 : 12,
              useExpanded ? 0 : 12,
              useExpanded ? 0 : 12,
              (useExpanded ? 0 : 12) + viewInsets.bottom,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: useExpanded ? double.infinity : 500,
                  maxHeight: useExpanded
                      ? double.infinity
                      : min(screenSize.height * 0.88, 700),
                ),
                child: Material(
                  color: theme.colorScheme.surface,
                  elevation: 10,
                  borderRadius: useExpanded
                      ? BorderRadius.zero
                      : BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeader(context, remainingLabel),
                      const Divider(height: 1),
                      Expanded(
                        child: _session.isFinished
                            ? _buildCompletedView(context)
                            : _buildQuestionView(context),
                      ),
                      if (!_session.isFinished) _buildQuickActionFooter(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, String remainingLabel) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
      child: Row(
        children: [
          Icon(
            Icons.bolt,
            color: theme.colorScheme.primary,
            size: 20,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SingleLineButtonText(
                  'Language Quest',
                  alignment: Alignment.centerLeft,
                  textAlign: TextAlign.left,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Chip(
                  key: const Key('quickReviewCountBadge'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  label: Text(remainingLabel),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('quickReviewExpandButton'),
            tooltip: _expanded ? 'コンパクト表示に戻す' : '画面を広げる',
            icon: Icon(_expanded ? Icons.close_fullscreen : Icons.open_in_full),
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
          IconButton(
            key: const Key('quickReviewCloseButton'),
            tooltip: '閉じる',
            icon: const Icon(Icons.close),
            onPressed: _close,
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionView(BuildContext context) {
    final theme = Theme.of(context);
    final entry = _session.current;
    final question = entry.question;
    final checked = _session.isChecked;
    final forced = _isTypingForced;
    final mode = _effectiveMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (forced)
          Container(
            key: const Key('quickReviewTypingForcedBanner'),
            color: theme.colorScheme.tertiaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(
              children: [
                Icon(
                  Icons.keyboard,
                  size: 16,
                  color: theme.colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '段階9以上のため入力式で回答します',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _useLetterChoice
              ? LetterChoicePanel(
                  key: ValueKey('quickLetterPanel_${_session.currentIndex}'),
                  question: question,
                  session: _session,
                  content: widget.content,
                  compact: true,
                  preferredSurface: _preferredLetterChoiceSurface(entry),
                  autoAdvanceOnCorrect:
                      widget.studySettingsService.autoAdvanceOnCorrect,
                  onSubmitted: (ev) {
                    setState(() => _session.checkWithResult(
                          ev.result,
                          allowSpecialCharOmission: false,
                        ));
                  },
                  onConfirm: _confirm,
                  feedbackBuilder: (ctx) => buildStudyFeedbackWidgets(
                    ctx,
                    content: widget.content,
                    session: _session,
                    answeredByChoice: true,
                    onStateChanged: () => setState(() {}),
                    onAfterAction: _focusInputIfTyping,
                    compact: true,
                    hideSingleItemActions: true,
                  ),
                )
              : mode == StudyMode.choice
                  ? ChoiceStudyPanel(
                      key: ValueKey('quickChoicePanel_${_session.currentIndex}'),
                      choiceQuestion: _choiceQuestionForCurrent(),
                      session: _session,
                      content: widget.content,
                      autoAdvanceOnCorrect:
                          widget.studySettingsService.autoAdvanceOnCorrect,
                      onSubmitted: (evaluation) {
                        setState(
                          () =>
                              _session.checkWithResult(evaluation.checkResult),
                        );
                      },
                      onConfirm: _confirm,
                      feedbackBuilder: (ctx) => buildStudyFeedbackWidgets(
                        ctx,
                        content: widget.content,
                        session: _session,
                        answeredByChoice: true,
                        onStateChanged: () => setState(() {}),
                        onAfterAction: _focusInputIfTyping,
                        compact: true,
                        hideSingleItemActions: true,
                      ),
                    )
                  : CallbackShortcuts(
                      bindings: {
                        if (checked)
                          const SingleActivator(LogicalKeyboardKey.enter): () {
                            if (!_session.isBusy) {
                              _confirm();
                            }
                          },
                      },
                      child: Builder(
                        builder: (ctx) {
                          final bottomActions = checked
                              ? buildBottomKnownExcludeRow(
                                  ctx,
                                  session: _session,
                                  onStateChanged: () => setState(() {}),
                                )
                              : null;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: ListView(
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 8, 12, 8),
                                  children: [
                                    Text(
                                      studyInstructionFor(
                                          widget.content, question),
                                      style: theme.textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            theme.colorScheme.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: theme.colorScheme.outlineVariant,
                                        ),
                                      ),
                                      child: Text(
                                        question.promptJa,
                                        key: const Key('quickReviewPrompt'),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600,
                                          height: 1.25,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: KeyedSubtree(
                                            key: ValueKey(
                                              'quickAnswerInput_${_session.currentIndex}',
                                            ),
                                            child: TextField(
                                              key: const Key('quickAnswerInput'),
                                              controller: _input,
                                              focusNode: _inputFocus,
                                              autofocus: true,
                                              readOnly: checked,
                                              autocorrect: false,
                                              enableSuggestions: false,
                                              textInputAction:
                                                  TextInputAction.done,
                                              style:
                                                  theme.textTheme.titleMedium,
                                              decoration: const InputDecoration(
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                contentPadding:
                                                    EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 10,
                                                ),
                                                hintText: 'スペイン語で入力',
                                              ),
                                              onSubmitted: (_) {
                                                if (checked) {
                                                  if (!_session.isBusy) {
                                                    _confirm();
                                                  }
                                                } else {
                                                  _check(fromKeyboard: true);
                                                }
                                              },
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        MicButton(
                                          onStart: _startVoice,
                                          enabled: !checked,
                                        ),
                                      ],
                                    ),
                                    const RecognitionStatusText(),
                                    if (!checked) ...[
                                      const SizedBox(height: 6),
                                      SpanishCharBar(
                                        controller: _input,
                                        focusNode: _inputFocus,
                                        compact: true,
                                      ),
                                    ],
                                    if (checked)
                                      ...buildStudyFeedbackWidgets(
                                        context,
                                        content: widget.content,
                                        session: _session,
                                        answeredByChoice: false,
                                        onStateChanged: () => setState(() {}),
                                        onAfterAction: _focusInputIfTyping,
                                        compact: true,
                                        hideSingleItemActions: true,
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surface,
                                  border: Border(
                                    top: BorderSide(
                                      color: theme.colorScheme.outlineVariant,
                                    ),
                                  ),
                                ),
                                child: SafeArea(
                                  top: false,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      6,
                                      12,
                                      6,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (bottomActions != null) ...[
                                          bottomActions,
                                          const SizedBox(height: 6),
                                        ],
                                        SizedBox(
                                          height: 48,
                                          child: checked
                                              ? FilledButton(
                                                  key: const Key(
                                                      'quickConfirmButton'),
                                                  onPressed: _session.isBusy
                                                      ? null
                                                      : _confirm,
                                                  child:
                                                      const SingleLineButtonText(
                                                    '確定して次へ',
                                                  ),
                                                )
                                              : FilledButton(
                                                  key: const Key(
                                                      'quickCheckButton'),
                                                  onPressed: _check,
                                                  child:
                                                      const SingleLineButtonText(
                                                    '解答を確認',
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  String? _preferredLetterChoiceSurface(SessionEntry entry) {
    if (entry.question.questionType == QuestionType.word &&
        entry.anchorFormId != null) {
      final catalog = FormCatalog.of(widget.content);
      final form = catalog.formById(entry.anchorFormId!);
      if (form != null) {
        return catalog.displaySurfaceFor(form, widget.content);
      }
    }
    return entry.formOccurrences
        ?.where((o) => o.formId == entry.anchorFormId)
        .map((o) => o.surface)
        .firstOrNull;
  }

  Widget _buildQuickActionFooter(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              key: const Key('quickReviewLaterButton'),
              onPressed: () => _close(recordDeferredPrompt: true),
              icon: const Icon(Icons.schedule, size: 17),
              label: const SingleLineButtonText('後で復習する'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: TextButton.icon(
              key: const Key('quickReviewPauseButton'),
              onPressed: _openPauseMenu,
              icon: const Icon(Icons.pause_circle_outline, size: 17),
              label: const SingleLineButtonText('一時停止'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompletedView(BuildContext context) {
    final theme = Theme.of(context);
    final result = _session.result;
    final nextAt = SessionBuilder.nextAvailableAt(
      content: widget.content,
      progress: widget.progressService.progress,
    )?.toLocal();
    final nextText = nextAt == null
        ? null
        : '次の復習予定：${nextAt.hour.toString().padLeft(2, '0')}:${nextAt.minute.toString().padLeft(2, '0')}頃';

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 56,
            color: Colors.green.shade700,
          ),
          const SizedBox(height: 12),
          Text(
            'すべての復習が完了しました！',
            key: const Key('quickReviewCompletedTitle'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (result.answeredCount > 0)
            Text(
              '今回の復習：${result.answeredCount}問（正解 ${result.correctCount}問）',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            )
          else
            Text(
              '現在、復習期限に達している単語はありません。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          if (nextText != null) ...[
            const SizedBox(height: 6),
            Text(
              nextText,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const Key('quickReviewFinishButton'),
              onPressed: _close,
              child: const SingleLineButtonText('閉じる'),
            ),
          ),
        ],
      ),
    );
  }
}
