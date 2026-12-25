import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/learn_session.dart';
import 'package:language_quest/logic/morphology_engine.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 5, 1, 12);

  ContentRepository buildSampleLearnContent({int itemCount = 7}) {
    final items = <LearningItem>[
      const LearningItem(
        itemId: 'verb_comer',
        type: 'verb',
        word: 'comer',
        meaningJa: '食べる',
        difficultyLevel: 1,
        forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
      ),
      const LearningItem(
        itemId: 'adv_siempre',
        type: 'adverb',
        word: 'siempre',
        meaningJa: 'いつも',
        difficultyLevel: 1,
        forms: ['siempre'],
      ),
      for (var i = 3; i <= itemCount; i++)
        LearningItem(
          itemId: 'vocab_$i',
          type: 'vocabulary',
          word: 'palabra$i',
          meaningJa: '意味$i',
          difficultyLevel: 1,
          forms: ['palabra$i'],
        ),
    ];
    final questions = [
      question(
        'q_siempre',
        ['adv_siempre', 'verb_comer'],
        answer: 'Siempre como pan.',
        level: 1,
      ),
    ];
    return ContentRepository(items: items, questions: questions);
  }

  group('学習モードの選出・ステップ・SRS分離', () {
    test('新規単語を5語ずつ選択し、残り5語未満なら残り全部を選ぶ。学習済み・除外は対象外', () {
      final c7 = buildSampleLearnContent(itemCount: 7);
      const p0 = Progress.empty;
      final batch1 = LearnSessionBuilder.selectNewWords(
        content: c7,
        progress: p0,
      );
      expect(batch1.length, 5);
      expect(batch1.map((e) => e.itemId),
          ['verb_comer', 'adv_siempre', 'vocab_3', 'vocab_4', 'vocab_5']);

      // 最初の5語を初回復習待ち（学習完了済み）にすると、残りは2語だけ選ばれる
      final p5 = Progress(states: {
        for (final it in batch1) it.itemId: readyForReviewState(it.itemId),
      });
      final batch2 = LearnSessionBuilder.selectNewWords(
        content: c7,
        progress: p5,
      );
      expect(batch2.map((e) => e.itemId), ['vocab_6', 'vocab_7']);
    });

    test('必須入力式問題が含まれ、正解するまで完了できない。完了時はSRS未開始・復習期限なし', () async {
      final c = buildSampleLearnContent(itemCount: 2);
      final clock = FakeClock(now);
      final store = InMemoryProgressStore();
      final service =
          await ProgressService.load(store, clock: clock.call, content: c);

      final ctrl = await LearnSessionController.startOrResume(
        content: c,
        progressService: service,
        random: Random(1),
      );
      expect(ctrl.totalWords, 2);

      // 並行出題で全ステップを進める（不正解時は未完了のまま保持され、次へ進んでも再出題される）
      final sawFinalTypingIds = <String>{};
      var checkedWrongChoice = false;
      var checkedWrongTyping = false;
      var guard = 0;
      while (!ctrl.isFinished && guard < 120) {
        guard++;
        final step = ctrl.currentStep!;
        final itemId = ctrl.currentItem!.itemId;
        if (step.kind == LearnStepKind.finalTyping) {
          sawFinalTypingIds.add(itemId);
        }
        if (step.isCard) {
          expect(ctrl.canAdvance, isTrue);
          expect(await ctrl.advance(), isTrue);
        } else if (step.isChoice) {
          if (!checkedWrongChoice) {
            final wrongOpt =
                step.options.firstWhere((o) => o != step.correctAnswer);
            expect(ctrl.submitChoice(wrongOpt), isFalse);
            // 新仕様：不正解後は解説確認して次へ進み再抽選できる（ステップは未完了のまま）
            expect(ctrl.canAdvance, isTrue);
            expect(ctrl.currentWordState!.hasCompletedStep(step.stepId), isFalse);
            ctrl.retryCurrentStep();
            checkedWrongChoice = true;
          }
          expect(ctrl.submitChoice(step.correctAnswer), isTrue);
          // 学習モード中に他単語・自単語のSRSが開始されないこと
          expect(service.stateFor('verb_comer').srsStarted, isFalse);
          expect(await ctrl.advance(), isTrue);
        } else if (step.isTyping) {
          if (!checkedWrongTyping) {
            expect(ctrl.submitTyping('invalid_zzz'), isFalse);
            expect(ctrl.canAdvance, isTrue);
            expect(ctrl.currentWordState!.hasCompletedStep(step.stepId), isFalse);
            ctrl.retryCurrentStep();
            checkedWrongTyping = true;
          }
          expect(ctrl.submitTyping(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        }
      }

      expect(ctrl.isFinished, isTrue);
      expect(sawFinalTypingIds, containsAll(['verb_comer', 'adv_siempre']));
      expect(checkedWrongChoice, isTrue);
      expect(checkedWrongTyping, isTrue);

      // 完了時：初回復習待ちになり、SRS・復習期限は開始しない
      for (final id in ['verb_comer', 'adv_siempre']) {
        final st = service.stateFor(id);
        expect(st.learned, isTrue);
        expect(st.srsStarted, isFalse);
        expect(st.nextReviewAt, isNull);
        expect(st.reviewStage, MemoryState.noStage);
        expect(service.progress.learningStatusOf(id),
            WordLearningStatus.readyForReview);
      }
      expect(service.progress.activeLearnSession, isNull);
    });

    test('学習途中で終了してアプリを再起動しても続きの単語・ステップから再開できる', () async {
      SharedPreferences.setMockInitialValues({});
      final real = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      final c = ContentRepository(
        items: real.items.take(5).toList(),
        questions: real.questions
            .where((q) => q.targetItemIds
                .every((id) => real.items.take(5).any((x) => x.itemId == id)))
            .toList(),
      );
      final clock = FakeClock(now);
      final store1 = InMemoryProgressStore();
      final service1 =
          await ProgressService.load(store1, clock: clock.call, content: c);

      final ctrl1 = await LearnSessionController.startOrResume(
        content: c,
        progressService: service1,
        random: Random(1),
      );
      await ctrl1.advance(); // 1ステップ進めて途中保存（並行出題）
      final savedWordId = ctrl1.currentItem!.itemId;
      final savedStepId = ctrl1.currentStep!.stepId;
      expect(ctrl1.sessionProgress.schedulingVersion, 2);

      // ストアを保ったまま新インスタンスを起動し再開する
      final service2 = await ProgressService.load(
        store1,
        clock: clock.call,
        content: c,
      );
      final ctrl2 = await LearnSessionController.startOrResume(
        content: c,
        progressService: service2,
        random: Random(2),
      );
      expect(ctrl2.currentItem!.itemId, savedWordId);
      expect(ctrl2.currentStep!.stepId, savedStepId);
    });
  });

  group('学習モードのホーム連携・連続学習・スマホ幅UI', () {
    testWidgets('復習期限到来単語が存在しても学習モードを開始でき、途中再開・連続5語学習ができ、レイアウトが崩れない',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = buildSampleLearnContent(itemCount: 7);
      // vocab_7 に既に復習期限到来を設定しておく（残り未学習 6 語）
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'vocab_7': learnedState('vocab_7',
              stage: 0, nextReviewAt: now.subtract(const Duration(minutes: 1))),
        })),
        clock: FakeClock(now).call,
        content: c,
      );

      await tester.pumpWidget(LanguageQuestApp(
        content: c,
        progressService: service,
        settingsService: StudySettingsService.inMemory(isMobile: true),
        random: Random(1),
        speech: fakeSpeech(),
      ));

      // 復習期限到来が 1 語あっても「新しい5単語を学習する」が有効になっている
      expect(find.textContaining('復習を開始する（1単語・'), findsOneWidget);
      final learnBtn = tester
          .widget<FilledButton>(find.byKey(const Key('startLearnButton')));
      expect(learnBtn.onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('startLearnButton')));
      await tester.pumpAndSettle();

      // 並行学習セッション開始：コンパクト1行進捗表示になっている
      expect(find.byKey(const Key('learnProgressSummary')), findsOneWidget);
      expect(find.textContaining('学習完了：0/5語｜'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('learnNextButton')));
      await tester.pumpAndSettle();
      // 1ステップ進めて戻ると、ホームが「学習を再開する」に変わっている
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('resumeLearnButton')), findsOneWidget);
      expect(find.textContaining('学習を再開する'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('学習モード中に「覚えてる」「出題しない」を押すと即スキップして次の単語へ進み、完了画面に反映される',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = buildSampleLearnContent(itemCount: 5);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: c,
      );

      await tester.pumpWidget(LanguageQuestApp(
        content: c,
        progressService: service,
        settingsService: StudySettingsService.inMemory(isMobile: true),
        random: Random(1),
        speech: fakeSpeech(),
      ));

      await tester.tap(find.byKey(const Key('startLearnButton')));
      await tester.pumpAndSettle();

      // 最初の表示単語で「覚えてる」を押す（横並び配置・高さ48dp以上）
      expect(find.textContaining('学習完了：0/5語｜'), findsOneWidget);
      expect(find.byKey(const Key('learnMarkKnownButton')), findsOneWidget);
      expect(find.byKey(const Key('learnExcludeButton')), findsOneWidget);
      final firstActiveId = service.progress.activeLearnSession!.activeItemId!;
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('learnMarkKnownButton')));
      await tester.pumpAndSettle();

      expect(SrsRules.isMaxed(service.stateFor(firstActiveId)), isTrue);
      // 残り4語へ即移行
      expect(find.textContaining('学習完了：0/4語｜'), findsOneWidget);

      // 続く単語で「出題しない」を押す
      final secondActiveId = service.progress.activeLearnSession!.activeItemId!;
      await tester.tap(find.byKey(const Key('learnExcludeButton')));
      await tester.pumpAndSettle();
      expect(service.progress.isExcluded(secondActiveId), isTrue);
      expect(find.textContaining('学習完了：0/3語｜'), findsOneWidget);

      // 残りの3語も「覚えてる」で終えると完了画面へ遷移し、結果に反映される
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('learnMarkKnownButton')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('learnCompletedCard')), findsOneWidget);
      expect(find.textContaining('覚えてる：段階15'), findsWidgets);
      expect(find.textContaining('出題しない'), findsWidgets);

      await tester.tap(find.byKey(const Key('learnBackToHomeButton')));
      await tester.pumpAndSettle();
      expect(find.text('0語'), findsWidgets); // 未学習単語 0語
      expect(tester.takeException(), isNull);
    });

    testWidgets('単語一覧で「覚えてる」「出題しない」に変更すると、学習モード途中再開から即座に除外される', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = buildSampleLearnContent(itemCount: 7);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: c,
      );

      await tester.pumpWidget(LanguageQuestApp(
        content: c,
        progressService: service,
        settingsService: StudySettingsService.inMemory(isMobile: true),
        random: Random(1),
        speech: fakeSpeech(),
      ));

      // 学習モードを開始して5語（verb_comer, adv_siempre, vocab_3, vocab_4, vocab_5）が途中保存される
      await tester.tap(find.byKey(const Key('startLearnButton')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('学習を再開する（残り5語）'), findsOneWidget);

      // 単語一覧を開き、学習途中対象の verb_comer を「覚えてる」、adv_siempre を「出題しない」にする
      await tester.ensureVisible(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('known_verb_comer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('known_verb_comer')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('exclude_adv_siempre')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('exclude_adv_siempre')));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      // ホーム画面の再開語数が残り3語へ即更新され、未学習単語数も減っている
      expect(find.text('学習を再開する（残り3語）'), findsOneWidget);

      // 学習モードを再開すると comer と siempre はスキップされ、残り3語のみで再開する
      await tester.ensureVisible(find.byKey(const Key('resumeLearnButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('resumeLearnButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('学習完了：0/3語｜'), findsOneWidget);
      expect(find.text('comer'), findsNothing);
      expect(find.text('siempre'), findsNothing);
    });

    test('誤答後の retryCurrentStep で選択肢が再シャッフルされ直前位置に正解が連続しない', () async {
      final c = buildSampleLearnContent(itemCount: 6);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: c,
      );
      final ctrl = await LearnSessionController.startOrResume(
        content: c,
        progressService: service,
        random: Random(7),
      );

      var checkedChoiceSteps = 0;
      var guard = 0;
      while (!ctrl.isFinished && checkedChoiceSteps < 5 && guard < 120) {
        guard++;
        final step = ctrl.currentStep!;
        if (step.isCard) {
          expect(await ctrl.advance(), isTrue);
          continue;
        }
        if (step.isChoice) {
          checkedChoiceSteps++;
          final initialSet = step.options.toSet();
          final seenPositions = <int>{
            step.options.indexOf(step.correctAnswer),
          };
          var prevPos = step.options.indexOf(step.correctAnswer);
          expect(prevPos, greaterThanOrEqualTo(0));

          for (var attempt = 0; attempt < 15; attempt++) {
            final wrongOpt = ctrl.currentStep!.options
                .firstWhere((o) => o != ctrl.currentStep!.correctAnswer);
            expect(ctrl.submitChoice(wrongOpt), isFalse);
            ctrl.retryCurrentStep();
            final nextStep = ctrl.currentStep!;
            expect(nextStep.options.toSet(), initialSet);
            final nextPos = nextStep.options.indexOf(nextStep.correctAnswer);
            expect(nextPos, isNot(prevPos),
                reason: '${step.titleJa} の retry $attempt 回目で同位置に連続した');
            seenPositions.add(nextPos);
            prevPos = nextPos;
          }
          if (initialSet.length >= 4) {
            expect(seenPositions.length, greaterThanOrEqualTo(3));
          }

          expect(ctrl.submitChoice(ctrl.currentStep!.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        } else if (step.isTyping) {
          expect(ctrl.submitTyping(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        }
      }
      expect(checkedChoiceSteps, greaterThanOrEqualTo(5));
    });

    testWidgets('UI上で誤答後に正解・解説と「次へ進む」が表示され、未完了のまま次の問題へ進む（新仕様：強制やり直しなし）',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = buildSampleLearnContent(itemCount: 5);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: c,
      );

      await tester.pumpWidget(LanguageQuestApp(
        content: c,
        progressService: service,
        settingsService: StudySettingsService.inMemory(isMobile: true),
        random: Random(11),
        speech: fakeSpeech(),
      ));

      await tester.tap(find.byKey(const Key('startLearnButton')));
      await tester.pumpAndSettle();

      // 最初の選択式ステップが出るまでカードを進める
      var safety = 0;
      while (find.byKey(const Key('learnOption_0')).evaluate().isEmpty &&
          safety < 10) {
        safety++;
        await tester.tap(find.byKey(const Key('learnNextButton')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('learnOption_0')), findsOneWidget);

      final activeBefore = service.progress.activeLearnSession!.activeItemId!;
      final stepBefore = service.progress.activeLearnSession!.activeStepId!;
      final targetItem = c.itemById(activeBefore)!;

      // 誤答オプションを見つけてタップ
      var wrongIdx = -1;
      for (var i = 0; i < 4; i++) {
        final texts = find.descendant(
          of: find.byKey(Key('learnOption_$i')),
          matching: find.byType(Text),
        );
        final txt = tester.widget<Text>(texts.first).data ?? '';
        if (txt != targetItem.quizMeaningJa && txt != targetItem.word) {
          wrongIdx = i;
          break;
        }
      }
      expect(wrongIdx, inInclusiveRange(0, 3));
      await tester.ensureVisible(find.byKey(Key('learnOption_$wrongIdx')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('learnOption_$wrongIdx')));
      await tester.pumpAndSettle();

      // 不正解フィードバック＋強制やり直しボタンではなく「次へ進む」が出る
      expect(find.textContaining('不正解'), findsOneWidget);
      expect(find.byKey(const Key('learnRetryButton')), findsNothing);
      expect(find.byKey(const Key('learnNextButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('learnNextButton')));
      await tester.pumpAndSettle();

      // 誤答したステップは未完了のまま保持され、次回再出題対象になる
      final savedState =
          service.progress.activeLearnSession!.wordStates[activeBefore]!;
      expect(savedState.hasCompletedStep(stepBefore), isFalse);
      expect(savedState.incorrectCount, 1);
      expect(savedState.lastAttemptIncorrect, isTrue);
      expect(tester.takeException(), isNull);
    });

    test('実データ全550語：学習モードの選択式・入力式（ser / ir / leer や名詞のSTEP6を含む）が基本形で確実に正解になる',
        () async {
      final real = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      expect(real.items.length, 550);

      const fullProgress = Progress(states: {}, unlockedLevel: 3);
      final rng = Random(1);

      for (final item in real.items) {
        final steps = LearnSessionBuilder.buildStepsForItem(
          item: item,
          content: real,
          progress: fullProgress,
          random: rng,
        );
        expect(steps, isNotEmpty, reason: item.itemId);
        expect(steps.last.kind, LearnStepKind.finalTyping, reason: item.itemId);

        for (final step in steps) {
          if (step.isChoice) {
            expect(step.options, contains(step.correctAnswer),
                reason: '${item.itemId} ${step.titleJa}');
          }
          if (step.isTyping) {
            final q = step.checkQuestion!;
            final okRes = AnswerChecker.check(
              q,
              step.correctAnswer,
              nouns: real.nouns,
            );
            final ok = okRes.exactMatch ||
                (okRes.allItemsCorrect && okRes.genderErrors.isEmpty);
            expect(ok, isTrue,
                reason:
                    '${item.itemId} ${step.titleJa} input="${step.correctAnswer}"');
            if (step.kind == LearnStepKind.finalTyping) {
              expect(okRes.exactMatch, isTrue,
                  reason: '${item.itemId} STEP6 should exactMatch');
              final expectedWord = MorphologyEngine.requiresDefiniteArticle(item)
                  ? MorphologyEngine.definiteNounDisplay(item)
                  : item.word.trim();
              expect(step.correctAnswer, expectedWord, reason: item.itemId);
            }

            final badRes = AnswerChecker.check(
              q,
              'invalid_zzz_999',
              nouns: real.nouns,
            );
            final bad = badRes.exactMatch ||
                (badRes.allItemsCorrect && badRes.genderErrors.isEmpty);
            expect(bad, isFalse, reason: '${item.itemId} ${step.titleJa}');
          }
        }
      }

      // 報告された ser (intro_ser) および同不具合があった ir (verb_ir) / leer (verb_leer) を
      // LearnSessionController 経由で STEP 6 まで進めて正解・不正解を検証
      Future<void> verifyControllerFinalTyping({
        required String itemId,
        required List<String> validInputs,
        required List<String> invalidInputs,
      }) async {
        final target = real.itemById(itemId)!;
        final others = real.items
            .where((x) =>
                x.itemId != itemId &&
                x.difficultyLevel <= target.difficultyLevel)
            .take(8)
            .toList();
        final singleContent = ContentRepository(
          items: [target, ...others],
          questions: real.questions
              .where((q) =>
                  q.targetItemIds.length == 1 &&
                  q.targetItemIds.first == itemId)
              .toList(),
        );
        final service = await ProgressService.load(
          InMemoryProgressStore(Progress(
            states: {
              for (final o in others) o.itemId: readyForReviewState(o.itemId),
            },
            unlockedLevel: 3,
          )),
          clock: FakeClock(now).call,
          content: singleContent,
        );
        final ctrl = await LearnSessionController.startOrResume(
          content: singleContent,
          progressService: service,
          random: Random(1),
        );
        expect(ctrl.currentItem?.itemId, itemId);
        while (ctrl.currentStep?.kind != LearnStepKind.finalTyping) {
          final step = ctrl.currentStep!;
          if (step.isCard) {
            expect(await ctrl.advance(), isTrue);
          } else if (step.isChoice) {
            expect(ctrl.submitChoice(step.correctAnswer), isTrue);
            expect(await ctrl.advance(), isTrue);
          } else if (step.isTyping) {
            expect(ctrl.submitTyping(step.correctAnswer), isTrue);
            expect(await ctrl.advance(), isTrue);
          }
        }

        for (final invalid in invalidInputs) {
          expect(ctrl.submitTyping(invalid), isFalse,
              reason: '$itemId invalid="$invalid"');
          ctrl.retryCurrentStep();
        }
        for (var i = 0; i < validInputs.length; i++) {
          final valid = validInputs[i];
          if (i == validInputs.length - 1) {
            expect(ctrl.submitTyping(valid), isTrue,
                reason: '$itemId valid="$valid"');
          } else {
            // submitTyping が成功すると _stepPassed になるため、複数パターンの場合は AnswerChecker も併用検証
            final q = ctrl.currentStep!.checkQuestion!;
            final res = AnswerChecker.check(q, valid, nouns: real.nouns);
            expect(
                res.exactMatch ||
                    (res.allItemsCorrect && res.genderErrors.isEmpty),
                isTrue,
                reason: '$itemId valid="$valid"');
          }
        }
        expect(await ctrl.advance(), isTrue);
      }

      await verifyControllerFinalTyping(
        itemId: 'intro_ser',
        validInputs: const ['ser'],
        invalidInputs: const ['soy', 'eres'],
      );
      await verifyControllerFinalTyping(
        itemId: 'verb_ir',
        validInputs: const ['ir'],
        invalidInputs: const ['vas', 'voy'],
      );
      await verifyControllerFinalTyping(
        itemId: 'verb_leer',
        validInputs: const ['leer'],
        invalidInputs: const ['lees', 'leo'],
      );
      await verifyControllerFinalTyping(
        itemId: 'noun_viaje',
        validInputs: const ['el viaje'],
        invalidInputs: const ['viaje', 'la viaje'],
      );
      await verifyControllerFinalTyping(
        itemId: 'noun_agua',
        validInputs: const ['el agua'],
        invalidInputs: const ['agua', 'la agua'],
      );
      await verifyControllerFinalTyping(
        itemId: 'noun_vacaciones',
        validInputs: const ['las vacaciones'],
        invalidInputs: const ['vacaciones', 'la vacaciones'],
      );
    });
  });
}
