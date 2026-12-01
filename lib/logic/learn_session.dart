import 'dart:math';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../models/learn_session_progress.dart';
import '../models/learning_item.dart';
import '../models/morphology.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'choice_question_builder.dart';
import 'distractor_generator.dart';
import 'morphology_engine.dart';
import 'progress_service.dart';

/// 学習モード内の1ステップの種類。
enum LearnStepKind {
  /// STEP 1: 意味・発音・つづり・品詞の基本カード
  introCard,

  /// STEP 2: スペイン語 → 日本語（4択）
  choiceEsToJa,

  /// STEP 3: 日本語 → スペイン語（4択）
  choiceJaToEs,

  /// STEP 4: 例文・使い方・活用表の確認カード
  usageCard,

  /// STEP 5: 例文の穴埋め・活用・冠詞確認（選択式）
  practiceChoice,

  /// STEP 5b: 活用形・変化形の入力確認（入力式）
  practiceTyping,

  /// STEP 6: 最終入力確認（基本形の日本語→スペイン語入力・必須）
  finalTyping,
}

/// 学習モード 1 ステップのデータ。
class LearnStep {
  const LearnStep({
    required this.kind,
    required this.titleJa,
    required this.instructionJa,
    required this.promptMain,
    this.promptSub,
    required this.correctAnswer,
    required this.explanationJa,
    this.options = const [],
    this.speakText,
    this.checkQuestion,
    this.paradigm,
    this.nounInflection,
    this.adjectiveInflection,
    this.simpleInflection,
    this.exampleSentences = const [],
  });

  final LearnStepKind kind;
  final String titleJa;
  final String instructionJa;
  final String promptMain;
  final String? promptSub;
  final String correctAnswer;
  final String explanationJa;

  /// 選択式ステップ用の選択肢一覧
  final List<String> options;

  /// カードや正解後に読み上げるスペイン語テキスト
  final String? speakText;

  /// 入力式判定に使う [Question]（[AnswerChecker.check] 再利用用）
  final Question? checkQuestion;

  // カード表示用メタ情報
  final VerbParadigm? paradigm;
  final NounInflection? nounInflection;
  final AdjectiveInflection? adjectiveInflection;
  final SimpleInflectionTable? simpleInflection;
  final List<({String spanish, String japanese})> exampleSentences;

  LearnStep copyWith({List<String>? options}) {
    return LearnStep(
      kind: kind,
      titleJa: titleJa,
      instructionJa: instructionJa,
      promptMain: promptMain,
      promptSub: promptSub,
      correctAnswer: correctAnswer,
      explanationJa: explanationJa,
      options:
          options != null ? List<String>.unmodifiable(options) : this.options,
      speakText: speakText,
      checkQuestion: checkQuestion,
      paradigm: paradigm,
      nounInflection: nounInflection,
      adjectiveInflection: adjectiveInflection,
      simpleInflection: simpleInflection,
      exampleSentences: exampleSentences,
    );
  }

  bool get isCard =>
      kind == LearnStepKind.introCard || kind == LearnStepKind.usageCard;

  bool get isTyping =>
      kind == LearnStepKind.practiceTyping || kind == LearnStepKind.finalTyping;

  bool get isChoice =>
      kind == LearnStepKind.choiceEsToJa ||
      kind == LearnStepKind.choiceJaToEs ||
      kind == LearnStepKind.practiceChoice;
}

/// 学習モードの単語選定・ステップ組み立てロジック。
class LearnSessionBuilder {
  LearnSessionBuilder._();

  /// 1回の学習セッションで学ぶ新規単語数の上限
  static const int wordsPerSession = 5;

  /// 現在の解放済みレベル内で学習可能な未学習単語を最大 5 語（未満なら残りすべて）選ぶ。
  /// すでに学習完了・SRS開始済み・学習途中の重複・「出題しない」単語は除外する。
  static List<LearningItem> selectNewWords({
    required ContentRepository content,
    required Progress progress,
    int? level,
  }) {
    final unlocked = level ?? progress.unlockedLevel;
    final candidates = content.items.where((item) {
      if (progress.isExcluded(item.itemId)) return false;
      if (progress.stateFor(item.itemId).learned) return false;
      if (item.difficultyLevel > unlocked) return false;
      return true;
    }).toList();

    // 現在の単語難易度順に並べ、低いレベルの基本単語から順に 5 語を選ぶ
    candidates.sort(
      (a, b) => a.difficultyLevel.compareTo(b.difficultyLevel),
    );
    return candidates.take(wordsPerSession).toList();
  }

  /// 1 単語分の学習ステップ一覧（基本 STEP 1〜6、品詞に応じて STEP 4/5 を最適化）を組み立てる。
  static List<LearnStep> buildStepsForItem({
    required LearningItem item,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final steps = <LearnStep>[];
    final word = item.word.trim();
    final baseQuestion = WordQuestionGenerator.generate(item);
    final paradigm = MorphologyEngine.verbParadigmFor(item);
    final nounInf = MorphologyEngine.nounInflectionFor(item);
    final adjInf = MorphologyEngine.adjectiveInflectionFor(item);
    final simpleInf = MorphologyEngine.simpleInflectionFor(item);
    final sampleSentences = _sampleSentencesFor(content, item);

    // STEP 1: 基本情報の確認カード
    final cardSpeak = nounInf != null && !nounInf.isAlwaysPlural
        ? '${nounInf.defArticleSg} $word'
        : word;
    steps.add(LearnStep(
      kind: LearnStepKind.introCard,
      titleJa: 'STEP 1：基本情報',
      instructionJa: 'まずは意味・発音・つづりを覚えましょう。',
      promptMain: word,
      promptSub: item.meaningJa,
      correctAnswer: word,
      explanationJa: '${item.word} = ${item.meaningJa}',
      speakText: cardSpeak,
      nounInflection: nounInf,
      exampleSentences: sampleSentences,
    ));

    // STEP 2: スペイン語 → 日本語（4択）
    final esToJaOptions = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: item.quizMeaningJa,
      esToJa: true,
      content: content,
      progress: progress,
      random: random,
    );
    steps.add(LearnStep(
      kind: LearnStepKind.choiceEsToJa,
      titleJa: 'STEP 2：意味の確認',
      instructionJa: '次のスペイン語の意味として正しいものを選んでください。',
      promptMain: nounInf != null && !nounInf.isAlwaysPlural
          ? '${nounInf.defArticleSg} $word'
          : word,
      correctAnswer: item.quizMeaningJa,
      explanationJa: '$word = ${item.meaningJa}',
      options: esToJaOptions,
      speakText: cardSpeak,
    ));

    // STEP 3: 日本語 → スペイン語（4択）
    final jaToEsOptions = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: word,
      esToJa: false,
      content: content,
      progress: progress,
      random: random,
    );
    steps.add(LearnStep(
      kind: LearnStepKind.choiceJaToEs,
      titleJa: 'STEP 3：スペイン語の確認',
      instructionJa: '次の日本語にあてはまるスペイン語を選んでください。',
      promptMain: item.quizMeaningJa,
      correctAnswer: word,
      explanationJa: '${item.meaningJa} = $word',
      options: jaToEsOptions,
      speakText: cardSpeak,
    ));

    // STEP 4 & STEP 5: 品詞に応じた使い方・活用形・変化形の学習と確認
    if (paradigm != null) {
      steps.add(LearnStep(
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：活用形と使い方',
        instructionJa: '主語による活用の変化と例文を確認しましょう。',
        promptMain: paradigm.infinitive,
        promptSub: '${paradigm.kind.labelJa}　${paradigm.explanationJa}',
        correctAnswer: paradigm.infinitive,
        explanationJa: paradigm.explanationJa,
        speakText: paradigm.infinitive,
        paradigm: paradigm,
        exampleSentences: sampleSentences,
      ));

      final formQs = MorphologyEngine.retentionFormQuestionsFor(
        item,
        typingOnly: false,
      );
      if (paradigm.kind.hasFiveSubjects) {
        // 5主語すべてを確認する（yo選択, tú選択, él逆方向選択, nosotros入力, ellos選択）
        final byKey = {for (final q in formQs) q.formKey: q};
        final yoQ = byKey['conj_yo']!;
        final tuQ = byKey['conj_tu']!;
        final elRevQ = byKey['conj_rev_el']!;
        final nosQ = byKey['conj_nos']!;
        final ellosQ = byKey['conj_ellos']!;

        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5-1：活用の確認（yo）',
          fq: yoQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5-2：活用の確認（tú）',
          fq: tuQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5-3：逆方向の確認（él / ella / usted）',
          fq: elRevQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(LearnStep(
          kind: LearnStepKind.practiceTyping,
          titleJa: 'STEP 5-4：活用の入力確認（nosotros）',
          instructionJa: '空欄に入る正しい活用形を入力してください。',
          promptMain: nosQ.question.promptJa,
          correctAnswer: nosQ.question.answerEs,
          explanationJa: nosQ.question.explanationJa,
          speakText:
              '${VerbSubject.nosotros.promptSubjectEs} ${nosQ.question.answerEs}',
          checkQuestion: nosQ.question,
        ));
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5-5：活用の確認（ellos / ellas / ustedes）',
          fq: ellosQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
      } else if (paradigm.kind == VerbConjugationKind.gustarType) {
        final q3sg = formQs.firstWhere((q) => q.formKey == 'conj_3sg');
        final q3pl = formQs.firstWhere((q) => q.formKey == 'conj_3pl');
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5-1：単数対象の形',
          fq: q3sg,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(LearnStep(
          kind: LearnStepKind.practiceTyping,
          titleJa: 'STEP 5-2：複数対象の入力確認',
          instructionJa: '対象が複数のときの正しい形を入力してください。',
          promptMain: q3pl.question.promptJa,
          correctAnswer: q3pl.question.answerEs,
          explanationJa: q3pl.question.explanationJa,
          speakText: paradigm.specialForms[1].exampleEs,
          checkQuestion: q3pl.question,
        ));
      } else {
        // haber (hay)
        final qHay = formQs.first;
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5：存在を表す hay の確認',
          fq: qHay,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
      }
    } else if (nounInf != null) {
      steps.add(LearnStep(
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：性別・冠詞・複数形',
        instructionJa: '名詞の性と冠詞、単数・複数の形を確認しましょう。',
        promptMain: cardSpeak,
        promptSub: nounInf.noteJa ?? '${nounInf.gender.label}です。冠詞とセットで覚えましょう。',
        correctAnswer: word,
        explanationJa: '${nounInf.defArticleSg} $word = ${item.meaningJa}',
        speakText: cardSpeak,
        nounInflection: nounInf,
        exampleSentences: sampleSentences,
      ));

      if (!nounInf.isAlwaysPlural) {
        final articleOpts = ['el', 'la', 'los', 'las']..shuffle(random);
        steps.add(LearnStep(
          kind: LearnStepKind.practiceChoice,
          titleJa: 'STEP 5-1：冠詞の確認',
          instructionJa: '単数形の定冠詞として正しいものを選んでください。',
          promptMain: '＿＿＿＿ ${nounInf.singular}',
          promptSub: '${item.quizMeaningJa}（単数・定冠詞）',
          correctAnswer: nounInf.defArticleSg,
          explanationJa:
              '「${nounInf.singular}」は${nounInf.gender.label}のため、単数定冠詞は「${nounInf.defArticleSg}」です。',
          options: List.unmodifiable(articleOpts),
          speakText: '${nounInf.defArticleSg} ${nounInf.singular}',
        ));
      }
      if (nounInf.plural != null) {
        final pl = nounInf.plural!;
        final targetPl = '${nounInf.defArticlePl} $pl';
        final wrongArt = nounInf.defArticlePl == 'los' ? 'las $pl' : 'los $pl';
        final plOptions = <String>{
          targetPl,
          wrongArt,
          if (!nounInf.isAlwaysPlural)
            '${nounInf.defArticleSg} ${nounInf.singular}',
          '${nounInf.indefArticlePl} $pl',
        }.toList()
          ..shuffle(random);
        steps.add(LearnStep(
          kind: LearnStepKind.practiceChoice,
          titleJa: 'STEP 5${nounInf.isAlwaysPlural ? '' : '-2'}：複数形の確認',
          instructionJa: '定冠詞つきの複数形として正しいものを選んでください。',
          promptMain: '${item.quizMeaningJa}（定冠詞つき・複数）',
          correctAnswer: targetPl,
          explanationJa:
              '複数形は「$targetPl」です（不定冠詞複数：${nounInf.indefArticlePl} $pl）。',
          options: List.unmodifiable(plOptions),
          speakText: targetPl,
        ));
      }
    } else if (adjInf != null) {
      steps.add(LearnStep(
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：性・数による変化',
        instructionJa: '修飾する名詞の性別と数による変化を確認しましょう。',
        promptMain: adjInf.mascSg,
        promptSub: adjInf.isGenderInvariable
            ? '男女同形で、単数（${adjInf.mascSg}）と複数（${adjInf.mascPl}）のみ変化します。'
            : '名詞の性別と単数・複数に合わせて4通りに変化します。',
        correctAnswer: adjInf.mascSg,
        explanationJa: adjInf.mascSg,
        speakText: adjInf.mascSg,
        adjectiveInflection: adjInf,
        exampleSentences: sampleSentences,
      ));

      final formQs = MorphologyEngine.retentionFormQuestionsFor(item);
      if (formQs.isNotEmpty) {
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5：変化形の確認',
          fq: formQs.first,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
      }
    } else if (simpleInf != null) {
      steps.add(LearnStep(
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：語形変化と使い方',
        instructionJa: '後ろの名詞や対象による変化を確認しましょう。',
        promptMain: word,
        promptSub: simpleInf.noteJa,
        correctAnswer: word,
        explanationJa: simpleInf.noteJa ?? word,
        speakText: word,
        simpleInflection: simpleInf,
        exampleSentences: sampleSentences,
      ));
      final formQs = MorphologyEngine.retentionFormQuestionsFor(item);
      if (formQs.isNotEmpty) {
        steps.add(_choiceStepFromFormQ(
          stepTitle: 'STEP 5：使い分けの確認',
          fq: formQs.first,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
      }
    } else {
      // 不変化語・前置詞・熟語・接続詞・挨拶など
      steps.add(LearnStep(
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：使い方の確認',
        instructionJa: '実際の文の中でどう使われるかを確認しましょう。',
        promptMain: word,
        promptSub: sampleSentences.isEmpty ? '${item.typeLabelJa}の表現です。' : null,
        correctAnswer: word,
        explanationJa: '$word = ${item.meaningJa}',
        speakText:
            sampleSentences.isNotEmpty ? sampleSentences.first.spanish : word,
        exampleSentences: sampleSentences,
      ));

      final cloze = _buildClozeStep(
        item: item,
        content: content,
        progress: progress,
        random: random,
      );
      if (cloze != null) {
        steps.add(cloze);
      }
    }

    // STEP 6: 最後の入力式問題（すべての単語で必須・省略しない）
    steps.add(LearnStep(
      kind: LearnStepKind.finalTyping,
      titleJa: 'STEP 6：つづりの確認（入力必須）',
      instructionJa: item.type == 'verb'
          ? '次の意味の動詞の原形を入力してください。'
          : (nounInf != null
              ? '次の意味のスペイン語を入力してください（冠詞つきでも正解）。'
              : '次の意味のスペイン語を入力してください。'),
      promptMain: item.quizMeaningJa,
      correctAnswer: word,
      explanationJa: baseQuestion.explanationJa,
      speakText: cardSpeak,
      checkQuestion: baseQuestion,
    ));

    return List.unmodifiable(steps);
  }

  static LearnStep _choiceStepFromFormQ({
    required String stepTitle,
    required GeneratedFormQuestion fq,
    required LearningItem item,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final esToJa = fq.isReverseEsToJa;
    final promptText = esToJa ? fq.question.answerEs : fq.question.promptJa;
    final correctText = esToJa ? fq.question.promptJa : fq.question.answerEs;
    final options = DistractorGenerator.generateFormOptions(
      target: item,
      correctText: correctText,
      preferredSameWordForms: fq.customDistractors ?? const [],
      content: content,
      progress: progress,
      random: random,
      reverseEsToJa: esToJa,
    );
    return LearnStep(
      kind: LearnStepKind.practiceChoice,
      titleJa: stepTitle,
      instructionJa:
          esToJa ? '次の活用形に対応する正しい意味を選んでください。' : '空欄または条件に合う正しい形を選んでください。',
      promptMain: promptText,
      correctAnswer: correctText,
      explanationJa: fq.question.explanationJa,
      options: options,
      speakText: fq.question.answerEs,
    );
  }

  /// 対象単語を含む登録例文から、対象単語だけを空欄にした補助穴埋め問題を作る。
  /// - 定着段階5以上の条件は適用しない。
  /// - 対象単語以外の単語（未学習でも）はヒントとしてそのまま表示し、回答させない。
  /// - 他の単語の記憶状態を変動させない。
  static LearnStep? _buildClozeStep({
    required LearningItem item,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final sentences = content
        .questionsFor(item.itemId)
        .where((q) => q.questionType == QuestionType.sentence)
        .toList();
    if (sentences.isEmpty) {
      return null;
    }

    for (final q in sentences) {
      final forms = q.targetWordForms[item.itemId] ?? const <String>[];
      String? blanked;
      String? matchedForm;
      for (final form in forms) {
        final candidate = _blankWholeForm(q.answerEs, form);
        if (candidate != null) {
          blanked = candidate;
          matchedForm = form;
          break;
        }
      }
      if (blanked == null || matchedForm == null) {
        continue;
      }
      final distractors = DistractorGenerator.generateWordOptions(
        target: item,
        correctText: matchedForm,
        esToJa: false,
        content: content,
        progress: progress,
        random: random,
      );
      return LearnStep(
        kind: LearnStepKind.practiceChoice,
        titleJa: 'STEP 5：例文の穴埋め',
        instructionJa: '文の意味に合うように空欄に入る語を選んでください。',
        promptMain: q.promptJa,
        promptSub: blanked,
        correctAnswer: matchedForm,
        explanationJa: '${q.answerEs}\n${q.promptJa}',
        options: distractors,
        speakText: q.answerEs,
      );
    }
    return null;
  }

  static String? _blankWholeForm(String sentence, String form) {
    final escaped = RegExp.escape(form.trim());
    final re = RegExp(
      '(?<![\\p{L}\\p{N}])$escaped(?![\\p{L}\\p{N}])',
      caseSensitive: false,
      unicode: true,
    );
    if (!re.hasMatch(sentence)) {
      return null;
    }
    return sentence.replaceAll(re, '＿＿＿＿');
  }

  static List<({String spanish, String japanese})> _sampleSentencesFor(
    ContentRepository content,
    LearningItem item,
  ) {
    final sentences = content
        .questionsFor(item.itemId)
        .where((q) => q.questionType == QuestionType.sentence)
        .take(2)
        .toList();
    return [
      for (final q in sentences) (spanish: q.answerEs, japanese: q.promptJa),
    ];
  }
}

/// 学習モードの進行・回答検証・途中経過の保存を管理するコントローラー。
class LearnSessionController {
  LearnSessionController._({
    required this.content,
    required this.progressService,
    required this.random,
    required LearnSessionProgress sessionProgress,
    required List<List<LearnStep>> stepsByWord,
  })  : _sessionProgress = sessionProgress,
        _stepsByWord = stepsByWord;

  final ContentRepository content;
  final ProgressService progressService;
  final Random random;

  LearnSessionProgress _sessionProgress;
  final List<List<LearnStep>> _stepsByWord;

  bool _busy = false;
  bool _stepPassed = false;
  bool? _lastAttemptCorrect;
  String? _lastInput;
  bool _accentDiffers = false;
  bool _finished = false;
  final List<String> _markedKnownIds = [];
  final List<String> _excludedIds = [];

  /// 新規セッション開始、または既存の途中セッションからの復元。
  /// 保存済み途中状態がない場合は新規5語（未満なら残り全部）を選び、即座に保存する。
  static Future<LearnSessionController> startOrResume({
    required ContentRepository content,
    required ProgressService progressService,
    required Random random,
  }) async {
    final progress = progressService.progress;
    final existing = progress.activeLearnSession;
    List<LearningItem> selectedItems = [];
    var initialWordIndex = 0;
    var initialStepIndex = 0;
    var completedIds = <String>[];

    if (existing != null && !existing.isComplete) {
      final recoveredItems = <LearningItem>[];
      final keptCompleted = <String>[];
      var resolvedCurrent = false;

      for (var i = 0; i < existing.itemIds.length; i++) {
        final id = existing.itemIds[i];
        final it = content.itemById(id);
        if (it == null) continue;
        final isCompleted = existing.completedItemIds.contains(id);
        // 単語一覧などで既に「覚えてる（学習済み）」「出題しない」に変更された未完了単語は除外する
        if (!isCompleted &&
            (progress.isExcluded(id) || progress.stateFor(id).learned)) {
          continue;
        }
        final mappedIndex = recoveredItems.length;
        recoveredItems.add(it);
        if (isCompleted) {
          keptCompleted.add(id);
        } else if (!resolvedCurrent && i >= existing.currentWordIndex) {
          initialWordIndex = mappedIndex;
          initialStepIndex =
              i == existing.currentWordIndex ? existing.currentStepIndex : 0;
          resolvedCurrent = true;
        }
      }
      if (resolvedCurrent && initialWordIndex < recoveredItems.length) {
        selectedItems = recoveredItems;
        completedIds = keptCompleted;
      }
    }

    if (selectedItems.isEmpty) {
      selectedItems = LearnSessionBuilder.selectNewWords(
        content: content,
        progress: progress,
      );
    }

    final stepsByWord = [
      for (final item in selectedItems)
        List<LearnStep>.of(
          LearnSessionBuilder.buildStepsForItem(
            item: item,
            content: content,
            progress: progress,
            random: random,
          ),
        ),
    ];

    if (selectedItems.isNotEmpty && initialWordIndex < stepsByWord.length) {
      final maxStep = stepsByWord[initialWordIndex].length - 1;
      initialStepIndex = initialStepIndex.clamp(0, maxStep);
    }

    final initialProgress = LearnSessionProgress(
      itemIds: [for (final it in selectedItems) it.itemId],
      currentWordIndex: initialWordIndex,
      currentStepIndex: initialStepIndex,
      completedItemIds: completedIds,
    );

    final finished = selectedItems.isEmpty;
    if (!finished) {
      await progressService.saveLearnSession(initialProgress);
    } else if (existing != null) {
      await progressService.saveLearnSession(null);
    }

    final controller = LearnSessionController._(
      content: content,
      progressService: progressService,
      random: random,
      sessionProgress: initialProgress,
      stepsByWord: stepsByWord,
    ).._finished = finished;

    return controller;
  }

  LearnSessionProgress get sessionProgress => _sessionProgress;

  bool get isBusy => _busy;

  bool get isFinished => _finished;

  int get totalWords => _sessionProgress.itemIds.length;

  int get currentWordIndex => _sessionProgress.currentWordIndex;

  int get currentStepIndex => _sessionProgress.currentStepIndex;

  int get totalStepsInCurrentWord =>
      _stepsByWord.isEmpty || currentWordIndex >= _stepsByWord.length
          ? 0
          : _stepsByWord[currentWordIndex].length;

  LearningItem? get currentItem {
    final id = _sessionProgress.currentItemId;
    return id == null ? null : content.itemById(id);
  }

  LearnStep? get currentStep {
    if (_finished ||
        currentWordIndex >= _stepsByWord.length ||
        currentStepIndex >= _stepsByWord[currentWordIndex].length) {
      return null;
    }
    return _stepsByWord[currentWordIndex][currentStepIndex];
  }

  List<LearningItem> get allItems => [
        for (final id in _sessionProgress.itemIds)
          if (content.itemById(id) != null) content.itemById(id)!,
      ];

  /// 通常ステップを最後まで完了し「初回復習待ち」になった単語一覧
  List<LearningItem> get completedItems => [
        for (final id in _sessionProgress.completedItemIds)
          if (content.itemById(id) != null) content.itemById(id)!,
      ];

  /// 学習中に「覚えてる（段階15・90日）」へ登録した単語一覧
  List<LearningItem> get markedKnownItems => [
        for (final id in _markedKnownIds)
          if (content.itemById(id) != null) content.itemById(id)!,
      ];

  /// 学習中に「出題しない」へ除外した単語一覧
  List<LearningItem> get excludedItems => [
        for (final id in _excludedIds)
          if (content.itemById(id) != null) content.itemById(id)!,
      ];

  /// 現在の単語を「覚えてる（段階15・90日）」に登録してスキップし、次の単語へ進む。
  Future<bool> markCurrentKnown() => _skipCurrentWord(
        save: progressService.markKnown,
        targetList: _markedKnownIds,
      );

  /// 現在の単語を「出題しない」に除外してスキップし、次の単語へ進む。
  Future<bool> excludeCurrentItem() => _skipCurrentWord(
        save: (id) => progressService.setExcluded(id, true),
        targetList: _excludedIds,
      );

  Future<bool> _skipCurrentWord({
    required Future<bool> Function(String itemId) save,
    required List<String> targetList,
  }) async {
    final item = currentItem;
    if (item == null || _busy || _finished) return false;
    _busy = true;
    try {
      final saved = await save(item.itemId);
      if (!saved) return false;
      targetList.add(item.itemId);
      _removeCurrentWordAndAdvance(item.itemId);
      return true;
    } finally {
      _busy = false;
    }
  }

  void _removeCurrentWordAndAdvance(String itemId) {
    final idx = currentWordIndex;
    if (idx >= 0 && idx < _stepsByWord.length) {
      _stepsByWord.removeAt(idx);
    }
    final nextSession = _sessionProgress.withoutItem(itemId);
    if (nextSession == null) {
      _sessionProgress = _sessionProgress.copyWith(
        itemIds: [
          for (final id in _sessionProgress.itemIds)
            if (id != itemId) id,
        ],
        currentWordIndex: 0,
        currentStepIndex: 0,
        completedItemIds: [
          for (final id in _sessionProgress.completedItemIds)
            if (id != itemId) id,
        ],
      );
      _finished = true;
    } else {
      _sessionProgress = nextSession;
    }
    _resetStepState();
  }

  void _resetStepState() {
    _stepPassed = false;
    _lastAttemptCorrect = null;
    _lastInput = null;
    _accentDiffers = false;
  }

  /// 現在のステップを通過済みで「次へ」進めるか（学習カードは常に通過可能）
  bool get canAdvance {
    final step = currentStep;
    if (step == null || _busy) return false;
    return step.isCard || _stepPassed;
  }

  bool? get lastAttemptCorrect => _lastAttemptCorrect;

  String? get lastInput => _lastInput;

  bool get accentDiffers => _accentDiffers;

  /// 選択式の回答を判定する（誤答しても何度でもやり直せる）。
  bool submitChoice(String option) {
    final step = currentStep;
    if (step == null || !step.isChoice || _busy || _stepPassed) {
      return false;
    }
    final ok = _matchesChoice(option, step.correctAnswer);
    _lastInput = option;
    _lastAttemptCorrect = ok;
    _accentDiffers = false;
    if (ok) {
      _stepPassed = true;
    }
    return ok;
  }

  /// 入力式の回答を判定する（誤答しても正解するまで再入力できる）。
  bool submitTyping(String input) {
    final step = currentStep;
    if (step == null || !step.isTyping || _busy || _stepPassed) {
      return false;
    }
    final q = step.checkQuestion;
    final bool ok;
    var accent = false;
    if (q != null) {
      final res = AnswerChecker.check(q, input, nouns: content.nouns);
      ok = res.exactMatch || (res.allItemsCorrect && res.genderErrors.isEmpty);
      accent = res.accentDiffers;
    } else {
      ok = _matchesTypingFallback(input, step.correctAnswer);
    }
    _lastInput = input.trim();
    _lastAttemptCorrect = ok;
    _accentDiffers = accent;
    if (ok) {
      _stepPassed = true;
    }
    return ok;
  }

  /// 再回答のためフィードバックをリセットする（不正解時）。
  /// 選択式ステップでは選択肢の順序も直前と正解位置が重ならないように再シャッフルする。
  void retryCurrentStep() {
    if (_busy || _stepPassed) return;
    final step = currentStep;
    if (step != null && step.isChoice && step.options.length >= 2) {
      final prevCorrectIdx = step.options.indexWhere(
        (o) => _matchesChoice(o, step.correctAnswer),
      );
      final reshuffled = ChoicePositionHistory.shuffleOptionsAvoidingIndex(
        options: step.options,
        isCorrect: (o) => _matchesChoice(o, step.correctAnswer),
        random: random,
        avoidCorrectIndex: prevCorrectIdx >= 0 ? prevCorrectIdx : null,
      );
      _stepsByWord[currentWordIndex][currentStepIndex] = step.copyWith(
        options: reshuffled,
      );
    }
    _lastAttemptCorrect = null;
    _lastInput = null;
    _accentDiffers = false;
  }

  /// 次のステップ（または次の単語）へ進み、進捗を即時保存する。
  /// 単語の最終ステップ完了時は、その単語を「初回復習待ち」に登録する（SRSはまだ開始しない）。
  Future<bool> advance() async {
    if (!canAdvance || _busy || _finished) {
      return false;
    }
    _busy = true;
    try {
      final wordSteps = _stepsByWord[currentWordIndex];
      final item = currentItem!;
      if (currentStepIndex + 1 < wordSteps.length) {
        final nextProgress = _sessionProgress.copyWith(
          currentStepIndex: currentStepIndex + 1,
        );
        final saved = await progressService.saveLearnSession(nextProgress);
        if (!saved) return false;
        _sessionProgress = nextProgress;
      } else {
        // この単語の全ステップ（最終入力式含む）完了
        final nextCompleted = [
          ..._sessionProgress.completedItemIds,
          if (!_sessionProgress.completedItemIds.contains(item.itemId))
            item.itemId,
        ];
        final isLastWord = currentWordIndex + 1 >= totalWords;
        final nextSession = isLastWord
            ? null
            : _sessionProgress.copyWith(
                currentWordIndex: currentWordIndex + 1,
                currentStepIndex: 0,
                completedItemIds: nextCompleted,
              );
        final saved = await progressService.completeLearnWord(
          item.itemId,
          nextSession: nextSession,
        );
        if (!saved) return false;
        if (isLastWord) {
          _sessionProgress = _sessionProgress.copyWith(
            currentWordIndex: totalWords,
            currentStepIndex: 0,
            completedItemIds: nextCompleted,
          );
          _finished = true;
        } else {
          _sessionProgress = nextSession!;
        }
      }
      _resetStepState();
      return true;
    } finally {
      _busy = false;
    }
  }

  static bool _matchesChoice(String selected, String correct) {
    final s = selected.trim();
    final c = correct.trim();
    if (s == c) return true;
    final ta = AnswerChecker.tokenize(s, foldAccents: false);
    final tb = AnswerChecker.tokenize(c, foldAccents: false);
    if (ta.isEmpty || ta.length != tb.length) return false;
    for (var i = 0; i < ta.length; i++) {
      if (ta[i] != tb[i]) return false;
    }
    return true;
  }

  static bool _matchesTypingFallback(String input, String correct) {
    final ta = AnswerChecker.tokenize(input, foldAccents: true);
    final tb = AnswerChecker.tokenize(correct, foldAccents: true);
    if (ta.isEmpty || ta.length != tb.length) return false;
    for (var i = 0; i < ta.length; i++) {
      if (ta[i] != tb[i]) return false;
    }
    return true;
  }
}

extension on LearningItem {
  String get typeLabelJa => switch (type) {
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
