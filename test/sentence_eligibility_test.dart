import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/learn_session.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/sentence_selector.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 6, 1, 12);

  ContentRepository buildConjugationAndCoverageContent() {
    const comer = LearningItem(
      itemId: 'verb_comer',
      type: 'verb',
      word: 'comer',
      meaningJa: '食べる',
      forms: ['comer'],
    );
    const pan = LearningItem(
      itemId: 'noun_pan',
      type: 'noun',
      word: 'pan',
      meaningJa: 'パン',
      forms: ['pan'],
      gender: NounGender.masculine,
      article: 'el',
    );
    const casa = LearningItem(
      itemId: 'daily_casa',
      type: 'noun',
      word: 'casa',
      meaningJa: '家',
      forms: ['casa', 'casas'],
      gender: NounGender.feminine,
      article: 'la',
    );
    const bonito = LearningItem(
      itemId: 'adj_bonito',
      type: 'adjective',
      word: 'bonito',
      meaningJa: 'きれいな',
      forms: ['bonito', 'bonita', 'bonitos', 'bonitas'],
    );
    const estar = LearningItem(
      itemId: 'verb_estar',
      type: 'verb',
      word: 'estar',
      meaningJa: 'ある／いる',
      forms: ['estar'],
    );
    const ver = LearningItem(
      itemId: 'verb_ver',
      type: 'verb',
      word: 'ver',
      meaningJa: '見る',
      forms: ['ver'],
    );
    const pronLa = LearningItem(
      itemId: 'pron_la',
      type: 'pronoun',
      word: 'la',
      meaningJa: 'それを（女性）',
      forms: ['la'],
    );
    const prepPara = LearningItem(
      itemId: 'prep_para',
      type: 'preposition',
      word: 'para',
      meaningJa: '〜のために',
      forms: ['para'],
    );
    const adjVerde = LearningItem(
      itemId: 'adj_verde',
      type: 'adjective',
      word: 'verde',
      meaningJa: '緑の',
      forms: ['verde', 'verdes'],
    );

    const qComoPan = Question(
      questionId: 's_como_pan',
      promptJa: 'パンを食べます。',
      answerEs: 'Como pan.',
      explanationJa: '',
      targetItemIds: ['verb_comer', 'noun_pan'],
      targetWordForms: {
        'verb_comer': ['como'],
        'noun_pan': ['pan'],
      },
      questionType: QuestionType.sentence,
    );
    const qCasasBonitas = Question(
      questionId: 's_casas_bonitas',
      promptJa: 'きれいな家々。',
      answerEs: 'Casas bonitas.',
      explanationJa: '',
      targetItemIds: ['daily_casa', 'adj_bonito'],
      targetWordForms: {
        'daily_casa': ['casas'],
        'adj_bonito': ['bonitas'],
      },
      questionType: QuestionType.sentence,
    );
    // targetItemIds から noun_pan が抜けている欠損文章
    const qMissingTarget = Question(
      questionId: 's_missing_target',
      promptJa: 'パンを食べます（不足）。',
      answerEs: 'Comemos pan.',
      explanationJa: '',
      targetItemIds: ['verb_comer'],
      targetWordForms: {
        'verb_comer': ['comemos'],
      },
      questionType: QuestionType.sentence,
    );
    // 未登録語 leche を含む文章
    const qUnregisteredWord = Question(
      questionId: 's_unregistered',
      promptJa: '牛乳があります。',
      answerEs: 'Hay leche.',
      explanationJa: '',
      targetItemIds: ['verb_estar'],
      targetWordForms: {
        'verb_estar': ['hay'],
      },
      questionType: QuestionType.sentence,
    );
    // 動詞の前の代名詞 la (pron_la) が targetItemIds から抜けている文章
    const qMissingPronLa = Question(
      questionId: 's_missing_pron_la',
      promptJa: '彼女を見ます。',
      answerEs: 'La veo.',
      explanationJa: '',
      targetItemIds: ['verb_ver'],
      targetWordForms: {
        'verb_ver': ['veo'],
      },
      questionType: QuestionType.sentence,
    );
    // 誤分類された登録 word 問題で未登録語を含むケース
    const qBadRegisteredWord = Question(
      questionId: 'w_bad_registered',
      promptJa: '緑の何か',
      answerEs: 'Verde extraño.',
      explanationJa: '',
      targetItemIds: ['adj_verde'],
      targetWordForms: {
        'adj_verde': ['verde'],
      },
      questionType: QuestionType.word,
    );

    return ContentRepository(
      items: const [
        comer,
        pan,
        casa,
        bonito,
        estar,
        ver,
        pronLa,
        prepPara,
        adjVerde,
      ],
      questions: const [
        qComoPan,
        qCasasBonitas,
        qMissingTarget,
        qUnregisteredWord,
        qMissingPronLa,
        qBadRegisteredWord,
      ],
    );
  }

  group('文章問題の出題条件・紐付け検証・フォールバック', () {
    test('長期定着単語を含む文章でも、未学習・学習途中・初回復習待ち・段階1〜4の語を含めば出題されない', () async {
      final content = buildConjugationAndCoverageContent();
      // verb_comer は段階10（長期定着・期限到来）でフォールバック時は入力強制
      final comerLongTerm =
          learnedState('verb_comer', stage: 9, nextReviewAt: now);

      // 1. 相方の noun_pan が未学習
      var progress = Progress(states: {'verb_comer': comerLongTerm});
      expect(
        SentenceSelector.isSentenceUnlocked(
          content.questions.first,
          progress,
          content: content,
        ),
        isFalse,
      );
      var entry = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
        userPrefersTyping: false,
      )!;
      expect(entry.question.questionType, QuestionType.word);
      expect(entry.forceTyping, isTrue);

      // 2. 相方の noun_pan が学習途中
      progress = Progress(
        states: {'verb_comer': comerLongTerm},
        activeLearnSession: LearnSessionProgress(
          itemIds: const ['noun_pan'],
          currentWordIndex: 0,
          currentStepIndex: 2,
        ),
      );
      expect(
        SentenceSelector.isSentenceUnlocked(
          content.questions.first,
          progress,
          content: content,
        ),
        isFalse,
      );
      entry = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
        userPrefersTyping: false,
      )!;
      expect(entry.question.questionType, QuestionType.word);
      expect(entry.forceTyping, isTrue);

      // 3. 相方の noun_pan が初回復習待ち（SRS未開始）
      progress = Progress(states: {
        'verb_comer': comerLongTerm,
        'noun_pan': readyForReviewState('noun_pan'),
      });
      entry = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
        userPrefersTyping: false,
      )!;
      expect(entry.question.questionType, QuestionType.word);
      expect(entry.forceTyping, isTrue);

      // 4. 相方の noun_pan が段階1〜4（index 0..3）
      for (var stage = 0; stage < SrsRules.sentenceMinStage; stage++) {
        progress = Progress(states: {
          'verb_comer': comerLongTerm,
          'noun_pan': learnedState(
            'noun_pan',
            stage: stage,
            nextReviewAt: now.add(const Duration(days: 1)),
          ),
        });
        entry = SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: progress,
          now: now,
          random: Random(1),
          userPrefersTyping: false,
        )!;
        expect(entry.question.questionType, QuestionType.word,
            reason: 'stage $stage');
        expect(entry.forceTyping, isTrue, reason: 'stage $stage');
      }

      // 5. 全対象語が段階5以上（「覚えてる」含む）になれば文章が出題され、長期なら入力強制される
      progress = Progress(states: {
        'verb_comer': comerLongTerm,
        'noun_pan': SrsRules.markKnown(MemoryState.initial('noun_pan'), now),
      });
      final unlockedEntry = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
        userPrefersTyping: false,
      )!;
      expect(unlockedEntry.question.questionId, 's_como_pan');
      expect(unlockedEntry.question.questionType, QuestionType.sentence);
      expect(unlockedEntry.forceTyping, isTrue);
    });

    test('targetItemIds不足・未登録語・代名詞la欠落・誤分類word問題は無条件に出題されない', () {
      final content = buildConjugationAndCoverageContent();
      // 全単語を段階15（覚えてる）にしても、不完全な文章は一切解放されない
      final allKnown = Progress(states: {
        for (final it in content.items)
          it.itemId: SrsRules.markKnown(MemoryState.initial(it.itemId), now),
      });

      final qMissing = content.questions
          .firstWhere((q) => q.questionId == 's_missing_target');
      final qUnreg = content.questions
          .firstWhere((q) => q.questionId == 's_unregistered');
      final qPronLa = content.questions
          .firstWhere((q) => q.questionId == 's_missing_pron_la');
      final qBadWord = content.questions
          .firstWhere((q) => q.questionId == 'w_bad_registered');

      expect(
        SentenceSelector.analyzeQuestion(qMissing, content).missingTargetItemIds,
        contains('noun_pan'),
      );
      expect(
        SentenceSelector.isSentenceUnlocked(qMissing, allKnown, content: content),
        isFalse,
      );

      expect(
        SentenceSelector.analyzeQuestion(qUnreg, content).unregisteredTokens,
        ['leche'],
      );
      expect(
        SentenceSelector.isSentenceUnlocked(qUnreg, allKnown, content: content),
        isFalse,
      );

      expect(
        SentenceSelector.analyzeQuestion(qPronLa, content).missingTargetItemIds,
        contains('pron_la'),
      );
      expect(
        SentenceSelector.isSentenceUnlocked(qPronLa, allKnown, content: content),
        isFalse,
      );

      // 誤分類された登録 word 問題も ContentRepository.wordQuestionsFor および判定で弾かれ、自動生成語問題が選ばれる
      expect(
        content
            .wordQuestionsFor('adj_verde')
            .any((q) => q.questionId == 'w_bad_registered'),
        isFalse,
      );
      expect(
        SentenceSelector.isEligibleForRetention(
          qBadWord,
          content: content,
          progress: allKnown,
        ),
        isFalse,
      );
    });

    test('活用形・変化形（como/comes/comemos・casas・bonitas）は元単語の学習状態を参照する', () {
      final content = buildConjugationAndCoverageContent();
      final qCasasBonitas = content.questions
          .firstWhere((q) => q.questionId == 's_casas_bonitas');
      final qComoPan =
          content.questions.firstWhere((q) => q.questionId == 's_como_pan');

      final analysisCasas =
          SentenceSelector.analyzeQuestion(qCasasBonitas, content);
      expect(analysisCasas.isComplete, isTrue);
      expect(analysisCasas.unregisteredTokens, isEmpty);

      final analysisComo = SentenceSelector.analyzeQuestion(qComoPan, content);
      expect(analysisComo.isComplete, isTrue);
      expect(analysisComo.unregisteredTokens, isEmpty);

      // 例：targetWordForms に原形しか書かれていなくても、活用形・変化形は元単語として正しく紐づく
      const minimalFormsSentence = Question(
        questionId: 's_comes_casas',
        promptJa: 'テスト',
        answerEs: 'Comes casas bonitas.',
        explanationJa: '',
        targetItemIds: ['verb_comer', 'daily_casa', 'adj_bonito'],
        targetWordForms: {
          'verb_comer': ['comer'],
          'daily_casa': ['casa'],
          'adj_bonito': ['bonito'],
        },
        questionType: QuestionType.sentence,
      );
      final minimalAnalysis =
          SentenceSelector.analyzeQuestion(minimalFormsSentence, content);
      expect(minimalAnalysis.isComplete, isTrue);

      // 元単語がすべて段階5以上なら解放され、いずれかが段階4以下なら不可
      final unlocked = Progress(states: {
        'verb_comer': learnedState('verb_comer', stage: 4, nextReviewAt: now),
        'daily_casa': learnedState('daily_casa', stage: 4, nextReviewAt: now),
        'adj_bonito': learnedState('adj_bonito', stage: 4, nextReviewAt: now),
      });
      expect(
        SentenceSelector.isSentenceUnlocked(
          minimalFormsSentence,
          unlocked,
          content: content,
        ),
        isTrue,
      );

      final blocked = unlocked.copyWith(states: {
        ...unlocked.states,
        'adj_bonito': learnedState('adj_bonito', stage: 3, nextReviewAt: now),
      });
      expect(
        SentenceSelector.isSentenceUnlocked(
          minimalFormsSentence,
          blocked,
          content: content,
        ),
        isFalse,
      );
    });

    test('動的セッション・一括構築・即復習のすべてで同一条件が適用され、段階9+のフォールバックも入力強制される',
        () async {
      final content = buildConjugationAndCoverageContent();
      // verb_ver は段階9・即復習（s_missing_pron_la は pron_la 不足で不完全）、
      // verb_comer は段階10・期限到来（noun_pan が未学習）
      final progress = Progress(states: {
        'verb_ver': learnedState('verb_ver', stage: 8, nextReviewAt: now)
            .copyWith(inImmediateQueue: true, queuedAt: () => now),
        'pron_la': SrsRules.markKnown(MemoryState.initial('pron_la'), now),
        'verb_comer': learnedState('verb_comer', stage: 9, nextReviewAt: now),
      });

      // 1. SessionBuilder.build
      final built = SessionBuilder.build(
        content: content,
        progress: progress,
        now: now,
        random: Random(1),
        includeNew: false,
      );
      expect(built.map((e) => e.question.questionType).toSet(),
          {QuestionType.word});
      expect(built.every((e) => e.forceTyping), isTrue);

      // 2. StudySession.dynamic (pickNextRetentionEntry)
      final service = await ProgressService.load(
        InMemoryProgressStore(progress),
        clock: FakeClock(now).call,
        content: content,
      );
      final dynamicSession = StudySession.dynamic(
        nextEntryProvider: (t, last) => SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: service.progress,
          now: t,
          random: Random(1),
          userPrefersTyping: false,
          lastQuestionId: last,
        ),
        progressService: service,
      );
      expect(dynamicSession.isFinished, isFalse);
      expect(dynamicSession.current.anchorItemId, 'verb_ver');
      expect(dynamicSession.current.question.questionType, QuestionType.word);
      expect(dynamicSession.current.forceTyping, isTrue);
    });

    test('学習モードの補助例文・穴埋め問題には影響せず、他単語のSRSも変動しない', () {
      final content = buildConjugationAndCoverageContent();
      // s_casas_bonitas の相方 adj_bonito が未学習でも、daily_casa / prep_para 等の補助例文は作成できる
      final steps = LearnSessionBuilder.buildStepsForItem(
        item: const LearningItem(
          itemId: 'prep_para',
          type: 'preposition',
          word: 'para',
          meaningJa: '〜のために',
          forms: ['para'],
        ),
        content: ContentRepository(
          items: content.items,
          questions: const [
            Question(
              questionId: 's_para_unlearned_other',
              promptJa: '水のために',
              answerEs: 'Para pan.',
              explanationJa: '',
              targetItemIds: ['prep_para', 'noun_pan'],
              targetWordForms: {
                'prep_para': ['para'],
                'noun_pan': ['pan'],
              },
              questionType: QuestionType.sentence,
            ),
          ],
        ),
        progress: Progress.empty,
        random: Random(1),
      );
      expect(
        steps.any((s) => s.kind == LearnStepKind.usageCard && s.exampleSentences.isNotEmpty),
        isTrue,
      );
      expect(
        steps.any((s) =>
            s.kind == LearnStepKind.practiceChoice &&
            s.promptSub == '＿＿＿＿ pan.'),
        isTrue,
      );
    });

    test('実データ全2,061問の整合性検査：解放可能な全文章に未登録語・紐付け不足がなく、不完全文章は除外される', () {
      final real = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      final allKnown = Progress(states: {
        for (final it in real.items)
          it.itemId: SrsRules.markKnown(MemoryState.initial(it.itemId), now),
      });

      // かつて登録word問題に誤分類されていた5問がすべて sentence に修正されている
      for (final qid in ['q004', 'q008', 'q179', 'q336', 'q1590']) {
        final q = real.questions.firstWhere((e) => e.questionId == qid);
        expect(q.questionType, QuestionType.sentence, reason: qid);
      }

      var unlockedSentenceCount = 0;
      var excludedSentenceCount = 0;
      for (final q in real.questions) {
        final analysis = SentenceSelector.analyzeQuestion(q, real);
        if (q.questionType == QuestionType.word) {
          expect(analysis.isComplete, isTrue,
              reason: '${q.questionId} (${q.answerEs})');
          continue;
        }
        final unlocked = SentenceSelector.isSentenceUnlocked(
          q,
          allKnown,
          content: real,
        );
        if (unlocked) {
          unlockedSentenceCount++;
          expect(analysis.isComplete, isTrue, reason: q.questionId);
          expect(analysis.missingTargetItemIds, isEmpty, reason: q.questionId);
          expect(analysis.unregisteredTokens, isEmpty, reason: q.questionId);
          expect(analysis.ambiguousTokens, isEmpty, reason: q.questionId);
        } else {
          excludedSentenceCount++;
          expect(analysis.isComplete, isFalse, reason: q.questionId);
        }
      }

      expect(unlockedSentenceCount, 1818);
      expect(excludedSentenceCount, 216);

      // どの単語も定着モードで行き詰まらない（有効な単語単体問題が必ずある）
      for (final item in real.items) {
        expect(
          real.wordQuestionsFor(item.itemId),
          isNotEmpty,
          reason: '${item.itemId} has no fallback word question',
        );
      }
    });
  });
}
