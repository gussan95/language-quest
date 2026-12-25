import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/level_rules.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/sentence_record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 1, 1, 12);
  final stage1Day = LevelRules.masteryStage;

  // Lv.1：単語 a, b と、それだけを使う文章 qa, qab
  // Lv.2：単語 c と、c を含む文章 qc、Lv.1 の単語だけだが文章レベル2の qab2
  // Lv.3：単語 d と文章 qd
  final content = ContentRepository(
    items: [
      item('a'),
      item('b'),
      item('c', level: 2),
      item('d', level: 3),
    ],
    questions: [
      question('qa', ['a']),
      question('qab', ['a', 'b']),
      question('qab2', ['a', 'b'], level: 2),
      question('qc', ['c'], level: 1), // 文章レベル1でも単語がLv.2
      question('qd', ['d'], level: 3),
    ],
  );

  MemoryState mastered(String id) => learnedState(
        id,
        level: 6,
        stage: stage1Day,
        nextReviewAt: now.add(const Duration(days: 1)),
      );

  SentenceRecord correct() => SentenceRecord.first(correct: true, at: now);

  Progress level1Done({Map<String, MemoryState> override = const {}}) {
    return Progress(
      states: {'a': mastered('a'), 'b': mastered('b'), ...override},
      sentenceRecords: {'qa': correct(), 'qab': correct()},
    );
  }

  Set<String> sessionQuestionIds(Progress progress, {int seeds = 10}) {
    final ids = <String>{};
    for (var seed = 0; seed < seeds; seed++) {
      for (final e in SessionBuilder.build(
        content: content,
        progress: progress,
        now: now,
        random: Random(seed),
        userPrefersTyping: true,
      )) {
        ids.add(e.question.questionId);
      }
    }
    return ids;
  }

  group('出題制限', () {
    test('[1] プレイヤーLv.1ではLv.2以上の問題が出題されない（実データ）', () {
      final real = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      for (var seed = 0; seed < 30; seed++) {
        final entries = SessionBuilder.build(
          content: real,
          progress: Progress.empty,
          now: now,
          random: Random(seed),
        );
        expect(entries.length, 10);
        for (final e in entries) {
          expect(LevelRules.questionLevel(real, e.question), 1,
              reason: e.question.answerEs);
        }
      }
    });

    test('実データ：各単語に自分の難易度で出題できる例文が5つ以上ある', () {
      final real = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      for (final item in real.items) {
        final n = real
            .questionsFor(item.itemId)
            .where((q) =>
                LevelRules.questionLevel(real, q) <= item.difficultyLevel)
            .length;
        expect(n, greaterThanOrEqualTo(5), reason: item.itemId);
      }
    });

    test('[2] 単語レベルと文章レベルの両方が出題条件に反映される', () {
      // 未学習 Lv.1：単語単体のみ出題され、文章問題や Lv.2 の単語は出ない
      expect(
          sessionQuestionIds(Progress.empty), {'auto_word_a', 'auto_word_b'});

      // a のみ期限到来（b も段階5以上なので qab も解放済み）なら Lv.1 の qa / qab だけが出る
      final lv1Qa = Progress(states: {
        'a': learnedState('a', level: 4, stage: 4, nextReviewAt: now),
        'b': learnedState('b',
            level: 4, stage: 4, nextReviewAt: now.add(const Duration(days: 1))),
      });
      expect(sessionQuestionIds(lv1Qa, seeds: 20), {'qa', 'qab'});

      // a, b 両方が段階5以上・期限到来なら両方を含む Lv.1 の文章 qab が出る。Lv.2 の qab2 / qc は出ない
      final lv1Sentences = Progress(states: {
        'a': learnedState('a', level: 4, stage: 4, nextReviewAt: now),
        'b': learnedState('b', level: 4, stage: 4, nextReviewAt: now),
      });
      expect(sessionQuestionIds(lv1Sentences, seeds: 20), {'qab'});

      // Lv.2：qab2 が出せるようになり、c も段階5以上なら qc が出る。qd（Lv.3）は出ない
      final lv2 = level1Done(override: {
        'a': learnedState('a', level: 6, stage: stage1Day, nextReviewAt: now),
        'b': learnedState('b', level: 6, stage: stage1Day, nextReviewAt: now),
        'c': learnedState('c', level: 4, stage: 4, nextReviewAt: now),
      }).copyWith(unlockedLevel: 2);
      final ids = sessionQuestionIds(lv2, seeds: 30);
      expect(ids, containsAll(['qab2', 'qc']));
      expect(ids, isNot(contains('qd')));
    });

    test('以前に学習済みの上位レベルの単語は、出題条件を満たす文章なら復習できる', () {
      final content2 = ContentRepository(
        items: [item('a'), item('c', level: 2)],
        questions: [
          question('qac', ['a', 'c']),
        ],
      );
      final retentionNotLearned = SessionBuilder.build(
        content: content2,
        progress: Progress.empty,
        now: now,
        random: Random(1),
        includeNew: false,
      );
      expect(retentionNotLearned, isEmpty);
      final withNew = SessionBuilder.build(
        content: content2,
        progress: Progress.empty,
        now: now,
        random: Random(1),
        includeNew: true,
      );
      expect(withNew.every((e) => e.anchorItemId == 'a'), isTrue);
      expect(withNew.any((e) => e.question.questionId == 'qac'), isFalse);
      final learned = SessionBuilder.build(
        content: content2,
        progress: Progress(states: {
          'a': learnedState('a', stage: 5, nextReviewAt: now),
          'c': learnedState('c', stage: 5, nextReviewAt: now)
              .copyWith(inImmediateQueue: true, queuedAt: () => now),
        }),
        now: now,
        random: Random(1),
      );
      expect(learned.single.question.questionId, 'qac');
    });
  });

  group('解放条件', () {
    test('[4] Lv.1の全単語が1日間隔以上・全文章正解でLv.2が解放される', () {
      expect(LevelRules.resolveUnlockedLevel(content, level1Done()), 2);
    });

    test('[3] Lv.1の単語に1日未満のものがあれば解放されない', () {
      final p = level1Done(override: {
        'b': learnedState('b',
            level: 7, stage: stage1Day - 1, nextReviewAt: now), // 1時間
      });
      expect(LevelRules.resolveUnlockedLevel(content, p), 1);
      final untouched = level1Done(override: {'b': MemoryState.initial('b')});
      expect(LevelRules.resolveUnlockedLevel(content, untouched), 1);
    });

    test('[3] Lv.1の文章が未習得（未回答・直近が不正解）なら解放されない', () {
      final unanswered = level1Done().copyWith(
        sentenceRecords: {'qa': correct()},
      );
      expect(LevelRules.resolveUnlockedLevel(content, unanswered), 1);
      final lastWrong = level1Done().copyWith(sentenceRecords: {
        'qa': correct(),
        'qab': correct().record(correct: false, at: now),
      });
      expect(LevelRules.resolveUnlockedLevel(content, lastWrong), 1);
    });

    test('[5][6] 不正解で段階が1段下がった単語は達成済みとして扱わない', () {
      final wrong = SrsRules.applyAnswer(
        mastered('a'),
        correct: false,
        answeredAt: now,
      );
      expect(wrong.inImmediateQueue, isFalse);
      expect(wrong.reviewStage, stage1Day - 1);
      expect(LevelRules.itemMastered(wrong), isFalse);
      final p = level1Done(override: {'a': wrong});
      expect(LevelRules.resolveUnlockedLevel(content, p), 1);
    });

    test('[7] Lv.2以降も同じルール（Lv.2達成でLv.3、Lv.3達成で上限）', () {
      final lv2 = level1Done().copyWith(unlockedLevel: 2);
      expect(LevelRules.resolveUnlockedLevel(content, lv2), 2);
      final lv2Done = lv2.copyWith(
        states: {...lv2.states, 'c': mastered('c')},
        sentenceRecords: {
          ...lv2.sentenceRecords,
          'qab2': correct(),
          'qc': correct(),
        },
      );
      expect(LevelRules.resolveUnlockedLevel(content, lv2Done), 3);
      // 最後のレベル（Lv.3）はそれ以上上がらない
      final all = lv2Done.copyWith(
        states: {...lv2Done.states, 'd': mastered('d')},
        sentenceRecords: {...lv2Done.sentenceRecords, 'qd': correct()},
      );
      expect(LevelRules.resolveUnlockedLevel(content, all), 3);
      expect(LevelRules.isMaxLevel(content, 3), isTrue);
    });

    test('一度解放したレベルは、その後間違えても下がらない', () {
      final p = level1Done(override: {
        'a': queuedState('a', queuedAt: now),
      }).copyWith(unlockedLevel: 2);
      expect(LevelRules.resolveUnlockedLevel(content, p), 2);
    });

    test('[10] 復習期限が来ただけでは復習段階は進まず、解放条件も満たさない', () {
      final waiting = learnedState('a',
          level: 5,
          stage: stage1Day - 1,
          nextReviewAt: now.subtract(const Duration(days: 30)));
      expect(waiting.isDue(now), isTrue);
      expect(waiting.reviewStage, stage1Day - 1);
      expect(LevelRules.itemMastered(waiting), isFalse);
      final p = level1Done(override: {'a': waiting});
      expect(LevelRules.resolveUnlockedLevel(content, p), 1);
    });

    test('進捗は現在のレベルの単語・文章のうち条件を満たした割合', () {
      final p = level1Done(override: {'b': MemoryState.initial('b')})
          .copyWith(sentenceRecords: {'qa': correct()});
      final lp = LevelRules.progressFor(content, p, 1);
      expect(lp.itemsMet, 1);
      expect(lp.itemsTotal, 2);
      expect(lp.sentencesMet, 1);
      expect(lp.sentencesTotal, 2);
      expect(lp.percent, 50);
    });
  });

  group('解放条件（単語80%・文章80%）', () {
    // Lv.1：単語 w1〜w5、文章 s1〜s5（各1単語）。Lv.2：単語 x と文章 sx
    final five = ContentRepository(
      items: [
        for (var i = 1; i <= 5; i++) item('w$i'),
        item('x', level: 2),
      ],
      questions: [
        for (var i = 1; i <= 5; i++) question('s$i', ['w$i']),
        question('sx', ['x'], level: 2),
      ],
    );

    Progress progressWith({required int words, required int sentences}) =>
        Progress(
          states: {
            for (var i = 1; i <= words; i++) 'w$i': mastered('w$i'),
          },
          sentenceRecords: {
            for (var i = 1; i <= sentences; i++) 's$i': correct(),
          },
        );

    test('単語・文章ともに80%（5件中4件）で解放される', () {
      final p = progressWith(words: 4, sentences: 4);
      final lp = LevelRules.progressFor(five, p, 1);
      expect(lp.itemsRequired, 4);
      expect(lp.sentencesRequired, 4);
      expect(lp.complete, isTrue);
      expect(lp.percent, 100);
      expect(LevelRules.resolveUnlockedLevel(five, p), 2);
    });

    test('単語が80%未満なら、文章がすべて正解でも解放されない', () {
      final p = progressWith(words: 3, sentences: 5);
      expect(LevelRules.resolveUnlockedLevel(five, p), 1);
      expect(LevelRules.progressFor(five, p, 1).percent, 87); // (3+4)/8
    });

    test('文章が80%未満なら、単語がすべて1日以上でも解放されない', () {
      final p = progressWith(words: 5, sentences: 3);
      expect(LevelRules.resolveUnlockedLevel(five, p), 1);
    });

    test('必要数は切り上げ（3件なら3件、10件なら8件、0件なら0件）', () {
      expect(LevelRules.required(3), 3);
      expect(LevelRules.required(4), 4);
      expect(LevelRules.required(10), 8);
      expect(LevelRules.required(11), 9);
      expect(LevelRules.required(0), 0);
    });

    test('分母はそのレベルに登録された単語・文章だけ（Lv.2の単語・文章は含めない）', () {
      final lp = LevelRules.progressFor(five, Progress.empty, 1);
      expect(lp.itemsTotal, 5);
      expect(lp.sentencesTotal, 5);
    });

    test('「出題しない」単語は達成扱い', () {
      final p = progressWith(words: 3, sentences: 4)
          .copyWith(excludedItemIds: {'w5'});
      expect(LevelRules.progressFor(five, p, 1).itemsMet, 4);
      expect(LevelRules.resolveUnlockedLevel(five, p), 2);
    });

    test('解放済みのレベルは、条件を満たさなくなっても下がらない（既存の保存データ）', () {
      final p = Progress.empty.copyWith(unlockedLevel: 2);
      expect(LevelRules.resolveUnlockedLevel(five, p), 2);
      final restored = Progress.fromJson(p.toJson());
      expect(LevelRules.resolveUnlockedLevel(five, restored), 2);
    });
  });

  group('学習を通した解放と保存', () {
    test('Lv.1を段階的に復習して1日間隔に届くとLv.2が解放され、保存される', () async {
      final small = ContentRepository(
        items: [item('a'), item('c', level: 2)],
        questions: [
          question('qa', ['a']),
          question('qc', ['c'], level: 2),
        ],
      );
      final clock = FakeClock(now);
      final store = InMemoryProgressStore();
      final service =
          await ProgressService.load(store, clock: clock.call, content: small);

      Future<SessionEntry> answerOnce() async {
        final entries = SessionBuilder.build(
          content: small,
          progress: service.progress,
          now: service.now(),
          random: Random(1),
        );
        final session =
            StudySession(entries: entries, progressService: service);
        final entry = session.current;
        session.check(entry.question.answerEs);
        await session.confirm();
        return entry;
      }

      // Lv.1を段階的に復習して1日間隔（段階10）に届くとLv.2が解放される
      final waits = [
        Duration.zero,
        ...SrsRules.stageIntervals.take(stage1Day),
      ];
      for (final wait in waits) {
        clock.advance(wait);
        expect(service.playerLevel, 1);
        final entry = await answerOnce();
        expect(entry.question.questionId, anyOf('qa', 'auto_word_a'));
        expect(LevelRules.questionLevel(small, entry.question),
            1); // Lv.2の qc は出ない
      }
      expect(service.stateFor('a').reviewStage, stage1Day);
      expect(service.playerLevel, 2);
      expect(store.saved.unlockedLevel, 2);

      // [9] 再起動後も解放状況が維持される
      final reloaded =
          await ProgressService.load(store, clock: clock.call, content: small);
      expect(reloaded.playerLevel, 2);
      expect(reloaded.stateFor('a').reviewStage, stage1Day);
    });

    test('[8][9] 既存の保存データ（v2）を読み込むと復習状態を維持してLv.1から始まる（EXPは無視）', () async {
      final t = DateTime.utc(2026, 1, 1, 12);
      final v2 = {
        'version': 2,
        'totalExp': 90,
        'states': {
          'a': {
            'itemId': 'a',
            'level': 3,
            'lastAnsweredAt': t.toIso8601String(),
            'nextReviewAt':
                t.add(const Duration(minutes: 10)).toIso8601String(),
            'correctCount': 2,
            'incorrectCount': 0,
            'learned': true,
            'reviewStage': 2,
            'inImmediateQueue': false,
            'queuedAt': null,
            'consecutiveCorrect': 2,
          },
          'b': {
            'itemId': 'b',
            'level': 1,
            'lastAnsweredAt': t.toIso8601String(),
            'nextReviewAt': null,
            'correctCount': 0,
            'incorrectCount': 1,
            'learned': true,
            'reviewStage': -1,
            'inImmediateQueue': true,
            'queuedAt': t.toIso8601String(),
            'consecutiveCorrect': 0,
          },
        },
        'questionLastSeen': {'qa': t.toIso8601String()},
      };
      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: jsonEncode(v2)},
      );
      final store = SharedPreferencesProgressStore();
      final service = await ProgressService.load(store,
          clock: FakeClock(t).call, content: content);
      expect(service.playerLevel, 1);
      // v2 stage 2（10分間隔）→ v5 stage 4（段階5・10分間隔）へ間隔ベース移行
      expect(service.stateFor('a').reviewStage, 4);
      expect(service.stateFor('a').srsStarted, isTrue);
      expect(service.stateFor('b').inImmediateQueue, isFalse);
      expect(service.stateFor('b').reviewStage, 2);
      expect(service.stateFor('b').nextReviewAt,
          t.add(const Duration(seconds: 15)));
      // 出題履歴があっても、文章を習得済みとは推測しない
      expect(service.progress.sentenceRecords, isEmpty);

      // 解放状況を保存して再起動
      await store.save(service.progress.copyWith(unlockedLevel: 2));
      final raw = (await SharedPreferences.getInstance())
          .getString(SharedPreferencesProgressStore.storageKey)!;
      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: raw},
      );
      final reloaded = await ProgressService.load(
          SharedPreferencesProgressStore(),
          content: content);
      expect(reloaded.playerLevel, 2);
      // 以前のEXPは保存し直すと消える
      expect(raw.contains('totalExp'), isFalse);
    });
  });
}
