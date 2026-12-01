import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/level_rules.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

/// 「出題しない」：完全に出題しないカテゴリ
void main() {
  final t0 = DateTime.utc(2026, 1, 1, 12);

  group('保存データ', () {
    test('「出題しない」単語が保存・読み込みされる', () {
      final p = Progress.empty.copyWith(excludedItemIds: {'a', 'b'});
      final loaded = Progress.fromJson(p.toJson());
      expect(loaded.excludedItemIds, {'a', 'b'});
      expect(loaded.isExcluded('a'), isTrue);
      expect(loaded.isExcluded('c'), isFalse);
    });

    test('以前の形式（v3）のデータは「出題しない」なしで読み込める', () {
      final json = Progress.empty.toJson()
        ..['version'] = 3
        ..remove('excludedItemIds');
      expect(Progress.fromJson(json).excludedItemIds, isEmpty);
    });
  });

  group('出題', () {
    final content = ContentRepository(
      items: [item('a'), item('b'), item('c')],
      questions: [
        question('qa', ['a']),
        question('qb', ['b']),
        question('qc', ['c']),
        question('qac', ['a', 'c']),
      ],
    );

    List<SessionEntry> build(Progress progress) => SessionBuilder.build(
          content: content,
          progress: progress,
          now: t0,
          random: Random(1),
        );

    test('新規・復習期限・即復習のどれでも、出題のきっかけにしない', () {
      final progress = Progress.empty.copyWith(
        states: {
          'b': learnedState('b', stage: 3, nextReviewAt: t0), // 期限到来
          'c': queuedState('c', queuedAt: t0), // 即復習
        },
        excludedItemIds: {'a', 'b', 'c'},
      );
      expect(build(progress), isEmpty);
      expect(SessionBuilder.newCount(content: content, progress: progress), 0);
      expect(
          SessionBuilder.dueCount(
              content: content, progress: progress, now: t0),
          0);
      expect(
          SessionBuilder.immediateCount(content: content, progress: progress),
          0);
      expect(
          SessionBuilder.nextAvailableAt(content: content, progress: progress),
          isNull);
    });

    test('ほかの単語の例文に含まれても、記録の対象にしない', () {
      final progress = Progress.empty.copyWith(
        states: {
          'b': learnedState('b',
              stage: 7, nextReviewAt: t0.add(const Duration(days: 7))),
          'c': learnedState('c', stage: 3, nextReviewAt: t0),
        },
        excludedItemIds: {'a'},
      );
      final entries = build(progress);
      expect(entries.map((e) => e.anchorItemId), ['c']);
      for (final e in entries) {
        expect(e.evaluatedItemIds, isNot(contains('a')));
      }
    });

    test('「出題しない」以外の単語は今までどおり出題される', () {
      final entries = build(Progress.empty.copyWith(excludedItemIds: {'a'}));
      expect(entries.map((e) => e.anchorItemId).toSet(), {'b', 'c'});
    });
  });

  group('レベル解放', () {
    final content = ContentRepository(
      items: [item('a'), item('b'), item('x', level: 2)],
      questions: [
        question('qa', ['a']),
        question('qab', ['a', 'b']),
        question('qx', ['x'], level: 2),
      ],
    );

    test('「出題しない」単語は解放条件を満たしたものとして扱う', () {
      final p = Progress.empty.copyWith(excludedItemIds: {'a'});
      final lv1 = LevelRules.progressFor(content, p, 1);
      expect(lv1.itemsMet, 1);
      // 対象の単語がすべて「出題しない」の文章（qa）は習得済み扱い、qab は未習得
      expect(lv1.sentencesMet, 1);
      expect(LevelRules.resolveUnlockedLevel(content, p), 1);
    });

    test('Lv.1 の単語をすべて「出題しない」にすると Lv.2 が解放される', () {
      final p = Progress.empty.copyWith(excludedItemIds: {'a', 'b'});
      expect(LevelRules.progressFor(content, p, 1).complete, isTrue);
      expect(LevelRules.resolveUnlockedLevel(content, p), 2);
    });
  });

  group('単語一覧からの設定', () {
    test('記憶状態は変えずに止め、戻すと止めた時点から続ける', () async {
      final state = learnedState('a', stage: 3, nextReviewAt: t0);
      final store =
          InMemoryProgressStore(Progress.empty.copyWith(states: {'a': state}));
      final service =
          await ProgressService.load(store, clock: FakeClock(t0).call);

      expect(await service.setExcluded('a', true), isTrue);
      expect(store.saved.excludedItemIds, {'a'});
      expect(service.stateFor('a').reviewStage, 3);

      expect(await service.setExcluded('a', false), isTrue);
      expect(service.progress.excludedItemIds, isEmpty);
      expect(service.stateFor('a').reviewStage, 3);
      expect(service.stateFor('a').nextReviewAt, t0);
    });
  });

  group('解答後の「出題しない」', () {
    final content = ContentRepository(
      items: [item('quiero'), item('agua')],
      questions: [
        question('q1', ['quiero', 'agua']),
      ],
    );

    Future<(StudySession, ProgressService)> start() async {
      final service = await ProgressService.load(InMemoryProgressStore(),
          clock: FakeClock(t0).call);
      final q = content.questions.first;
      final entries = [
        SessionEntry(
          question: q,
          reason: EntryReason.newItem,
          anchorItemId: 'quiero',
          evaluatedItemIds: q.targetItemIds,
        ),
      ];
      return (
        StudySession(entries: entries, progressService: service),
        service
      );
    }

    test('確定すると今後出題しない。今回の判定はそのまま記録する', () async {
      final (session, service) = await start();
      session.check('quiero leche.'); // agua を間違える
      session.toggleExcluded('agua');
      expect(session.isExcluded('agua'), isTrue);
      expect(session.judgments['agua'], isFalse);
      expect(session.previewChange('agua')!.summary, contains('出題しない'));

      await session.confirm();
      expect(service.progress.isExcluded('agua'), isTrue);
      expect(service.progress.isExcluded('quiero'), isFalse);
      expect(service.stateFor('agua').incorrectCount, 1);
      expect(
          session.result.levelChanges
              .firstWhere((c) => c.itemId == 'agua')
              .excluded,
          isTrue);
    });

    test('「覚えてる」とはどちらか一方だけ', () async {
      final (session, service) = await start();
      session.check('quiero leche.');
      session.toggleKnown('agua');
      session.toggleExcluded('agua');
      expect(session.isKnown('agua'), isFalse);
      expect(session.judgments['agua'], isFalse); // 覚えてる前の判定に戻る
      session.toggleKnown('agua');
      expect(session.isExcluded('agua'), isFalse);

      await session.confirm();
      expect(service.progress.isExcluded('agua'), isFalse);
      expect(SrsRules.isMaxed(service.stateFor('agua')), isTrue);
    });

    test('もう一度押すと取り消される', () async {
      final (session, service) = await start();
      session.check('quiero agua.');
      session.toggleExcluded('agua');
      session.toggleExcluded('agua');
      await session.confirm();
      expect(service.progress.excludedItemIds, isEmpty);
    });
  });

  group('画面', () {
    final content = ContentRepository(
      items: [
        item('quiero', forms: ['quiero']),
        item('agua', forms: ['agua']),
        item('leche', forms: ['leche']),
      ],
      questions: [
        question('q1', ['quiero', 'agua'], answer: 'Quiero agua.'),
        question('q2', ['leche'], answer: 'Leche.'),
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

    testWidgets('単語一覧で「出題しない」→ 停止中の表示・件数、「出題に戻す」で再開', (tester) async {
      final service = await pumpApp(tester);
      expect(find.text('3語'), findsOneWidget); // 未学習単語
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      expect(find.text('出題しない 0'), findsOneWidget);

      await tester.tap(find.byKey(const Key('exclude_leche')));
      await tester.pumpAndSettle();
      expect(service.progress.isExcluded('leche'), isTrue);
      expect(find.text('「leche」を出題しないようにしました'), findsOneWidget);
      expect(find.text('出題しない 1'), findsOneWidget);
      expect(find.text('出題しない（未学習 のまま停止中）'), findsOneWidget);
      expect(find.byKey(const Key('known_leche')), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const Key('exclude_leche')),
              matching: find.text('出題に戻す')),
          findsOneWidget);

      // ホームの未学習の数から外れる
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('2語'), findsOneWidget);

      // 出題に戻す
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('exclude_leche')));
      await tester.pumpAndSettle();
      expect(service.progress.isExcluded('leche'), isFalse);
      expect(find.text('「leche」を出題に戻しました'), findsOneWidget);
    });

    testWidgets('「元に戻す」で取り消せる', (tester) async {
      final service = await pumpApp(tester);
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('exclude_agua')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('undoExclude')));
      await tester.pumpAndSettle();
      expect(service.progress.isExcluded('agua'), isFalse);
      expect(find.text('出題しない 0'), findsOneWidget);
    });

    testWidgets('判定欄の「出題しない」を押して確定すると、今後出題されない', (tester) async {
      final service = await pumpApp(
        tester,
        initial: Progress.empty.copyWith(states: {
          'quiero': readyForReviewState('quiero'),
          'agua': readyForReviewState('agua'),
          'leche': readyForReviewState('leche'),
        }),
      );
      await tester.tap(find.byKey(const Key('startRetentionButton')));
      await tester.pumpAndSettle();
      final word = find.text('意味_agua').evaluate().isNotEmpty
          ? 'agua'
          : find.text('意味_leche').evaluate().isNotEmpty
              ? 'leche'
              : 'quiero';
      await tester.enterText(find.byKey(const Key('answerInput')), word);
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();

      final chip = find.byKey(Key('exclude_$word'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
      expect(find.text('出題しない（今後は出さない）'), findsOneWidget);
      expect(find.textContaining('→ 出題しない（今後は出題しません）'), findsOneWidget);

      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
      expect(service.progress.isExcluded(word), isTrue);
    });

    testWidgets('「出題しない」単語が例文に含まれた場合は、記録しないことを表示する', (tester) async {
      // agua を「出題しない」にしても、quiero が段階5以上で例文 q1 が選ばれれば agua が含まれる
      final service = await pumpApp(
        tester,
        initial: Progress.empty.copyWith(
          states: {
            'quiero': learnedState('quiero', stage: 4, nextReviewAt: t0)
          },
          excludedItemIds: {'agua', 'leche'},
        ),
      );
      await tester.tap(find.byKey(const Key('startRetentionButton')));
      await tester.pumpAndSettle();
      expect(find.text('問題 1'), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('answerInput')), 'quiero agua');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(find.text('意味_agua（出題しない単語のため記録しません）'), findsOneWidget);
      expect(find.byKey(const Key('exclude_agua')), findsNothing);

      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
      expect(service.stateFor('agua').learned, isFalse);
      expect(service.stateFor('quiero').learned, isTrue);
    });

    testWidgets('単語一覧ヘッダーの集計から「出題しない」単語は除外され、戻すと復活する', (tester) async {
      await pumpApp(
        tester,
        initial: Progress.empty.copyWith(
          states: {'agua': learnedState('agua', stage: 0, nextReviewAt: t0)},
        ),
      );
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();

      expect(find.text('短期(1〜4) 1'), findsOneWidget);
      expect(find.text('未学習 2'), findsOneWidget);
      expect(find.text('出題しない 0'), findsOneWidget);

      // 短期（Lv.1）の agua を除外
      await tester.tap(find.byKey(const Key('exclude_agua')));
      await tester.pumpAndSettle();
      expect(find.text('短期(1〜4) 0'), findsOneWidget);
      expect(find.text('未学習 2'), findsOneWidget);
      expect(find.text('出題しない 1'), findsOneWidget);

      // 未学習の leche も除外
      await tester.tap(find.byKey(const Key('exclude_leche')));
      await tester.pumpAndSettle();
      expect(find.text('短期(1〜4) 0'), findsOneWidget);
      expect(find.text('未学習 1'), findsOneWidget);
      expect(find.text('出題しない 2'), findsOneWidget);

      // agua を出題に戻す
      await tester.tap(find.byKey(const Key('exclude_agua')));
      await tester.pumpAndSettle();
      expect(find.text('短期(1〜4) 1'), findsOneWidget);
      expect(find.text('未学習 1'), findsOneWidget);
      expect(find.text('出題しない 1'), findsOneWidget);
    });
  });
}
