import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/distractor_generator.dart';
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

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 3, 1, 12);

  ContentRepository buildVocabAndSentenceContent() {
    const querer = LearningItem(
      itemId: 'verb_querer',
      type: 'verb',
      word: 'querer',
      meaningJa: '欲しい',
      forms: ['quiero', 'quieres', 'quiere', 'queremos', 'quieren', 'querer'],
    );
    const beber = LearningItem(
      itemId: 'verb_beber',
      type: 'verb',
      word: 'beber',
      meaningJa: '飲む',
      forms: ['bebo', 'bebes', 'bebe', 'beber', 'bebemos', 'beben'],
    );
    const comer = LearningItem(
      itemId: 'verb_comer',
      type: 'verb',
      word: 'comer',
      meaningJa: '食べる',
      forms: ['como', 'comes', 'come', 'comer', 'comemos', 'comen'],
    );
    const agua = LearningItem(
      itemId: 'noun_agua',
      type: 'noun',
      word: 'agua',
      meaningJa: '水',
      forms: ['agua'],
      gender: NounGender.feminine,
      article: 'el',
    );
    const casa = LearningItem(
      itemId: 'noun_casa',
      type: 'noun',
      word: 'casa',
      meaningJa: '家',
      forms: ['casa'],
      gender: NounGender.feminine,
      article: 'la',
    );
    const prepEn = LearningItem(
      itemId: 'prep_en',
      type: 'preposition',
      word: 'en',
      meaningJa: '〜に／〜で',
      forms: ['en'],
    );

    const sMaria = Question(
      questionId: 's_maria',
      promptJa: 'マリアは家で水を飲みます。',
      answerEs: 'María bebe agua en la casa.',
      explanationJa: 'María は固有名詞（学習対象外）',
      targetItemIds: ['verb_beber', 'noun_agua', 'prep_en', 'noun_casa'],
      targetWordForms: {
        'verb_beber': ['bebe'],
        'noun_agua': ['agua'],
        'prep_en': ['en'],
        'noun_casa': ['casa'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.sentence,
    );
    const sQuieroAgua = Question(
      questionId: 's_quiero_agua',
      promptJa: '水が欲しいです。',
      answerEs: 'Quiero agua.',
      explanationJa: '',
      targetItemIds: ['verb_querer', 'noun_agua'],
      targetWordForms: {
        'verb_querer': ['quiero'],
        'noun_agua': ['agua'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.sentence,
    );

    return ContentRepository(
      items: const [querer, beber, comer, agua, casa, prepEn],
      questions: const [sMaria, sQuieroAgua],
    );
  }

  test('1. 完全な未学習状態では文章問題が出題されない（テストデータ＋実データ全550語・2,061問）', () {
    final sample = buildVocabAndSentenceContent();
    for (var seed = 0; seed < 20; seed++) {
      final entries = SessionBuilder.build(
        content: sample,
        progress: Progress.empty,
        now: now,
        random: Random(seed),
      );
      expect(entries, isNotEmpty);
      expect(
        entries.every((e) => e.question.questionType == QuestionType.word),
        isTrue,
        reason: 'seed $seed',
      );
    }

    // 実データ（550語・2,061問）の Lv.1 未学習状態でも文章問題は一切出ない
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
        expect(
          e.question.questionType,
          QuestionType.word,
          reason: 'seed=$seed q=${e.question.questionId}',
        );
      }
    }

    // 登録済み単語問題が Lv.2/3 のみにある Lv.1 語（intro_ser / verb_ir）にも Lv.1 用単語問題が生成される
    for (final id in ['intro_ser', 'verb_ir']) {
      final wq = real.wordQuestionsFor(id);
      expect(wq.any((q) => q.sentenceLevel <= 1), isTrue, reason: id);
    }
  });

  test('2. 段階5未満（段階1〜4＝15秒〜3分）の単語は通常復習・即復習のすべてで単語単体問題のみ出題される', () {
    final content = buildVocabAndSentenceContent();

    for (final stage in [0, 1, 2, 3]) {
      final dueEntries = SessionBuilder.build(
        content: content,
        progress: Progress(states: {
          'verb_querer': learnedState('verb_querer',
              stage: stage,
              nextReviewAt: now.subtract(const Duration(minutes: 1))),
          'noun_agua': learnedState('noun_agua',
              stage: 10, nextReviewAt: now.add(const Duration(days: 3))),
        }),
        now: now,
        random: Random(1),
      );
      final qDue = dueEntries
          .firstWhere((e) => e.anchorItemId == 'verb_querer')
          .question;
      expect(qDue.questionType, QuestionType.word, reason: 'due stage=$stage');

      // 即復習（相手が十分高段階でも、自身が段階5未満なら単語単体）
      final immEntries = SessionBuilder.build(
        content: content,
        progress: Progress(states: {
          'verb_querer':
              learnedState('verb_querer', stage: stage, nextReviewAt: now)
                  .copyWith(inImmediateQueue: true, queuedAt: () => now),
          'noun_agua': learnedState('noun_agua',
              stage: 10, nextReviewAt: now.add(const Duration(days: 3))),
        }),
        now: now,
        random: Random(1),
      );
      expect(immEntries.first.anchorItemId, 'verb_querer');
      expect(immEntries.first.question.questionType, QuestionType.word,
          reason: 'immediate stage=$stage');
    }
  });

  test('3.4.5.6. 段階5以上の対象でも文章内の全学習対象が段階5以上でない限り文章は解放されない', () {
    final content = buildVocabAndSentenceContent();

    // 4. verb_beber が段階5・noun_agua が段階6でも、noun_casa が段階4以下なら s_maria は出ない
    final partialStates = {
      'verb_beber': learnedState('verb_beber', stage: 4, nextReviewAt: now),
      'noun_agua': learnedState('noun_agua', stage: 5, nextReviewAt: now),
      'prep_en': learnedState('prep_en',
          stage: 5, nextReviewAt: now.add(const Duration(days: 1))),
      'noun_casa': learnedState('noun_casa',
          stage: 3, nextReviewAt: now.add(const Duration(days: 1))),
      'verb_querer': learnedState('verb_querer',
          stage: 6, nextReviewAt: now.add(const Duration(days: 1))),
      'verb_comer': learnedState('verb_comer',
          stage: 6, nextReviewAt: now.add(const Duration(days: 1))),
    };
    final partialEntries = SessionBuilder.build(
      content: content,
      progress: Progress(states: partialStates),
      now: now,
      random: Random(1),
    );
    final beberEntry =
        partialEntries.firstWhere((e) => e.anchorItemId == 'verb_beber');
    expect(beberEntry.question.questionType, QuestionType.word);
    expect(
        SentenceSelector.isSentenceUnlocked(
            content.questions.first, Progress(states: partialStates),
            content: content),
        isFalse);

    // 5. 全対象単語（verb_beber, noun_agua, noun_casa）が段階5以上なら、固有名詞 María 等を含んでいても出題される
    final unlockedStates = {
      ...partialStates,
      'noun_casa': SrsRules.markKnown(MemoryState.initial('noun_casa'), now),
    };
    final unlockedEntries = SessionBuilder.build(
      content: content,
      progress: Progress(states: unlockedStates),
      now: now,
      random: Random(1),
    );
    expect(unlockedEntries.first.question.questionId, 's_maria');
    expect(unlockedEntries.first.question.questionType, QuestionType.sentence);
  });

  test('7. 正答で文章解放→誤答で段階5未満へ低下すると再び単語単体へ戻るサイクルが動く', () async {
    final content = buildVocabAndSentenceContent();
    final clock = FakeClock(now);
    final store = InMemoryProgressStore(Progress(
      states: {
        // 他形態は将来期限にし、対象形態 verb_querer::present_1sg の降格→再解放サイクルを検証
        'verb_querer': learnedState('verb_querer',
            stage: 4, nextReviewAt: now.add(const Duration(days: 5))),
        'noun_agua': learnedState('noun_agua',
            stage: 6, nextReviewAt: now.add(const Duration(days: 1))),
        'verb_beber': learnedState('verb_beber',
            stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
        'verb_comer': learnedState('verb_comer',
            stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
        'prep_en': learnedState('prep_en',
            stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
        'noun_casa': learnedState('noun_casa',
            stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
      },
      formStates: {
        'verb_querer::present_1sg': learnedState('verb_querer::present_1sg',
            stage: 4, nextReviewAt: now), // 段階5 (10分)
      },
    ));
    final service = await ProgressService.load(
      store,
      clock: clock.call,
      content: content,
    );

    // まず stage 4（段階5＝10分）なので入力式モードで文章問題 s_quiero_agua が出題される
    final e1 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(1),
      userPrefersTyping: true,
    )!;
    expect(e1.question.questionId, 's_quiero_agua');

    // verb_querer::present_1sg を誤答すると stage 4 -> 3（段階4＝3分）+ 15秒後に再出題へ降格する
    final session1 = StudySession(
      entries: [e1],
      progressService: service,
      nouns: content.nouns,
    );
    session1.check('tengo agua');
    expect(await session1.confirm(), ConfirmStatus.saved);
    expect(service.formStateFor('verb_querer::present_1sg').reviewStage, 3);
    expect(service.formStateFor('verb_querer::present_1sg').inImmediateQueue,
        isFalse);
    expect(service.formStateFor('verb_querer::present_1sg').nextReviewAt,
        clock.now.add(const Duration(seconds: 15)));
    expect(
      SentenceSelector.prefersSentence(
        service.formStateFor('verb_querer::present_1sg'),
      ),
      isFalse,
    );

    // 15秒後の再確認では再び単語問題（段階4以下の領域）に戻る
    clock.advance(const Duration(seconds: 15));
    final e2 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(1),
      userPrefersTyping: true,
    )!;
    expect(e2.reason, EntryReason.due);
    expect(e2.question.questionType, QuestionType.word);

    // 15秒後の再確認に正答すると 3分待ち（stage 3）→ 期限後に単語問題に再正答すると stage 4（段階5）へ戻る
    final session2 = StudySession(
      entries: [e2],
      progressService: service,
      nouns: content.nouns,
    );
    session2.check(e2.question.answerEs);
    await session2.confirm();
    clock.advance(const Duration(minutes: 4));

    final e3 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(1),
      userPrefersTyping: true,
    )!;
    expect(e3.question.questionType, QuestionType.word);
    final session3 = StudySession(
      entries: [e3],
      progressService: service,
      nouns: content.nouns,
    );
    session3.check(e3.question.answerEs);
    await session3.confirm();
    // 形態別SRS: 回答対象だった verb_querer::present_1sg が段階5（stage 4）へ戻る
    expect(service.formStateFor('verb_querer::present_1sg').reviewStage, 4);

    // stage 4（段階5）の復習期限（10分後）になれば入力式モードで文章問題 s_quiero_agua が解放される
    clock.advance(const Duration(minutes: 11));
    final e4 = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: service.progress,
      now: service.now(),
      random: Random(1),
      userPrefersTyping: true,
    )!;
    expect(e4.question.questionId, 's_quiero_agua');
  });

  testWidgets('8. 入力式・選択式の両モードに段階条件（段階1〜4＝単語、段階5以上＝文章）が適用される', (tester) async {
    final content = buildVocabAndSentenceContent();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 8a. 段階2（短期）で選択式（モバイル）を開始 → 単語単体問題（選択式）が出題される
    final shortChoiceProgress = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'verb_beber': learnedState('verb_beber', stage: 1, nextReviewAt: now),
        'noun_agua': learnedState('noun_agua',
            stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
        'noun_casa': learnedState('noun_casa',
            stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
      })),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      key: const ValueKey('short_choice'),
      content: content,
      progressService: shortChoiceProgress,
      settingsService: StudySettingsService.inMemory(isMobile: true),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('単語 Lv.'), findsOneWidget);
    expect(find.byKey(const Key('choiceConstructionArea')), findsNothing);

    // 8b. 段階2（短期）で入力式（PC）を開始 → 同じく単語問題（入力式）が出題される
    final shortTypingProgress = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'verb_beber': learnedState('verb_beber', stage: 1, nextReviewAt: now),
      })),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      key: const ValueKey('short_typing'),
      content: content,
      progressService: shortTypingProgress,
      settingsService: StudySettingsService.inMemory(isMobile: false),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('単語 Lv.'), findsOneWidget);
    expect(find.byKey(const Key('answerInput')), findsOneWidget);

    // 8c. 全対象単語 段階6以上の復習時に選択式 → 文章組み立て問題が出題される（段階5・7は文字選択式標準）
    final unlockedProgress = await ProgressService.load(
      InMemoryProgressStore(Progress(
        states: {
          // 未明示の他形態は将来期限にし、対象形態 verb_beber::present_3sg のみを期限到来にする
          'verb_beber': learnedState('verb_beber',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'noun_agua': learnedState('noun_agua',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'prep_en': learnedState('prep_en',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'noun_casa': learnedState('noun_casa',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'verb_querer': learnedState('verb_querer',
              stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
          'verb_comer': learnedState('verb_comer',
              stage: 6, nextReviewAt: now.add(const Duration(days: 5))),
        },
        formStates: {
          'verb_beber::present_3sg':
              learnedState('verb_beber::present_3sg', stage: 5, nextReviewAt: now),
          'noun_agua::singular': learnedState('noun_agua::singular',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'prep_en::base': learnedState('prep_en::base',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
          'noun_casa::singular': learnedState('noun_casa::singular',
              stage: 5, nextReviewAt: now.add(const Duration(days: 5))),
        },
      )),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      key: const ValueKey('unlocked_choice'),
      content: content,
      progressService: unlockedProgress,
      settingsService: StudySettingsService.inMemory(isMobile: true),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('文レベル'), findsOneWidget);
    expect(find.byKey(const Key('choiceConstructionArea')), findsOneWidget);
  });

  test('9.10. 選択式の不正解候補には低定着段階語を利用でき、既存バックアップも新15段階へ安全に移行される', () async {
    final content = buildVocabAndSentenceContent();
    final progress = Progress(
      states: {
        'verb_beber': learnedState('verb_beber', stage: 4, nextReviewAt: now),
        'noun_agua': learnedState('noun_agua',
            stage: 14, nextReviewAt: now.add(const Duration(days: 90))),
      },
      questionLastSeen: {'s_quiero_agua': now},
      unlockedLevel: 1,
    );

    final opts = DistractorGenerator.generateWordOptions(
      target: content.itemById('verb_beber')!,
      correctText: 'Beber',
      esToJa: false,
      content: content,
      progress: progress,
      random: Random(2),
    );
    expect(opts.map((e) => e.toLowerCase()), containsAll(['querer', 'comer']));

    final store = InMemoryProgressStore(progress);
    final service = await ProgressService.load(
      store,
      clock: FakeClock(now).call,
      content: content,
    );
    final json = service.exportJson();
    final restored = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
      content: content,
    );
    expect(await restored.importJson(json), ImportStatus.saved);
    expect(restored.stateFor('verb_beber').reviewStage, 4);
    expect(restored.stateFor('noun_agua').reviewStage, 14);
    expect(restored.progress.questionLastSeen['s_quiero_agua'], now);
  });

  test('11. 既存の即復習・復習期限ルールと最多復習対象・直前回避・ランダム選択が維持される', () {
    final content = ContentRepository(
      items: [
        for (final id in ['a', 'b', 'c', 'd', 'e']) item(id),
      ],
      questions: [
        question('s_ab', ['a', 'b']),
        question('s_abc1', ['a', 'b', 'c']),
        question('s_abc2', ['a', 'b', 'c']),
        question('s_d', ['d']),
        question('s_e', ['e']),
      ],
    );
    // a: 即復習 (段階5), b, c: 復習期限到来 (段階6), d: 復習期限前 (段階5), e: 未学習
    final progress = Progress(
      states: {
        'a': learnedState('a', stage: 4, nextReviewAt: now)
            .copyWith(inImmediateQueue: true, queuedAt: () => now),
        'b': learnedState('b',
            stage: 5, nextReviewAt: now.subtract(const Duration(minutes: 5))),
        'c': learnedState('c',
            stage: 5, nextReviewAt: now.subtract(const Duration(minutes: 2))),
        'd': learnedState('d',
            stage: 4, nextReviewAt: now.add(const Duration(hours: 2))),
      },
      questionLastSeen: {'s_abc1': now.subtract(const Duration(minutes: 1))},
    );
    final entries = SessionBuilder.build(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      userPrefersTyping: true,
    );
    expect(entries.first.anchorItemId, 'a');
    expect(entries.first.reason, EntryReason.immediate);
    expect(entries.first.question.questionId, 's_abc2');
    expect(entries.map((e) => e.anchorItemId).toList(), ['a', 'e']);
    expect(entries.last.reason, EntryReason.newItem);
    expect(entries.last.question.questionType, QuestionType.word);
  });
}
