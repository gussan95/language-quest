import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/choice_question_builder.dart';
import 'package:language_quest/logic/form_catalog.dart';
import 'package:language_quest/logic/grammar_explainer.dart';
import 'package:language_quest/logic/learn_session.dart';
import 'package:language_quest/logic/letter_choice_builder.dart';
import 'package:language_quest/logic/morphology_engine.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/models/choice_question.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/screens/word_list_screen.dart';
import 'package:language_quest/speech/speech_services.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  late ContentRepository realContent;
  final now = DateTime.utc(2026, 8, 1, 12);

  setUpAll(() {
    realContent = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('名詞の定冠詞付き表記ヘルパー・全224名詞統一検証', () {
    test('男性/女性・単数/複数・el agua・las vacaciones・複数形なし・固有名詞の規則が正確', () {
      const hermano = LearningItem(
        itemId: 'noun_hermano',
        type: 'noun',
        word: 'hermano',
        meaningJa: '兄弟',
        forms: ['hermano', 'hermanos'],
        gender: NounGender.masculine,
        article: 'el',
      );
      const hermana = LearningItem(
        itemId: 'noun_hermana',
        type: 'noun',
        word: 'hermana',
        meaningJa: '姉妹',
        forms: ['hermana', 'hermanas'],
        gender: NounGender.feminine,
        article: 'la',
      );
      expect(MorphologyEngine.definiteNounDisplay(hermano), 'el hermano');
      expect(
        MorphologyEngine.definiteNounDisplay(hermano, plural: true),
        'los hermanos',
      );
      expect(MorphologyEngine.definiteNounDisplay(hermana), 'la hermana');
      expect(
        MorphologyEngine.definiteNounDisplay(hermana, plural: true),
        'las hermanas',
      );

      final agua = realContent.itemById('noun_agua')!;
      expect(MorphologyEngine.definiteNounDisplay(agua), 'el agua');
      // 複数形を持たない名詞に無理に複数形を作らない
      expect(
        MorphologyEngine.definiteNounDisplay(agua, plural: true),
        'el agua',
      );

      final vac = realContent.itemById('noun_vacaciones')!;
      expect(MorphologyEngine.definiteNounDisplay(vac), 'las vacaciones');
      expect(
        MorphologyEngine.definiteNounDisplay(vac, plural: true),
        'las vacaciones',
      );

      // 固有名詞には一律適用しない
      const maria = LearningItem(
        itemId: 'proper_maria',
        type: 'noun',
        word: 'María',
        meaningJa: 'マリア',
        forms: ['María'],
        gender: NounGender.feminine,
        article: 'la',
      );
      expect(MorphologyEngine.requiresDefiniteArticle(maria), isFalse);
      expect(WordQuestionGenerator.generate(maria).answerEs, 'María.');
      expect(WordQuestionGenerator.generate(maria).promptJa, 'マリア');

      // 息子 = hijo → 出題時は「息子（定冠詞つき）」／複数形「息子（定冠詞つき・複数）」
      const hijo = LearningItem(
        itemId: 'noun_hijo',
        type: 'noun',
        word: 'hijo',
        meaningJa: '息子',
        forms: ['hijo', 'hijos'],
        gender: NounGender.masculine,
        article: 'el',
      );
      expect(hijo.meaningJa, '息子');
      expect(hijo.quizMeaningJa, '息子');
      expect(MorphologyEngine.formatDefiniteArticlePrompt(hijo), '息子（定冠詞つき）');
      expect(
        MorphologyEngine.formatDefiniteArticlePrompt(hijo, detailLabel: '複数'),
        '息子（定冠詞つき・複数）',
      );
      expect(WordQuestionGenerator.generate(hijo).promptJa, '息子（定冠詞つき）');
      expect(WordQuestionGenerator.generate(hijo).answerEs, 'El hijo.');

      // 動詞には付与しない
      final comer = realContent.itemById('verb_comer')!;
      expect(
        WordQuestionGenerator.generate(comer).promptJa,
        comer.quizMeaningJa,
      );
    });

    test('実データ全224名詞：WordQuestionGenerator と学習モード STEP1/2/3/4/6 が定冠詞付きに統一され、ID・形態数は不変', () {
      final catalog = FormCatalog.of(realContent);
      expect(realContent.items.length, 550);
      expect(catalog.totalFormCount, 1617);

      final nouns = realContent.items.where((i) => i.type == 'noun').toList();
      expect(nouns.length, 224);

      final rng = Random(1);
      const progress = Progress(states: {}, unlockedLevel: 3);

      for (final noun in nouns) {
        final expectedDef = MorphologyEngine.definiteNounDisplay(noun);
        final wq = WordQuestionGenerator.generate(noun);
        expect(
          wq.promptJa,
          '${noun.quizMeaningJa}（定冠詞つき）',
          reason: '${noun.itemId} generated promptJa',
        );
        expect(
          wq.answerEs.toLowerCase(),
          '${expectedDef.toLowerCase()}.',
          reason: '${noun.itemId} generated answerEs',
        );
        expect(wq.acceptedAnswers, isEmpty, reason: noun.itemId);
        expect(
          wq.targetWordForms[noun.itemId],
          [expectedDef],
          reason: '${noun.itemId} targetWordForms',
        );

        // 語彙データ本体の意味には「定冠詞つき」を混入させない
        expect(noun.meaningJa, isNot(contains('定冠詞つき')), reason: noun.itemId);
        expect(noun.quizMeaningJa, isNot(contains('定冠詞つき')), reason: noun.itemId);

        // 形態問題（単数・複数）の問題文にも必ず「定冠詞つき」が入る
        for (final fq in MorphologyEngine.retentionFormQuestionsFor(noun)) {
          expect(
            fq.question.promptJa,
            contains('（定冠詞つき'),
            reason: '${noun.itemId} ${fq.formKey} promptJa',
          );
        }

        final steps = LearnSessionBuilder.buildStepsForItem(
          item: noun,
          content: realContent,
          progress: progress,
          random: rng,
        );
        expect(steps.first.promptMain, expectedDef, reason: '${noun.itemId} S1');
        expect(steps.first.promptSub, noun.meaningJa, reason: '${noun.itemId} S1 sub');
        final s2 = steps.firstWhere((s) => s.kind == LearnStepKind.choiceEsToJa);
        expect(s2.promptMain, expectedDef, reason: '${noun.itemId} S2');
        expect(s2.correctAnswer, noun.quizMeaningJa, reason: '${noun.itemId} S2 ans');
        for (final opt in s2.options) {
          expect(opt, isNot(contains('定冠詞つき')), reason: '${noun.itemId} S2 opt');
        }
        final s3 = steps.firstWhere((s) => s.kind == LearnStepKind.choiceJaToEs);
        expect(
          s3.promptMain,
          '${noun.quizMeaningJa}（定冠詞つき）',
          reason: '${noun.itemId} S3 prompt',
        );
        expect(s3.correctAnswer, expectedDef, reason: '${noun.itemId} S3');
        expect(s3.options, contains(expectedDef), reason: '${noun.itemId} S3 opts');
        final s4 = steps.firstWhere((s) => s.kind == LearnStepKind.usageCard);
        expect(s4.promptMain, expectedDef, reason: '${noun.itemId} S4');
        final s5Art = steps.where((s) => s.stepId == 'prac_article');
        for (final s in s5Art) {
          expect(s.promptSub, contains('（定冠詞つき'), reason: '${noun.itemId} S5-1');
        }
        final s5Pl = steps.where((s) => s.stepId == 'prac_plural');
        for (final s in s5Pl) {
          expect(s.promptMain, contains('（定冠詞つき'), reason: '${noun.itemId} S5-2');
        }
        final s6 = steps.last;
        expect(s6.kind, LearnStepKind.finalTyping);
        expect(
          s6.promptMain,
          '${noun.quizMeaningJa}（定冠詞つき）',
          reason: '${noun.itemId} S6 prompt',
        );
        expect(s6.correctAnswer, expectedDef, reason: '${noun.itemId} S6');

        // FormCatalog の生 surface は保護され、displaySurfaceFor が定冠詞付きになる
        for (final form in catalog.formsFor(noun.itemId)) {
          expect(form.surface, isNot(startsWith('el ')));
          expect(form.surface, isNot(startsWith('la ')));
          expect(form.surface, isNot(startsWith('los ')));
          expect(form.surface, isNot(startsWith('las ')));
          final displayed = catalog.displaySurfaceFor(form, realContent);
          expect(
            displayed,
            anyOf(
              startsWith('el '),
              startsWith('la '),
              startsWith('los '),
              startsWith('las '),
            ),
            reason: '${form.formId} displaySurfaceFor',
          );
        }
      }
    });

    test('登録済み名詞単語問題 q031〜q042 がすべて定冠詞付き・無冠詞別解なしに統一されている', () {
      for (var i = 31; i <= 42; i++) {
        final id = 'q0$i';
        final q = realContent.questions.firstWhere((e) => e.questionId == id);
        expect(q.questionType, QuestionType.word);
        expect(q.acceptedAnswers, isEmpty, reason: id);
        expect(q.promptJa, endsWith('（定冠詞つき）'), reason: '$id promptJa="${q.promptJa}"');
        expect(
          q.answerEs,
          anyOf(
            startsWith('El '),
            startsWith('La '),
            startsWith('Los '),
            startsWith('Las '),
          ),
          reason: '$id answerEs="${q.answerEs}"',
        );
      }
    });
  });

  group('入力式の定冠詞必須判定と冠詞誤り・名詞誤りの区別', () {
    test('正解・冠詞のみ誤り・冠詞欠落・名詞本体誤りを厳密に区別し、文章問題の文脈使い分けを維持する', () {
      final perro = realContent.itemById('noun_perro')!;
      final qPerro = WordQuestionGenerator.generate(perro);

      // 1. 正解
      final ok = AnswerChecker.check(qPerro, 'el perro', nouns: realContent.nouns);
      expect(ok.exactMatch, isTrue);
      expect(ok.genderErrors, isEmpty);

      // 2. 冠詞のみ誤り（la perro）→ genderErrors（isMissingArticle == false）
      final wrongArt =
          AnswerChecker.check(qPerro, 'la perro', nouns: realContent.nouns);
      expect(wrongArt.exactMatch, isFalse);
      expect(wrongArt.itemResults['noun_perro'], isFalse);
      expect(wrongArt.genderErrors['noun_perro'], isNotNull);
      expect(wrongArt.genderErrors['noun_perro']!.isMissingArticle, isFalse);
      expect(wrongArt.genderErrors['noun_perro']!.correctArticle, 'el');

      // 3. 冠詞欠落（perro）→ genderErrors（isMissingArticle == true）
      final missingArt =
          AnswerChecker.check(qPerro, 'perro', nouns: realContent.nouns);
      expect(missingArt.exactMatch, isFalse);
      expect(missingArt.itemResults['noun_perro'], isFalse);
      expect(missingArt.genderErrors['noun_perro'], isNotNull);
      expect(missingArt.genderErrors['noun_perro']!.isMissingArticle, isTrue);
      expect(missingArt.genderErrors['noun_perro']!.correctArticle, 'el');
      final missingExp = GrammarExplainer.analyze(
        question: qPerro,
        result: missingArt,
        content: realContent,
        itemJudgments: const {'noun_perro': false},
      );
      expect(missingExp.first.mistakeKind, MistakeKind.article);
      expect(missingExp.first.reasonJa, contains('定冠詞が抜けています'));

      // 4. 名詞本体の誤り（el gato）→ genderErrors には入らない
      final wrongNoun =
          AnswerChecker.check(qPerro, 'el gato', nouns: realContent.nouns);
      expect(wrongNoun.exactMatch, isFalse);
      expect(wrongNoun.itemResults['noun_perro'], isFalse);
      expect(wrongNoun.genderErrors, isEmpty);

      // 5. 例外名詞 el agua / las vacaciones
      final agua = realContent.itemById('noun_agua')!;
      final qAgua = WordQuestionGenerator.generate(agua);
      expect(AnswerChecker.check(qAgua, 'el agua', nouns: realContent.nouns).exactMatch, isTrue);
      expect(AnswerChecker.check(qAgua, 'la agua', nouns: realContent.nouns).genderErrors['noun_agua']!.isMissingArticle, isFalse);
      expect(AnswerChecker.check(qAgua, 'agua', nouns: realContent.nouns).genderErrors['noun_agua']!.isMissingArticle, isTrue);

      final vac = realContent.itemById('noun_vacaciones')!;
      final qVac = WordQuestionGenerator.generate(vac);
      expect(AnswerChecker.check(qVac, 'las vacaciones', nouns: realContent.nouns).exactMatch, isTrue);
      expect(AnswerChecker.check(qVac, 'vacaciones', nouns: realContent.nouns).genderErrors['noun_vacaciones']!.isMissingArticle, isTrue);
      expect(AnswerChecker.check(qVac, 'la vacaciones', nouns: realContent.nouns).genderErrors['noun_vacaciones']!.isMissingArticle, isFalse);

      // 6. 文章問題では文脈に応じた不定冠詞・無冠詞がそのまま正解になる
      final indefSentence = realContent.questions.firstWhere(
        (q) =>
            q.questionType == QuestionType.sentence &&
            q.answerEs == 'Tengo un perro.',
      );
      expect(
        AnswerChecker.check(
          indefSentence,
          'tengo un perro',
          nouns: realContent.nouns,
        ).exactMatch,
        isTrue,
      );
      final bareSentence = realContent.questions.firstWhere(
        (q) =>
            q.questionType == QuestionType.sentence &&
            q.answerEs == 'Quiero agua.',
      );
      expect(
        AnswerChecker.check(
          bareSentence,
          'quiero agua',
          nouns: realContent.nouns,
        ).exactMatch,
        isTrue,
      );
    });
  });

  group('単語選択・文字選択・長期記憶フォールバック・単語詳細画面', () {
    test('単語選択式・文字選択式・長期記憶フォールバック単語問題が定冠詞付きになる', () {
      final perro = realContent.itemById('noun_perro')!;
      final qPerro = WordQuestionGenerator.generate(perro);
      final cq = ChoiceQuestionBuilder.build(
        question: qPerro,
        content: realContent,
        progress: const Progress(states: {}, unlockedLevel: 1),
        random: Random(1),
        direction: ChoiceDirection.jaToEs,
      );
      expect(cq.slots.first.correctOption, 'El perro');
      for (final opt in cq.slots.first.options) {
        expect(
          opt,
          anyOf(
            startsWith('El '),
            startsWith('La '),
            startsWith('Los '),
            startsWith('Las '),
          ),
        );
      }

      final catalog = FormCatalog.of(realContent);
      final plForm = catalog.formById('noun_perro::plural')!;
      final plDisplay = catalog.displaySurfaceFor(plForm, realContent);
      expect(plDisplay, 'los perros');
      final letterPlan = LetterChoiceBuilder.buildForQuestion(
        qPerro,
        preferredSurface: plDisplay,
        random: Random(2),
      );
      expect(letterPlan.targetText, 'los perros');

      // 長期記憶チャレンジの単語フォールバックでも定冠詞付き＋入力強制
      final entry = SessionBuilder.pickNextRetentionEntry(
        content: realContent,
        progress: Progress(
          states: const {},
          formStates: {
            'noun_perro::plural': learnedState(
              'noun_perro::plural',
              stage: 9,
              nextReviewAt: now.subtract(const Duration(minutes: 1)),
            ),
          },
        ),
        now: now,
        random: Random(1),
        userPrefersTyping: false,
        scope: RetentionScope.longTermChallenge,
      )!;
      expect(entry.forceTyping, isTrue);
      expect(entry.question.answerEs, 'los perros.');
      expect(entry.question.promptJa, contains('（定冠詞つき'));

      // 単数名詞のフォールバックでも「（定冠詞つき）」が入る
      final sgEntry = SessionBuilder.pickNextRetentionEntry(
        content: realContent,
        progress: Progress(
          states: const {},
          formStates: {
            'noun_perro::singular': learnedState(
              'noun_perro::singular',
              stage: 9,
              nextReviewAt: now.subtract(const Duration(minutes: 1)),
            ),
          },
        ),
        now: now,
        random: Random(1),
        userPrefersTyping: false,
        scope: RetentionScope.longTermChallenge,
      )!;
      expect(sgEntry.forceTyping, isTrue);
      expect(sgEntry.question.promptJa, contains('（定冠詞つき'));
    });

    testWidgets('単語詳細画面で名詞の見出し・単数/複数行が定冠詞付きで表示される', (tester) async {
      final perro = realContent.itemById('noun_perro')!;
      final smallContent = ContentRepository(
        items: [perro],
        questions: const [],
      );
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: smallContent,
      );
      await tester.pumpWidget(
        SpeechScope(
          services: fakeSpeech(),
          child: MaterialApp(
            home: WordListScreen(
              content: smallContent,
              progressService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('noun_noun_perro')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('noun_noun_perro')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('wordDetailSheet_noun_perro')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('formRow_noun_perro::singular')),
          matching: find.text('el perro'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('formRow_noun_perro::plural')),
          matching: find.text('los perros'),
        ),
        findsOneWidget,
      );
    });
  });
}
