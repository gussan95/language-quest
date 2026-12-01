import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1, 12);

  List<SessionEntry> build(
    ContentRepository content,
    Map<String, MemoryState> states, {
    int seed = 1,
    bool userPrefersTyping = false,
  }) {
    return SessionBuilder.build(
      content: content,
      progress: Progress(states: states),
      now: now,
      random: Random(seed),
      userPrefersTyping: userPrefersTyping,
    );
  }

  Set<String> evaluated(List<SessionEntry> entries) =>
      {for (final e in entries) ...e.evaluatedItemIds};

  test('出題数は原則10問、足りなければある分だけ', () {
    expect(build(sampleContent(30), {}).length, 10);
    expect(build(sampleContent(4), {}).length, 4);
  });

  test('定着モード優先順位：冠詞ミス優先 → 復習期限到来（古い順） → 初回復習待ち。期限前・未学習は除外', () {
    final states = {
      'item_1': learnedState('item_1',
          stage: 2, nextReviewAt: now.subtract(const Duration(minutes: 1))),
      'item_2': learnedState('item_2',
          stage: 2, nextReviewAt: now.add(const Duration(days: 1))),
      'item_3': learnedState('item_3',
          stage: 2, nextReviewAt: now.subtract(const Duration(seconds: 30))),
      'item_4': learnedState('item_4',
          stage: 2, nextReviewAt: now.subtract(const Duration(hours: 2))),
      'item_5': learnedState('item_5',
          stage: 2, nextReviewAt: now.subtract(const Duration(minutes: 5))),
      'item_6': readyForReviewState('item_6'),
      'item_7': readyForReviewState('item_7'),
    };
    final content = sampleContent(9); // item_8, item_9 は未学習

    final progress = Progress(
      states: states,
      genderReviewPending: const {'item_3'},
    );
    final entries = SessionBuilder.build(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      includeNew: false,
    );
    expect(entries.map((e) => e.anchorItemId).toList(), [
      'item_3', // 冠詞ミス優先復習
      'item_4', 'item_5', 'item_1', // 復習期限到来（期限を過ぎた時間が長い順）
      ...entries.skip(4).map((e) => e.anchorItemId), // 初回復習待ち
    ]);
    expect(entries.map((e) => e.reason).toList(), [
      EntryReason.due,
      EntryReason.due,
      EntryReason.due,
      EntryReason.due,
      EntryReason.firstReview,
      EntryReason.firstReview,
    ]);
    expect(entries.skip(4).map((e) => e.anchorItemId).toSet(),
        {'item_6', 'item_7'});
    // 未学習 (item_8, item_9) と期限前 (item_2) は出ない
    expect(
      entries.map((e) => e.anchorItemId),
      isNot(anyElement(isIn(['item_2', 'item_8', 'item_9']))),
    );
  });

  test('動的出題 pickNextRetentionEntry は即復習→期限到来→初回復習待ちを1問ずつ返し、未学習は返さない', () {
    final content = sampleContent(3);
    final progress = Progress(states: {
      'item_1': readyForReviewState('item_1'), // 初回復習待ち
      'item_2': MemoryState.initial('item_2'), // 未学習
    });
    final e1 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      userPrefersTyping: false,
    );
    expect(e1, isNotNull);
    expect(e1!.anchorItemId, 'item_1');
    expect(e1.reason, EntryReason.firstReview);
    expect(e1.forceTyping, isFalse);

    // 対象が未学習のみになれば null を返す
    final onlyUnlearned = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: Progress.empty,
      now: now,
      random: Random(1),
      userPrefersTyping: false,
    );
    expect(onlyUnlearned, isNull);
  });

  test('定着段階9以上（段階9〜15）では forceTyping=true が設定される', () {
    final content = sampleContent(2);
    final e8 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: Progress(states: {
        'item_1': learnedState('item_1', stage: 7, nextReviewAt: now), // 段階8
      }),
      now: now,
      random: Random(1),
      userPrefersTyping: false,
    );
    expect(e8!.forceTyping, isFalse);

    final e9 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: Progress(states: {
        'item_1': learnedState('item_1', stage: 8, nextReviewAt: now), // 段階9
      }),
      now: now,
      random: Random(1),
      userPrefersTyping: false,
    );
    expect(e9!.forceTyping, isTrue);
  });

  test('復習期限の単語も初回復習待ちもなければ定着対象0件、次の復習日時がわかる', () {
    final states = {
      for (var i = 1; i <= 3; i++)
        'item_$i': learnedState('item_$i',
            nextReviewAt: now.add(Duration(minutes: 10 * i))),
    };
    final content = sampleContent(3);
    final progress = Progress(states: states);
    expect(
      SessionBuilder.build(
          content: content,
          progress: progress,
          now: now,
          random: Random(1),
          includeNew: false),
      isEmpty,
    );
    expect(SessionBuilder.newCount(content: content, progress: progress), 0);
    expect(
      SessionBuilder.totalRetentionCount(
          content: content, progress: progress, now: now),
      0,
    );
    expect(
      SessionBuilder.nextAvailableAt(content: content, progress: progress),
      now.add(const Duration(minutes: 10)),
    );
  });

  test('即復習でも定着段階5未満または相手語が段階5未満の例文は避け、単語単体問題を優先する', () {
    final content = ContentRepository(
      items: [
        for (final id in ['a', 'w', 'n']) item(id)
      ],
      questions: [
        question('q_a_w', ['a', 'w']),
        question('q_a_n', ['a', 'n']),
      ],
    );
    final states = {
      'a': queuedState('a', queuedAt: now), // 段階1・即復習
      'w': learnedState('w',
          stage: 4, nextReviewAt: now.add(const Duration(hours: 1))), // 段階5
    };
    final entries = build(content, states);
    expect(entries.first.anchorItemId, 'a');
    expect(entries.first.question.questionId, 'auto_word_a');

    // a も段階5以上（stage=4）にすれば、全対象が段階5以上の q_a_w のみ候補になり q_a_n は除外される
    final unlockedStates = {
      'a': learnedState('a', stage: 4, nextReviewAt: now)
          .copyWith(inImmediateQueue: true, queuedAt: () => now),
      'w': learnedState('w',
          stage: 4, nextReviewAt: now.add(const Duration(hours: 1))),
    };
    expect(build(content, unlockedStates).first.question.questionId, 'q_a_w');
  });

  test('[14] 復習可能日時を過ぎたら新規・初回復習待ちより優先する', () {
    final states = {
      'item_5': learnedState('item_5',
          nextReviewAt: now.subtract(const Duration(seconds: 1))),
      'item_1': readyForReviewState('item_1'),
    };
    final entries = build(sampleContent(5), states);
    expect(entries.first.anchorItemId, 'item_5');
    expect(entries.first.reason, EntryReason.due);
  });

  test('[15][16] 復習期限到来が20個なら10問すべてdue（古い順）、残りは次回へ持ち越す', () {
    final content = sampleContent(40);
    final states = {
      for (var i = 1; i <= 20; i++)
        'item_$i': learnedState('item_$i',
            stage: 1, nextReviewAt: now.subtract(Duration(minutes: 100 - i))),
    };
    final entries = build(content, states);
    expect(entries.length, 10);
    expect(entries.every((e) => e.reason == EntryReason.due), isTrue);
    expect(evaluated(entries), {for (var i = 1; i <= 10; i++) 'item_$i'});
  });

  test('[17] 同じ学習対象はビルドリスト内で重複して評価しない', () {
    final content = ContentRepository(
      items: [
        for (final id in ['a', 'b', 'c', 'd']) item(id)
      ],
      questions: [
        question('qa1', ['a', 'b']),
        question('qa2', ['a', 'c']),
        question('qb', ['b', 'c']),
        question('qc', ['c']),
        question('qd1', ['d', 'a']),
        question('qd2', ['d', 'b']),
      ],
    );
    for (var seed = 0; seed < 20; seed++) {
      final entries = build(content, {}, seed: seed);
      final all = [for (final e in entries) ...e.evaluatedItemIds];
      expect(all.toSet().length, all.length, reason: 'seed $seed');
      expect(all.toSet(), {'a', 'b', 'c', 'd'});
      final qids = entries.map((e) => e.question.questionId).toList();
      expect(qids.toSet().length, qids.length);
    }
  });

  test('[22] 1つの学習対象に複数の例文が紐づき、直前に出した例文を避ける', () {
    final content = ContentRepository(
      items: [item('a')],
      questions: [
        for (var i = 1; i <= 5; i++) question('qa$i', ['a']),
      ],
    );
    expect(content.questionsFor('a').length, 5);
    final seen = {
      'qa1': now.subtract(const Duration(minutes: 1)),
      'qa2': now.subtract(const Duration(minutes: 2)),
      'qa3': now.subtract(const Duration(minutes: 3)),
      'qa4': now.subtract(const Duration(minutes: 4)),
    };
    for (var seed = 0; seed < 20; seed++) {
      final entries = SessionBuilder.build(
        content: content,
        progress: Progress(
          states: {'a': learnedState('a', stage: 4, nextReviewAt: now)}, // 段階5
          questionLastSeen: seen,
        ),
        now: now,
        random: Random(seed),
      );
      expect(entries.single.question.questionId, isNot('qa1'),
          reason: 'seed $seed');
    }
  });

  test('復習対象をまとめて含む例文を優先し、段階5未満・未学習を含む例文は除外する', () {
    final content = ContentRepository(
      items: [
        for (final id in ['a', 'b', 'x', 'y']) item(id)
      ],
      questions: [
        question('q_a_new', ['a', 'x', 'y']),
        question('q_a_b', ['a', 'b']),
        question('q_a', ['a']),
      ],
    );
    final states = {
      'a': learnedState('a', stage: 5, nextReviewAt: now)
          .copyWith(inImmediateQueue: true, queuedAt: () => now),
      'b': learnedState('b', stage: 4, nextReviewAt: now),
    };
    final entries = build(content, states);
    expect(entries.first.question.questionId, 'q_a_b');
    expect(entries.first.evaluatedItemIds, ['a', 'b']);
  });

  test('段階5未満は単語単体を出題し、段階5以上になるとプレイヤーレベルの例文を出す', () {
    final content = ContentRepository(
      items: [item('a')],
      questions: [
        question('q3', ['a'], level: 3),
        question('q1', ['a'], level: 1),
        question('q2', ['a'], level: 2),
      ],
    );
    expect(build(content, {}).single.question.questionId, 'auto_word_a');
    expect(
      build(content, {'a': learnedState('a', stage: 3, nextReviewAt: now)})
          .single
          .question
          .questionId,
      'auto_word_a',
    );
    expect(
      build(content, {'a': learnedState('a', stage: 4, nextReviewAt: now)})
          .single
          .question
          .questionId,
      'q1',
    );
  });

  test('ホーム画面用の件数（即復習・復習期限・初回復習待ち・重複なし合計）', () {
    final states = {
      'item_1': queuedState('item_1', queuedAt: now),
      'item_2': learnedState('item_2',
          nextReviewAt: now.subtract(const Duration(minutes: 1))),
      'item_3': learnedState('item_3',
          nextReviewAt: now.add(const Duration(minutes: 1))),
      'item_4': readyForReviewState('item_4'),
    };
    final progress = Progress(states: states);
    final content = sampleContent(5);
    expect(
        SessionBuilder.immediateCount(content: content, progress: progress), 1);
    expect(
      SessionBuilder.dueCount(content: content, progress: progress, now: now),
      1,
    );
    expect(
      SessionBuilder.firstReviewWaitingCount(
          content: content, progress: progress),
      1,
    );
    expect(
      SessionBuilder.totalRetentionCount(
          content: content, progress: progress, now: now),
      3,
    );
    expect(
      SessionBuilder.unlearnedCount(content: content, progress: progress),
      1,
    );
  });
}
