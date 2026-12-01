import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/logic/review_level.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/memory_state.dart';

import 'helpers.dart';

void main() {
  final t0 = DateTime.utc(2026, 1, 1, 12);

  MemoryState answer(
    MemoryState s,
    bool correct,
    DateTime at, {
    bool answeredByChoice = false,
  }) =>
      SrsRules.applyAnswer(
        s,
        correct: correct,
        answeredAt: at,
        answeredByChoice: answeredByChoice,
      );

  test('[8] 記憶レベルは1未満・7超過にならない（内部補助値）', () {
    final top = learnedState('a', level: 7, nextReviewAt: t0);
    final bottom = learnedState('b', level: 1, nextReviewAt: t0);
    expect(answer(top, true, t0).level, 7);
    expect(answer(bottom, false, t0).level, 1);
  });

  test('[9] 不正解でも即復習キューには入れず、段階は1つ下げて15秒後に再出題、連続正解数はリセット', () {
    // 段階4（3分, stage=3）で誤答 → 段階3（1分, stage=2）＆ 15秒後再出題
    final s = learnedState('a', level: 4, stage: 3, nextReviewAt: t0);
    final next = answer(s, false, t0);
    expect(next.level, 3);
    expect(next.inImmediateQueue, isFalse);
    expect(next.queuedAt, isNull);
    expect(next.nextReviewAt, t0.add(const Duration(seconds: 15)));
    expect(next.reviewStage, 2);
    expect(SrsRules.intervalForStage(next.reviewStage),
        const Duration(minutes: 1));
    expect(next.consecutiveCorrect, 0);
    expect(next.incorrectCount, s.incorrectCount + 1);
    expect(next.isDue(t0.add(const Duration(seconds: 14))), isFalse);
    expect(next.isDue(t0.add(const Duration(seconds: 15))), isTrue);
  });

  test('[10] 段階1の15秒後再出題で正解すると段階2（30秒）へ進み、旧即復習データ互換は段階維持', () {
    final s = learnedState('a', stage: 0, nextReviewAt: t0);
    final wrong = answer(s, false, t0);
    expect(wrong.nextReviewAt, t0.add(const Duration(seconds: 15)));
    final t1 = wrong.nextReviewAt!;
    final ok = answer(wrong, true, t1);
    expect(ok.inImmediateQueue, isFalse);
    expect(ok.reviewStage, 1); // 段階1の15秒後正解 → 段階2（30秒）
    expect(ok.nextReviewAt, t1.add(const Duration(seconds: 30)));
    expect(ok.consecutiveCorrect, 1);

    // 旧データ互換（inImmediateQueue == true が直接渡された場合）
    final queued = queuedState('a', queuedAt: t0);
    final tCompat = t0.add(const Duration(minutes: 5));
    final compatNext = answer(queued, true, tCompat);
    expect(compatNext.inImmediateQueue, isFalse);
    expect(compatNext.queuedAt, isNull);
    expect(compatNext.reviewStage, 0);
    expect(compatNext.nextReviewAt, tCompat.add(const Duration(seconds: 15)));
  });

  test(
      '[11] 15段階の全間隔：15秒→30秒→1分→3分→10分→30分→1時間→3時間→8時間→1日→3日→7日→14日→30日→90日（維持）',
      () {
    var s = answer(readyForReviewState('a'), true, t0);
    expect(s.srsStarted, isTrue);
    expect(s.reviewStage, 0);
    expect(s.nextReviewAt, t0.add(const Duration(seconds: 15)));

    var now = t0;
    const expected = [
      Duration(seconds: 30),
      Duration(minutes: 1),
      Duration(minutes: 3),
      Duration(minutes: 10),
      Duration(minutes: 30),
      Duration(hours: 1),
      Duration(hours: 3),
      Duration(hours: 8),
      Duration(days: 1),
      Duration(days: 3),
      Duration(days: 7),
      Duration(days: 14),
      Duration(days: 30),
      Duration(days: 90),
      Duration(days: 90), // 段階15到達後も90日間隔を維持
    ];
    for (final interval in expected) {
      now = s.nextReviewAt!;
      s = answer(s, true, now);
      expect(s.nextReviewAt, now.add(interval));
    }
    expect(s.reviewStage, 14);
    expect(s.level, 7);
  });

  test('[12] 1日（段階10）で間違えると8時間（段階9）・15秒後に再出題、再確認正解で8時間後に復習', () {
    final stage1d = SrsRules.stageIntervals.indexOf(const Duration(days: 1));
    final s = learnedState('a', level: 5, stage: stage1d, nextReviewAt: t0);
    final wrong = answer(s, false, t0);
    expect(wrong.inImmediateQueue, isFalse);
    expect(wrong.reviewStage, stage1d - 1); // 8時間
    expect(wrong.nextReviewAt, t0.add(const Duration(seconds: 15)));

    // 14秒では未到来、15秒後に再確認正解してもすぐ段階10へ戻らず段階9本来の8時間後
    expect(wrong.isDue(t0.add(const Duration(seconds: 14))), isFalse);
    final t1 = t0.add(const Duration(seconds: 15));
    final again = answer(wrong, true, t1);
    expect(again.inImmediateQueue, isFalse);
    expect(again.reviewStage, stage1d - 1);
    expect(again.nextReviewAt, t1.add(const Duration(hours: 8)));

    final t2 = again.nextReviewAt!;
    final up = answer(again, true, t2);
    expect(up.reviewStage, stage1d);
    expect(up.nextReviewAt, t2.add(const Duration(days: 1)));
  });

  group('誤答時は1段階だけ下げる（全15段階）', () {
    const table = [
      (Duration(days: 90), Duration(days: 30)),
      (Duration(days: 30), Duration(days: 14)),
      (Duration(days: 14), Duration(days: 7)),
      (Duration(days: 7), Duration(days: 3)),
      (Duration(days: 3), Duration(days: 1)),
      (Duration(days: 1), Duration(hours: 8)),
      (Duration(hours: 8), Duration(hours: 3)),
      (Duration(hours: 3), Duration(hours: 1)),
      (Duration(hours: 1), Duration(minutes: 30)),
      (Duration(minutes: 30), Duration(minutes: 10)),
      (Duration(minutes: 10), Duration(minutes: 3)),
      (Duration(minutes: 3), Duration(minutes: 1)),
      (Duration(minutes: 1), Duration(seconds: 30)),
      (Duration(seconds: 30), Duration(seconds: 15)),
      (Duration(seconds: 15), Duration(seconds: 15)), // 段階1は維持
    ];
    for (final (from, to) in table) {
      test(
          '${ReviewLevel.formatDuration(from)}の段階で誤答 → '
          '${ReviewLevel.formatDuration(to)}の段階で15秒後再出題、'
          '再確認正解後の間隔が正しい', () {
        final stage = SrsRules.stageIntervals.indexOf(from);
        final s = learnedState('a', stage: stage, nextReviewAt: t0);
        final wrong = answer(s, false, t0);
        expect(SrsRules.intervalForStage(wrong.reviewStage), to);
        expect(wrong.inImmediateQueue, isFalse);
        expect(wrong.nextReviewAt, t0.add(const Duration(seconds: 15)));
        expect(wrong.isDue(t0.add(const Duration(seconds: 14))), isFalse);

        final t1 = wrong.nextReviewAt!;
        final ok = answer(wrong, true, t1);
        expect(ok.inImmediateQueue, isFalse);
        if (wrong.reviewStage == 0) {
          // 段階1での15秒後正解は段階2（30秒）へ昇格
          expect(ok.reviewStage, 1);
          expect(ok.nextReviewAt, t1.add(const Duration(seconds: 30)));
        } else {
          // 段階2以上への降格後は再確認としてその段階本来の間隔へ移る
          expect(ok.reviewStage, wrong.reviewStage);
          expect(ok.nextReviewAt, t1.add(to));
        }
      });
    }

    test('続けて誤答すると、その都度1段階ずつ下がり毎回15秒後になる（一気にリセットしない）', () {
      var s = learnedState('a', stage: 14, nextReviewAt: t0); // 90日
      s = answer(s, false, t0);
      expect(s.reviewStage, 13); // 30日
      expect(s.nextReviewAt, t0.add(const Duration(seconds: 15)));
      final t1 = t0.add(const Duration(seconds: 15));
      s = answer(s, false, t1);
      expect(s.reviewStage, 12); // 14日
      expect(s.inImmediateQueue, isFalse);
      expect(s.queuedAt, isNull);
      expect(s.nextReviewAt, t1.add(const Duration(seconds: 15)));
    });

    test('旧データ互換：段階なしの即復習からの誤答・正解は段階1（15秒）', () {
      final old = queuedState('a', queuedAt: t0);
      expect(answer(old, false, t0).reviewStage, 0);
      expect(answer(old, false, t0).inImmediateQueue, isFalse);
      expect(answer(old, false, t0).nextReviewAt,
          t0.add(const Duration(seconds: 15)));
      expect(answer(old, true, t0).reviewStage, 0);
    });
  });

  test('再確認で再び誤答した場合も即復習キューには入らず15秒後に再出題される', () {
    final firstWrong = answer(
      learnedState('a', stage: 4, nextReviewAt: t0),
      false,
      t0,
    );
    expect(firstWrong.reviewStage, 3);
    final t1 = t0.add(const Duration(seconds: 15));
    final secondWrong = answer(firstWrong, false, t1);
    expect(secondWrong.inImmediateQueue, isFalse);
    expect(secondWrong.queuedAt, isNull);
    expect(secondWrong.reviewStage, 2);
    expect(secondWrong.nextReviewAt, t1.add(const Duration(seconds: 15)));
  });

  test('初回復習待ちの正答・誤答どちらも15秒後になり、15秒後の正解で段階2（30秒）へ進む', () {
    final ready = readyForReviewState('a');
    final ok = answer(ready, true, t0);
    expect(ok.learned, isTrue);
    expect(ok.srsStarted, isTrue);
    expect(ok.reviewStage, 0);
    expect(ok.nextReviewAt, t0.add(const Duration(seconds: 15)));
    expect(ok.inImmediateQueue, isFalse);

    final ok2 = answer(ok, true, ok.nextReviewAt!);
    expect(ok2.reviewStage, 1);
    expect(ok2.nextReviewAt, ok.nextReviewAt!.add(const Duration(seconds: 30)));

    final ng = answer(ready, false, t0);
    expect(ng.learned, isTrue);
    expect(ng.srsStarted, isTrue);
    expect(ng.reviewStage, 0);
    expect(ng.nextReviewAt, t0.add(const Duration(seconds: 15)));
    expect(ng.inImmediateQueue, isFalse);
    expect(ng.incorrectCount, 1);

    final ngRecovered = answer(ng, true, ng.nextReviewAt!);
    expect(ngRecovered.reviewStage, 1);
    expect(ngRecovered.nextReviewAt,
        ng.nextReviewAt!.add(const Duration(seconds: 30)));
  });

  test('長期定着段階（段階9以上）の単語が選択式での正解だけでは昇格しない', () {
    final stage9 = learnedState('a', stage: 8, nextReviewAt: t0); // 段階9 (8時間)
    final afterChoice = answer(stage9, true, t0, answeredByChoice: true);
    expect(afterChoice.reviewStage, 8);
    expect(afterChoice.nextReviewAt, t0); // 据え置き

    // 入力式で正解すれば段階10へ昇格する
    final afterTyping = answer(afterChoice, true, t0, answeredByChoice: false);
    expect(afterTyping.reviewStage, 9);
    expect(afterTyping.nextReviewAt, t0.add(const Duration(days: 1)));
  });

  test('復習期限前に（例文でたまたま）正解しても復習段階と日時は変わらない', () {
    final next = t0.add(const Duration(hours: 1));
    final s = learnedState('a', level: 3, stage: 6, nextReviewAt: next);
    final after = answer(s, true, t0);
    expect(after.level, 4);
    expect(after.reviewStage, 6);
    expect(after.nextReviewAt, next);
    expect(after.correctCount, s.correctCount + 1);
  });
}
