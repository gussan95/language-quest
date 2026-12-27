import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/choice_question_builder.dart';
import 'package:language_quest/logic/morphology_engine.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/choice_question.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

import 'fake_speech.dart';
import 'helpers.dart';

final RegExp _latin = RegExp(r'[a-záéíóúüñ]+', caseSensitive: false);

String _fold(String s) => s
    .toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ü', 'u');

Set<String> _tokens(String s) =>
    _latin.allMatches(s).map((m) => _fold(m.group(0)!)).toSet();

Set<String> _answerTokens(LearningItem item) => {
      for (final t in [item.word, ...item.forms]) ..._tokens(t),
    };

void main() {
  const calor = LearningItem(
    itemId: 'noun_calor',
    type: 'noun',
    word: 'calor',
    meaningJa: '暑さ／熱（hacer calor ＝ 暑い）',
    forms: ['calor'],
    gender: NounGender.masculine,
    article: 'el',
  );
  const amigo = LearningItem(
    itemId: 'noun_amigo',
    type: 'noun',
    word: 'amigo',
    meaningJa: '友達（男性）',
    forms: ['amigo', 'amigos'],
    gender: NounGender.masculine,
    article: 'el',
  );
  const preposicionA = LearningItem(
    itemId: 'prep_a',
    type: 'preposition',
    word: 'a',
    meaningJa: '〜へ／〜に（人が目的語のときも a）',
    forms: ['a'],
  );

  group('quizMeaningJa（回答前に表示する意味）', () {
    test('答えのスペイン語を含む括弧だけを除き、完全な meaningJa は残る', () {
      expect(calor.quizMeaningJa, '暑さ／熱');
      expect(calor.meaningJa, contains('hacer calor'));
      expect(preposicionA.quizMeaningJa, '〜へ／〜に');
    });

    test('答えを含まない補足（意味の区別に必要な情報）は括弧でも維持する', () {
      expect(amigo.quizMeaningJa, '友達（男性）');
      const te = LearningItem(
        itemId: 'noun_te',
        type: 'noun',
        word: 'té',
        meaningJa: 'お茶（紅茶）',
        forms: ['té'],
      );
      expect(te.quizMeaningJa, 'お茶（紅茶）');
      const estar = LearningItem(
        itemId: 'verb_estar',
        type: 'verb',
        word: 'estar',
        meaningJa: '（状態・場所）〜である／〜にいる',
        forms: ['estar', 'estoy'],
      );
      expect(estar.quizMeaningJa, '（状態・場所）〜である／〜にいる');
    });

    test('括弧が答えだけで構成されても空にはならない', () {
      const odd = LearningItem(
        itemId: 'x',
        type: 'noun',
        word: 'sed',
        meaningJa: '（tener sed）',
        forms: ['sed'],
      );
      expect(odd.quizMeaningJa, odd.meaningJa);
    });
  });

  test('実データ全550語：回答前の意味・単語問題・選択肢に答えのスペイン語が含まれない', () {
    final content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
    expect(content.items.length, 550);

    final leakedBefore = <String>[
      for (final item in content.items)
        if (_tokens(item.meaningJa).any(_answerTokens(item).contains))
          item.itemId,
    ];
    // 修正前に問題文へ答えが含まれていた語（調査結果）
    expect(leakedBefore,
        unorderedEquals(['noun_calor', 'noun_hambre', 'noun_sed', 'prep_a']));

    final rng = Random(5);
    const progress = Progress(states: {}, unlockedLevel: 3);
    for (final item in content.items) {
      // 回答前の意味に答えは含まれない
      expect(
        _tokens(item.quizMeaningJa).intersection(_answerTokens(item)),
        isEmpty,
        reason: item.itemId,
      );

      // 自動生成の単語問題の問題文
      for (final q in content.wordQuestionsFor(item.itemId)) {
        if (WordQuestionGenerator.isGeneratedId(q.questionId)) {
          final expectedPrompt = MorphologyEngine.requiresDefiniteArticle(item)
              ? MorphologyEngine.formatDefiniteArticlePrompt(item)
              : item.quizMeaningJa;
          expect(q.promptJa, expectedPrompt, reason: q.questionId);
          // 解説（回答後に表示）には完全な意味が残る
          expect(q.explanationJa, contains(item.meaningJa),
              reason: q.questionId);
        }
        expect(
          _tokens(q.promptJa).intersection(_answerTokens(item)),
          isEmpty,
          reason: '${q.questionId} ${q.promptJa}',
        );
      }

      // 西→日：問題はスペイン語。選択肢（日本語）にスペイン語の答えが混ざらない
      final wq = content.wordQuestionsFor(item.itemId).first;
      final es2ja = ChoiceQuestionBuilder.build(
        question: wq,
        content: content,
        progress: progress,
        random: rng,
        direction: ChoiceDirection.esToJa,
      );
      for (final option in es2ja.slots.first.options) {
        expect(_tokens(option).intersection(_answerTokens(item)), isEmpty,
            reason: '${item.itemId}: $option');
      }
      expect(es2ja.slots.first.correctOption, item.quizMeaningJa);

      // 日→西：問題文（日本語）に答えが含まれない
      final ja2es = ChoiceQuestionBuilder.build(
        question: wq,
        content: content,
        progress: progress,
        random: rng,
      );
      expect(
        _tokens(ja2es.question.promptJa).intersection(_answerTokens(item)),
        isEmpty,
        reason: item.itemId,
      );
    }

    // 全2,061問（登録済みの問題）の問題文
    var sentenceHints = 0;
    for (final q in content.questions) {
      final answerTokens = <String>{};
      for (final id in q.targetItemIds) {
        answerTokens.addAll(_answerTokens(content.itemById(id)!));
      }
      if (q.questionType == QuestionType.word) {
        expect(_tokens(q.promptJa).intersection(answerTokens), isEmpty,
            reason: '${q.questionId} ${q.promptJa}');
      } else if (_tokens(q.promptJa).isNotEmpty) {
        // 文章問題の指示（「〜を使って」）は、複数の言い方を区別する必要があるため維持
        sentenceHints++;
      }
    }
    expect(sentenceHints, 4);
  });

  testWidgets('入力式：回答前は問題文に答えがなく、回答後の解説に補足が表示される', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final content = ContentRepository(
      items: [calor],
      questions: [
        question('q_calor', ['noun_calor'])
      ],
    );
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'noun_calor': readyForReviewState('noun_calor'),
      })),
      clock: FakeClock(DateTime.utc(2026, 1, 1, 12)).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      settingsService: StudySettingsService.inMemory(isMobile: false),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    expect(find.textContaining('暑さ／熱'), findsOneWidget);
    expect(
        find.textContaining('hacer calor', findRichText: true), findsNothing);

    final isPluralPrompt =
        find.textContaining('定冠詞つき・複数').evaluate().isNotEmpty;
    await tester.enterText(
      find.byKey(const Key('answerInput')),
      isPluralPrompt ? 'los calores' : 'el calor',
    );
    await tester.tap(find.text('解答を確認'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('hacer calor', findRichText: true), findsWidgets);
  });

  testWidgets('選択式：回答前は問題文・選択肢に答えがなく、回答後の解説に補足が表示される', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final content = ContentRepository(
      items: [calor, amigo, preposicionA],
      questions: [
        question('q_calor', ['noun_calor'])
      ],
    );
    final later = DateTime.utc(2030);
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'noun_calor': readyForReviewState('noun_calor'),
        // 復習期限前の単語は出題されず、不正解候補としてだけ使われる
        'noun_amigo': learnedState('noun_amigo', stage: 0, nextReviewAt: later),
        'prep_a': learnedState('prep_a', stage: 0, nextReviewAt: later),
      })),
      clock: FakeClock(DateTime.utc(2026, 1, 1, 12)).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      settingsService: StudySettingsService.inMemory(isMobile: true),
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    // 回答前：問題文は答えを含まない意味だけ。補足（hacer calor）は出ない
    expect(find.textContaining('暑さ／熱'), findsOneWidget);
    expect(
        find.textContaining('hacer calor', findRichText: true), findsNothing);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);

    // 回答後：補足は解説（学習情報）として表示される（2スロット形式にも対応）
    await tester.tap(find.byKey(const Key('choiceOption_0')));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('verdictText')).evaluate().isEmpty &&
        find.byKey(const Key('choiceOption_0')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('choiceOption_0')));
      await tester.pumpAndSettle();
    }
    if (find.byKey(const Key('choiceSubmitButton')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('choiceSubmitButton')));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('verdictText')), findsOneWidget);
    expect(
        find.textContaining('hacer calor', findRichText: true), findsWidgets);
  });
}
