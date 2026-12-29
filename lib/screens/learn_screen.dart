import 'dart:math';

import 'package:flutter/material.dart';

import '../analytics/analytics_models.dart';
import '../analytics/analytics_service.dart';
import '../data/content_repository.dart';
import '../logic/answer_checker.dart';
import '../logic/grammar_explainer.dart';
import '../logic/learn_session.dart';
import '../logic/progress_service.dart';
import '../models/learning_item.dart';
import '../models/morphology.dart';
import '../speech/speech_services.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/gender_text.dart';
import '../widgets/grammar_explanation_card.dart';
import '../widgets/spanish_char_bar.dart';
import '../widgets/speech_widgets.dart';

/// 新規単語を多角的なステップ（学習カード・4択・活用・穴埋め・必須入力式）で覚える画面。
/// ここでは定着段階・SRS を開始せず、完了した単語を「初回復習待ち」へ登録する。
class LearnScreen extends StatefulWidget {
  const LearnScreen({
    super.key,
    required this.content,
    required this.progressService,
    required this.random,
    this.onProgressChanged,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final Random random;
  final VoidCallback? onProgressChanged;

  @override
  State<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends State<LearnScreen> {
  LearnSessionController? _controller;
  bool _loading = true;
  final TextEditingController _input = TextEditingController();
  FocusNode _inputFocus = FocusNode();
  SpeechServices? _speech;
  AnalyticsService? _analytics;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speech = SpeechScope.maybeOf(context);
    final a = AnalyticsScope.maybeOf(context);
    if (a != null && _analytics == null) {
      _analytics = a;
      a.timeTracker.startSession(
        mode: AnalyticsMode.learn,
        deviceId: a.deviceId,
      );
    }
  }

  @override
  void dispose() {
    _analytics?.recordTimeSpan(_analytics?.timeTracker.stopSession());
    _stopSpeech();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _initController() async {
    setState(() => _loading = true);
    final controller = await LearnSessionController.startOrResume(
      content: widget.content,
      progressService: widget.progressService,
      random: widget.random,
    );
    if (!mounted) return;
    widget.onProgressChanged?.call();
    setState(() {
      _controller = controller;
      _loading = false;
    });
    _prepareForStep();
  }

  void _stopSpeech() {
    _speech?.recognition.cancel();
    _speech?.tts.stop();
  }

  void _prepareForStep() {
    final c = _controller;
    if (c == null || c.isFinished) return;
    _stopSpeech();
    _input.clear();
    final old = _inputFocus;
    _inputFocus = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
      if (mounted && c.currentStep?.isTyping == true) {
        _inputFocus.requestFocus();
      }
    });
  }

  Future<void> _startVoice() async {
    final speech = _speech;
    final c = _controller;
    if (speech == null || c == null || c.canAdvance) return;
    final recognition = speech.recognition;
    speech.tts.stop();
    if (recognition.isSupported && !recognition.noticeAcknowledged) {
      final ok = await showMicNotice(context, recognition.activeLocale);
      if (!mounted) return;
      if (!ok) {
        _inputFocus.requestFocus();
        return;
      }
      recognition.noticeAcknowledged = true;
    }
    await recognition.start((text) {
      if (!mounted || c.canAdvance) return;
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _inputFocus.requestFocus();
    });
  }

  void _submitChoice(String option) {
    final c = _controller;
    if (c == null || c.lastAttemptCorrect != null || c.canAdvance) return;
    final item = c.currentItem;
    final step = c.currentStep;
    setState(() {
      c.submitChoice(option);
    });
    if (item != null && step != null && _analytics != null) {
      _analytics!.recordLearnAnswer(
        itemId: item.itemId,
        stepId: step.stepId,
        learnStageNumber: step.stageNumber,
        answerFormat: AnalyticsAnswerFormat.wordChoice,
        correct: c.lastAttemptCorrect ?? false,
        posType: item.type,
      );
      _analytics!.timeTracker.markInteraction();
    }
  }

  void _submitTyping() {
    final c = _controller;
    if (c == null || c.lastAttemptCorrect != null || c.canAdvance) return;
    final item = c.currentItem;
    final step = c.currentStep;
    _speech?.recognition.cancel();
    setState(() {
      c.submitTyping(_input.text);
    });
    if (item != null && step != null && _analytics != null) {
      final isFinal = step.kind == LearnStepKind.finalTyping;
      final ok = c.lastAttemptCorrect ?? false;
      _analytics!.recordLearnAnswer(
        itemId: item.itemId,
        stepId: step.stepId,
        learnStageNumber: step.stageNumber,
        answerFormat: isFinal
            ? AnalyticsAnswerFormat.learnFinalTyping
            : AnalyticsAnswerFormat.wordTyping,
        correct: ok,
        posType: item.type,
        completedWordItemId: isFinal && ok ? item.itemId : null,
      );
      _analytics!.timeTracker.markInteraction();
    }
    // 回答確定後は不要なソフトキーボードを閉じる
    FocusManager.instance.primaryFocus?.unfocus();
  }

  Future<void> _advance() async {
    final c = _controller;
    if (c == null || !c.canAdvance || c.isBusy) return;
    final prevWordId = c.currentItem?.itemId;
    setState(() {});
    final ok = await c.advance();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('進捗を保存できませんでした')));
      setState(() {});
      return;
    }
    widget.onProgressChanged?.call();
    if (c.isFinished || c.currentItem?.itemId != prevWordId) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    setState(() {});
    _prepareForStep();
  }

  Future<void> _skipCurrentWord({
    required Future<bool> Function(LearnSessionController c) action,
    required String Function(String word) successMessage,
  }) async {
    final c = _controller;
    final item = c?.currentItem;
    if (c == null || item == null || c.isBusy) return;
    _stopSpeech();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {});
    final ok = await action(c);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('進捗を保存できませんでした')));
      setState(() {});
      return;
    }
    widget.onProgressChanged?.call();
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (!c.isFinished) {
      messenger.showSnackBar(
        SnackBar(
          key: const Key('learnActionSnackBar'),
          content: Text(successMessage(item.word)),
        ),
      );
    }
    setState(() {});
    _prepareForStep();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading || _controller == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final c = _controller!;
    if (c.isFinished) {
      return _buildCompletionScreen(context, c, theme);
    }

    final item = c.currentItem!;
    final step = c.currentStep!;
    final totalWords = max(c.totalWords, 1);
    final overallFraction = (c.completedWordCount / totalWords).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(
          children: [
            const Text('学習モード', style: TextStyle(fontSize: 17)),
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Container(
                  key: const Key('learnProgressSummary'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    c.progressSummaryLabel,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(value: overallFraction, minHeight: 3),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              children: [
                Text(
                  '${step.titleJa}｜${step.instructionJa}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                if (step.isCard) _buildCardContent(context, item, step, theme),
                if (step.isChoice) _buildChoiceContent(context, c, step, theme),
                if (step.isTyping) _buildTypingContent(context, c, step, theme),
              ],
            ),
          ),
          _buildBottomAction(c, theme),
        ],
      ),
    );
  }

  Widget _buildCardContent(
    BuildContext context,
    LearningItem item,
    LearnStep step,
    ThemeData theme,
  ) {
    final noun = item.noun;
    final paradigm = step.paradigm;
    final nounInf = step.nounInflection;
    final adjInf = step.adjectiveInflection;
    final simpleInf = step.simpleInflection;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (step.kind == LearnStepKind.introCard) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(label: Text(_posLabel(item.type))),
                      if (noun != null)
                        GenderLabel(noun.gender, colored: false),
                      if (step.speakText != null)
                        SpeakButton(
                          key: const Key('learnCardSpeak'),
                          text: step.speakText!,
                          iconSize: 28,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (noun != null)
                    NounWithArticle(
                      noun,
                      colored: false,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  else
                    Text(
                      step.promptMain,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  const SizedBox(height: 8),
                  if (step.promptSub != null)
                    Text(
                      step.promptSub!,
                      style: theme.textTheme.titleLarge,
                    ),
                  if (noun?.articleNoteJa != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      noun!.articleNoteJa!,
                      key: const Key('learnNounArticleNote'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ] else ...[
          if (paradigm != null) _buildVerbCard(paradigm, theme),
          if (nounInf != null) _buildNounCard(nounInf, theme),
          if (adjInf != null) _buildAdjectiveCard(adjInf, theme),
          if (simpleInf != null) _buildSimpleInflectionCard(simpleInf, theme),
          if (paradigm == null &&
              nounInf == null &&
              adjInf == null &&
              simpleInf == null &&
              step.promptSub != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(step.promptSub!, style: theme.textTheme.bodyLarge),
              ),
            ),
          if (step.exampleSentences.isNotEmpty &&
              (paradigm == null || paradigm.rows.isEmpty)) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '例文',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final ex in step.exampleSentences)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ex.spanish,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    ex.japanese,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                            SpeakButton(text: ex.spanish),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildVerbCard(VerbParadigm paradigm, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Chip(label: Text(paradigm.kind.labelJa)),
                    Chip(label: Text(paradigm.tense.labelJa)),
                    SpeakButton(text: paradigm.infinitive),
                  ],
                ),
                const SizedBox(height: 6),
                Text(paradigm.explanationJa, style: theme.textTheme.bodyMedium),
                if (paradigm.rows.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  for (final row in paradigm.rows)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: theme.colorScheme.outlineVariant,
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  row.subject.labelEs,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Wrap(
                                  spacing: 10,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _HighlightedVerbForm(row: row),
                                    Text(
                                      row.meaningJa,
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          SpeakButton(
                            key: Key('speakConj_${row.subject.key}'),
                            text: row.form,
                          ),
                        ],
                      ),
                    ),
                ],
                if (paradigm.specialForms.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final sf in paradigm.specialForms)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(sf.labelJa,
                                    style: theme.textTheme.labelMedium),
                                Text(
                                  sf.exampleEs,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(sf.exampleJa,
                                    style: theme.textTheme.bodyMedium),
                              ],
                            ),
                          ),
                          SpeakButton(text: sf.exampleEs),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        if (paradigm.rows.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '主語別の例文',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '※実際のスペイン語会話では、活用形で誰のことか分かるため主語（yo / tú 等）は省略されることがよくあります。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  for (final row in paradigm.rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  row.exampleEs,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(row.exampleJa,
                                    style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                          SpeakButton(text: row.exampleEs),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildNounCard(NounInflection inf, ThemeData theme) {
    final rows = <(String, String)>[
      if (!inf.isAlwaysPlural) ...[
        ('定冠詞・単数', '${inf.defArticleSg} ${inf.singular}'),
        ('不定冠詞・単数', '${inf.indefArticleSg} ${inf.singular}'),
      ],
      if (inf.plural != null) ...[
        ('定冠詞・複数', '${inf.defArticlePl} ${inf.plural}'),
        ('不定冠詞・複数', '${inf.indefArticlePl} ${inf.plural}'),
      ],
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                GenderLabel(inf.gender, colored: false),
                if (inf.isAlwaysPlural) const Chip(label: Text('常に複数形')),
                if (inf.isInvariablePlural) const Chip(label: Text('単複同形')),
              ],
            ),
            if (inf.noteJa != null) ...[
              const SizedBox(height: 6),
              Text(inf.noteJa!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 10),
            for (final (label, text) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 112,
                      child: Text(label, style: theme.textTheme.bodySmall),
                    ),
                    Expanded(
                      child: Text(
                        text,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SpeakButton(text: text),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdjectiveCard(AdjectiveInflection adj, ThemeData theme) {
    final forms = <(String, String)>[
      if (adj.isGenderInvariable) ...[
        ('単数（男女共通）', adj.mascSg),
        ('複数（男女共通）', adj.mascPl),
      ] else ...[
        ('男性単数', adj.mascSg),
        if (adj.femSg != null) ('女性単数', adj.femSg!),
        ('男性複数', adj.mascPl),
        if (adj.femPl != null) ('女性複数', adj.femPl!),
      ],
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Chip(
              label: Text(adj.isGenderInvariable ? '単数・複数のみ変化' : '性・数で4通りに変化'),
            ),
            const SizedBox(height: 8),
            for (final (label, text) in forms)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 120,
                      child: Text(label, style: theme.textTheme.bodySmall),
                    ),
                    Expanded(
                      child: Text(
                        text,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SpeakButton(text: text),
                  ],
                ),
              ),
            const Divider(height: 20),
            Text(
              '名詞と合わせた例',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            for (final ex in adj.examples)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ex.spanish,
                              style: theme.textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                          Text('${ex.labelJa}：${ex.japanese}',
                              style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSimpleInflectionCard(
    SimpleInflectionTable table,
    ThemeData theme,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              table.titleJa,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            if (table.noteJa != null) ...[
              const SizedBox(height: 4),
              Text(table.noteJa!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            for (final e in table.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 132,
                      child: Text(e.labelJa, style: theme.textTheme.bodySmall),
                    ),
                    Expanded(
                      child: Text(
                        e.formEs,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SpeakButton(text: e.formEs),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildChoiceContent(
    BuildContext context,
    LearnSessionController c,
    LearnStep step,
    ThemeData theme,
  ) {
    final answered = c.lastAttemptCorrect != null;
    final correct = c.lastAttemptCorrect == true;
    final hasEsPrompt = step.kind == LearnStepKind.choiceEsToJa;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        step.promptMain,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (hasEsPrompt && step.speakText != null)
                      SpeakButton(text: step.speakText!),
                  ],
                ),
                if (step.promptSub != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    step.promptSub!,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < step.options.length; i++) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: _ChoiceOptionTile(
              key: Key('learnOption_$i'),
              text: step.options[i],
              selected: c.lastInput == step.options[i],
              isCorrectOption: answered &&
                  step.options[i].trim().toLowerCase() ==
                      step.correctAnswer.trim().toLowerCase(),
              answered: answered,
              onPressed: answered ? null : () => _submitChoice(step.options[i]),
            ),
          ),
        ],
        if (answered) ...[
          const SizedBox(height: 6),
          _buildFeedbackBanner(
            correct: correct,
            step: step,
            userInput: c.lastInput,
            accentDiffers: false,
            theme: theme,
          ),
        ],
      ],
    );
  }

  Widget _buildTypingContent(
    BuildContext context,
    LearnSessionController c,
    LearnStep step,
    ThemeData theme,
  ) {
    final answered = c.lastAttemptCorrect != null;
    final correct = c.lastAttemptCorrect == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Text(
              step.promptMain,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('learnTypingInput'),
                controller: _input,
                focusNode: _inputFocus,
                readOnly: answered,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                style: theme.textTheme.titleMedium,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  hintText: 'スペイン語で入力',
                ),
                onSubmitted: (_) {
                  if (!answered) {
                    _submitTyping();
                  } else {
                    _advance();
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            MicButton(onStart: _startVoice, enabled: !answered),
          ],
        ),
        const RecognitionStatusText(),
        if (!answered) ...[
          const SizedBox(height: 6),
          SpanishCharBar(
            controller: _input,
            focusNode: _inputFocus,
            compact: true,
          ),
        ],
        if (answered) ...[
          const SizedBox(height: 8),
          _buildFeedbackBanner(
            correct: correct,
            step: step,
            userInput: c.lastInput,
            accentDiffers: c.accentDiffers,
            theme: theme,
          ),
        ],
      ],
    );
  }

  Widget _buildFeedbackBanner({
    required bool correct,
    required LearnStep step,
    required String? userInput,
    required bool accentDiffers,
    required ThemeData theme,
  }) {
    final color = correct ? Colors.green.shade700 : Colors.red.shade700;
    final checkQ = step.checkQuestion;
    final grammarExplanations = (!correct || accentDiffers) && checkQ != null
        ? GrammarExplainer.analyze(
            question: checkQ,
            result: AnswerChecker.check(
              checkQ,
              userInput ?? '',
              nouns: widget.content.nouns,
            ),
            content: widget.content,
            itemJudgments: {
              for (final id in checkQ.targetItemIds) id: correct,
            },
          )
        : const <GrammarExplanation>[];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                correct ? Icons.check_circle : Icons.cancel,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  correct ? '正解！' : '不正解（あとでもう一度出題します）',
                  key: const Key('learnFeedbackText'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (step.speakText != null)
                SpeakButton(text: step.speakText!, iconSize: 20),
            ],
          ),
          if (accentDiffers)
            Text(
              'アクセント記号（á, é, ñ など）に注意しましょう',
              style: theme.textTheme.bodySmall,
            ),
          if (!correct && userInput != null && userInput.isNotEmpty)
            Text(
              '回答：$userInput',
              style: theme.textTheme.bodySmall?.copyWith(
                color: Colors.red.shade800,
              ),
            ),
          Text(
            '正解：${step.correctAnswer}',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (step.explanationJa.isNotEmpty)
            Text(step.explanationJa, style: theme.textTheme.bodySmall),
          for (final exp in grammarExplanations)
            GrammarExplanationCard(explanation: exp, compact: true),
        ],
      ),
    );
  }

  Widget _buildBottomAction(LearnSessionController c, ThemeData theme) {
    final step = c.currentStep;
    if (step == null) return const SizedBox.shrink();
    final scheme = theme.colorScheme;
    final showCheckTyping = step.isTyping && c.lastAttemptCorrect == null;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KnownExcludeActionRow(
                knownKey: const Key('learnMarkKnownButton'),
                excludeKey: const Key('learnExcludeButton'),
                knownLabel: '覚えてる',
                excludeLabel: '出題しない',
                onKnown: c.isBusy
                    ? null
                    : () => _skipCurrentWord(
                          action: (ctrl) => ctrl.markCurrentKnown(),
                          successMessage: (w) => '「$w」を段階15（90日間隔）にしました',
                        ),
                onExclude: c.isBusy
                    ? null
                    : () => _skipCurrentWord(
                          action: (ctrl) => ctrl.excludeCurrentItem(),
                          successMessage: (w) => '「$w」を出題しないようにしました',
                        ),
                minHeight: 48,
              ),
              if (showCheckTyping) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    key: const Key('learnCheckTypingButton'),
                    onPressed: _submitTyping,
                    child: const SingleLineButtonText(
                      '解答を確認',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                ),
              ] else if (c.canAdvance) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    key: const Key('learnNextButton'),
                    onPressed: c.isBusy ? null : _advance,
                    child: const SingleLineButtonText(
                      '次へ進む',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompletionScreen(
    BuildContext context,
    LearnSessionController c,
    ThemeData theme,
  ) {
    final moreNew = LearnSessionBuilder.selectNewWords(
      content: widget.content,
      progress: widget.progressService.progress,
    );
    final completed = c.completedItems;
    final known = c.markedKnownItems;
    final excluded = c.excludedItems;
    final totalHandled = completed.length + known.length + excluded.length;

    final String heading;
    if (totalHandled == 0) {
      heading = '現在学習できる新規単語はありません';
    } else if (completed.isNotEmpty) {
      heading = '${completed.length}単語の学習を完了しました！';
    } else {
      heading = '今回の学習セッションを完了しました！';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('学習完了'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  children: [
                    Card(
                      key: const Key('learnCompletedCard'),
                      color: theme.colorScheme.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              heading,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                            if (completed.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                '定着モードの「初回復習待ち」に登録されました。定着モードの初回回答からSRS（15段階）が始まります。',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                            ] else if (totalHandled > 0) ...[
                              const SizedBox(height: 6),
                              Text(
                                '選択した設定（覚えてる・出題しない）を保存しました。',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final item in completed)
                      ListTile(
                        leading: const Icon(Icons.check_circle_outline),
                        title: Text(
                          item.word,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text('${item.meaningJa}（初回復習待ち）'),
                        trailing: SpeakButton(text: item.word),
                      ),
                    for (final item in known)
                      ListTile(
                        leading: const Icon(Icons.verified_outlined),
                        title: Text(
                          item.word,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text('${item.meaningJa}（覚えてる：段階15・90日間隔）'),
                        trailing: SpeakButton(text: item.word),
                      ),
                    for (final item in excluded)
                      ListTile(
                        leading: const Icon(Icons.block),
                        title: Text(
                          item.word,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text('${item.meaningJa}（出題しない）'),
                        trailing: SpeakButton(text: item.word),
                      ),
                  ],
                ),
              ),
              if (moreNew.isNotEmpty) ...[
                SizedBox(
                  height: 50,
                  child: FilledButton(
                    key: const Key('learnContinueNextButton'),
                    onPressed: _initController,
                    child: SingleLineButtonText(
                      moreNew.length >= LearnSessionBuilder.wordsPerSession
                          ? '続けて次の5単語を学習する'
                          : '続けて残り${moreNew.length}単語を学習する',
                      style: const TextStyle(fontSize: 16.5),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: 50,
                child: OutlinedButton(
                  key: const Key('learnBackToHomeButton'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const SingleLineButtonText(
                    'ホームに戻る',
                    style: TextStyle(fontSize: 16.5),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _posLabel(String type) => switch (type) {
        'noun' => '名詞',
        'verb' => '動詞',
        'adjective' => '形容詞',
        'adverb' => '副詞',
        'preposition' => '前置詞',
        'conjunction' => '接続詞',
        'pronoun' => '代名詞',
        'determiner' => '決定詞・冠詞',
        'greeting' => '挨拶・会話表現',
        'question' => '疑問詞',
        'phrase' => '熟語・フレーズ',
        _ => '語彙',
      };
}

class _HighlightedVerbForm extends StatelessWidget {
  const _HighlightedVerbForm({required this.row});

  final VerbConjugationRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.bold,
    );
    final endingColor = row.isIrregular
        ? Colors.deepOrange.shade700
        : theme.colorScheme.primary;
    final stemColor = row.isIrregular
        ? Colors.deepOrange.shade800
        : theme.colorScheme.onSurface;

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (row.reflexivePronoun != null)
            TextSpan(
              text: '${row.reflexivePronoun} ',
              style: TextStyle(color: theme.colorScheme.secondary),
            ),
          TextSpan(
            text: row.stem,
            style: TextStyle(color: stemColor),
          ),
          TextSpan(
            text: row.ending,
            style: TextStyle(
              color: endingColor,
              decoration: TextDecoration.underline,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChoiceOptionTile extends StatelessWidget {
  const _ChoiceOptionTile({
    super.key,
    required this.text,
    required this.selected,
    required this.isCorrectOption,
    required this.answered,
    required this.onPressed,
  });

  final String text;
  final bool selected;
  final bool isCorrectOption;
  final bool answered;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Color? bg;
    Color? border;
    if (answered) {
      if (isCorrectOption) {
        bg = Colors.green.shade50;
        border = Colors.green.shade600;
      } else if (selected) {
        bg = Colors.red.shade50;
        border = Colors.red.shade600;
      }
    }
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        backgroundColor: bg,
        side: border != null ? BorderSide(color: border, width: 1.5) : null,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
      onPressed: onPressed,
      child: text.length > 14
          ? Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: isCorrectOption ? FontWeight.bold : FontWeight.w500,
              ),
            )
          : SingleLineButtonText(
              text,
              alignment: Alignment.centerLeft,
              textAlign: TextAlign.left,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: isCorrectOption ? FontWeight.bold : FontWeight.w500,
              ),
            ),
    );
  }
}
