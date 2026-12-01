import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

import 'helpers.dart';

void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock(DateTime.utc(2026, 1, 1, 12));
  });

  Future<(StudySession, ProgressService, InMemoryProgressStore)> start(
    ContentRepository content, {
    Progress initial = Progress.empty,
  }) async {
    final s = InMemoryProgressStore(initial);
    final service = await ProgressService.load(s, clock: clock.call);
    final entries = SessionBuilder.build(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(42),
    );
    return (
      StudySession(entries: entries, progressService: service),
      service,
      s,
    );
  }

  Future<(StudySession, ProgressService, InMemoryProgressStore)> startQuestion(
    ContentRepository content,
    Question q, {
    Progress initial = Progress.empty,
  }) async {
    final s = InMemoryProgressStore(initial);
    final service = await ProgressService.load(s, clock: clock.call);
    final entry = SessionEntry(
      question: q,
      reason: EntryReason.newItem,
      anchorItemId: q.targetItemIds.first,
      evaluatedItemIds: q.targetItemIds,
    );
    return (
      StudySession(entries: [entry], progressService: service),
      service,
      s,
    );
  }

  /// 正解文を入力する（[wrongItems] の語は別の語に置き換える）
  Future<void> answer(
    StudySession session, {
    Set<String> wrongItems = const {},
  }) async {
    final q = session.current.question;
    final words = [
      for (final id in q.targetItemIds)
        wrongItems.contains(id) ? 'zzz' : q.targetWordForms[id]!.first,
    ];
    session.check('${words.join(' ')}.');
    await session.confirm();
  }

  final threeWords = ContentRepository(
    items: [item('quiero'), item('beber'), item('agua')],
    questions: [
      question('q1', ['quiero', 'beber', 'agua']),
    ],
  );

  test('[2] 解答確認前は確定できず、記録もされない', () async {
    final (session, service, store) = await start(sampleContent(3));
    expect(session.isChecked, isFalse);
    expect(await session.confirm(), ConfirmStatus.ignored);
    expect(store.saveCount, 0);
    expect(service.progress.states, isEmpty);
  });

  test('[6][7][24] 間違えた単語だけ下がり、正解した単語は上がる（独立して更新）', () async {
    final initial = Progress(states: {
      'quiero': learnedState('quiero', stage: 2, nextReviewAt: clock.now),
      'beber': learnedState('beber', stage: 2, nextReviewAt: clock.now),
      'agua': learnedState('agua', stage: 2, nextReviewAt: clock.now),
    });
    final (session, service, _) = await startQuestion(
      threeWords,
      threeWords.questions.first,
      initial: initial,
    );
    await answer(session, wrongItems: {'agua'});
    expect(service.stateFor('quiero').reviewStage, 3);
    expect(service.stateFor('beber').reviewStage, 3);
    expect(service.stateFor('agua').reviewStage, 1);
    expect(service.stateFor('agua').inImmediateQueue, isFalse);
    expect(service.stateFor('agua').nextReviewAt,
        clock.now.add(const Duration(seconds: 15)));
    expect(service.stateFor('quiero').inImmediateQueue, isFalse);
    expect(service.stateFor('quiero').nextReviewAt,
        clock.now.add(const Duration(minutes: 3)));
    expect(session.result.wordCorrectCount, 2);
    expect(session.result.wordIncorrectCount, 1);
  });

  test('[19] 確定は1問につき1回だけ記録される（二重送信しない）', () async {
    final (session, service, store) =
        await startQuestion(threeWords, threeWords.questions.first);
    session.check('quiero beber agua.');
    final first = session.confirm();
    final second = session.confirm();
    expect(await second, ConfirmStatus.ignored);
    expect(await first, ConfirmStatus.saved);
    expect(store.saveCount, 1);
    expect(service.stateFor('agua').correctCount, 1);
    expect(session.result.correctCount, 1);
  });

  test('単語を1つでも間違えた問題は不正解の問題として数える', () async {
    final (session, _, _) =
        await startQuestion(threeWords, threeWords.questions.first);
    await answer(session, wrongItems: {'beber'});
    expect(session.result.correctCount, 0);
    expect(session.result.incorrectCount, 1);
  });

  test('自動判定はタップで修正でき、修正後の判定で記録される', () async {
    final (session, service, _) =
        await startQuestion(threeWords, threeWords.questions.first);
    session.check('quiero beber leche');
    expect(session.judgments['agua'], isFalse);
    session.toggleItem('agua'); // 別解として正しいと判断した場合
    session.setSentenceAccepted(true);
    expect(session.questionCorrect, isTrue);
    await session.confirm();
    expect(service.stateFor('agua').inImmediateQueue, isFalse);
    expect(session.result.correctCount, 1);
  });

  test('単語は合っていても文が正解例と異なる場合、文の正解は自分で認めたときだけ', () async {
    final (session, service, _) =
        await startQuestion(threeWords, threeWords.questions.first);
    session.check('agua quiero beber');
    expect(session.judgments.values, everyElement(isTrue));
    expect(session.questionCorrect, isFalse);
    await session.confirm();
    expect(session.result.incorrectCount, 1);
    // 単語ごとの記憶状態は正解として更新される
    expect(service.stateFor('agua').level, 2);
  });

  test('[18] セッション途中で期限が来た単語があっても出題リストは変わらない', () async {
    final content = sampleContent(30);
    // item_1..10 が期限到来、item_11..30 はセッション開始5分後に期限到達する想定
    final initial = Progress(states: {
      for (var i = 1; i <= 30; i++)
        'item_$i': learnedState(
          'item_$i',
          stage: 1,
          nextReviewAt:
              i <= 10 ? clock.now : clock.now.add(const Duration(minutes: 5)),
        ),
    });
    final (session, service, _) = await start(content, initial: initial);
    final ids = session.entries.map((e) => e.question.questionId).toList();
    final firstItem = session.current.anchorItemId;

    await answer(session, wrongItems: {firstItem}); // 15秒後に再出題予定
    clock.advance(const Duration(minutes: 10));
    while (!session.isFinished) {
      await answer(session);
    }

    expect(session.entries.map((e) => e.question.questionId).toList(), ids);
    expect(session.result.answeredCount, 10);

    // firstItem は 12:00:15 期限、セッション途中で期限到達した item_11..30 は 12:05:00 期限のため firstItem が先頭に出る
    final next = SessionBuilder.build(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(7),
      includeNew: false,
    );
    expect(next.first.anchorItemId, firstItem);
    expect(next.first.reason, EntryReason.due);
  });

  test('初回復習待ち → 15秒後 → 30秒後… 誤答時も即復習ではなく15秒後に再出題される', () async {
    final content = sampleContent(1);
    final store = InMemoryProgressStore(
      Progress(states: {'item_1': readyForReviewState('item_1')}),
    );
    Future<StudySession> newSession() async {
      final service = await ProgressService.load(store, clock: clock.call);
      final entries = SessionBuilder.build(
        content: content,
        progress: service.progress,
        now: service.now(),
        random: Random(1),
        includeNew: false,
      );
      return StudySession(entries: entries, progressService: service);
    }

    // 初回回答（不正解でも仕様により段階1・15秒後に設定）
    var s = await newSession();
    expect(s.entries.single.reason, EntryReason.firstReview);
    await answer(s, wrongItems: {'item_1'});
    expect(store.saved.stateFor('item_1').srsStarted, isTrue);
    expect(store.saved.stateFor('item_1').reviewStage, 0);
    expect(store.saved.stateFor('item_1').nextReviewAt,
        clock.now.add(const Duration(seconds: 15)));

    // 15秒後に誤答 → 即復習キューに入らず15秒後に再出題
    clock.advance(const Duration(seconds: 15));
    s = await newSession();
    await answer(s, wrongItems: {'item_1'});
    expect(store.saved.stateFor('item_1').inImmediateQueue, isFalse);
    expect(store.saved.stateFor('item_1').nextReviewAt,
        clock.now.add(const Duration(seconds: 15)));

    // 14秒経過時点ではまだ出題されない
    clock.advance(const Duration(seconds: 14));
    s = await newSession();
    expect(s.entries, isEmpty);

    // 15秒経過後に出題され、正解すると段階2（30秒）へ進む
    clock.advance(const Duration(seconds: 1));
    s = await newSession();
    expect(s.entries.single.reason, EntryReason.due);
    await answer(s);
    expect(store.saved.stateFor('item_1').nextReviewAt,
        clock.now.add(const Duration(seconds: 30)));
  });

  test('[20] 再起動後も記憶状態・誤答後15秒再出題の期限が保持される', () async {
    final initial = Progress(states: {
      'item_1': learnedState('item_1', stage: 2, nextReviewAt: clock.now),
      'item_2': learnedState('item_2', stage: 2, nextReviewAt: clock.now),
    });
    final (session, _, store) = await start(sampleContent(2), initial: initial);
    final firstItem = session.current.anchorItemId;
    await answer(session, wrongItems: {firstItem});
    await answer(session);
    final reloaded = await ProgressService.load(store, clock: clock.call);
    expect(reloaded.stateFor(firstItem).inImmediateQueue, isFalse);
    expect(reloaded.stateFor(firstItem).reviewStage, 1);
    expect(reloaded.stateFor(firstItem).nextReviewAt,
        clock.now.add(const Duration(seconds: 15)));
    expect(reloaded.progress.states.length, 2);
  });

  test('[21] 保存に失敗した場合はsaveFailedを返し、学習状況もセッション進行も変更しない', () async {
    final service =
        await ProgressService.load(FailingProgressStore(), clock: clock.call);
    final entries = SessionBuilder.build(
      content: sampleContent(3),
      progress: service.progress,
      now: service.now(),
      random: Random(1),
    );
    final session = StudySession(entries: entries, progressService: service);
    session.check(entries.first.question.answerEs);
    expect(await session.confirm(), ConfirmStatus.saveFailed);
    expect(service.stateFor(entries.first.anchorItemId).learned, isFalse);
    expect(session.currentIndex, 0);
    expect(session.isChecked, isTrue);
    expect(session.result.answeredCount, 0);
    expect(session.result.wordCorrectCount, 0);
    expect(session.result.wordIncorrectCount, 0);
  });

  test('保存失敗後に保存先が回復したら同じ問題で再確定でき、1問分だけ記録される', () async {
    final store = _ToggleFailStore()..shouldFail = true;
    final service = await ProgressService.load(store, clock: clock.call);
    final entries = SessionBuilder.build(
      content: sampleContent(2),
      progress: service.progress,
      now: service.now(),
      random: Random(1),
    );
    final session = StudySession(entries: entries, progressService: service);
    final firstId = session.current.anchorItemId;
    session.check(session.current.question.answerEs);

    expect(await session.confirm(), ConfirmStatus.saveFailed);
    expect(session.currentIndex, 0);
    expect(session.isChecked, isTrue);

    store.shouldFail = false;
    expect(await session.confirm(), ConfirmStatus.saved);
    expect(session.currentIndex, 1);
    expect(session.isChecked, isFalse);
    expect(session.result.answeredCount, 1);
    expect(session.result.correctCount, 1);
    expect(session.result.wordCorrectCount, 1);
    expect(service.stateFor(firstId).correctCount, 1);
    expect(store.saveCount, 1);
  });

  test('結果の正答率', () {
    const r = SessionResult(
      correctCount: 7,
      incorrectCount: 3,
      wordCorrectCount: 15,
      wordIncorrectCount: 4,
    );
    expect(r.answeredCount, 10);
    expect(r.accuracyPercent, 70);
  });
}

class _ToggleFailStore extends InMemoryProgressStore {
  bool shouldFail = false;

  @override
  Future<void> save(Progress progress) async {
    if (shouldFail) {
      throw const ProgressSaveException();
    }
    await super.save(progress);
  }
}
