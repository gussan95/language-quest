import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/review_level.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/memory_state.dart';

import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1, 12);

  test('定着段階：未学習/未開始=0、15秒=段階1 … 90日=段階15、誤答時は即復習の印が付かない', () {
    expect(ReviewLevel.of(MemoryState.initial('a')), 0);
    expect(ReviewLevel.of(readyForReviewState('a')), 0);
    for (var stage = 0; stage < SrsRules.stageIntervals.length; stage++) {
      final s = learnedState('a', stage: stage, nextReviewAt: now);
      expect(ReviewLevel.of(s), stage + 1);
    }
    expect(ReviewLevel.max, 15);
    expect(ReviewLevel.describe(0), '未学習');
    expect(ReviewLevel.describe(1), '段階1 / 15（15秒）');
    expect(ReviewLevel.describe(2), '段階2 / 15（30秒）');
    expect(ReviewLevel.describe(5), '段階5 / 15（10分）');
    expect(ReviewLevel.describe(9), '段階9 / 15（8時間）');
    expect(ReviewLevel.describe(15), '段階15 / 15（90日）');

    expect(ReviewLevel.tierLabel(1), '短期定着');
    expect(ReviewLevel.tierLabel(4), '短期定着');
    expect(ReviewLevel.tierLabel(5), '中期定着');
    expect(ReviewLevel.tierLabel(8), '中期定着');
    expect(ReviewLevel.tierLabel(9), '長期定着');
    expect(ReviewLevel.tierLabel(15), '長期定着');

    final wrong = SrsRules.applyAnswer(
      learnedState('a', stage: 5, nextReviewAt: now), // 段階6 (30分) -> 段階5 (10分)
      correct: false,
      answeredAt: now,
    );
    expect(ReviewLevel.describeState(wrong), '段階5 / 15（10分）');
    expect(
      ReviewLevel.remaining(wrong, now),
      'あと15秒で復習',
    );
    expect(
      ReviewLevel.describeState(MemoryState.initial('a'), inProgress: true),
      '学習途中',
    );
    expect(ReviewLevel.describeState(readyForReviewState('a')), '初回復習待ち');
  });

  test('次の復習までの表示（秒単位含む・未開始や学習途中は存在しない段階を出さない）', () {
    expect(ReviewLevel.remaining(MemoryState.initial('a'), now), 'まだ学習していません');
    expect(
      ReviewLevel.remaining(MemoryState.initial('a'), now, inProgress: true),
      '学習モードで続きから再開できます',
    );
    expect(
      ReviewLevel.remaining(readyForReviewState('a'), now),
      '定着モードの初回復習でSRSを開始します',
    );
    expect(
      ReviewLevel.remaining(queuedState('a', queuedAt: now), now),
      '次の復習で優先して出題',
    );
    expect(
      ReviewLevel.remaining(
          learnedState('a',
              nextReviewAt: now.subtract(const Duration(seconds: 1))),
          now),
      '復習できます',
    );
    expect(
      ReviewLevel.remaining(
          learnedState('a', nextReviewAt: now.add(const Duration(seconds: 20))),
          now),
      'あと20秒で復習',
    );
    expect(
      ReviewLevel.remaining(
          learnedState('a', nextReviewAt: now.add(const Duration(seconds: 90))),
          now),
      'あと2分で復習',
    );
    expect(
      ReviewLevel.remaining(
          learnedState('a', nextReviewAt: now.add(const Duration(hours: 5))),
          now),
      'あと5時間で復習',
    );
    expect(
      ReviewLevel.remaining(
          learnedState('a', nextReviewAt: now.add(const Duration(days: 3))),
          now),
      'あと3日で復習',
    );
  });

  test('正解・不正解での定着段階の変化の表示', () {
    final ready = readyForReviewState('a');
    final ok = SrsRules.applyAnswer(ready, correct: true, answeredAt: now);
    expect(
      LevelChange(itemId: 'a', before: ready, after: ok, correct: true).summary,
      '初回復習待ち → 段階1 / 15（15秒）　※SRS開始',
    );

    final due = learnedState('a', stage: 1, nextReviewAt: now); // 段階2 (30秒)
    final up = SrsRules.applyAnswer(due, correct: true, answeredAt: now);
    expect(
      LevelChange(itemId: 'a', before: due, after: up, correct: true).summary,
      '段階2 → 段階3 / 15（1分）',
    );

    final down = SrsRules.applyAnswer(due, correct: false, answeredAt: now);
    expect(
      LevelChange(itemId: 'a', before: due, after: down, correct: false)
          .summary,
      '段階2 → 段階1 / 15（15秒）　※15秒後に再出題',
    );
    final reconfirmed = SrsRules.applyAnswer(
      SrsRules.applyAnswer(
        learnedState('a', stage: 8, nextReviewAt: now),
        correct: false,
        answeredAt: now,
      ),
      correct: true,
      answeredAt: now.add(const Duration(seconds: 15)),
    );
    final beforeReconfirm = SrsRules.applyAnswer(
      learnedState('a', stage: 8, nextReviewAt: now),
      correct: false,
      answeredAt: now,
    );
    expect(
      LevelChange(
        itemId: 'a',
        before: beforeReconfirm,
        after: reconfirmed,
        correct: true,
      ).summary,
      '段階8 → 段階8 / 15（3時間）　※再確認クリア',
    );

    final early = learnedState('a',
        stage: 1, nextReviewAt: now.add(const Duration(seconds: 20)));
    final same = SrsRules.applyAnswer(early, correct: true, answeredAt: now);
    expect(
      LevelChange(itemId: 'a', before: early, after: same, correct: true)
          .summary,
      '段階2 → 段階2 / 15（30秒）　※復習期限前なので据え置き',
    );

    final stage9 = learnedState('a', stage: 8, nextReviewAt: now);
    final blockedChoice = SrsRules.applyAnswer(
      stage9,
      correct: true,
      answeredAt: now,
      answeredByChoice: true,
    );
    expect(
      LevelChange(
        itemId: 'a',
        before: stage9,
        after: blockedChoice,
        correct: true,
        answeredByChoice: true,
      ).summary,
      '段階9 → 段階9 / 15（8時間）　※長期段階は入力式正解で昇格',
    );
  });

  test('確認後のプレビューと、確定後の結果に単語ごとの変化が記録される', () async {
    final content = ContentRepository(
      items: [item('quiero'), item('agua')],
      questions: [
        question('q1', ['quiero', 'agua']),
      ],
    );
    final clock = FakeClock(now);
    final service = await ProgressService.load(
      InMemoryProgressStore(),
      clock: clock.call,
    );
    final q = content.questions.first;
    final session = StudySession(
      entries: [
        SessionEntry(
          question: q,
          reason: EntryReason.firstReview,
          anchorItemId: 'quiero',
          evaluatedItemIds: q.targetItemIds,
        ),
      ],
      progressService: service,
    );
    expect(session.previewChange('quiero'), isNull);
    session.check('quiero leche');
    expect(
      session.previewChange('quiero')!.summary,
      '未学習 → 段階1 / 15（15秒）　※SRS開始',
    );
    expect(
      session.previewChange('agua')!.summary,
      '未学習 → 段階1 / 15（15秒）　※SRS開始',
    );
    await session.confirm();

    final changes = session.result.levelChanges;
    expect(changes.map((c) => c.itemId), ['quiero', 'agua']);
    expect(changes[0].afterLevel, 1);
    expect(changes[1].afterLevel, 1);
    expect(changes[0].after.nextReviewAt, now.add(const Duration(seconds: 15)));
    expect(changes[1].after.nextReviewAt, now.add(const Duration(seconds: 15)));
  });
}
