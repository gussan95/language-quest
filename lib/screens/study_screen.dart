import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/content_repository.dart';
import '../data/study_settings_store.dart';
import '../data/word_question_generator.dart';
import '../logic/answer_checker.dart';
import '../logic/choice_question_builder.dart';
import '../logic/session_builder.dart';
import '../logic/srs_rules.dart';
import '../logic/study_session.dart';
import '../models/choice_question.dart';
import '../models/noun_gender.dart';
import '../models/question.dart';
import '../models/study_settings.dart';
import '../speech/speech_services.dart';
import '../widgets/choice_study_panel.dart';
import '../widgets/gender_text.dart';
import '../widgets/speech_widgets.dart';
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
    this.onProgressChanged,
  });

  final StudySession session;
  final ContentRepository content;
  final StudySettingsService? settingsService;
  final Random? random;
  final ChoiceDirection choiceDirection;
  final ChoicePositionHistory? choicePositionHistory;
  final VoidCallback? onProgressChanged;

  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  final TextEditingController _input = TextEditingController();

  /// 入力欄のフォーカス。問題ごとに作り直す（下の _nextInput を参照）。
  FocusNode _inputFocus = FocusNode();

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

  /// 音声機能（読み上げ・音声入力）
  SpeechServices? _speech;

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
    if (_effectiveMode != StudyMode.typing) {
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
    _stopSpeech();
    _input.dispose();
    _inputFocus.dispose();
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
    _focusInput();
  }

  String _instructionFor(Question question) {
    if (WordQuestionGenerator.isConjugationId(question.questionId)) {
      return '空欄に入る正しい活用形をスペイン語で入力してください。';
    }
    if (WordQuestionGenerator.isInflectionId(question.questionId)) {
      return '条件に合う正しいスペイン語の形を入力してください。';
    }
    if (!WordQuestionGenerator.isGeneratedId(question.questionId)) {
      return '次の日本語をスペイン語で入力してください。';
    }
    final item = question.targetItemIds.length == 1
        ? widget.content.itemById(question.targetItemIds.first)
        : null;
    if (item?.type == 'verb') {
      return '次の意味のスペイン語（動詞の原形）を入力してください。';
    }
    if (item?.noun != null) {
      return '次の意味のスペイン語を入力してください（冠詞つきでも正解）。';
    }
    return '次の意味のスペイン語（基本形）を入力してください。';
  }

  Future<void> _confirm() async {
    final answeredByChoice = _effectiveMode == StudyMode.choice;
    final future = _session.confirm(answeredByChoice: answeredByChoice);
    // 処理中はボタンを無効化する。
    setState(() {});
    final status = await future;
    if (!mounted || status == ConfirmStatus.ignored) {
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
    if (_session.isFinished) {
      final content = widget.content;
      final progressService = _session.progressService;
      final onProgressChanged = widget.onProgressChanged;

      onProgressChanged?.call();

      final hadReview = _session.isDynamic ||
          _session.entries.any((e) => e.reason != EntryReason.newItem);
      final remainingReviews = SessionBuilder.totalRetentionCount(
        content: content,
        progress: _session.progress,
        now: progressService.now(),
      );
      final allReviewsCompleted = hadReview && remainingReviews == 0;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ResultScreen(
            result: _session.result,
            content: content,
            allReviewsCompleted: allReviewsCompleted,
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                '次の問題から${_pendingMode!.label}モードに切り替わります',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Expanded(
            child: mode == StudyMode.choice
                ? ChoiceStudyPanel(
                    key: ValueKey(
                        'choicePanel_${_session.currentIndex}_$_choiceResetVersion'),
                    choiceQuestion: _choiceQuestionForCurrent(),
                    session: _session,
                    content: widget.content,
                    autoAdvanceOnCorrect: _settingsService.autoAdvanceOnCorrect,
                    onPendingChanged: (pending) {
                      if (_hasChoicePending != pending) {
                        _hasChoicePending = pending;
                      }
                    },
                    onSubmitted: (evaluation) {
                      setState(() =>
                          _session.checkWithResult(evaluation.checkResult));
                    },
                    onConfirm: _confirm,
                    feedbackBuilder: _buildFeedback,
                  )
                : Focus(
                    onKeyEvent: _onKey,
                    child: Builder(
                      builder: (_) => SafeArea(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: ListView(
                                padding: const EdgeInsets.all(24),
                                children: [
                                  Text(
                                    _instructionFor(question),
                                    style: theme.textTheme.bodyLarge,
                                  ),
                                  const SizedBox(height: 12),
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Text(
                                        question.promptJa,
                                        style: theme.textTheme.headlineSmall,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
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
                                            style: theme.textTheme.titleLarge,
                                            decoration: const InputDecoration(
                                              border: OutlineInputBorder(),
                                              hintText: 'スペイン語で入力',
                                            ),
                                            onSubmitted: (_) => _onSubmitted(),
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
                                  if (checked) ..._buildFeedback(context),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                              child: SizedBox(
                                height: 64,
                                child: checked
                                    ? FilledButton(
                                        onPressed:
                                            _session.isBusy ? null : _confirm,
                                        child: Text(
                                          _session.isDynamic
                                              ? '確定して次へ'
                                              : (_session.currentIndex + 1 ==
                                                      _session.totalCount
                                                  ? '確定して結果へ'
                                                  : '確定して次の問題へ'),
                                          style: const TextStyle(fontSize: 20),
                                        ),
                                      )
                                    : FilledButton(
                                        onPressed: _check,
                                        child: const Text(
                                          '解答を確認',
                                          style: TextStyle(fontSize: 20),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFeedback(BuildContext context) {
    final theme = Theme.of(context);
    final result = _session.checkResult!;
    final question = _session.current.question;
    final evaluated = _session.current.evaluatedItemIds.toSet();
    final verdict = result.verdict;

    final (String verdictText, Color verdictColor) = switch (verdict) {
      SentenceVerdict.correct => ('正解！', Colors.green.shade700),
      SentenceVerdict.wordsCorrectSentenceDiffers => (
          '単語は合っていますが、文全体が正解例と異なります',
          Colors.orange.shade800
        ),
      SentenceVerdict.incorrect => ('間違いがあります', Colors.red.shade700),
    };

    return [
      const SizedBox(height: 20),
      Text(
        verdictText,
        key: const Key('verdictText'),
        style: theme.textTheme.titleLarge
            ?.copyWith(color: verdictColor, fontWeight: FontWeight.bold),
      ),
      if (result.accentDiffers)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'アクセント記号（á, é, ñ など）に注意しましょう',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      const SizedBox(height: 12),
      Text('正解例', style: theme.textTheme.labelLarge),
      Row(
        children: [
          Expanded(
            child: Text(
              question.answerEs,
              key: const Key('answerText'),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          SpeakButton(
            key: const Key('speakAnswer'),
            text: question.answerEs,
            label: '正解例',
            iconSize: 28,
            onDone: _focusInputIfTyping,
          ),
        ],
      ),
      if (result.input.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('あなたの解答: ', style: theme.textTheme.bodyMedium),
              Expanded(
                child: Text(
                  result.input.trim(),
                  key: const Key('inputText'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      if (question.acceptedAnswers.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '別解: ${question.acceptedAnswers.join(' / ')}',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      // 別解も1つずつ読み上げられるようにする
      if (question.acceptedAnswers.isNotEmpty)
        Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (i, alt) in question.acceptedAnswers.indexed)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SpeakButton(
                    key: Key('speakAlt_$i'),
                    text: alt,
                    label: '別解 $alt',
                    iconSize: 20,
                    onDone: _focusInputIfTyping,
                  ),
                  Text('別解${i + 1}', style: theme.textTheme.bodySmall),
                ],
              ),
          ],
        ),
      const SizedBox(height: 16),
      Text('単語ごとの判定（タップで修正できます）', style: theme.textTheme.labelLarge),
      const SizedBox(height: 4),
      for (final itemId in question.targetItemIds)
        _ItemJudgmentTile(
          key: Key('item_$itemId'),
          form: question.targetWordForms[itemId]!.first,
          meaning: widget.content.itemById(itemId)?.meaningJa ?? '',
          noun: widget.content.nouns[itemId],
          genderError: result.genderErrors[itemId]?.message,
          correct: _session.judgments[itemId] ?? false,
          evaluated: evaluated.contains(itemId),
          levelChange: evaluated.contains(itemId)
              ? _session
                  .previewChange(
                    itemId,
                    answeredByChoice: _effectiveMode == StudyMode.choice,
                  )
                  ?.summary
              : null,
          onTap: _session.isBusy
              ? null
              : () {
                  setState(() => _session.toggleItem(itemId));
                  _focusInputIfTyping();
                },
          onSpoken: _focusInputIfTyping,
          known: _session.isKnown(itemId),
          alreadyExcluded: _session.isAlreadyExcluded(itemId),
          excluded: _session.isExcluded(itemId),
          onExclude: _session.isBusy || !evaluated.contains(itemId)
              ? null
              : () {
                  setState(() => _session.toggleExcluded(itemId));
                  _focusInputIfTyping();
                },
          // すでに最大レベルの単語・このセッションで記録済みの単語には出さない
          onKnown: _session.isBusy ||
                  !evaluated.contains(itemId) ||
                  (SrsRules.isMaxed(_session.stateFor(itemId)) &&
                      !_session.isKnown(itemId))
              ? null
              : () {
                  setState(() => _session.toggleKnown(itemId));
                  _focusInputIfTyping();
                },
        ),
      if (verdict != SentenceVerdict.correct)
        CheckboxListTile(
          key: const Key('sentenceAccepted'),
          contentPadding: EdgeInsets.zero,
          value: _session.sentenceAccepted,
          onChanged: _session.isBusy
              ? null
              : (v) {
                  setState(() => _session.setSentenceAccepted(v ?? false));
                  _focusInputIfTyping();
                },
          title: const Text('自分の解答も正しい表現として扱う'),
          controlAffinity: ListTileControlAffinity.leading,
        ),
      const SizedBox(height: 12),
      Text(
        question.explanationJa,
        key: const Key('explanationText'),
        style: theme.textTheme.bodyLarge,
      ),
    ];
  }
}

class _ItemJudgmentTile extends StatelessWidget {
  const _ItemJudgmentTile({
    super.key,
    required this.form,
    required this.meaning,
    required this.noun,
    required this.genderError,
    required this.correct,
    required this.evaluated,
    required this.levelChange,
    required this.onTap,
    this.onSpoken,
    this.known = false,
    this.onKnown,
    this.alreadyExcluded = false,
    this.excluded = false,
    this.onExclude,
  });

  final String form;
  final String meaning;

  /// 名詞なら性と冠詞（ラベルと冠詞表記・例外補足に使う）
  final NounInfo? noun;

  /// 冠詞（性）の誤りの説明（例：el leche → la leche（女性名詞））
  final String? genderError;
  final bool correct;
  final bool evaluated;

  /// 確定した場合の復習レベルの変化（例：Lv.2 → Lv.3（3分間隔））
  final String? levelChange;
  final VoidCallback? onTap;

  /// 単語の読み上げボタンを押した後
  final VoidCallback? onSpoken;

  /// 「覚えてる」を押したか（確定すると最大レベルになる）
  final bool known;

  /// 「覚えてる」ボタン（null ならボタンを出さない）
  final VoidCallback? onKnown;

  /// すでに「出題しない」に入っている単語（今回は記録しない）
  final bool alreadyExcluded;

  /// この問題で「出題しない」を押したか
  final bool excluded;

  /// 「出題しない」ボタン（null ならボタンを出さない）
  final VoidCallback? onExclude;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = correct ? Colors.green.shade700 : Colors.red.shade700;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: Icon(
        correct ? Icons.check_circle : Icons.cancel,
        color: color,
      ),
      // 正解＝緑・不正解＝赤を統一して見分けやすくし、名詞の性による色分けは行わない
      title: noun == null
          ? Text(
              form,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            )
          : Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  form,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                NounWithArticle(
                  noun!,
                  colored: false,
                  style: const TextStyle(fontSize: 14),
                ),
                GenderLabel(noun!.gender, colored: false),
              ],
            ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            evaluated
                ? meaning
                : alreadyExcluded
                    ? '$meaning（出題しない単語のため記録しません）'
                    : '$meaning（このセッションで記録済みのため今回は記録しません）',
          ),
          if (noun?.articleNoteJa != null)
            Text(
              noun!.articleNoteJa!,
              key: Key('studyNounArticleNote_$form'),
              style: theme.textTheme.bodySmall,
            ),
          if (genderError != null)
            Text(
              '冠詞の性が違います：$genderError',
              key: const Key('genderError'),
              style: TextStyle(color: Colors.red.shade700, fontSize: 13),
            ),
          if (levelChange != null)
            Text(
              '定着段階 $levelChange',
              style: TextStyle(color: color, fontSize: 13),
            ),
          if (onKnown != null || known || onExclude != null || excluded)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (onKnown != null || known)
                    FilterChip(
                      key: Key('known_$form'),
                      label: Text(known ? '覚えてる（段階15にする）' : '覚えてる'),
                      tooltip:
                          known ? 'もう一度押すと取り消し' : '確定すると最大段階（段階15・90日間隔）にします',
                      selected: known,
                      showCheckmark: true,
                      visualDensity: VisualDensity.compact,
                      onSelected: onKnown == null ? null : (_) => onKnown!(),
                    ),
                  if (onExclude != null || excluded)
                    FilterChip(
                      key: Key('exclude_$form'),
                      label: Text(excluded ? '出題しない（今後は出さない）' : '出題しない'),
                      tooltip: excluded
                          ? 'もう一度押すと取り消し'
                          : '確定すると、この単語は今後出題しません（単語一覧から戻せます）',
                      selected: excluded,
                      showCheckmark: true,
                      visualDensity: VisualDensity.compact,
                      onSelected:
                          onExclude == null ? null : (_) => onExclude!(),
                    ),
                ],
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 単語だけを読み上げる（意味や解説は読まない）
          SpeakButton(
            key: Key('speakWord_$form'),
            text: form,
            onDone: onSpoken,
          ),
          Text(correct ? '正解' : '不正解', style: TextStyle(color: color)),
        ],
      ),
    );
  }
}
