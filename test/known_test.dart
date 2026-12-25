import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/review_level.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

/// 「覚えてる」ボタン：既に知っている単語を即座に最大段階（段階15・90日間隔）にする
void main() {
  final t0 = DateTime.utc(2026, 1, 1, 12);
  const ninetyDays = Duration(days: 90);

  group('ルール', () {
    void expectMaxed(MemoryState s, DateTime at) {
      expect(s.learned, isTrue);
      expect(s.srsStarted, isTrue);
      expect(s.reviewStage, SrsRules.lastStage);
      expect(ReviewLevel.of(s), ReviewLevel.max);
      expect(s.inImmediateQueue, isFalse);
      expect(s.queuedAt, isNull);
      expect(s.nextReviewAt, at.add(ninetyDays));
      expect(SrsRules.isMaxed(s), isTrue);
    }

    test('未学習の単語 → 最大段階（段階15・90日間隔）', () {
      final s = SrsRules.markKnown(MemoryState.initial('a'), t0);
      expectMaxed(s, t0);
      expect(s.correctCount, 0);
      expect(s.incorrectCount, 0);
    });

    test('即復習中の単語 → 即復習から外れて最大段階', () {
      final s = SrsRules.markKnown(queuedState('a', queuedAt: t0), t0);
      expectMaxed(s, t0);
      expect(s.incorrectCount, 1); // 履歴は変えない
    });

    test('途中の段階（10分）の単語 → 最大段階（段階15）', () {
      final before = learnedState('a', stage: 4, nextReviewAt: t0);
      expect(SrsRules.isMaxed(before), isFalse);
      expectMaxed(SrsRules.markKnown(before, t0), t0);
    });

    test('最大段階にした後に間違えると、1段階（30日・段階14）だけ下がり15秒後に再出題される', () {
      final known = SrsRules.markKnown(MemoryState.initial('a'), t0);
      final answeredAt = t0.add(ninetyDays);
      final wrong =
          SrsRules.applyAnswer(known, correct: false, answeredAt: answeredAt);
      expect(SrsRules.intervalForStage(wrong.reviewStage),
          const Duration(days: 30));
      expect(wrong.reviewStage, 13);
      expect(wrong.inImmediateQueue, isFalse);
      expect(wrong.nextReviewAt, answeredAt.add(const Duration(seconds: 15)));
    });

    test('90日の段階でも即復習中なら最大扱いにしない（ボタンを出す）', () {
      final s = learnedState('a', stage: 14, nextReviewAt: t0)
          .copyWith(inImmediateQueue: true, queuedAt: () => t0);
      expect(SrsRules.isMaxed(s), isFalse);
    });
  });

  group('保存（単語一覧の「覚えてる」）', () {
    test('最大段階にして保存し、冠詞の優先復習も解除する。他の単語は変えない', () async {
      final other = learnedState('b', stage: 2, nextReviewAt: t0);
      final store = InMemoryProgressStore(Progress.empty.copyWith(
        states: {'b': other},
        genderErrorCounts: {'a': 2},
        genderReviewPending: {'a'},
      ));
      final service =
          await ProgressService.load(store, clock: FakeClock(t0).call);

      expect(await service.markKnown('a'), isTrue);
      expect(SrsRules.isMaxed(service.stateFor('a')), isTrue);
      expect(service.progress.genderReviewPending, isEmpty);
      expect(service.progress.genderErrorCounts['a'], 2);
      expect(service.stateFor('b').reviewStage, 2);
      expect(store.saved.states['a']!.reviewStage, SrsRules.lastStage);
    });

    test('取り消すと元の状態（未学習・冠詞の優先復習）に戻る', () async {
      final store = InMemoryProgressStore(
          Progress.empty.copyWith(genderReviewPending: {'a'}));
      final service =
          await ProgressService.load(store, clock: FakeClock(t0).call);
      final previous = service.stateFor('a');

      await service.markKnown('a');
      expect(await service.restoreItem(previous, genderPending: true), isTrue);
      expect(service.stateFor('a').learned, isFalse);
      expect(service.progress.states.containsKey('a'), isFalse);
      expect(service.progress.genderReviewPending, {'a'});
      expect(store.saved.states.containsKey('a'), isFalse);
    });

    test('保存に失敗したら何も変えない', () async {
      final service = await ProgressService.load(FailingProgressStore(),
          clock: FakeClock(t0).call);
      expect(await service.markKnown('a'), isFalse);
      expect(service.stateFor('a').learned, isFalse);
    });
  });

  group('解答後の「覚えてる」', () {
    final content = ContentRepository(
      items: [item('quiero'), item('agua')],
      questions: [
        question('q1', ['quiero', 'agua']),
      ],
    );

    Future<(StudySession, ProgressService)> start() async {
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'quiero': learnedState('quiero', stage: 2, nextReviewAt: t0),
          'agua': learnedState('agua', stage: 2, nextReviewAt: t0),
        })),
        clock: FakeClock(t0).call,
      );
      final q = content.questions.first;
      final entries = [
        SessionEntry(
          question: q,
          reason: EntryReason.due,
          anchorItemId: 'quiero',
          evaluatedItemIds: q.targetItemIds,
        ),
      ];
      return (
        StudySession(entries: entries, progressService: service),
        service
      );
    }

    test('間違えた単語でも「覚えてる」で正解扱い・最大段階になり、他の単語は通常どおり', () async {
      final (session, service) = await start();
      session.check('quiero leche.'); // agua を間違える
      expect(session.judgments['agua'], isFalse);

      session.toggleKnown('agua');
      expect(session.isKnown('agua'), isTrue);
      expect(session.judgments['agua'], isTrue);
      final preview = session.previewChange('agua')!;
      expect(preview.afterLevel, ReviewLevel.max);
      expect(preview.summary, contains('※覚えてる'));

      await session.confirm();
      final agua = service.stateFor('agua');
      expect(SrsRules.isMaxed(agua), isTrue);
      expect(agua.correctCount, 2);
      expect(agua.incorrectCount, 0);
      // quiero は通常の期限到来正解で stage 2 -> 3（段階4）
      expect(service.stateFor('quiero').reviewStage, 3);
      final change =
          session.result.levelChanges.firstWhere((c) => c.itemId == 'agua');
      expect(change.known, isTrue);
      expect(change.afterLevel, ReviewLevel.max);
    });

    test('もう一度押すと取り消され、元の判定に戻る', () async {
      final (session, service) = await start();
      session.check('quiero leche.');
      session.toggleKnown('agua');
      session.toggleKnown('agua');
      expect(session.isKnown('agua'), isFalse);
      expect(session.judgments['agua'], isFalse);

      await session.confirm();
      expect(service.stateFor('agua').inImmediateQueue, isFalse);
      expect(service.stateFor('agua').nextReviewAt,
          t0.add(const Duration(seconds: 15)));
    });

    test('「覚えてる」の単語を不正解に切り替えると「覚えてる」も外れる', () async {
      final (session, service) = await start();
      session.check('quiero agua.');
      session.toggleKnown('agua');
      session.toggleItem('agua');
      expect(session.isKnown('agua'), isFalse);
      expect(session.judgments['agua'], isFalse);
      await session.confirm();
      expect(SrsRules.isMaxed(service.stateFor('agua')), isFalse);
    });

    test('解答確認前は押せない', () async {
      final (session, _) = await start();
      session.toggleKnown('agua');
      expect(session.isKnown('agua'), isFalse);
    });
  });

  group('画面', () {
    final content = ContentRepository(
      items: [
        item('quiero', forms: ['quiero']),
        item('agua', forms: ['agua']),
      ],
      questions: [
        question('q1', ['quiero', 'agua'], answer: 'Quiero agua.'),
      ],
    );

    Future<ProgressService> pumpApp(WidgetTester tester,
        {Progress initial = Progress.empty}) async {
      tester.view.physicalSize = const Size(2400, 4800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final service = await ProgressService.load(
        InMemoryProgressStore(initial),
        clock: FakeClock(t0).call,
      );
      await tester.pumpWidget(LanguageQuestApp(
        content: content,
        progressService: service,
        random: Random(1),
      ));
      return service;
    }

    testWidgets('判定欄の「覚えてる」を押して確定すると段階15になる', (tester) async {
      final service = await pumpApp(
        tester,
        initial: Progress(states: {
          'quiero': readyForReviewState('quiero'),
          'agua': readyForReviewState('agua'),
        }),
      );
      await tester.tap(find.byKey(const Key('startRetentionButton')));
      await tester.pumpAndSettle();

      for (var i = 0; i < 2; i++) {
        final isAgua = find.text('意味_agua').evaluate().isNotEmpty;
        await tester.enterText(
          find.byKey(const Key('answerInput')),
          isAgua ? 'leche' : 'quiero',
        );
        await tester.tap(find.text('解答を確認'));
        await tester.pumpAndSettle();

        if (isAgua) {
          final chip = find.byKey(const Key('known_agua'));
          await tester.ensureVisible(chip);
          await tester.tap(chip);
          await tester.pump();
          expect(find.text('覚えてる（段階15にする）'), findsOneWidget);
          expect(
            find.descendant(
                of: find.byKey(const Key('item_agua')),
                matching: find.textContaining('段階15 / 15（90日）　※覚えてる')),
            findsOneWidget,
          );
        }

        await tester.tap(find.textContaining('確定して'));
        await tester.pumpAndSettle();
      }
      expect(SrsRules.isMaxed(service.stateFor('agua')), isTrue);
      expect(SrsRules.isMaxed(service.stateFor('quiero')), isFalse);
    });

    testWidgets('単語一覧の「覚えてる」で段階15になり、「元に戻す」で取り消せる', (tester) async {
      final service = await pumpApp(tester);
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('known_agua')));
      await tester.pumpAndSettle();
      expect(SrsRules.isMaxed(service.stateFor('agua')), isTrue);
      expect(find.text('「agua」を段階15 / 15（90日）にしました'), findsOneWidget);
      expect(find.text('長期(9〜15) 1'), findsOneWidget);
      expect(find.byKey(const Key('known_agua')), findsNothing);
      expect(find.byKey(const Key('known_quiero')), findsOneWidget);

      await tester.tap(find.byKey(const Key('undoKnown')));
      await tester.pumpAndSettle();
      expect(service.stateFor('agua').learned, isFalse);
      expect(find.byKey(const Key('known_agua')), findsOneWidget);
      expect(find.text('未学習 2'), findsOneWidget);
    });

    testWidgets('ホームに戻ると「覚えてる」にした単語は未学習の数から外れる', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('known_agua')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      // 未学習単語 1語（長期記憶チャレンジの長期定着に 1単語・N形態）
      expect(find.text('1語'), findsOneWidget);
      expect(find.textContaining('1単語・'), findsWidgets);
    });
  });
}
