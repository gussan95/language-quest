import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/screens/word_list_screen.dart';
import 'package:language_quest/speech/speech_services.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final t0 = DateTime.utc(2026, 6, 1, 12);

  ContentRepository buildContent() {
    return ContentRepository(
      items: const [
        LearningItem(
          itemId: 'w_unlearned',
          type: 'vocabulary',
          word: 'uno_word',
          meaningJa: '意味_未学習',
          difficultyLevel: 1,
          forms: ['uno_word'],
        ),
        LearningItem(
          itemId: 'w_inprog',
          type: 'vocabulary',
          word: 'dos_word',
          meaningJa: '意味_学習途中',
          difficultyLevel: 1,
          forms: ['dos_word'],
        ),
        LearningItem(
          itemId: 'w_ready',
          type: 'vocabulary',
          word: 'tres_word',
          meaningJa: '意味_初回復習待ち',
          difficultyLevel: 1,
          forms: ['tres_word'],
        ),
        LearningItem(
          itemId: 'w_short',
          type: 'vocabulary',
          word: 'cuatro_word',
          meaningJa: '意味_短期',
          difficultyLevel: 2,
          forms: ['cuatro_word'],
        ),
        LearningItem(
          itemId: 'w_mid',
          type: 'vocabulary',
          word: 'cinco_word',
          meaningJa: '意味_中期',
          difficultyLevel: 2,
          forms: ['cinco_word'],
        ),
        LearningItem(
          itemId: 'w_long',
          type: 'vocabulary',
          word: 'seis_word',
          meaningJa: '意味_長期',
          difficultyLevel: 2,
          forms: ['seis_word'],
        ),
        LearningItem(
          itemId: 'w_known',
          type: 'vocabulary',
          word: 'siete_word',
          meaningJa: '意味_覚えてる',
          difficultyLevel: 2,
          forms: ['siete_word'],
        ),
        LearningItem(
          itemId: 'w_excl',
          type: 'vocabulary',
          word: 'ocho_word',
          meaningJa: '意味_除外',
          difficultyLevel: 1,
          forms: ['ocho_word'],
        ),
      ],
      questions: [
        for (final id in [
          'w_unlearned',
          'w_inprog',
          'w_ready',
          'w_short',
          'w_mid',
          'w_long',
          'w_known',
          'w_excl',
        ])
          question('q_$id', [id]),
      ],
    );
  }

  Progress buildRichProgress() {
    return Progress(
      unlockedLevel: 2,
      activeLearnSession: LearnSessionProgress(
        itemIds: const ['w_inprog'],
        currentWordIndex: 0,
        currentStepIndex: 1,
      ),
      excludedItemIds: const {'w_excl'},
      states: {
        'w_ready': readyForReviewState('w_ready'),
        'w_short': learnedState('w_short', stage: 2, nextReviewAt: t0),
        'w_mid': learnedState('w_mid', stage: 5, nextReviewAt: t0),
        'w_long': learnedState('w_long', stage: 10, nextReviewAt: t0),
        'w_known': SrsRules.markKnown(MemoryState.initial('w_known'), t0),
      },
    );
  }

  Future<(ProgressService, InMemoryProgressStore)> pumpWordList(
    WidgetTester tester, {
    required ContentRepository content,
    required Progress initial,
  }) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = InMemoryProgressStore(initial);
    final service = await ProgressService.load(
      store,
      clock: FakeClock(t0).call,
      content: content,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: WordListScreen(
            content: content,
            progressService: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (service, store);
  }

  void expectVisibleWords(List<String> expectedIds) {
    const allIds = [
      'w_unlearned',
      'w_inprog',
      'w_ready',
      'w_short',
      'w_mid',
      'w_long',
      'w_known',
      'w_excl',
    ];
    for (final id in allIds) {
      expect(
        find.byKey(Key('word_$id')),
        expectedIds.contains(id) ? findsOneWidget : findsNothing,
        reason: 'expected visible=$expectedIds, checking $id',
      );
    }
  }

  group('単語一覧のカテゴリ絞り込み', () {
    testWidgets('各カテゴリ件数が正しく、タップで該当単語のみ表示・再タップで解除・別カテゴリ切替ができる',
        (tester) async {
      final initial = buildRichProgress();
      final (service, store) = await pumpWordList(
        tester,
        content: buildContent(),
        initial: initial,
      );

      // 初期状態は「すべて」が選択され、全件と各カテゴリの正確な件数を表示する
      expect(find.text('すべて 8'), findsOneWidget);
      expect(find.text('未学習 1'), findsOneWidget);
      expect(find.text('学習途中 1'), findsOneWidget);
      expect(find.text('初回復習待ち 1'), findsOneWidget);
      expect(find.text('短期(1〜4) 1'), findsOneWidget);
      expect(find.text('中期(5〜8) 1'), findsOneWidget);
      expect(find.text('長期(9〜15) 2'), findsOneWidget);
      expect(find.text('覚えてる 1'), findsOneWidget);
      expect(find.text('出題しない 1'), findsOneWidget);
      expectVisibleWords(const [
        'w_unlearned',
        'w_inprog',
        'w_ready',
        'w_short',
        'w_mid',
        'w_long',
        'w_known',
        'w_excl',
      ]);
      expect(find.byKey(const Key('activeCategoryFilterLabel')), findsNothing);

      // 未学習（Lv.1 のみ表示され Lv.2 見出しは非表示になる）
      await tester.tap(find.byKey(const Key('unlearnedCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_unlearned']);
      expect(find.text('絞り込み中：未学習（再タップで解除）'), findsOneWidget);
      expect(find.text('単語難易度 Lv.1'), findsOneWidget);
      expect(find.text('単語難易度 Lv.2'), findsNothing);

      // 同じカテゴリを再度タップすると絞り込み解除（「すべて」に戻る）
      await tester.tap(find.byKey(const Key('unlearnedCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const [
        'w_unlearned',
        'w_inprog',
        'w_ready',
        'w_short',
        'w_mid',
        'w_long',
        'w_known',
        'w_excl',
      ]);
      expect(find.byKey(const Key('activeCategoryFilterLabel')), findsNothing);

      // 学習途中 → 初回復習待ち → 短期 → 中期 → 長期 → 覚えてる → 出題しない → すべて
      await tester.tap(find.byKey(const Key('inProgressCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_inprog']);

      await tester.tap(find.byKey(const Key('readyCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_ready']);

      await tester.tap(find.byKey(const Key('shortTermCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_short']);
      expect(find.text('単語難易度 Lv.1'), findsNothing);
      expect(find.text('単語難易度 Lv.2'), findsOneWidget);

      await tester.tap(find.byKey(const Key('midTermCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_mid']);

      await tester.tap(find.byKey(const Key('longTermCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_long', 'w_known']);

      await tester.tap(find.byKey(const Key('knownCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_known']);

      await tester.tap(find.byKey(const Key('excludedCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_excl']);

      await tester.tap(find.byKey(const Key('allCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const [
        'w_unlearned',
        'w_inprog',
        'w_ready',
        'w_short',
        'w_mid',
        'w_long',
        'w_known',
        'w_excl',
      ]);

      // 絞り込み操作を何度行っても学習状態や SRS は一切変更・保存されない
      expect(store.saveCount, 0);
      expect(service.progress.states.keys, initial.states.keys);
      expect(service.progress.excludedItemIds, initial.excludedItemIds);
      for (final id in initial.states.keys) {
        expect(service.stateFor(id).reviewStage, initial.states[id]!.reviewStage);
        expect(
          service.stateFor(id).nextReviewAt,
          initial.states[id]!.nextReviewAt,
        );
      }
    });

    testWidgets('該当単語が0件のカテゴリ選択時は0件メッセージを表示し、解除できる', (tester) async {
      await pumpWordList(
        tester,
        content: buildContent(),
        initial: Progress.empty,
      );

      expect(find.text('すべて 8'), findsOneWidget);
      expect(find.text('未学習 8'), findsOneWidget);
      expect(find.text('覚えてる 0'), findsOneWidget);

      await tester.tap(find.byKey(const Key('knownCount')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emptyFilteredWords')), findsOneWidget);
      expect(find.text('「覚えてる」に該当する単語はありません'), findsOneWidget);
      expectVisibleWords(const []);

      await tester.tap(find.byKey(const Key('clearCategoryFilterButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emptyFilteredWords')), findsNothing);
      expectVisibleWords(const [
        'w_unlearned',
        'w_inprog',
        'w_ready',
        'w_short',
        'w_mid',
        'w_long',
        'w_known',
        'w_excl',
      ]);
    });

    testWidgets('絞り込み中に単語の学習状態を変更すると、表示内容と件数が即座に更新される', (tester) async {
      await pumpWordList(
        tester,
        content: buildContent(),
        initial: buildRichProgress(),
      );

      // 「未学習」で絞り込み中に「覚えてる」を押すと、未学習は0件になり、覚えてる件数が増える
      await tester.tap(find.byKey(const Key('unlearnedCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_unlearned']);

      await tester.tap(find.byKey(const Key('known_w_unlearned')));
      await tester.pumpAndSettle();
      expect(find.text('未学習 0'), findsOneWidget);
      expect(find.text('覚えてる 2'), findsOneWidget);
      expect(find.text('長期(9〜15) 3'), findsOneWidget);
      expect(find.byKey(const Key('emptyFilteredWords')), findsOneWidget);

      // 「覚えてる」へ切り替えると先ほど登録した w_unlearned も表示される
      await tester.tap(find.byKey(const Key('knownCount')));
      await tester.pumpAndSettle();
      expectVisibleWords(const ['w_unlearned', 'w_known']);
    });
  });
}
