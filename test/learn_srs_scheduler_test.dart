import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/learn_scheduler.dart';
import 'package:language_quest/logic/learn_session.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

void main() {
  final baseTime = DateTime.utc(2026, 6, 1, 9);

  ContentRepository buildContent() {
    return ContentRepository(
      items: const [
        LearningItem(
          itemId: 'verb_tener',
          type: 'verb',
          word: 'tener',
          meaningJa: '持つ',
          difficultyLevel: 1,
          forms: ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen', 'tener'],
        ),
        LearningItem(
          itemId: 'verb_comer',
          type: 'verb',
          word: 'comer',
          meaningJa: '食べる',
          difficultyLevel: 1,
          forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
        ),
        LearningItem(
          itemId: 'verb_vivir',
          type: 'verb',
          word: 'vivir',
          meaningJa: '住む',
          difficultyLevel: 1,
          forms: ['vivo', 'vives', 'vive', 'vivimos', 'viven', 'vivir'],
        ),
        LearningItem(
          itemId: 'noun_casa',
          type: 'noun',
          word: 'casa',
          meaningJa: '家',
          difficultyLevel: 1,
          forms: ['casa', 'casas'],
        ),
        LearningItem(
          itemId: 'adv_siempre',
          type: 'adverb',
          word: 'siempre',
          meaningJa: 'いつも',
          difficultyLevel: 1,
          forms: ['siempre'],
        ),
      ],
      questions: [
        question(
          'q_1',
          ['adv_siempre', 'verb_comer'],
          answer: 'Siempre como pan.',
          level: 1,
        ),
      ],
    );
  }

  group('LearnScheduler 単体テスト', () {
    test('優先度計算：不正解後・出題目安超過は高重み、正解直後・未到達は低重み、完了済みは0', () {
      final completed = LearnWordTempState(itemId: 'a', completed: true);
      expect(LearnScheduler.computePriorityWeight(completed, now: baseTime), 0.0);

      final unseen = LearnWordTempState.initial('unseen');
      final wUnseen = LearnScheduler.computePriorityWeight(unseen, now: baseTime);

      final overdueCorrect = LearnWordTempState(
        itemId: 'overdue',
        lastShownAt: baseTime.subtract(const Duration(seconds: 60)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 55)),
        nextDueAt: baseTime.subtract(const Duration(seconds: 10)),
      );
      final wOverdue =
          LearnScheduler.computePriorityWeight(overdueCorrect, now: baseTime);

      final overdueMistake = LearnWordTempState(
        itemId: 'mistake',
        lastShownAt: baseTime.subtract(const Duration(seconds: 60)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 20)),
        nextDueAt: baseTime.subtract(const Duration(seconds: 5)),
        lastAttemptIncorrect: true,
      );
      final wMistake =
          LearnScheduler.computePriorityWeight(overdueMistake, now: baseTime);

      final recentCorrect = LearnWordTempState(
        itemId: 'recent',
        lastShownAt: baseTime.subtract(const Duration(seconds: 3)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 2)),
        nextDueAt: baseTime.add(const Duration(seconds: 28)),
      );
      final wRecent =
          LearnScheduler.computePriorityWeight(recentCorrect, now: baseTime);

      expect(wMistake, greaterThan(wOverdue));
      expect(wOverdue, greaterThan(wUnseen));
      expect(wUnseen, greaterThan(wRecent));
      expect(wRecent, greaterThanOrEqualTo(LearnScheduler.minWeight));
    });

    test('重み付きランダム抽選：高優先度が多く選ばれ、低優先度も確率的に枯渇しない', () {
      final high = LearnWordTempState(
        itemId: 'high',
        lastShownAt: baseTime.subtract(const Duration(seconds: 120)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 30)),
        nextDueAt: baseTime.subtract(const Duration(seconds: 10)),
        lastAttemptIncorrect: true,
      );
      final low = LearnWordTempState(
        itemId: 'low',
        lastShownAt: baseTime.subtract(const Duration(seconds: 2)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 1)),
        nextDueAt: baseTime.add(const Duration(seconds: 60)),
      );

      final rng = Random(42);
      var highHits = 0;
      var lowHits = 0;
      for (var i = 0; i < 600; i++) {
        final picked = LearnScheduler.pickWeightedNext(
          [high, low],
          now: baseTime,
          random: rng,
        )!;
        if (picked.itemId == 'high') {
          highHits++;
        } else {
          lowHits++;
        }
      }
      expect(highHits, greaterThan(lowHits * 4));
      expect(lowHits, greaterThan(0));
    });

    test('全候補が次回出題目安に未到達でも待機せずフォールバック抽選で必ず1語を返す', () {
      final nearDue = LearnWordTempState(
        itemId: 'near',
        lastShownAt: baseTime.subtract(const Duration(seconds: 10)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 8)),
        nextDueAt: baseTime.add(const Duration(seconds: 5)),
      );
      final farDue = LearnWordTempState(
        itemId: 'far',
        lastShownAt: baseTime.subtract(const Duration(seconds: 10)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 8)),
        nextDueAt: baseTime.add(const Duration(seconds: 150)),
      );

      final rng = Random(9);
      var nearHits = 0;
      for (var i = 0; i < 300; i++) {
        final picked = LearnScheduler.pickWeightedNext(
          [nearDue, farDue],
          now: baseTime,
          random: rng,
        );
        expect(picked, isNotNull);
        if (picked!.itemId == 'near') nearHits++;
      }
      expect(nearHits, greaterThan(150));
    });
  });

  group('並行学習・段階分散・旧データ互換・正式SRS分離', () {
    test('最大5単語が並行して出題され、異なる単語の学習段階が混在し、活用形練習も個別分散される', () async {
      final c = buildContent();
      final clock = FakeClock(baseTime);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: clock.call,
        content: c,
      );
      final ctrl = await LearnSessionController.startOrResume(
        content: c,
        progressService: service,
        random: Random(123),
      );
      expect(ctrl.totalWords, 5);

      final wordOrder = <String>[];
      final observedPairs = <String>{};
      final practiceEvents = <({String itemId, String stepId})>[];
      var sawInterleavedPractice = false;
      String? lastPracticeItem;

      var steps = 0;
      while (!ctrl.isFinished && steps < 200) {
        steps++;
        final itemId = ctrl.currentItem!.itemId;
        final step = ctrl.currentStep!;
        wordOrder.add(itemId);
        observedPairs.add('$itemId:${step.stageNumber}');

        if (step.stageNumber == 5) {
          if (lastPracticeItem != null && lastPracticeItem != itemId) {
            sawInterleavedPractice = true;
          }
          lastPracticeItem = itemId;
          practiceEvents.add((itemId: itemId, stepId: step.stepId));
        }

        // 段階6（最終入力式）は段階1〜5完了後にのみ出る
        if (step.stageNumber == 6) {
          final st = ctrl.currentWordState!;
          expect(st.hasCompletedStep('intro'), isTrue);
          expect(st.hasCompletedStep('es_to_ja'), isTrue);
          expect(st.hasCompletedStep('ja_to_es'), isTrue);
          expect(st.hasCompletedStep('usage'), isTrue);
        }

        if (step.isCard) {
          expect(await ctrl.advance(), isTrue);
        } else if (step.isChoice) {
          expect(ctrl.submitChoice(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        } else if (step.isTyping) {
          expect(ctrl.submitTyping(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        }
        clock.advance(const Duration(seconds: 6));
      }

      expect(ctrl.isFinished, isTrue);
      // 複数単語が切り替わりながら進んだこと
      expect(wordOrder.toSet().length, 5);
      var switches = 0;
      for (var i = 1; i < wordOrder.length; i++) {
        if (wordOrder[i] != wordOrder[i - 1]) switches++;
      }
      expect(switches, greaterThanOrEqualTo(10));
      expect(sawInterleavedPractice, isTrue);
      expect(practiceEvents.length, greaterThanOrEqualTo(10));

      // 正式な形態別SRSには一切影響せず、すべて初回復習待ちになっている
      for (final item in c.items) {
        expect(service.stateFor(item.itemId).learned, isTrue);
        expect(service.stateFor(item.itemId).srsStarted, isFalse);
        expect(service.stateFor(item.itemId).nextReviewAt, isNull);
      }
      expect(service.progress.formStates.values.every((f) => !f.srsStarted), isTrue);
    });

    test('旧 schedulingVersion == 1 の途中データを引き継いで完了済み段階をやり直さない', () async {
      final c = buildContent();
      final legacyJson = {
        'itemIds': [
          'verb_tener',
          'verb_comer',
          'verb_vivir',
          'noun_casa',
          'adv_siempre',
        ],
        'currentWordIndex': 1,
        'currentStepIndex': 2,
        'completedItemIds': ['verb_tener'],
      };
      final legacyProgress = Progress(
        states: {'verb_tener': readyForReviewState('verb_tener')},
        activeLearnSession: LearnSessionProgress.fromJson(legacyJson),
      );
      expect(legacyProgress.activeLearnSession!.schedulingVersion, 1);

      final service = await ProgressService.load(
        InMemoryProgressStore(legacyProgress),
        clock: FakeClock(baseTime).call,
        content: c,
      );
      final ctrl = await LearnSessionController.startOrResume(
        content: c,
        progressService: service,
        random: Random(5),
      );

      expect(ctrl.sessionProgress.schedulingVersion, 2);
      expect(ctrl.wordStates['verb_tener']!.completed, isTrue);
      // verb_comer のステップ 0（intro）, 1（es_to_ja）は完了済みとして引き継がれる
      expect(ctrl.wordStates['verb_comer']!.hasCompletedStep('intro'), isTrue);
      expect(ctrl.wordStates['verb_comer']!.hasCompletedStep('es_to_ja'), isTrue);
      expect(ctrl.wordStates['verb_comer']!.hasCompletedStep('ja_to_es'), isFalse);
      // 存在しなかった過去の正誤履歴は推測で作成しない
      expect(ctrl.wordStates['verb_comer']!.correctCount, 0);
      expect(ctrl.wordStates['verb_comer']!.incorrectCount, 0);
    });

    test('アプリ終了中の経過時間も再開時の優先度再計算に反映される', () async {
      final c = buildContent();
      final clock = FakeClock(baseTime);
      final store = InMemoryProgressStore();
      final s1 = await ProgressService.load(store, clock: clock.call, content: c);
      final c1 = await LearnSessionController.startOrResume(
        content: c,
        progressService: s1,
        random: Random(3),
      );
      final firstId = c1.currentItem!.itemId;
      await c1.advance(); // firstId を完了して次へ
      final savedBefore = s1.progress.activeLearnSession!.wordStates[firstId]!;
      expect(savedBefore.nextDueAt, isNotNull);

      // 5分経過させた新インスタンスで再開
      clock.advance(const Duration(minutes: 5));
      final s2 = await ProgressService.load(store, clock: clock.call, content: c);
      final loaded = s2.progress.activeLearnSession!.wordStates[firstId]!;
      final wBefore = LearnScheduler.computePriorityWeight(
        loaded,
        now: baseTime,
      );
      final wAfter = LearnScheduler.computePriorityWeight(
        loaded,
        now: clock.call(),
      );
      expect(wAfter, greaterThan(wBefore));
    });
  });
}
