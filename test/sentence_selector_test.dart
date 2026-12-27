import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/level_rules.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/sentence_selector.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/sentence_record.dart';

import 'helpers.dart';

Question wordQuestion(String id, String target) => Question(
      questionId: id,
      promptJa: '問題文_$id',
      answerEs: '$target.',
      explanationJa: '解説_$id',
      targetItemIds: [target],
      targetWordForms: {
        target: [target]
      },
      questionType: QuestionType.word,
    );

void main() {
  final now = DateTime.utc(2026, 1, 1, 12);
  final due = now.subtract(const Duration(minutes: 1));
  final later = now.add(const Duration(days: 2));

  MemoryState at(String id, int stage, {bool isDue = true}) =>
      learnedState(id, stage: stage, nextReviewAt: isDue ? due : later);

  List<SessionEntry> build(
    ContentRepository content,
    Map<String, MemoryState> states, {
    Map<String, DateTime> seen = const {},
    int seed = 1,
  }) =>
      SessionBuilder.build(
        content: content,
        progress: Progress(states: states, questionLastSeen: seen),
        now: now,
        random: Random(seed),
      );

  group('文章問題の解放判定（定着段階5以上）', () {
    test('未学習・初回復習待ち・段階1〜4（15秒〜3分）は単語のみ、段階5〜15（10分〜90日）は文章解放', () {
      expect(
          SentenceSelector.prefersSentence(MemoryState.initial('a')), isFalse);
      expect(
        SentenceSelector.prefersSentence(readyForReviewState('a')),
        isFalse,
      );
      for (var s = 0; s < SrsRules.stageIntervals.length; s++) {
        expect(
          SentenceSelector.prefersSentence(at('a', s)),
          s >= SrsRules.sentenceMinStage,
          reason: 'stage $s',
        );
      }
    });
  });

  group('例文の選び方（仕様書の例）', () {
    // leche・comprar・dónde の復習期限が来ている
    const reviewable = {'leche', 'comprar', 'donde'};
    final bebo = question('bebo', ['beber', 'leche']);
    final compro = question('compro', ['comprar', 'leche']);
    final donde = question('donde', ['donde', 'comprar', 'leche']);
    final quiero = question('quiero', ['querer', 'leche']);

    int count(Question q, {Set<String> covered = const {}}) =>
        SentenceSelector.reviewCount(q,
            reviewable: reviewable, covered: covered);

    test('復習対象の単語の数を数える（同じ単語は1回）', () {
      expect(count(bebo), 1);
      expect(count(compro), 2);
      expect(count(donde), 3);
      expect(count(quiero), 1);
      expect(count(question('dup', ['comprar', 'comprar', 'leche'])), 2);
      // このセッションですでに評価する単語は数えない
      expect(count(donde, covered: {'comprar'}), 2);
    });

    test('[3] 復習対象の単語を最も多く含む例文を選ぶ', () {
      for (var seed = 0; seed < 20; seed++) {
        final q = SentenceSelector.pickSentence(
          [bebo, compro, donde, quiero],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: null,
          random: Random(seed),
        );
        expect(q.questionId, 'donde');
      }
    });

    test('[4] 同じ数ならランダム（乱数の種で再現できる）', () {
      Set<String> picks() => {
            for (var seed = 0; seed < 40; seed++)
              SentenceSelector.pickSentence(
                [bebo, quiero],
                reviewable: reviewable,
                covered: const {},
                lastQuestionId: null,
                random: Random(seed),
              ).questionId,
          };
      expect(picks(), {'bebo', 'quiero'});
      final a = SentenceSelector.pickSentence([bebo, quiero],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: null,
          random: Random(3));
      final b = SentenceSelector.pickSentence([bebo, quiero],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: null,
          random: Random(3));
      expect(a.questionId, b.questionId);
    });

    test('[5] 直前と同じ例文は、ほかに候補があれば避ける', () {
      for (var seed = 0; seed < 20; seed++) {
        expect(
          SentenceSelector.pickSentence(
            [donde, compro],
            reviewable: reviewable,
            covered: const {},
            lastQuestionId: 'donde',
            random: Random(seed),
          ).questionId,
          'compro',
        );
      }
      // 候補が1つだけなら、直前と同じでも出す
      expect(
        SentenceSelector.pickSentence(
          [donde],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: 'donde',
          random: Random(1),
        ).questionId,
        'donde',
      );
    });

    test('最後に出した問題', () {
      expect(SentenceSelector.lastQuestionId(Progress.empty), isNull);
      final p = Progress(states: const {}, questionLastSeen: {
        'q1': now.subtract(const Duration(minutes: 5)),
        'q2': now.subtract(const Duration(minutes: 1)),
        'q3': now.subtract(const Duration(hours: 1)),
      });
      expect(SentenceSelector.lastQuestionId(p), 'q2');
    });

    test('lastQuestionId は自動生成の単語問題（auto_word_*）を無視する', () {
      final p = Progress(states: const {}, questionLastSeen: {
        'q1': now.subtract(const Duration(minutes: 5)),
        'auto_word_a': now.subtract(const Duration(minutes: 1)),
      });
      expect(SentenceSelector.lastQuestionId(p), 'q1');
    });

    test('同率候補の中から prefer を満たす例文を優先する', () {
      for (var seed = 0; seed < 20; seed++) {
        final picked = SentenceSelector.pickSentence(
          [bebo, quiero],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: null,
          random: Random(seed),
          prefer: (q) => q.questionId == 'quiero',
        );
        expect(picked.questionId, 'quiero');
      }
    });

    test('prefer があっても復習対象の単語数が多い例文を優先する', () {
      for (var seed = 0; seed < 20; seed++) {
        final picked = SentenceSelector.pickSentence(
          [bebo, donde],
          reviewable: reviewable,
          covered: const {},
          lastQuestionId: null,
          random: Random(seed),
          prefer: (q) => q.questionId == 'bebo',
        );
        expect(picked.questionId, 'donde');
      }
    });
  });

  group('単語問題の自動生成', () {
    const leche = LearningItem(
      itemId: 'noun_leche',
      type: 'noun',
      word: 'leche',
      meaningJa: '牛乳',
      forms: ['leche'],
      gender: NounGender.feminine,
      article: 'la',
    );
    final comer = item('verb_comer', forms: ['como', 'comer']);
    const anos = LearningItem(
      itemId: 'intro_tener_anos',
      type: 'phrase',
      word: 'tener ... años',
      meaningJa: '〜歳である',
      forms: ['años'],
    );

    test('[6] 単語問題がなければ、単語データから作る', () {
      final q = WordQuestionGenerator.generate(leche);
      expect(q.questionId, 'auto_word_noun_leche');
      expect(q.promptJa, '牛乳（定冠詞つき）');
      expect(q.answerEs, 'La leche.');
      expect(q.acceptedAnswers, isEmpty);
      expect(q.questionType, QuestionType.word);
      expect(q.targetItemIds, ['noun_leche']);
      expect(q.targetWordForms['noun_leche'], ['la leche']);
      expect(q.explanationJa, contains('女性名詞・la leche'));
    });

    test('[10] 既存の採点で判定できる（定冠詞必須・欠落/誤りを区別）', () {
      final q = WordQuestionGenerator.generate(leche);
      final nouns = {'noun_leche': leche.noun!};
      final missing = AnswerChecker.check(q, 'leche', nouns: nouns);
      expect(missing.exactMatch, isFalse);
      expect(missing.itemResults['noun_leche'], isFalse);
      expect(missing.genderErrors['noun_leche']?.isMissingArticle, isTrue);
      expect(
          AnswerChecker.check(q, 'la leche', nouns: nouns).exactMatch, isTrue);
      final wrong = AnswerChecker.check(q, 'el leche', nouns: nouns);
      expect(wrong.itemResults['noun_leche'], isFalse);
      expect(wrong.genderErrors.keys, ['noun_leche']);
      expect(wrong.genderErrors['noun_leche']?.isMissingArticle, isFalse);
    });

    test('動詞は原形で答える', () {
      final q = WordQuestionGenerator.generate(comer);
      expect(q.answerEs, 'Verb_comer.');
      expect(q.targetWordForms['verb_comer'], ['verb_comer']);
    });

    test('[7] 登録済みの単語問題があれば生成しない', () {
      final content = ContentRepository(
        items: [item('a'), item('b')],
        questions: [
          wordQuestion('w_a', 'a'),
          question('s_ab', ['a', 'b']),
        ],
      );
      expect(content.wordQuestionsFor('a').map((q) => q.questionId), ['w_a']);
      expect(content.wordQuestionsFor('b').map((q) => q.questionId),
          ['auto_word_b']);
      // 生成した問題は問題データに入れない（レベル解放の文章数も変わらない）
      expect(content.questions.map((q) => q.questionId), ['w_a', 's_ab']);
      expect(content.questionsFor('b').map((q) => q.questionId), ['s_ab']);
    });

    test('[8] 生成した問題のIDは、作り直しても同じ', () {
      ContentRepository load() => ContentRepository(
            items: [item('a'), leche],
            questions: [
              question('s_a', ['a'])
            ],
          );
      expect(load().wordQuestionsFor('noun_leche').single.questionId,
          load().wordQuestionsFor('noun_leche').single.questionId);
      expect(WordQuestionGenerator.idFor('noun_leche'), 'auto_word_noun_leche');
    });

    test('「tener ... años」のような形は作らない', () {
      expect(WordQuestionGenerator.canGenerate(anos), isFalse);
      final content = ContentRepository(
        items: [anos],
        questions: [
          question('s', ['intro_tener_anos'], answer: 'Tengo veinte años.'),
        ],
      );
      expect(content.wordQuestionsFor('intro_tener_anos'), isEmpty);
    });

    test('生成した問題もレベル解放の文章数に入らない', () {
      final content = ContentRepository(
        items: [item('a'), item('b')],
        questions: [
          question('s_ab', ['a', 'b'])
        ],
      );
      expect(
          LevelRules.progressFor(content, Progress.empty, 1).sentencesTotal, 1);
    });
  });

  group('出題リストでの切り替え', () {
    final content = ContentRepository(
      items: [
        for (final id in ['a', 'b', 'c']) item(id)
      ],
      questions: [
        question('s_ab', ['a', 'b']),
        question('s_abc', ['a', 'b', 'c']),
        question('s_a', ['a']),
      ],
    );

    test('[1][6] 段階1〜4（15秒〜3分）の単語は、単語単体（自動生成）で出す', () {
      for (final stage in [0, 1, 2, 3]) {
        final entries = build(content, {
          'a': learnedState('a',
              stage: stage,
              nextReviewAt: now.subtract(const Duration(hours: 1))),
          'b': at('b', 14, isDue: false),
          'c': at('c', 14, isDue: false),
        });
        expect(entries.single.question.questionId, 'auto_word_a',
            reason: 'stage $stage');
        expect(entries.single.evaluatedItemIds, ['a']);
      }
    });

    test('[2][3] 段階5以上（10分以上）の単語は、復習対象を最も多く含む例文で出す（段階6〜8は選択式標準、段階5・7は入力時）', () {
      for (var seed = 0; seed < 20; seed++) {
        final entries = build(
          content,
          {'a': at('a', 5), 'b': at('b', 5), 'c': at('c', 7)},
          seed: seed,
        );
        expect(entries.single.question.questionId, 's_abc',
            reason: 'seed $seed');
        expect(entries.single.evaluatedItemIds.toSet(), {'a', 'b', 'c'});
      }
    });

    test('[5] 直前に出した例文は、ほかに候補があれば避ける', () {
      final c = ContentRepository(
        items: [item('a'), item('b')],
        questions: [
          question('s1', ['a', 'b']),
          question('s2', ['a', 'b']),
        ],
      );
      for (var seed = 0; seed < 20; seed++) {
        final entries = build(c, {'a': at('a', 5), 'b': at('b', 5)},
            seen: {'s1': now.subtract(const Duration(minutes: 1))}, seed: seed);
        expect(entries.single.question.questionId, 's2');
      }
    });

    test('[9] 段階5以上でも例文がなければ単語単体の問題', () {
      final c = ContentRepository(
        items: [item('a')],
        questions: [wordQuestion('w_a', 'a')],
      );
      expect(build(c, {'a': at('a', 6)}).single.question.questionId, 'w_a');
    });

    test('[3] 復習期限前の単語は単独で出さない', () {
      final entries = build(content, {
        'a': at('a', 5, isDue: false),
        'b': at('b', 5, isDue: false),
        'c': at('c', 5, isDue: false),
      });
      expect(entries, isEmpty);
    });

    test('[11] 即復習・新規も段階5未満なら単語単体問題を出題する', () {
      final entries = build(content, {
        'a': at('a', 5),
        'b': queuedState('b', queuedAt: now),
      });
      final bEntry = entries.firstWhere((e) => e.anchorItemId == 'b');
      expect(bEntry.reason, EntryReason.immediate);
      expect(bEntry.question.questionId, 'auto_word_b');

      final fresh = build(content, const {});
      expect(fresh.every((e) => e.reason == EntryReason.newItem), isTrue);
      expect(
        fresh.every((e) => e.question.questionType == QuestionType.word),
        isTrue,
      );
    });

    test('[13] プレイヤーレベルより上の問題は使わない', () {
      final c = ContentRepository(
        items: [item('a'), item('b'), item('x', level: 3)],
        questions: [
          question('s_lv1', ['a', 'b']),
          question('s_lv3', ['a', 'b'], level: 3),
          question('s_x', ['x'], level: 3),
        ],
      );
      for (var seed = 0; seed < 20; seed++) {
        final entries =
            build(c, {'a': at('a', 5), 'b': at('b', 5)}, seed: seed);
        expect(entries.single.question.questionId, 's_lv1');
      }
      // Lv.3 の単語の生成問題は Lv.1 では出さない
      expect(
          LevelRules.isEligible(
              c, Progress.empty, c.wordQuestionsFor('x').single, 1),
          isFalse);
    });

    test('[12] 候補の計算で学習履歴は変わらない', () {
      final progress = Progress(states: {'a': at('a', 1), 'b': at('b', 5)});
      final before = progress.toJson().toString();
      SessionBuilder.build(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
      );
      expect(progress.toJson().toString(), before);
    });

    test('段階5以上の復習では同率候補から現在レベルの未習得例文を優先する', () {
      final c = ContentRepository(
        items: [item('a'), item('b')],
        questions: [
          question('s1', ['a', 'b']),
          question('s2', ['a', 'b']),
        ],
      );
      final progress = Progress(
        states: {'a': at('a', 5), 'b': at('b', 5)},
        sentenceRecords: {
          's1': SentenceRecord.first(correct: true, at: now),
        },
      );
      for (var seed = 0; seed < 20; seed++) {
        final entries = SessionBuilder.build(
          content: c,
          progress: progress,
          now: now,
          random: Random(seed),
        );
        expect(entries.single.question.questionId, 's2', reason: 'seed $seed');
      }
    });

    test('自動生成の単語問題を確定しても questionLastSeen と sentenceRecords には記録しない',
        () async {
      final store = InMemoryProgressStore(
        Progress(states: {
          'a': at('a', 1),
          'b': at('b', 7, isDue: false),
          'c': at('c', 7, isDue: false),
        }),
      );
      final service =
          await ProgressService.load(store, clock: FakeClock(now).call);
      final entries = SessionBuilder.build(
        content: content,
        progress: service.progress,
        now: service.now(),
        random: Random(1),
      );
      expect(entries.single.question.questionId, 'auto_word_a');
      final session = StudySession(entries: entries, progressService: service);
      session.check(entries.single.question.answerEs);
      await session.confirm();

      expect(service.stateFor('a').reviewStage, 2);
      expect(service.progress.questionLastSeen, isEmpty);
      expect(service.progress.sentenceRecords, isEmpty);
    });
  });
}
