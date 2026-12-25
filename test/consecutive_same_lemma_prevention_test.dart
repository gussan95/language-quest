import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/form_catalog.dart';
import 'package:language_quest/logic/learn_scheduler.dart';
import 'package:language_quest/logic/learn_session.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/sentence_selector.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

import 'helpers.dart';

void main() {
  final baseTime = DateTime.utc(2026, 7, 1, 12);

  ContentRepository buildVerbContent() {
    return ContentRepository(
      items: const [
        LearningItem(
          itemId: 'verb_tener',
          type: 'verb',
          word: 'tener',
          meaningJa: '持つ',
          difficultyLevel: 1,
          forms: ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen', 'tener'],
        ),
        LearningItem(
          itemId: 'verb_comer',
          type: 'verb',
          word: 'comer',
          meaningJa: '食べる',
          difficultyLevel: 1,
          forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
        ),
      ],
      questions: const [],
    );
  }

  ContentRepository buildNounAdjContent() {
    return ContentRepository(
      items: const [
        LearningItem(
          itemId: 'noun_perro',
          type: 'noun',
          word: 'perro',
          meaningJa: '犬',
          difficultyLevel: 1,
          forms: ['perro', 'perros'],
          gender: NounGender.masculine,
        ),
        LearningItem(
          itemId: 'noun_casa',
          type: 'noun',
          word: 'casa',
          meaningJa: '家',
          difficultyLevel: 1,
          forms: ['casa', 'casas'],
          gender: NounGender.feminine,
        ),
        LearningItem(
          itemId: 'adj_bonito',
          type: 'adjective',
          word: 'bonito',
          meaningJa: '美しい',
          difficultyLevel: 1,
          forms: ['bonito', 'bonita', 'bonitos', 'bonitas'],
        ),
        LearningItem(
          itemId: 'adj_nuevo',
          type: 'adjective',
          word: 'nuevo',
          meaningJa: '新しい',
          difficultyLevel: 1,
          forms: ['nuevo', 'nueva', 'nuevos', 'nuevas'],
        ),
      ],
      questions: const [],
    );
  }

  group('定着モード・長期記憶チャレンジ・クイック復習の同一原形連続出題防止', () {
    test('動詞の異なる活用形が他親単語の存在中は連続出題されず、残り1語のみフォールバックする', () {
      final content = buildVerbContent();
      final catalog = FormCatalog.of(content);
      final tenerForms = catalog.formsFor('verb_tener');
      final comerForms = catalog.formsFor('verb_comer');

      final formStates = <String, MemoryState>{
        for (final f in tenerForms)
          f.formId: learnedState(
            f.formId,
            stage: 1,
            nextReviewAt: baseTime.subtract(const Duration(minutes: 10)),
          ),
        // comer は1形態だけ少し新しい期限（優先度は tener より低いが候補には存在）
        for (final f in comerForms)
          f.formId: f.formTag == 'present_1sg'
              ? learnedState(
                  f.formId,
                  stage: 1,
                  nextReviewAt: baseTime.subtract(const Duration(minutes: 1)),
                )
              : learnedState(
                  f.formId,
                  stage: 1,
                  nextReviewAt: baseTime.add(const Duration(days: 5)),
                ),
      };
      final progress = Progress(states: const {}, formStates: formStates);
      final rng = Random(42);

      // 1問目は期限の古い verb_tener が選ばれる
      final first = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: baseTime,
        random: rng,
        userPrefersTyping: false,
        scope: RetentionScope.shortAndMid,
      )!;
      expect(first.anchorItemId, 'verb_tener');

      // 2問目は tener の他活用形がさらに古くても、他親単語 verb_comer が存在するため verb_comer が選ばれる
      final second = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: progress,
        now: baseTime,
        random: rng,
        userPrefersTyping: false,
        lastQuestionId: first.question.questionId,
        lastAnchorItemId: first.anchorItemId,
        lastPrimaryItemIds: first.effectivePrimaryItemIds.toSet(),
        scope: RetentionScope.shortAndMid,
      )!;
      expect(second.anchorItemId, 'verb_comer');

      // 元の formStates は分散処理で一切書き換えられない
      expect(
        progress.formStateFor(first.anchorFormId!).nextReviewAt,
        baseTime.subtract(const Duration(minutes: 10)),
      );

      // フォールバック：verb_tener の活用形しか残っていない場合は連続出題が許容される
      final onlyTenerProgress = Progress(
        states: const {},
        formStates: {
          for (final f in tenerForms)
            f.formId: learnedState(
              f.formId,
              stage: 1,
              nextReviewAt: baseTime.subtract(const Duration(minutes: 5)),
            ),
          for (final f in comerForms)
            f.formId: learnedState(
              f.formId,
              stage: 1,
              nextReviewAt: baseTime.add(const Duration(days: 10)),
            ),
        },
      );
      final t1 = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: onlyTenerProgress,
        now: baseTime,
        random: rng,
        userPrefersTyping: false,
        scope: RetentionScope.shortAndMid,
      )!;
      final t2 = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: onlyTenerProgress,
        now: baseTime,
        random: rng,
        userPrefersTyping: false,
        lastQuestionId: t1.question.questionId,
        lastAnchorItemId: t1.anchorItemId,
        lastPrimaryItemIds: t1.effectivePrimaryItemIds.toSet(),
        scope: RetentionScope.shortAndMid,
      )!;
      expect(t1.anchorItemId, 'verb_tener');
      expect(t2.anchorItemId, 'verb_tener');
      // 未到達の verb_comer は無理に追加されない
      expect(t2.anchorItemId, isNot('verb_comer'));
    });

    test('名詞の単数・複数形、形容詞の性・数変化形でも同一親単語が連続しない', () {
      final content = buildNounAdjContent();
      final catalog = FormCatalog.of(content);
      final formStates = <String, MemoryState>{
        for (final item in content.items)
          for (final f in catalog.formsFor(item.itemId))
            f.formId: learnedState(
              f.formId,
              stage: 1,
              nextReviewAt: baseTime.subtract(const Duration(minutes: 5)),
            ),
      };
      final progress = Progress(states: const {}, formStates: formStates);
      final rng = Random(7);

      SessionEntry? prev;
      for (var i = 0; i < 20; i++) {
        final next = SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: progress,
          now: baseTime,
          random: rng,
          userPrefersTyping: false,
          lastQuestionId: prev?.question.questionId,
          lastAnchorItemId: prev?.anchorItemId,
          lastPrimaryItemIds: prev?.effectivePrimaryItemIds.toSet(),
          scope: RetentionScope.all,
        )!;
        if (prev != null) {
          expect(
            next.anchorItemId,
            isNot(prev.anchorItemId),
            reason: '$i 回目で ${next.anchorItemId} が連続出題された',
          );
        }
        prev = next;
      }
    });

    test('SRS優先順位（即復習 > 期限到来 > 初回復習待ち）が維持され、不正解問題は永久除外されない', () async {
      final content = buildVerbContent();
      final catalog = FormCatalog.of(content);
      final tenerForms = catalog.formsFor('verb_tener');
      final comerForms = catalog.formsFor('verb_comer');

      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(
          states: const {},
          formStates: {
            tenerForms[0].formId:
                queuedState(tenerForms[0].formId, queuedAt: baseTime),
            comerForms[0].formId: learnedState(
              comerForms[0].formId,
              stage: 1,
              nextReviewAt: baseTime.subtract(const Duration(minutes: 5)),
            ),
            comerForms[1].formId: readyForReviewState(comerForms[1].formId),
          },
        )),
        clock: FakeClock(baseTime).call,
        content: content,
      );

      final session = StudySession.dynamic(
        nextEntryWithContextProvider: (now, lastEntry) =>
            SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: service.progress,
          now: now,
          random: Random(3),
          userPrefersTyping: false,
          lastQuestionId: lastEntry?.question.questionId,
          lastAnchorItemId: lastEntry?.anchorItemId,
          lastPrimaryItemIds: lastEntry?.effectivePrimaryItemIds.toSet(),
          scope: RetentionScope.shortAndMid,
        ),
        progressService: service,
      );

      // 1問目：即復習の verb_tener が最優先
      final e1 = session.current;
      expect(e1.anchorItemId, 'verb_tener');
      expect(e1.reason, EntryReason.immediate);

      // わざと不正解で確定 → 2問目は他親単語 verb_comer（期限到来 > 初回復習待ち）
      session.check('wrong_answer');
      expect(await session.confirm(), ConfirmStatus.saved);

      final e2 = session.current;
      expect(e2.anchorItemId, 'verb_comer');
      expect(e2.reason, EntryReason.due);

      // e2 を確定したあと、不正解にした verb_tener（15秒後に再期限到来）が再び候補に戻る
      final fakeNowAfter = baseTime.add(const Duration(seconds: 20));
      final e3 = SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: service.progress,
        now: fakeNowAfter,
        random: Random(3),
        userPrefersTyping: false,
        lastQuestionId: e2.question.questionId,
        lastAnchorItemId: e2.anchorItemId,
        lastPrimaryItemIds: e2.effectivePrimaryItemIds.toSet(),
        scope: RetentionScope.shortAndMid,
      )!;
      expect(e3.anchorItemId, 'verb_tener');
    });

    test('文章問題：付随的な冠詞・前置詞は主要対象に含めず、重複が少ない文章が優先される', () {
      final content = ContentRepository(
        items: const [
          LearningItem(
            itemId: 'verb_tener',
            type: 'verb',
            word: 'tener',
            meaningJa: '持つ',
            forms: ['tengo', 'tiene'],
          ),
          LearningItem(
            itemId: 'noun_perro',
            type: 'noun',
            word: 'perro',
            meaningJa: '犬',
            forms: ['perro'],
            gender: NounGender.masculine,
          ),
          LearningItem(
            itemId: 'noun_casa',
            type: 'noun',
            word: 'casa',
            meaningJa: '家',
            forms: ['casa'],
            gender: NounGender.feminine,
          ),
          LearningItem(
            itemId: 'det_el',
            type: 'determiner',
            word: 'el',
            meaningJa: 'その',
            forms: ['el', 'la'],
          ),
          LearningItem(
            itemId: 'prep_en',
            type: 'preposition',
            word: 'en',
            meaningJa: '〜に',
            forms: ['en'],
          ),
        ],
        questions: const [
          Question(
            questionId: 'q_perro',
            promptJa: '私は犬を飼っています。',
            answerEs: 'Tengo el perro.',
            explanationJa: '',
            targetItemIds: ['verb_tener', 'det_el', 'noun_perro'],
            targetWordForms: {
              'verb_tener': ['tengo'],
              'det_el': ['el'],
              'noun_perro': ['perro'],
            },
            sentenceLevel: 1,
            questionType: QuestionType.sentence,
          ),
          Question(
            questionId: 'q_casa',
            promptJa: '私は家を持っています。',
            answerEs: 'Tengo la casa.',
            explanationJa: '',
            targetItemIds: ['verb_tener', 'det_el', 'noun_casa'],
            targetWordForms: {
              'verb_tener': ['tengo'],
              'det_el': ['la'],
              'noun_casa': ['casa'],
            },
            sentenceLevel: 1,
            questionType: QuestionType.sentence,
          ),
        ],
      );

      final catalog = FormCatalog.of(content);
      final qPerro = content.questions[0];
      final qCasa = content.questions[1];
      final progress = Progress(
        states: {
          for (final it in content.items)
            it.itemId: learnedState(
              it.itemId,
              stage: 9,
              nextReviewAt: baseTime,
            ),
        },
        formStates: const {},
      );

      final reviewableFormIds = {
        for (final it in content.items)
          for (final f in catalog.formsFor(it.itemId)) f.formId,
      };

      // 直前の主要学習対象が noun_perro のとき、q_perro と q_casa はどちらも det_el を含むが
      // 付随語 det_el は無視されるため noun_perro と重複しない q_casa が選ばれる
      for (var seed = 0; seed < 10; seed++) {
        final picked = SentenceSelector.pickDiverseSentence(
          [
            (q: qPerro, patternTag: 'p1', formOccurrences: null),
            (q: qCasa, patternTag: 'p2', formOccurrences: null),
          ],
          reviewableFormIds: reviewableFormIds,
          catalog: catalog,
          progress: progress,
          lastQuestionId: null,
          lastPrimaryItemIds: const {'noun_perro', 'det_el'},
          content: content,
          random: Random(seed),
        );
        expect(picked.q.questionId, 'q_casa');
      }

      // 付随語判定ヘルパー
      expect(SentenceSelector.isIncidentalPosType('determiner'), isTrue);
      expect(SentenceSelector.isIncidentalPosType('preposition'), isTrue);
      expect(SentenceSelector.isIncidentalPosType('conjunction'), isTrue);
      expect(SentenceSelector.isIncidentalPosType('verb'), isFalse);
      expect(SentenceSelector.isIncidentalPosType('noun'), isFalse);
    });
  });

  group('学習モードの同一原形連続出題防止', () {
    test('LearnScheduler.pickWeightedNext は他単語が残る限り直前の親単語を除外し、残り1語のみ連続許容する', () {
      final a = LearnWordTempState(
        itemId: 'verb_tener',
        lastShownAt: baseTime.subtract(const Duration(minutes: 2)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 20)),
        nextDueAt: baseTime.subtract(const Duration(seconds: 10)),
        lastAttemptIncorrect: true,
      );
      final b = LearnWordTempState(
        itemId: 'verb_comer',
        lastShownAt: baseTime.subtract(const Duration(seconds: 2)),
        lastAnsweredAt: baseTime.subtract(const Duration(seconds: 1)),
        nextDueAt: baseTime.add(const Duration(seconds: 60)),
      );

      // lastItemId が verb_tener で、他に未完了の verb_comer がある場合は必ず verb_comer が選ばれる
      for (var seed = 0; seed < 100; seed++) {
        final picked = LearnScheduler.pickWeightedNext(
          [a, b],
          now: baseTime,
          random: Random(seed),
          lastItemId: 'verb_tener',
        )!;
        expect(picked.itemId, 'verb_comer');
      }

      // 残り1語（verb_tener のみ）の場合はフォールバックして連続出題を許容する
      final onlyA = LearnScheduler.pickWeightedNext(
        [a],
        now: baseTime,
        random: Random(1),
        lastItemId: 'verb_tener',
      )!;
      expect(onlyA.itemId, 'verb_tener');
    });

    test('LearnSessionController の並行学習中、他単語が残る間は活用形練習を含め同一原形が連続しない', () async {
      final content = ContentRepository(
        items: const [
          LearningItem(
            itemId: 'verb_tener',
            type: 'verb',
            word: 'tener',
            meaningJa: '持つ',
            difficultyLevel: 1,
            forms: ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen', 'tener'],
          ),
          LearningItem(
            itemId: 'verb_comer',
            type: 'verb',
            word: 'comer',
            meaningJa: '食べる',
            difficultyLevel: 1,
            forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
          ),
          LearningItem(
            itemId: 'verb_vivir',
            type: 'verb',
            word: 'vivir',
            meaningJa: '住む',
            difficultyLevel: 1,
            forms: ['vivo', 'vives', 'vive', 'vivimos', 'viven', 'vivir'],
          ),
        ],
        questions: const [],
      );
      final clock = FakeClock(baseTime);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: clock.call,
        content: content,
      );
      final ctrl = await LearnSessionController.startOrResume(
        content: content,
        progressService: service,
        random: Random(99),
      );

      String? prevItemId;
      var guard = 0;
      while (!ctrl.isFinished && guard < 120) {
        guard++;
        final itemId = ctrl.currentItem!.itemId;
        final unfinishedCount =
            ctrl.wordStates.values.where((s) => !s.completed).length;
        if (prevItemId != null && unfinishedCount >= 2) {
          expect(
            itemId,
            isNot(prevItemId),
            reason: '未完了が$unfinishedCount語あるのに $itemId が連続出題された',
          );
        }
        prevItemId = itemId;

        final step = ctrl.currentStep!;
        if (step.isCard) {
          expect(await ctrl.advance(), isTrue);
        } else if (step.isChoice) {
          expect(ctrl.submitChoice(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        } else if (step.isTyping) {
          expect(ctrl.submitTyping(step.correctAnswer), isTrue);
          expect(await ctrl.advance(), isTrue);
        }
        clock.advance(const Duration(seconds: 5));
      }
      expect(ctrl.isFinished, isTrue);
    });
  });
}
