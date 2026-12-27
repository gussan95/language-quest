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
import 'learn_scheduler.dart';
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
    this.stepId = '',
    this.stageNumber = 1,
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

  /// 単語内で安定したステップ識別子（例：`intro`, `prac_conj_yo`, `final_typing`）
  final String stepId;

  /// 学習段階番号（1〜6）
  final int stageNumber;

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
      stepId: stepId,
      stageNumber: stageNumber,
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
    final needsDefinite = MorphologyEngine.requiresDefiniteArticle(item);
    final displayWord = needsDefinite
        ? MorphologyEngine.definiteNounDisplay(item)
        : word;
    final cardSpeak = displayWord;
    steps.add(LearnStep(
      stepId: 'intro',
      stageNumber: 1,
      kind: LearnStepKind.introCard,
      titleJa: 'STEP 1：基本情報',
      instructionJa: 'まずは意味・発音・つづりを覚えましょう。',
      promptMain: displayWord,
      promptSub: item.meaningJa,
      correctAnswer: displayWord,
      explanationJa: '$displayWord = ${item.meaningJa}',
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
      stepId: 'es_to_ja',
      stageNumber: 2,
      kind: LearnStepKind.choiceEsToJa,
      titleJa: 'STEP 2：意味の確認',
      instructionJa: '次のスペイン語の意味として正しいものを選んでください。',
      promptMain: displayWord,
      correctAnswer: item.quizMeaningJa,
      explanationJa: '$displayWord = ${item.meaningJa}',
      options: esToJaOptions,
      speakText: cardSpeak,
    ));

    // STEP 3: 日本語 → スペイン語（4択）
    final jaToEsOptions = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: displayWord,
      esToJa: false,
      content: content,
      progress: progress,
      random: random,
      includeDefiniteArticleForNouns: needsDefinite,
    );
    steps.add(LearnStep(
      stepId: 'ja_to_es',
      stageNumber: 3,
      kind: LearnStepKind.choiceJaToEs,
      titleJa: 'STEP 3：スペイン語の確認',
      instructionJa: needsDefinite
          ? '次の日本語にあてはまるスペイン語（定冠詞つき）を選んでください。'
          : '次の日本語にあてはまるスペイン語を選んでください。',
      promptMain: needsDefinite
          ? MorphologyEngine.formatDefiniteArticlePrompt(item)
          : item.quizMeaningJa,
      correctAnswer: displayWord,
      explanationJa: '${item.meaningJa} = $displayWord',
      options: jaToEsOptions,
      speakText: cardSpeak,
    ));

    // STEP 4 & STEP 5: 品詞に応じた使い方・活用形・変化形の学習と確認
    if (paradigm != null) {
      steps.add(LearnStep(
        stepId: 'usage',
        stageNumber: 4,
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
          stepId: 'prac_conj_yo',
          stepTitle: 'STEP 5-1：活用の確認（yo）',
          fq: yoQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(_choiceStepFromFormQ(
          stepId: 'prac_conj_tu',
          stepTitle: 'STEP 5-2：活用の確認（tú）',
          fq: tuQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(_choiceStepFromFormQ(
          stepId: 'prac_conj_rev_el',
          stepTitle: 'STEP 5-3：逆方向の確認（él / ella / usted）',
          fq: elRevQ,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(LearnStep(
          stepId: 'prac_conj_nos',
          stageNumber: 5,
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
          stepId: 'prac_conj_ellos',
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
          stepId: 'prac_conj_3sg',
          stepTitle: 'STEP 5-1：単数対象の形',
          fq: q3sg,
          item: item,
          content: content,
          progress: progress,
          random: random,
        ));
        steps.add(LearnStep(
          stepId: 'prac_conj_3pl',
          stageNumber: 5,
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
          stepId: 'prac_hay',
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
        stepId: 'usage',
        stageNumber: 4,
        kind: LearnStepKind.usageCard,
        titleJa: 'STEP 4：性別・冠詞・複数形',
        instructionJa: '名詞の性と冠詞、単数・複数の形を確認しましょう。',
        promptMain: cardSpeak,
        promptSub: nounInf.noteJa ?? '${nounInf.gender.label}です。冠詞とセットで覚えましょう。',
        correctAnswer: displayWord,
        explanationJa: '$displayWord = ${item.meaningJa}',
        speakText: cardSpeak,
        nounInflection: nounInf,
        exampleSentences: sampleSentences,
      ));

      if (!nounInf.isAlwaysPlural) {
        final articleOpts = ['el', 'la', 'los', 'las']..shuffle(random);
        steps.add(LearnStep(
          stepId: 'prac_article',
          stageNumber: 5,
          kind: LearnStepKind.practiceChoice,
          titleJa: 'STEP 5-1：冠詞の確認',
          instructionJa: '単数形の定冠詞として正しいものを選んでください。',
          promptMain: '＿＿＿＿ ${nounInf.singular}',
          promptSub: MorphologyEngine.formatDefiniteArticlePrompt(
            item,
            detailLabel: '単数',
          ),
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
          stepId: 'prac_plural',
          stageNumber: 5,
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
        stepId: 'usage',
        stageNumber: 4,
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
          stepId: 'prac_${formQs.first.formKey}',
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
        stepId: 'usage',
        stageNumber: 4,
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
          stepId: 'prac_${formQs.first.formKey}',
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
        stepId: 'usage',
        stageNumber: 4,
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
      stepId: 'final_typing',
      stageNumber: 6,
      kind: LearnStepKind.finalTyping,
      titleJa: 'STEP 6：つづりの確認（入力必須）',
      instructionJa: item.type == 'verb'
          ? '次の意味の動詞の原形を入力してください。'
          : (needsDefinite
              ? '次の意味のスペイン語を定冠詞つきで入力してください。'
              : '次の意味のスペイン語を入力してください。'),
      promptMain: needsDefinite
          ? MorphologyEngine.formatDefiniteArticlePrompt(item)
          : item.quizMeaningJa,
      correctAnswer: displayWord,
      explanationJa: baseQuestion.explanationJa,
      speakText: cardSpeak,
      checkQuestion: baseQuestion,
    ));

    return List.unmodifiable(steps);
  }

  static LearnStep _choiceStepFromFormQ({
    required String stepId,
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
      stepId: stepId,
      stageNumber: 5,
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
        stepId: 'prac_cloze',
        stageNumber: 5,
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
///
/// 最大5単語を並行して学習し、各単語内では STEP 1→2→3→4→5（個別分散）→6 の順序を
/// 守りつつ、単語間では [LearnScheduler] の SRS ベース優先順位付きランダム抽選で出題する。
class LearnSessionController {
  LearnSessionController._({
    required this.content,
    required this.progressService,
    required this.random,
    required LearnSessionProgress sessionProgress,
    required Map<String, List<LearnStep>> stepsByItemId,
    required Map<String, LearnWordTempState> wordStates,
    String? activeItemId,
    String? activeStepId,
  })  : _sessionProgress = sessionProgress,
        _stepsByItemId = stepsByItemId,
        _wordStates = wordStates,
        _activeItemId = activeItemId,
        _activeStepId = activeStepId;

  final ContentRepository content;
  final ProgressService progressService;
  final Random random;

  LearnSessionProgress _sessionProgress;
  final Map<String, List<LearnStep>> _stepsByItemId;
  final Map<String, LearnWordTempState> _wordStates;
  String? _activeItemId;
  String? _activeStepId;

  bool _busy = false;
  bool _stepPassed = false;
  bool? _lastAttemptCorrect;
  String? _lastInput;
  bool _accentDiffers = false;
  bool _finished = false;
  String? _pendingCompleteItemId;
  final List<String> _markedKnownIds = [];
  final List<String> _excludedIds = [];

  /// 新規セッション開始、または既存の途中セッション（v1 旧線形 / v2 新並行）からの復元。
  /// 保存済み途中状態がない場合は新規5語（未満なら残り全部）を選び、即座に保存する。
  static Future<LearnSessionController> startOrResume({
    required ContentRepository content,
    required ProgressService progressService,
    required Random random,
  }) async {
    final progress = progressService.progress;
    final now = progressService.now();
    final existing = progress.activeLearnSession;

    final selectedItems = <LearningItem>[];
    final stepsByItemId = <String, List<LearnStep>>{};
    final wordStates = <String, LearnWordTempState>{};
    final completedIds = <String>[];
    String? preferredActiveItemId;
    String? preferredActiveStepId;

    if (existing != null && !existing.isComplete) {
      if (existing.schedulingVersion >= 2 && existing.wordStates.isNotEmpty) {
        // v2: 個別進捗と一時記憶状態を復元
        for (final id in existing.itemIds) {
          final item = content.itemById(id);
          if (item == null) continue;
          final savedState = existing.wordStates[id];
          final isCompleted = existing.completedItemIds.contains(id) ||
              (savedState?.completed ?? false);
          if (!isCompleted &&
              (progress.isExcluded(id) || progress.stateFor(id).learned)) {
            continue;
          }
          selectedItems.add(item);
          final steps = List<LearnStep>.of(
            LearnSessionBuilder.buildStepsForItem(
              item: item,
              content: content,
              progress: progress,
              random: random,
            ),
          );
          stepsByItemId[id] = steps;
          if (isCompleted) {
            completedIds.add(id);
            wordStates[id] = (savedState ?? LearnWordTempState.initial(id))
                .copyWith(completed: true, stage: 6);
          } else {
            wordStates[id] = savedState ?? LearnWordTempState.initial(id);
          }
        }
        if (existing.activeItemId != null &&
            wordStates.containsKey(existing.activeItemId) &&
            !wordStates[existing.activeItemId]!.completed) {
          preferredActiveItemId = existing.activeItemId;
          preferredActiveStepId = existing.activeStepId;
        }
      } else {
        // v1 旧線形データからの冪等な引き継ぎ（完了済み段階はやり直させない）
        for (var i = 0; i < existing.itemIds.length; i++) {
          final id = existing.itemIds[i];
          final item = content.itemById(id);
          if (item == null) continue;
          final isCompleted = existing.completedItemIds.contains(id) ||
              i < existing.currentWordIndex;
          if (!isCompleted &&
              (progress.isExcluded(id) || progress.stateFor(id).learned)) {
            continue;
          }
          selectedItems.add(item);
          final steps = List<LearnStep>.of(
            LearnSessionBuilder.buildStepsForItem(
              item: item,
              content: content,
              progress: progress,
              random: random,
            ),
          );
          stepsByItemId[id] = steps;
          if (isCompleted) {
            completedIds.add(id);
            wordStates[id] = LearnWordTempState(
              itemId: id,
              stage: 6,
              completedStepIds: [for (final s in steps) s.stepId],
              completed: true,
            );
          } else if (i == existing.currentWordIndex) {
            final doneCount = existing.currentStepIndex.clamp(0, steps.length);
            final doneIds = [
              for (var s = 0; s < doneCount; s++) steps[s].stepId,
            ];
            final nextStage = doneCount < steps.length
                ? steps[doneCount].stageNumber
                : 6;
            wordStates[id] = LearnWordTempState(
              itemId: id,
              stage: nextStage,
              completedStepIds: doneIds,
              completed: doneCount >= steps.length,
            );
            if (doneCount < steps.length) {
              preferredActiveItemId = id;
              preferredActiveStepId = steps[doneCount].stepId;
            }
          } else {
            wordStates[id] = LearnWordTempState.initial(id);
          }
        }
      }
    }

    if (selectedItems.isEmpty ||
        selectedItems.every((it) => wordStates[it.itemId]?.completed ?? false)) {
      selectedItems.clear();
      stepsByItemId.clear();
      wordStates.clear();
      completedIds.clear();
      preferredActiveItemId = null;
      preferredActiveStepId = null;

      final newWords = LearnSessionBuilder.selectNewWords(
        content: content,
        progress: progress,
      );
      for (final item in newWords) {
        selectedItems.add(item);
        stepsByItemId[item.itemId] = List<LearnStep>.of(
          LearnSessionBuilder.buildStepsForItem(
            item: item,
            content: content,
            progress: progress,
            random: random,
          ),
        );
        wordStates[item.itemId] = LearnWordTempState.initial(item.itemId);
      }
    }

    String? initialItemId;
    String? initialStepId;
    if (selectedItems.isNotEmpty) {
      if (preferredActiveItemId != null) {
        final chosenStep = _pickNextEligibleStep(
          stepsByItemId[preferredActiveItemId]!,
          wordStates[preferredActiveItemId]!,
          random,
          preferredStepId: preferredActiveStepId,
        );
        if (chosenStep != null) {
          initialItemId = preferredActiveItemId;
          initialStepId = chosenStep.stepId;
        }
      }
      if (initialItemId == null) {
        final picked = LearnScheduler.pickWeightedNext(
          wordStates.values.toList(),
          now: now,
          random: random,
        );
        if (picked != null) {
          final step = _pickNextEligibleStep(
            stepsByItemId[picked.itemId]!,
            picked,
            random,
          );
          if (step != null) {
            initialItemId = picked.itemId;
            initialStepId = step.stepId;
          }
        }
      }
      if (initialItemId != null &&
          wordStates[initialItemId]!.lastShownAt == null) {
        wordStates[initialItemId] =
            LearnScheduler.markShown(wordStates[initialItemId]!, now);
      }
    }

    final initialProgress = _buildProgressSnapshot(
      itemIds: [for (final it in selectedItems) it.itemId],
      completedIds: completedIds,
      wordStates: wordStates,
      stepsByItemId: stepsByItemId,
      activeItemId: initialItemId,
      activeStepId: initialStepId,
    );

    final finished = selectedItems.isEmpty || initialItemId == null;
    if (!finished) {
      await progressService.saveLearnSession(initialProgress);
    } else if (existing != null) {
      await progressService.saveLearnSession(null);
    }

    return LearnSessionController._(
      content: content,
      progressService: progressService,
      random: random,
      sessionProgress: initialProgress,
      stepsByItemId: stepsByItemId,
      wordStates: wordStates,
      activeItemId: initialItemId,
      activeStepId: initialStepId,
    )
      .._finished = finished;
  }

  static LearnSessionProgress _buildProgressSnapshot({
    required List<String> itemIds,
    required List<String> completedIds,
    required Map<String, LearnWordTempState> wordStates,
    required Map<String, List<LearnStep>> stepsByItemId,
    required String? activeItemId,
    required String? activeStepId,
  }) {
    final wordIndex = activeItemId == null
        ? itemIds.length
        : itemIds.indexOf(activeItemId).clamp(0, itemIds.length);
    var stepIndex = 0;
    if (activeItemId != null && activeStepId != null) {
      final steps = stepsByItemId[activeItemId] ?? const [];
      final idx = steps.indexWhere((s) => s.stepId == activeStepId);
      stepIndex = idx >= 0 ? idx : 0;
    }
    return LearnSessionProgress(
      itemIds: itemIds,
      currentWordIndex: wordIndex,
      currentStepIndex: stepIndex,
      completedItemIds: completedIds,
      schedulingVersion: LearnSessionProgress.currentSchedulingVersion,
      wordStates: wordStates,
      activeItemId: activeItemId,
      activeStepId: activeStepId,
    );
  }

  static LearnStep? _pickNextEligibleStep(
    List<LearnStep> steps,
    LearnWordTempState state,
    Random random, {
    String? preferredStepId,
  }) {
    // 段階 1〜4 は前提順序厳守
    for (var stage = 1; stage <= 4; stage++) {
      for (final s in steps) {
        if (s.stageNumber == stage && !state.hasCompletedStep(s.stepId)) {
          return s;
        }
      }
    }
    // 段階 5（活用形・変化形練習）は未完了の中から個別分散で選択
    final pendingPractice = [
      for (final s in steps)
        if (s.stageNumber == 5 && !state.hasCompletedStep(s.stepId)) s,
    ];
    if (pendingPractice.isNotEmpty) {
      if (preferredStepId != null) {
        final matched = pendingPractice
            .where((s) => s.stepId == preferredStepId)
            .firstOrNull;
        if (matched != null) return matched;
      }
      if (pendingPractice.length == 1) return pendingPractice.first;
      return pendingPractice[random.nextInt(pendingPractice.length)];
    }
    // 段階 6（最終入力テスト）は段階 1〜5 全完了後のみ
    for (final s in steps) {
      if (s.stageNumber == 6 && !state.hasCompletedStep(s.stepId)) {
        return s;
      }
    }
    return null;
  }

  static int _computeNextStage(
    List<LearnStep> steps,
    List<String> completedStepIds,
  ) {
    final doneSet = completedStepIds.toSet();
    for (final s in steps) {
      if (!doneSet.contains(s.stepId)) {
        return s.stageNumber;
      }
    }
    return 6;
  }

  LearnSessionProgress get sessionProgress => _sessionProgress;

  Map<String, LearnWordTempState> get wordStates =>
      Map.unmodifiable(_wordStates);

  bool get isBusy => _busy;

  bool get isFinished => _finished;

  int get totalWords => _sessionProgress.itemIds.length;

  int get completedWordCount => _sessionProgress.completedItemIds.length;

  int get currentWordIndex {
    if (_activeItemId == null) return totalWords;
    final idx = _sessionProgress.itemIds.indexOf(_activeItemId!);
    return idx >= 0 ? idx : 0;
  }

  int get currentStepIndex {
    if (_activeItemId == null || _activeStepId == null) return 0;
    final steps = _stepsByItemId[_activeItemId] ?? const [];
    final idx = steps.indexWhere((s) => s.stepId == _activeStepId);
    return idx >= 0 ? idx : 0;
  }

  int get totalStepsInCurrentWord {
    if (_activeItemId == null) return 0;
    return _stepsByItemId[_activeItemId]?.length ?? 0;
  }

  LearningItem? get currentItem =>
      _activeItemId == null ? null : content.itemById(_activeItemId!);

  LearnWordTempState? get currentWordState =>
      _activeItemId == null ? null : _wordStates[_activeItemId!];

  LearnStep? get currentStep {
    if (_finished || _activeItemId == null || _activeStepId == null) {
      return null;
    }
    final steps = _stepsByItemId[_activeItemId!];
    if (steps == null) return null;
    for (final s in steps) {
      if (s.stepId == _activeStepId) return s;
    }
    return null;
  }

  /// 現在の単語の段階5（練習）進捗 `(完了数, 総数)`。段階5以外または単発なら null。
  ({int done, int total})? get practiceProgress {
    final step = currentStep;
    final itemId = _activeItemId;
    if (step == null || itemId == null || step.stageNumber != 5) {
      return null;
    }
    final steps = _stepsByItemId[itemId] ?? const [];
    final practiceSteps = [
      for (final s in steps)
        if (s.stageNumber == 5) s,
    ];
    if (practiceSteps.length <= 1) return null;
    final state = _wordStates[itemId];
    final done = practiceSteps
        .where((s) => state?.hasCompletedStep(s.stepId) ?? false)
        .length;
    return (done: done, total: practiceSteps.length);
  }

  /// コンパクト1行進捗表示（例：`学習完了：2/5語｜現在：段階4/6` / `活用形：3/5`）。
  String get progressSummaryLabel {
    final step = currentStep;
    final prac = practiceProgress;
    if (prac != null) {
      return '学習完了：$completedWordCount/$totalWords語｜活用形：${prac.done}/${prac.total}';
    }
    final stage = step?.stageNumber ?? 6;
    return '学習完了：$completedWordCount/$totalWords語｜現在：段階$stage/6';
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
      _removeWordAndPickNext(item.itemId);
      // markKnown/setExcluded 内の withoutItem は activeItemId をクリアするため、
      // 新たに選出した出題対象を永続化する。
      await progressService.saveLearnSession(_finished ? null : _sessionProgress);
      return true;
    } finally {
      _busy = false;
    }
  }

  void _removeWordAndPickNext(String itemId) {
    final now = progressService.now();
    _stepsByItemId.remove(itemId);
    _wordStates.remove(itemId);
    final nextItemIds = [
      for (final id in _sessionProgress.itemIds)
        if (id != itemId) id,
    ];
    final nextCompleted = [
      for (final id in _sessionProgress.completedItemIds)
        if (id != itemId) id,
    ];
    final picked = LearnScheduler.pickWeightedNext(
      _wordStates.values.toList(),
      now: now,
      random: random,
      lastItemId: itemId,
    );
    if (picked == null || nextItemIds.isEmpty) {
      _activeItemId = null;
      _activeStepId = null;
      _pendingCompleteItemId = null;
      _finished = true;
    } else {
      final nextStep = _pickNextEligibleStep(
        _stepsByItemId[picked.itemId]!,
        picked,
        random,
      );
      _activeItemId = picked.itemId;
      _activeStepId = nextStep?.stepId;
      _pendingCompleteItemId = null;
      _wordStates[picked.itemId] = LearnScheduler.markShown(picked, now);
    }
    _sessionProgress = _buildProgressSnapshot(
      itemIds: nextItemIds,
      completedIds: nextCompleted,
      wordStates: _wordStates,
      stepsByItemId: _stepsByItemId,
      activeItemId: _activeItemId,
      activeStepId: _activeStepId,
    );
    _resetStepState();
  }

  void _resetStepState() {
    _stepPassed = false;
    _lastAttemptCorrect = null;
    _lastInput = null;
    _accentDiffers = false;
    _pendingCompleteItemId = null;
  }

  /// 現在のステップを完了または回答済みで「次へ」進めるか
  /// （学習カードは常に可能、選択・入力式は正解・不正解どちらも次へ進み再抽選できる）。
  bool get canAdvance {
    final step = currentStep;
    if (step == null || _busy) return false;
    return step.isCard || _lastAttemptCorrect != null;
  }

  bool? get lastAttemptCorrect => _lastAttemptCorrect;

  String? get lastInput => _lastInput;

  bool get accentDiffers => _accentDiffers;

  /// 選択式の回答を判定し、学習モード専用の一時記憶状態を更新する。
  bool submitChoice(String option) {
    final step = currentStep;
    final itemId = _activeItemId;
    if (step == null ||
        itemId == null ||
        !step.isChoice ||
        _busy ||
        _stepPassed) {
      return false;
    }
    final ok = _matchesChoice(option, step.correctAnswer);
    _recordTempAnswer(itemId, step, ok);
    _lastInput = option;
    _lastAttemptCorrect = ok;
    _accentDiffers = false;
    if (ok) {
      _stepPassed = true;
    }
    return ok;
  }

  /// 入力式の回答を判定し、学習モード専用の一時記憶状態を更新する。
  bool submitTyping(String input) {
    final step = currentStep;
    final itemId = _activeItemId;
    if (step == null ||
        itemId == null ||
        !step.isTyping ||
        _busy ||
        _stepPassed) {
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
    _recordTempAnswer(itemId, step, ok);
    _lastInput = input.trim();
    _lastAttemptCorrect = ok;
    _accentDiffers = accent;
    if (ok) {
      _stepPassed = true;
    }
    return ok;
  }

  void _recordTempAnswer(String itemId, LearnStep step, bool correct) {
    final now = progressService.now();
    final steps = _stepsByItemId[itemId]!;
    final current = _wordStates[itemId] ?? LearnWordTempState.initial(itemId);
    final candidateDone = [
      ...current.completedStepIds,
      if (correct && !current.completedStepIds.contains(step.stepId))
        step.stepId,
    ];
    final isWordDone = correct &&
        steps.every((s) => candidateDone.contains(s.stepId));
    final nextStage = _computeNextStage(steps, candidateDone);
    _wordStates[itemId] = LearnScheduler.applyAnswer(
      current,
      correct: correct,
      now: now,
      completedStepId: step.stepId,
      nextStage: nextStage,
      isWordCompleted: isWordDone,
    );
    if (isWordDone) {
      _pendingCompleteItemId = itemId;
    }
  }

  /// 再回答のためフィードバックをリセットする（選択肢は正解位置を避けて再シャッフル）。
  void retryCurrentStep() {
    if (_busy || _stepPassed) return;
    final step = currentStep;
    final itemId = _activeItemId;
    if (step != null &&
        itemId != null &&
        step.isChoice &&
        step.options.length >= 2) {
      final steps = _stepsByItemId[itemId]!;
      final stepIdx = steps.indexWhere((s) => s.stepId == step.stepId);
      if (stepIdx >= 0) {
        final prevCorrectIdx = step.options.indexWhere(
          (o) => _matchesChoice(o, step.correctAnswer),
        );
        final reshuffled = ChoicePositionHistory.shuffleOptionsAvoidingIndex(
          options: step.options,
          isCorrect: (o) => _matchesChoice(o, step.correctAnswer),
          random: random,
          avoidCorrectIndex: prevCorrectIdx >= 0 ? prevCorrectIdx : null,
        );
        steps[stepIdx] = step.copyWith(options: reshuffled);
      }
    }
    _lastAttemptCorrect = null;
    _lastInput = null;
    _accentDiffers = false;
  }

  /// 次の問題を SRS 優先度付きランダム抽選で選択し、進捗を即時保存する。
  /// 単語の全必須ステップ（最終入力式含む）完了時のみ「初回復習待ち」へ登録する（正式SRSは開始しない）。
  Future<bool> advance() async {
    if (!canAdvance || _busy || _finished) {
      return false;
    }
    _busy = true;
    try {
      final now = progressService.now();
      final itemId = _activeItemId!;
      final step = currentStep!;
      final steps = _stepsByItemId[itemId]!;
      final completedIds = List<String>.of(_sessionProgress.completedItemIds);
      var completedThisWord = false;

      if (step.isCard) {
        final current =
            _wordStates[itemId] ?? LearnWordTempState.initial(itemId);
        final candidateDone = [
          ...current.completedStepIds,
          if (!current.completedStepIds.contains(step.stepId)) step.stepId,
        ];
        final nextStage = _computeNextStage(steps, candidateDone);
        _wordStates[itemId] = LearnScheduler.applyCardCompleted(
          current,
          now: now,
          completedStepId: step.stepId,
          nextStage: nextStage,
        );
      } else if (_pendingCompleteItemId == itemId &&
          (_wordStates[itemId]?.completed ?? false)) {
        completedThisWord = true;
        if (!completedIds.contains(itemId)) {
          completedIds.add(itemId);
        }
      }

      final nextPicked = LearnScheduler.pickWeightedNext(
        _wordStates.values.toList(),
        now: now,
        random: random,
        lastItemId: itemId,
      );

      final String? nextItemId;
      final String? nextStepId;
      if (nextPicked == null) {
        nextItemId = null;
        nextStepId = null;
      } else {
        final nextStep = _pickNextEligibleStep(
          _stepsByItemId[nextPicked.itemId]!,
          nextPicked,
          random,
        );
        nextItemId = nextPicked.itemId;
        nextStepId = nextStep?.stepId;
        _wordStates[nextItemId] = LearnScheduler.markShown(nextPicked, now);
      }

      final nextProgress = nextItemId == null
          ? null
          : _buildProgressSnapshot(
              itemIds: _sessionProgress.itemIds,
              completedIds: completedIds,
              wordStates: _wordStates,
              stepsByItemId: _stepsByItemId,
              activeItemId: nextItemId,
              activeStepId: nextStepId,
            );

      final saved = completedThisWord
          ? await progressService.completeLearnWord(
              itemId,
              nextSession: nextProgress,
            )
          : await progressService.saveLearnSession(nextProgress);
      if (!saved) {
        return false;
      }

      if (nextProgress == null) {
        _activeItemId = null;
        _activeStepId = null;
        _sessionProgress = _buildProgressSnapshot(
          itemIds: _sessionProgress.itemIds,
          completedIds: completedIds,
          wordStates: _wordStates,
          stepsByItemId: _stepsByItemId,
          activeItemId: null,
          activeStepId: null,
        );
        _finished = true;
      } else {
        _activeItemId = nextItemId;
        _activeStepId = nextStepId;
        _sessionProgress = nextProgress;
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
