import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/choice_evaluator.dart';
import 'package:language_quest/logic/choice_question_builder.dart';
import 'package:language_quest/logic/morphology_engine.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/choice_question.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

import 'helpers.dart';

void main() {
  ContentRepository buildSampleContent() {
    const quiero = LearningItem(
      itemId: 'verb_querer',
      type: 'verb',
      word: 'querer',
      meaningJa: '欲しい',
      forms: ['querer', 'quiero', 'quieres', 'quiere'],
    );
    const beber = LearningItem(
      itemId: 'verb_beber',
      type: 'verb',
      word: 'beber',
      meaningJa: '飲む',
      forms: ['beber', 'bebo', 'bebes', 'bebe'],
    );
    const comer = LearningItem(
      itemId: 'verb_comer',
      type: 'verb',
      word: 'comer',
      meaningJa: '食べる',
      forms: ['comer', 'como', 'comes', 'come'],
    );
    const vivir = LearningItem(
      itemId: 'verb_vivir',
      type: 'verb',
      word: 'vivir',
      meaningJa: '住む',
      forms: ['vivir', 'vivo', 'vives', 'vive'],
    );
    const casa = LearningItem(
      itemId: 'noun_casa',
      type: 'noun',
      word: 'casa',
      meaningJa: '家',
      forms: ['casa', 'casas'],
      gender: NounGender.feminine,
      article: 'la',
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
    const libro = LearningItem(
      itemId: 'noun_libro',
      type: 'noun',
      word: 'libro',
      meaningJa: '本',
      forms: ['libro', 'libros'],
      gender: NounGender.masculine,
      article: 'el',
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
    const cafe = LearningItem(
      itemId: 'noun_cafe',
      type: 'noun',
      word: 'café',
      meaningJa: 'コーヒー',
      forms: ['café'],
      gender: NounGender.masculine,
      article: 'el',
    );
    const hola = LearningItem(
      itemId: 'greet_hola',
      type: 'greeting',
      word: 'hola',
      meaningJa: 'こんにちは',
      forms: ['hola'],
    );
    const gracias = LearningItem(
      itemId: 'greet_gracias',
      type: 'greeting',
      word: 'gracias',
      meaningJa: 'ありがとう',
      forms: ['gracias'],
    );

    const qSentence = Question(
      questionId: 'q_maria',
      promptJa: 'マリアは家で水を飲みます。',
      answerEs: 'María bebe agua en la casa.',
      acceptedAnswers: ['María toma agua en la casa.'],
      explanationJa: 'María は固有名詞',
      targetItemIds: ['verb_beber', 'noun_agua', 'noun_casa'],
      targetWordForms: {
        'verb_beber': ['bebe'],
        'noun_agua': ['agua'],
        'noun_casa': ['casa'],
      },
      sentenceLevel: 1,
    );

    return ContentRepository(
      items: [
        quiero,
        beber,
        comer,
        vivir,
        casa,
        agua,
        libro,
        pan,
        cafe,
        hola,
        gracias,
      ],
      questions: [qSentence],
    );
  }

  test('[13][14][15][16] 文章選択の左から順スロット化・固有名詞固定・別正解衝突回避・誤答位置特定', () {
    final content = buildSampleContent();
    final q = content.questions.first;
    final cq = ChoiceQuestionBuilder.build(
      question: q,
      content: content,
      progress: Progress.empty,
      random: Random(1),
    );

    // 固有名詞 María は固定表示となり選択対象に含まれない
    expect(cq.slots.first.kind, ChoiceSlotKind.fixed);
    expect(cq.slots.first.correctOption, 'María');

    // スロット順序は元の文順（María -> bebe -> agua -> en -> la -> casa）
    expect(
      cq.slots.map((s) => s.correctOption).toList(),
      ['María', 'bebe', 'agua', 'en', 'la', 'casa'],
    );

    // 単一スロット差し替えで許容別解（María toma agua en la casa.）と同じになる語は除外される
    final verbSlot = cq.slots[1];
    expect(verbSlot.options, isNot(contains('toma')));

    // 全問正解時の組み立て評価
    final correctSelections = [
      for (final s in cq.slots) s.isFixed ? null : s.correctOption,
    ];
    final okEval = ChoiceEvaluator.evaluate(
      choiceQuestion: cq,
      selections: correctSelections,
      nouns: content.nouns,
    );
    expect(okEval.checkResult.verdict, SentenceVerdict.correct);
    expect(okEval.slotCorrect.every((v) => v), isTrue);
    expect(okEval.wrongCorrections, isEmpty);

    // 「bebe」と冠詞「la」の誤答を選択した場合、該当位置と該当語だけ不正解になる
    final wrongVerb = verbSlot.options.firstWhere((o) => o != 'bebe');
    final badSelections = List<String?>.of(correctSelections);
    badSelections[1] = wrongVerb;
    badSelections[4] = 'el'; // 女性名詞 casa に男性冠詞 el
    final badEval = ChoiceEvaluator.evaluate(
      choiceQuestion: cq,
      selections: badSelections,
      nouns: content.nouns,
    );
    expect(badEval.checkResult.verdict, SentenceVerdict.incorrect);
    expect(badEval.slotCorrect[1], isFalse);
    expect(badEval.slotCorrect[2], isTrue);
    expect(badEval.slotCorrect[4], isFalse);
    expect(badEval.wrongCorrections[1], 'bebe');
    expect(badEval.wrongCorrections[4], 'la');
    expect(badEval.checkResult.itemResults['verb_beber'], isFalse);
    expect(badEval.checkResult.itemResults['noun_agua'], isTrue);
    expect(badEval.checkResult.itemResults['noun_casa'], isFalse);
    expect(badEval.checkResult.genderErrors.containsKey('noun_casa'), isTrue);
  });

  test('[18] 冠詞誤りで復習待ちの名詞は「冠詞 + 名詞」の2段階選択式になり、正答で復習待ちが解消する', () async {
    final content = buildSampleContent();
    final aguaWordQ =
        WordQuestionGenerator.generate(content.itemById('noun_agua')!);
    const progressWithGenderPending = Progress(
      states: {},
      unlockedLevel: 1,
      genderReviewPending: {'noun_agua'},
    );

    final cq = ChoiceQuestionBuilder.build(
      question: aguaWordQ,
      content: content,
      progress: progressWithGenderPending,
      random: Random(5),
    );
    expect(cq.isSingleStepWord, isFalse);
    expect(cq.slots.map((s) => s.kind).toList(), [
      ChoiceSlotKind.article,
      ChoiceSlotKind.target,
    ]);
    expect(cq.slots[0].correctOption, 'El');
    expect(cq.slots[0].options, containsAll(['El', 'La', 'Los', 'Las']));
    expect(cq.slots[1].correctOption, 'agua');

    // 不正冠詞「la agua」を選ぶと冠詞の性誤りが検出される
    final wrongEval = ChoiceEvaluator.evaluate(
      choiceQuestion: cq,
      selections: ['La', 'agua'],
      nouns: content.nouns,
    );
    expect(wrongEval.checkResult.verdict, SentenceVerdict.incorrect);
    expect(wrongEval.checkResult.genderErrors.containsKey('noun_agua'), isTrue);
    expect(wrongEval.checkResult.itemResults['noun_agua'], isFalse);

    // 正しく「el agua」を選ぶと正解となり、セッション確定で genderReviewPending から外れる
    final okEval = ChoiceEvaluator.evaluate(
      choiceQuestion: cq,
      selections: ['El', 'agua'],
      nouns: content.nouns,
    );
    expect(okEval.checkResult.verdict, SentenceVerdict.correct);

    final store = InMemoryProgressStore(progressWithGenderPending);
    final service = await ProgressService.load(
      store,
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'noun_agua',
          evaluatedItemIds: const ['noun_agua'],
          question: aguaWordQ,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: service,
      nouns: content.nouns,
    );
    session.checkWithResult(okEval.checkResult);
    expect(await session.confirm(), ConfirmStatus.saved);
    expect(service.progress.genderReviewPending, isNot(contains('noun_agua')));
    expect(service.progress.stateFor('noun_agua').learned, isTrue);
  });

  test('[19] 選択式と入力式で同一SRS・学習データ・v4バックアップ互換性が維持される', () async {
    final content = buildSampleContent();
    final aguaWordQ =
        WordQuestionGenerator.generate(content.itemById('noun_agua')!);
    final clock = FakeClock(DateTime.utc(2026, 2, 1, 12));
    final store = InMemoryProgressStore();
    final service = await ProgressService.load(
      store,
      clock: clock.call,
      content: content,
    );

    // 1. 選択式で単語問題に正解する
    final session1 = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'noun_agua',
          evaluatedItemIds: const ['noun_agua'],
          question: aguaWordQ,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: service,
      nouns: content.nouns,
    );
    final cq = ChoiceQuestionBuilder.build(
      question: aguaWordQ,
      content: content,
      progress: service.progress,
      random: Random(1),
    );
    final eval1 = ChoiceEvaluator.evaluate(
      choiceQuestion: cq,
      selections: [cq.slots.first.correctOption],
      nouns: content.nouns,
    );
    session1.checkWithResult(eval1.checkResult);
    expect(await session1.confirm(), ConfirmStatus.saved);
    expect(service.progress.toJson()['version'], Progress.currentVersion);
    final afterChoiceLevel = service.progress.stateFor('noun_agua').level;
    expect(afterChoiceLevel, greaterThan(0));

    // 2. 同じ学習状態を引き継いで入力式で復習する
    clock.advance(const Duration(minutes: 5));
    final session2 = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'noun_agua',
          evaluatedItemIds: const ['noun_agua'],
          question: aguaWordQ,
          reason: EntryReason.due,
        ),
      ],
      progressService: service,
      nouns: content.nouns,
    );
    session2.check('el agua');
    expect(await session2.confirm(), ConfirmStatus.saved);
    expect(service.progress.stateFor('noun_agua').level,
        greaterThan(afterChoiceLevel));
    expect(service.progress.stateFor('noun_agua').correctCount, 2);

    // 3. v4 バックアップのエクスポート＆インポートで欠損しない
    final exported = service.exportJson();
    final service2 = await ProgressService.load(
      InMemoryProgressStore(),
      clock: clock.call,
      content: content,
    );
    expect(await service2.importJson(exported), ImportStatus.saved);
    expect(service2.progress.stateFor('noun_agua').correctCount, 2);
    expect(service2.progress.stateFor('noun_agua').level,
        service.progress.stateFor('noun_agua').level);
  });

  test('[20] 実データ全550語・全2,061問および自動生成単語問題のすべてで選択式構築・正答採点が成功する', () {
    final content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
    expect(content.items.length, 550);
    expect(content.questions.length, 2061);

    final rng = Random(42);
    const fullProgress = Progress(states: {}, unlockedLevel: 3);

    // 全2,061問の検証
    for (final q in content.questions) {
      final cq = ChoiceQuestionBuilder.build(
        question: q,
        content: content,
        progress: fullProgress,
        random: rng,
      );
      expect(cq.slots, isNotEmpty, reason: q.questionId);
      expect(
        cq.interactiveSlotIndices,
        isNotEmpty,
        reason: '${q.questionId}: 選択スロットが空',
      );

      for (final slotIdx in cq.interactiveSlotIndices) {
        final slot = cq.slots[slotIdx];
        expect(slot.options, contains(slot.correctOption),
            reason: '${q.questionId} slot=$slotIdx');
        expect(slot.options.length, greaterThanOrEqualTo(2),
            reason: '${q.questionId} slot=$slotIdx 選択肢不足');
        final norms = slot.options
            .map((o) => AnswerChecker.tokenize(o, foldAccents: true).join(' '))
            .toSet();
        expect(norms.length, slot.options.length,
            reason: '${q.questionId} slot=$slotIdx 重複選択肢: ${slot.options}');
      }

      final correctSelections = [
        for (final s in cq.slots) s.isFixed ? null : s.correctOption,
      ];
      final eval = ChoiceEvaluator.evaluate(
        choiceQuestion: cq,
        selections: correctSelections,
        nouns: content.nouns,
      );
      expect(
        eval.checkResult.verdict,
        SentenceVerdict.correct,
        reason: '${q.questionId} assembled="${eval.assembledSentence}"',
      );
      for (final targetId in q.targetItemIds) {
        expect(
          eval.checkResult.itemResults[targetId],
          isTrue,
          reason: '${q.questionId} target=$targetId',
        );
      }
    }

    // Lv.1 のみ解放状態でも全 Lv.1 問題（文章レベル不問 / 単語Lv.1）が破綻しない
    const lv1Progress = Progress(states: {}, unlockedLevel: 1);
    final lv1Questions = content.questions.where((q) => q.targetItemIds
        .every((id) => (content.itemById(id)?.difficultyLevel ?? 1) <= 1));
    for (final q in lv1Questions) {
      final cq = ChoiceQuestionBuilder.build(
        question: q,
        content: content,
        progress: lv1Progress,
        random: rng,
      );
      final correctSelections = [
        for (final s in cq.slots) s.isFixed ? null : s.correctOption,
      ];
      final eval = ChoiceEvaluator.evaluate(
        choiceQuestion: cq,
        selections: correctSelections,
        nouns: content.nouns,
      );
      expect(eval.checkResult.verdict, SentenceVerdict.correct,
          reason: 'lv1 ${q.questionId}');
    }

    // 全550語の自動生成単語問題（日→西 / 西→日 / 冠詞復習待ち名詞含む）
    var generatedCount = 0;
    for (final item in content.items) {
      if (!WordQuestionGenerator.canGenerate(item)) {
        continue;
      }
      generatedCount++;
      final wq = WordQuestionGenerator.generate(item);

      // 日→西
      final jaToEs = ChoiceQuestionBuilder.build(
        question: wq,
        content: content,
        progress: fullProgress,
        random: rng,
        direction: ChoiceDirection.jaToEs,
      );
      expect(jaToEs.interactiveSlotIndices, isNotEmpty, reason: item.itemId);
      final okJaToEs = ChoiceEvaluator.evaluate(
        choiceQuestion: jaToEs,
        selections: [
          for (final s in jaToEs.slots) s.isFixed ? null : s.correctOption,
        ],
        nouns: content.nouns,
      );
      expect(okJaToEs.checkResult.verdict, SentenceVerdict.correct,
          reason: 'jaToEs ${item.itemId}');

      // 西→日
      final esToJa = ChoiceQuestionBuilder.build(
        question: wq,
        content: content,
        progress: fullProgress,
        random: rng,
        direction: ChoiceDirection.esToJa,
      );
      expect(esToJa.slots.first.options, contains(item.quizMeaningJa),
          reason: 'esToJa ${item.itemId}');
      expect(esToJa.slots.first.options.length, greaterThanOrEqualTo(2));
      final okEsToJa = ChoiceEvaluator.evaluate(
        choiceQuestion: esToJa,
        selections: [esToJa.slots.first.correctOption],
        nouns: content.nouns,
      );
      expect(okEsToJa.checkResult.verdict, SentenceVerdict.correct,
          reason: 'esToJa ${item.itemId}');
    }
    expect(generatedCount, greaterThan(500));
  });

  test(
      '[30] ChoicePositionHistory.shuffleOptionsAvoidingIndex が連続同位置を避け全位置に分散させる',
      () {
    final rng = Random(42);
    final seen4 = <int>{};
    int? prevIdx;
    for (var i = 0; i < 30; i++) {
      final opts = ChoicePositionHistory.shuffleOptionsAvoidingIndex(
        options: const ['A', 'B', 'C', 'D'],
        isCorrect: (o) => o == 'A',
        random: rng,
        avoidCorrectIndex: prevIdx,
      );
      expect(opts.toSet(), {'A', 'B', 'C', 'D'});
      final idx = opts.indexOf('A');
      if (prevIdx != null) {
        expect(idx, isNot(prevIdx), reason: '4択 $i 回目で前回位置と一致');
      }
      seen4.add(idx);
      prevIdx = idx;
    }
    expect(seen4, {0, 1, 2, 3});

    // 2択では毎回位置が反転し、境界値（1択・範囲外・null）でも安全
    int? prev2;
    for (var i = 0; i < 10; i++) {
      final opts = ChoicePositionHistory.shuffleOptionsAvoidingIndex(
        options: const ['X', 'Y'],
        isCorrect: (o) => o == 'X',
        random: rng,
        avoidCorrectIndex: prev2,
      );
      final idx = opts.indexOf('X');
      if (prev2 != null) {
        expect(idx, isNot(prev2), reason: '2択 $i 回目で前回位置と一致');
      }
      prev2 = idx;
    }

    expect(
      ChoicePositionHistory.shuffleOptionsAvoidingIndex(
        options: const ['ONLY'],
        isCorrect: (o) => o == 'ONLY',
        random: rng,
        avoidCorrectIndex: 0,
      ),
      ['ONLY'],
    );
    expect(
      ChoicePositionHistory.shuffleOptionsAvoidingIndex(
        options: const ['A', 'B', 'C'],
        isCorrect: (o) => o == 'A',
        random: rng,
        avoidCorrectIndex: 99,
      ).toSet(),
      {'A', 'B', 'C'},
    );
  });

  test(
      '[30] ChoicePositionHistory 付きで連続出題すると単語・逆方向・冠詞複数スロット・文章問題の全選択スロットで連続同位置を避ける',
      () {
    final content = buildSampleContent();
    final history = ChoicePositionHistory();
    final rng = Random(123);

    void verifyAvoidsConsecutive(
      Question q, {
      ChoiceDirection direction = ChoiceDirection.jaToEs,
      Progress progress = Progress.empty,
      int rounds = 15,
    }) {
      Map<int, int>? prevCorrectBySlot;
      for (var r = 0; r < rounds; r++) {
        final cq = ChoiceQuestionBuilder.build(
          question: q,
          content: content,
          progress: progress,
          random: rng,
          direction: direction,
          positionHistory: history,
        );
        final currentBySlot = <int, int>{};
        for (final slot in cq.slots) {
          if (slot.isFixed || slot.options.length < 2) {
            continue;
          }
          final idx = slot.options.indexOf(slot.correctOption);
          expect(idx, greaterThanOrEqualTo(0),
              reason: '${q.questionId} slot=${slot.index}');
          if (prevCorrectBySlot != null &&
              prevCorrectBySlot.containsKey(slot.index)) {
            expect(
              idx,
              isNot(prevCorrectBySlot[slot.index]),
              reason:
                  '${q.questionId} (${direction.name}) round=$r slot=${slot.index}',
            );
          }
          currentBySlot[slot.index] = idx;
        }
        expect(currentBySlot, isNotEmpty);
        prevCorrectBySlot = currentBySlot;
      }
    }

    final quererQ =
        WordQuestionGenerator.generate(content.itemById('verb_querer')!);
    // 日→西 単語4択
    verifyAvoidsConsecutive(quererQ, direction: ChoiceDirection.jaToEs);
    // 西→日 単語4択（direction ごとに別キー）
    verifyAvoidsConsecutive(quererQ, direction: ChoiceDirection.esToJa);

    // 冠詞誤り復習待ちの名詞（冠詞スロット + 名詞スロットの2つとも回避）
    final aguaQ =
        WordQuestionGenerator.generate(content.itemById('noun_agua')!);
    verifyAvoidsConsecutive(
      aguaQ,
      progress: const Progress(
        states: {},
        unlockedLevel: 1,
        genderReviewPending: {'noun_agua'},
      ),
    );

    // 動詞活用問題（規則変化が判定可能な完全な forms を持つ動詞で確認）
    const fullComer = LearningItem(
      itemId: 'verb_comer',
      type: 'verb',
      word: 'comer',
      meaningJa: '食べる',
      forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
    );
    final comerForms = MorphologyEngine.retentionFormQuestionsFor(fullComer);
    expect(comerForms, isNotEmpty);
    verifyAvoidsConsecutive(comerForms.first.question);

    // 文章問題（María は固定、bebe / agua / en / la / casa 各スロットすべて）
    verifyAvoidsConsecutive(content.questions.first);

    // clear() で履歴が消える（エラーなく動作する）
    expect(
      history.lastCorrectIndex(quererQ.questionId, ChoiceDirection.jaToEs, 0),
      isNotNull,
    );
    history.clear();
    expect(
      history.lastCorrectIndex(quererQ.questionId, ChoiceDirection.jaToEs, 0),
      isNull,
    );
  });
}
