import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/progress.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 4, 1, 12);

  ContentRepository buildContent({int count = 5}) {
    final items = [
      for (var i = 1; i <= count; i++)
        LearningItem(
          itemId: 'w$i',
          type: 'vocabulary',
          word: 'word$i',
          meaningJa: '意味$i',
          forms: ['word$i'],
        ),
    ];
    final questions = [
      for (var i = 1; i <= count; i++)
        question('q$i', ['w$i'], answer: 'Word$i.'),
    ];
    return ContentRepository(items: items, questions: questions);
  }

  Future<(ProgressService, FakeClock)> pumpHome(
    WidgetTester tester, {
    required ContentRepository content,
    required Progress initial,
    bool isMobile = false,
    Size viewport = const Size(390, 844),
    double dpr = 1.0,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);

    final clock = FakeClock(now);
    final service = await ProgressService.load(
      InMemoryProgressStore(initial),
      clock: clock.call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      key: ObjectKey(service),
      content: content,
      progressService: service,
      settingsService: StudySettingsService.inMemory(isMobile: isMobile),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    return (service, clock);
  }

  String expectedWordForShownMeaning(ContentRepository content) {
    for (final item in content.items) {
      if (find.text(item.meaningJa).evaluate().isNotEmpty) {
        return item.word;
      }
    }
    throw StateError('表示中の単語が見つかりません');
  }

  Future<void> answerCurrentTypingQuestion(
    WidgetTester tester,
    ContentRepository content, {
    String? overrideInput,
  }) async {
    final word = overrideInput ?? expectedWordForShownMeaning(content);
    await tester.enterText(find.byKey(const Key('answerInput')), word);
    await tester.tap(find.text('解答を確認'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('確定して'));
    await tester.pumpAndSettle();
  }

  Future<void> answerCurrentChoiceQuestionCorrectly(
    WidgetTester tester,
    ContentRepository content,
  ) async {
    final expected = expectedWordForShownMeaning(content);
    final cap = expected[0].toUpperCase() + expected.substring(1);
    final optionFinder = find.descendant(
      of: find.byType(OutlinedButton),
      matching: find.text(cap),
    );
    await tester.tap(optionFinder.first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();
  }

  test('1. SessionBuilder.build の includeReview / includeNew で復習のみ・新規のみを抽出できる',
      () {
    final content = buildContent(count: 4);
    final progress = Progress(states: {
      'w1': queuedState('w1', queuedAt: now),
      'w2': learnedState('w2',
          stage: 0, nextReviewAt: now.subtract(const Duration(minutes: 1))),
    });

    final reviewOnly = SessionBuilder.build(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      includeNew: false,
    );
    expect(reviewOnly.map((e) => e.anchorItemId).toSet(), {'w1', 'w2'});
    expect(reviewOnly.every((e) => e.reason != EntryReason.newItem), isTrue);

    final newOnly = SessionBuilder.build(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      includeReview: false,
    );
    expect(newOnly.map((e) => e.anchorItemId).toSet(), {'w3', 'w4'});
    expect(newOnly.every((e) => e.reason == EntryReason.newItem), isTrue);
  });

  testWidgets('2.3. 入力式：復習単語を全て終えると完了表示が出て、「ホームに戻る」でホーム再計算される', (tester) async {
    final content = buildContent(count: 4);
    final progress = Progress(states: {
      'w1': readyForReviewState('w1'),
      'w2': learnedState('w2',
          stage: 1, nextReviewAt: now.subtract(const Duration(minutes: 5))),
    });
    final (service, clock) =
        await pumpHome(tester, content: content, initial: progress);

    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    await answerCurrentTypingQuestion(tester, content);
    await answerCurrentTypingQuestion(tester, content);

    // 仕様13.2：完了表示は「全ての復習単語を終えました！」＋「ホームに戻る」のみ
    expect(find.byKey(const Key('allReviewsCompletedCard')), findsOneWidget);
    expect(find.text('全ての復習単語を終えました！'), findsOneWidget);
    expect(find.byKey(const Key('backToHomeButton')), findsOneWidget);
    expect(find.text('ホームに戻る'), findsOneWidget);
    expect(find.byKey(const Key('learnNewWordsButton')), findsNothing);
    expect(service.stateFor('w3').learned, isFalse);

    // 仕様13.3：完了画面表示中に次回復習期限（w1 の 15秒後）が到達しても正常処理され、ホーム復帰で再計算される
    clock.advance(const Duration(seconds: 16));
    await tester.tap(find.byKey(const Key('backToHomeButton')));
    await tester.pumpAndSettle();

    expect(find.text('Language Quest'), findsOneWidget);
    expect(find.text('復習を開始する（1単語・1形態）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('4. 選択式（390x844スマホ縦画面）：全対象完了後に完了画面→ホームで0語へ戻る', (tester) async {
    final content = buildContent(count: 4);
    final progress = Progress(states: {
      'w1': learnedState('w1',
          stage: 0, nextReviewAt: now.subtract(const Duration(minutes: 2))),
    });
    final (service, _) = await pumpHome(
      tester,
      content: content,
      initial: progress,
      isMobile: true,
    );

    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    await answerCurrentChoiceQuestionCorrectly(tester, content);

    expect(find.byKey(const Key('allReviewsCompletedCard')), findsOneWidget);
    expect(find.text('全ての復習単語を終えました！'), findsOneWidget);
    expect(find.byKey(const Key('backToHomeButton')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('backToHomeButton')));
    await tester.pumpAndSettle();

    expect(find.text('Language Quest'), findsOneWidget);
    expect(service.stateFor('w2').learned, isFalse);
    expect(find.text('復習を開始する（0単語・0形態）'), findsOneWidget);
  });

  testWidgets('5. 定着モード中に新たに期限到達した単語も連続出題され、無くなって初めて完了する（1問誤答してもすぐ繰り返されない）',
      (tester) async {
    final content = buildContent(count: 3);
    final progress = Progress(states: {
      'w1': learnedState('w1',
          stage: 0, nextReviewAt: now.subtract(const Duration(minutes: 1))),
      'w2': learnedState('w2',
          stage: 0, nextReviewAt: now.add(const Duration(seconds: 15))),
    });
    final (service, clock) =
        await pumpHome(tester, content: content, initial: progress);

    expect(find.text('復習を開始する（1単語・1形態）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    // w1 を誤答しても問題中の15秒や直後の再出題にならず、その間に20秒進んだ w2 へ移る
    clock.advance(const Duration(seconds: 16));
    await answerCurrentTypingQuestion(tester, content, overrideInput: 'wrong');
    expect(find.byKey(const Key('allReviewsCompletedCard')), findsNothing);
    expect(find.text('問題 2'), findsOneWidget);
    expect(service.stateFor('w1').inImmediateQueue, isFalse);

    await answerCurrentTypingQuestion(tester, content);
    // w2 確定時点でちょうど w1（確定時刻+15s）がまだ期限前なので一旦完了する
    expect(find.byKey(const Key('allReviewsCompletedCard')), findsOneWidget);
    expect(find.text('全ての復習単語を終えました！'), findsOneWidget);
  });
}
