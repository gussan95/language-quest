import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analytics/analytics_models.dart';
import '../analytics/analytics_service.dart';
import '../data/content_repository.dart';
import '../data/study_settings_store.dart';
import '../logic/choice_question_builder.dart';
import '../logic/form_catalog.dart';
import '../logic/session_builder.dart';
import '../logic/srs_rules.dart';
import '../logic/study_session.dart';
import '../models/choice_question.dart';
import '../models/question.dart';
import '../models/study_settings.dart';
import '../speech/speech_services.dart';
import '../widgets/choice_study_panel.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/letter_choice_panel.dart';
import '../widgets/spanish_char_bar.dart';
import '../widgets/speech_widgets.dart';
import '../widgets/study_feedback_section.dart';
import 'result_screen.dart';

enum _ModeSwitchAction { cancel, nextQuestion, discardNow }

class StudyScreen extends StatefulWidget {
  const StudyScreen({
    super.key,
    required this.session,
    required this.content,
    this.settingsService,
    this.random,
    this.choiceDirection = ChoiceDirection.jaToEs,
    this.choicePositionHistory,
    this.scope = RetentionScope.all,
    this.onProgressChanged,
  });

  final StudySession session;
  final ContentRepository content;
  final StudySettingsService? settingsService;
  final Random? random;
  final ChoiceDirection choiceDirection;
  final ChoicePositionHistory? choicePositionHistory;
  final RetentionScope scope;
  final VoidCallback? onProgressChanged;

  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  final TextEditingController _input = TextEditingController();

  /// 入力欄のフォーカス。問題ごとに作り直す（下の _nextInput を参照）。
  FocusNode _inputFocus = FocusNode();

  /// 回答確定後にキーボードを閉じたまま Enter 操作を受け取るフォーカスノード。
  final FocusNode _confirmFocus = FocusNode();

  /// 問題を表示した時刻（直前の Enter が次の問題に持ち越されるのを防ぐ）
  DateTime _shownAt = DateTime.now();

  late final StudySettingsService _settingsService =
      widget.settingsService ?? StudySettingsService.inMemory();
  late final Random _random = widget.random ?? Random();
  late final ChoicePositionHistory _choicePositionHistory =
      widget.choicePositionHistory ?? ChoicePositionHistory();
  late StudyMode _activeMode = _settingsService.mode;
  StudyMode? _pendingMode;
  final Map<int, ChoiceQuestion> _choiceQuestions = {};
  bool _hasChoicePending = false;
  int _choiceResetVersion = 0;

  StudySession get _session => widget.session;

  /// 長期定着段階（段階9以上）のため入力式が強制されているか
  bool get _isTypingForced =>
      !_session.isFinished && _session.current.forceTyping;

  /// この問題で実際に使う解答方式（強制入力時は設定にかかわらず typing）
  StudyMode get _effectiveMode =>
      _isTypingForced ? StudyMode.typing : _activeMode;

  /// 文字選択式（段階5・7の標準形式）を使用するか
  bool get _useLetterChoice =>
      !_session.isFinished &&
      !_isTypingForced &&
      _effectiveMode == StudyMode.choice &&
      _session.current.answerFormat == AnswerFormat.letterChoice;

  /// 音声機能（読み上げ・音声入力）
  SpeechServices? _speech;
  AnalyticsService? _analytics;
  bool _analyticsStarted = false;

  AnalyticsMode get _analyticsMode =>
      widget.scope == RetentionScope.longTermChallenge
          ? AnalyticsMode.longTermChallenge
          : AnalyticsMode.retention;

  AnalyticsAnswerFormat _analyticsFormatFor(SessionEntry entry) {
    final isSentence = entry.question.questionType == QuestionType.sentence;
    if (_effectiveMode == StudyMode.typing) {
      return isSentence
          ? AnalyticsAnswerFormat.sentenceTyping
          : AnalyticsAnswerFormat.wordTyping;
    }
    if (_useLetterChoice) {
      return AnalyticsAnswerFormat.letterChoice;
    }
    return isSentence
        ? AnalyticsAnswerFormat.sentenceChoice
        : AnalyticsAnswerFormat.wordChoice;
  }

  @override
  void initState() {
    super.initState();
    // 入力式モードのときだけ開いたらすぐ入力できるようにする
    if (_effectiveMode == StudyMode.typing) {
      _focusInput();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speech = SpeechScope.maybeOf(context);
    final nextAnalytics = AnalyticsScope.maybeOf(context);
    if (nextAnalytics != null && !_analyticsStarted) {
      _analytics = nextAnalytics;
      _analyticsStarted = true;
      nextAnalytics.timeTracker.startSession(
        mode: _analyticsMode,
        deviceId: nextAnalytics.deviceId,
      );
    }
  }

  /// マイクボタン：初回は説明を表示してから録音を始める。
  /// 認識結果は入力欄に入れるだけで、採点は「解答を確認」で手入力と同じ処理を通す。
  Future<void> _startVoice() async {
    final speech = _speech;
    if (speech == null || _session.isChecked) {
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
      // 非対応・許可なしなどの場合は、そのままキーボードで入力できるようにする
      _focusInput();
    }
  }

  /// 録音・読み上げを止める（問題の切り替え・画面を閉じるとき）
  void _stopSpeech() {
    _speech?.recognition.cancel();
    _speech?.tts.stop();
  }

  /// 入力式モードのときだけ入力欄にフォーカスを置く。
  void _focusInputIfTyping() {
    if (_effectiveMode != StudyMode.typing) {
      return;
    }
    _inputFocus.requestFocus();
  }

  /// 入力欄にフォーカスを置く（描画後にもう一度置き直す）。
  void _focusInput() {
    if (_effectiveMode != StudyMode.typing || _session.isChecked) {
      return;
    }
    _inputFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_session.isFinished &&
          !_session.isChecked &&
          _effectiveMode == StudyMode.typing) {
        _inputFocus.requestFocus();
      }
    });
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

  bool get _hasPendingAnswer => _effectiveMode == StudyMode.choice
      ? _hasChoicePending
      : _input.text.trim().isNotEmpty;

  Future<void> _requestModeSwitch() async {
    if (_session.isBusy || _isTypingForced) {
      return;
    }
    final nextMode =
        _activeMode == StudyMode.choice ? StudyMode.typing : StudyMode.choice;

    if (_session.isChecked) {
      await _settingsService.setMode(nextMode);
      if (!mounted) {
        return;
      }
      setState(() => _pendingMode = nextMode);
      return;
    }

    if (_hasPendingAnswer) {
      final action = await showDialog<_ModeSwitchAction>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('modeSwitchConfirmDialog'),
          title: const Text('学習モードを切り替え'),
          content: Text(
            '回答途中の内容があります。${nextMode.label}モードへどのように切り替えますか？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, _ModeSwitchAction.cancel),
              child: const Text('キャンセル'),
            ),
            TextButton(
              key: const Key('modeSwitchNextButton'),
              onPressed: () =>
                  Navigator.pop(context, _ModeSwitchAction.nextQuestion),
              child: const Text('次の問題から切替'),
            ),
            FilledButton(
              key: const Key('modeSwitchDiscardButton'),
              onPressed: () =>
                  Navigator.pop(context, _ModeSwitchAction.discardNow),
              child: const Text('破棄して今すぐ切替'),
            ),
          ],
        ),
      );
      if (!mounted || action == null || action == _ModeSwitchAction.cancel) {
        return;
      }
      if (action == _ModeSwitchAction.nextQuestion) {
        await _settingsService.setMode(nextMode);
        if (!mounted) {
          return;
        }
        setState(() => _pendingMode = nextMode);
        return;
      }
    }

    await _settingsService.setMode(nextMode);
    if (!mounted) {
      return;
    }
    _applyModeImmediately(nextMode);
  }

  void _applyModeImmediately(StudyMode nextMode) {
    _stopSpeech();
    if (nextMode == StudyMode.choice) {
      FocusManager.instance.primaryFocus?.unfocus();
      _input.clear();
      _hasChoicePending = false;
      _choiceQuestions.remove(_session.currentIndex);
      _choiceResetVersion++;
    } else {
      _hasChoicePending = false;
      _input.clear();
      _nextInput();
    }
    setState(() {
      _activeMode = nextMode;
      _pendingMode = null;
    });
    if (nextMode == StudyMode.typing) {
      _focusInput();
    }
  }

  /// 入力欄の Enter：確認前は「解答を確認」、確認後は「確定して次へ」
  void _onSubmitted() {
    if (_session.isChecked) {
      _onEnter();
    } else {
      _check(fromKeyboard: true);
    }
  }

  /// 入力欄以外にフォーカスがあるときの Enter
  /// （Web では入力欄の Enter は onSubmitted で処理するので二重に扱わない）
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_effectiveMode != StudyMode.typing) {
      return KeyEventResult.ignored;
    }
    final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (event is! KeyDownEvent || !isEnter || !_session.isChecked) {
      return KeyEventResult.ignored;
    }
    if (kIsWeb && _inputFocus.hasFocus) {
      return KeyEventResult.ignored;
    }
    _onEnter();
    return KeyEventResult.handled;
  }

  /// 次の問題用に入力欄を新しく作り直す。
  /// Web版では、読み取り専用にした入力欄を元に戻しても、ブラウザ側の入力が
  /// 読み取り専用のまま残り、カーソルは出るのに文字が打てなくなる。
  /// 問題ごとに新しい入力欄（とフォーカス）を用意して、確実に入力できるようにする。
  void _nextInput() {
    final old = _inputFocus;
    _inputFocus = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    if (_analyticsStarted) {
      _analytics?.recordTimeSpan(_analytics?.timeTracker.stopSession());
    }
    _stopSpeech();
    _input.dispose();
    _inputFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  /// 解答確認後の Enter で「確定して次へ」
  void _onEnter() {
    if (_session.isChecked && !_session.isBusy) {
      _confirm();
    }
  }

  void _check({bool fromKeyboard = false}) {
    if (_session.isChecked) {
      return;
    }
    // 前の問題で押した Enter が持ち越されて、空のまま確認されるのを防ぐ
    if (fromKeyboard &&
        _input.text.trim().isEmpty &&
        DateTime.now().difference(_shownAt) <
            const Duration(milliseconds: 400)) {
      return;
    }
    // 録音中に確認した場合は録音を中止し、入力欄の内容で採点する
    _speech?.recognition.cancel();
    setState(() => _session.check(_input.text));
    // 回答確定後は不要なソフトキーボードを閉じる（Enter 連続操作は親 Focus で維持）
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _session.isChecked && _effectiveMode == StudyMode.typing) {
        _confirmFocus.requestFocus();
      }
    });
  }

  String _instructionFor(Question question) =>
      studyInstructionFor(widget.content, question);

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
    final formatSnapshot =
        entrySnapshot == null ? null : _analyticsFormatFor(entrySnapshot);
    final future = _session.confirm(answeredByChoice: answeredByChoice);
    // 処理中はボタンを無効化する。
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
        mode: _analyticsMode,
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
    if (status == ConfirmStatus.saveFailed) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('採点結果を保存できませんでした。もう一度お試しください')),
        );
      setState(() {});
      return;
    }
    if (_session.isFinished) {
      final content = widget.content;
      final progressService = _session.progressService;
      final onProgressChanged = widget.onProgressChanged;

      onProgressChanged?.call();

      final hadReview = _session.isDynamic ||
          _session.entries.any((e) => e.reason != EntryReason.newItem);
      final breakdown = SessionBuilder.retentionBreakdown(
        content: content,
        progress: _session.progress,
        now: progressService.now(),
      );
      final allReviewsCompleted = hadReview && breakdown.allDueForms == 0;
      String? otherScopeMessage;
      if (hadReview) {
        if (widget.scope == RetentionScope.shortAndMid &&
            breakdown.shortAndMidForms == 0 &&
            breakdown.longTermDueForms > 0) {
          otherScopeMessage =
              '短期・中期の復習が完了しました！長期記憶チャレンジに復習対象が${breakdown.longTermDueForms}形態あります。';
        } else if (widget.scope == RetentionScope.longTermChallenge &&
            breakdown.longTermDueForms == 0 &&
            breakdown.shortAndMidForms > 0) {
          otherScopeMessage =
              '長期記憶チャレンジが完了しました！定着モードに復習対象が${breakdown.shortAndMidForms}形態あります。';
        }
      }

      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ResultScreen(
            result: _session.result,
            content: content,
            allReviewsCompleted: allReviewsCompleted,
            remainingOtherScopeMessage: otherScopeMessage,
            onReturnHome: onProgressChanged,
          ),
        ),
      );
    } else {
      _stopSpeech();
      _input.clear();
      _nextInput();
      _hasChoicePending = false;
      if (_pendingMode != null) {
        _activeMode = _pendingMode!;
        _pendingMode = null;
      }
      if (_effectiveMode == StudyMode.choice) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      _shownAt = DateTime.now();
      setState(() {});
      _focusInput();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_session.isFinished) {
      // 結果画面へ遷移する直前の1フレームのみ。
      return const Scaffold();
    }
    final entry = _session.current;
    final question = entry.question;
    final theme = Theme.of(context);
    final checked = _session.isChecked;
    final forced = _isTypingForced;
    final mode = _effectiveMode;
    final nextMode =
        mode == StudyMode.choice ? StudyMode.typing : StudyMode.choice;

    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _session.isDynamic
                ? '問題 ${_session.currentIndex + 1}'
                : '問題 ${_session.currentIndex + 1} / ${_session.totalCount}',
          ),
        ),
        actions: [
          if (forced)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Chip(
                key: Key('typingForcedBadge'),
                avatar: Icon(Icons.keyboard, size: 16),
                label: Text('入力必須'),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                key: const Key('studyModeToggle'),
                avatar: Icon(
                  mode == StudyMode.choice ? Icons.touch_app : Icons.keyboard,
                  size: 16,
                ),
                label: Text(
                  _pendingMode != null
                      ? '次から${_pendingMode!.label}'
                      : mode.label,
                ),
                tooltip: '${nextMode.label}モードへ切り替え',
                onPressed: _session.isBusy ? null : _requestModeSwitch,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              label: Text(
                question.questionType == QuestionType.word
                    ? '単語 Lv.${question.sentenceLevel}'
                    : '文レベル ${question.sentenceLevel}',
              ),
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (forced)
            Container(
              key: const Key('typingForcedBanner'),
              color: theme.colorScheme.tertiaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                '長期定着段階（段階9以上）のため、自力想起の入力式で回答します',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (!forced && _pendingMode != null)
            Container(
              key: const Key('pendingModeBanner'),
              color: theme.colorScheme.secondaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                '次の問題から${_pendingMode!.label}モードに切り替わります',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Expanded(
            child: _useLetterChoice
                ? LetterChoicePanel(
                    key: ValueKey(
                      'letterPanel_${_session.currentIndex}_$_choiceResetVersion',
                    ),
                    question: question,
                    session: _session,
                    content: widget.content,
                    preferredSurface: _preferredLetterChoiceSurface(entry),
                    autoAdvanceOnCorrect:
                        _settingsService.autoAdvanceOnCorrect,
                    onPendingChanged: (pending) {
                      if (_hasChoicePending != pending) {
                        _hasChoicePending = pending;
                      }
                    },
                    onSubmitted: (ev) {
                      setState(() => _session.checkWithResult(
                            ev.result,
                            allowSpecialCharOmission: false,
                          ));
                    },
                    onConfirm: _confirm,
                    feedbackBuilder: _buildFeedback,
                  )
                : mode == StudyMode.choice
                    ? ChoiceStudyPanel(
                        key: ValueKey(
                            'choicePanel_${_session.currentIndex}_$_choiceResetVersion'),
                        choiceQuestion: _choiceQuestionForCurrent(),
                        session: _session,
                        content: widget.content,
                        autoAdvanceOnCorrect:
                            _settingsService.autoAdvanceOnCorrect,
                        onPendingChanged: (pending) {
                          if (_hasChoicePending != pending) {
                            _hasChoicePending = pending;
                          }
                        },
                        onSubmitted: (evaluation) {
                          setState(() => _session
                              .checkWithResult(evaluation.checkResult));
                        },
                        onConfirm: _confirm,
                        feedbackBuilder: _buildFeedback,
                      )
                    : Focus(
                        focusNode: _confirmFocus,
                        onKeyEvent: _onKey,
                        child: Builder(
                          builder: (_) {
                            final bottomActions = checked
                                ? buildBottomKnownExcludeRow(
                                    context,
                                    session: _session,
                                    onStateChanged: () => setState(() {}),
                                  )
                                : null;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: ListView(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      8,
                                      14,
                                      8,
                                    ),
                                    children: [
                                      Text(
                                        _instructionFor(question),
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme.colorScheme
                                              .surfaceContainerLow,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                            color: theme
                                                .colorScheme.outlineVariant,
                                          ),
                                        ),
                                        child: Text(
                                          question.promptJa,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontSize: 17.5,
                                            fontWeight: FontWeight.w600,
                                            height: 1.3,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          Expanded(
                                            child: KeyedSubtree(
                                              key: ValueKey(
                                                  'answerInput_${_session.currentIndex}'),
                                              child: TextField(
                                                key: const Key('answerInput'),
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
                                                decoration:
                                                    const InputDecoration(
                                                  border: OutlineInputBorder(),
                                                  isDense: true,
                                                  contentPadding:
                                                      EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 10,
                                                  ),
                                                  hintText: 'スペイン語で入力',
                                                ),
                                                onSubmitted: (_) =>
                                                    _onSubmitted(),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          MicButton(
                                              onStart: _startVoice,
                                              enabled: !checked),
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
                                      if (checked) ..._buildFeedback(context),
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
                                        14,
                                        6,
                                        14,
                                        8,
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
                                                    onPressed: _session.isBusy
                                                        ? null
                                                        : _confirm,
                                                    child: SingleLineButtonText(
                                                      _session.isDynamic
                                                          ? '確定して次へ'
                                                          : (_session.currentIndex +
                                                                      1 ==
                                                                  _session
                                                                      .totalCount
                                                              ? '確定して結果へ'
                                                              : '確定して次の問題へ'),
                                                      style: const TextStyle(
                                                          fontSize: 16),
                                                    ),
                                                  )
                                                : FilledButton(
                                                    onPressed: _check,
                                                    child:
                                                        const SingleLineButtonText(
                                                      '解答を確認',
                                                      style: TextStyle(
                                                          fontSize: 16),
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
      ),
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

  List<Widget> _buildFeedback(BuildContext context) {
    return buildStudyFeedbackWidgets(
      context,
      content: widget.content,
      session: _session,
      answeredByChoice: _effectiveMode == StudyMode.choice,
      onStateChanged: () => setState(() {}),
      onAfterAction: _focusInputIfTyping,
      hideSingleItemActions: true,
    );
  }
}
