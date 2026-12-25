import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/letter_choice_builder.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/widgets/letter_choice_panel.dart';
import 'package:language_quest/widgets/spanish_char_bar.dart';

class _MemStore implements ProgressStore {
  Progress value = Progress.empty;
  @override
  Future<Progress> load() async => value;
  @override
  Future<void> save(Progress progress) async => value = progress;
}

void main() {
  test('段階5・7では文字選択式、段階6・8では文章選択式、段階9以上では入力式が標準', () {
    expect(SrsRules.standardFormatForStage(0), AnswerFormat.wordChoice);
    expect(SrsRules.standardFormatForStage(3), AnswerFormat.wordChoice);
    expect(SrsRules.standardFormatForStage(4), AnswerFormat.letterChoice);
    expect(SrsRules.standardFormatForStage(5), AnswerFormat.sentenceChoice);
    expect(SrsRules.standardFormatForStage(6), AnswerFormat.letterChoice);
    expect(SrsRules.standardFormatForStage(7), AnswerFormat.sentenceChoice);
    expect(SrsRules.standardFormatForStage(8), AnswerFormat.typing);
    expect(SrsRules.standardFormatForStage(14), AnswerFormat.typing);
  });

  test('LetterChoiceBuilder は正解文字を含む重複なし4択を生成し、位置が固定されない', () {
    final correctIndices = <int>{};
    for (var seed = 0; seed < 40; seed++) {
      final plan = LetterChoiceBuilder.build('enseño', random: Random(seed));
      expect(plan.slotCount, 6);
      for (final slot in plan.slots) {
        expect(slot.options.length, 4);
        expect(slot.options.toSet().length, 4);
        expect(slot.options[slot.correctIndex], slot.targetChar);
      }
      correctIndices.add(plan.slots[4].correctIndex);
      // ñ のスロットに混同文字 n が含まれる
      expect(plan.slots[4].options, contains('n'));
    }
    expect(correctIndices.length, greaterThanOrEqualTo(3));
  });

  test('文字選択式の厳密判定は n/ñ やアクセント記号の違いを不正解とする', () {
    const q = Question(
      questionId: 'q_enseno',
      promptJa: '私は教える',
      answerEs: 'enseño',
      explanationJa: '',
      targetItemIds: ['verb_ensenar'],
      targetWordForms: {
        'verb_ensenar': ['enseño'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.word,
    );

    final strictWrongN =
        AnswerChecker.check(q, 'enseno', allowSpecialCharOmission: false);
    expect(strictWrongN.exactMatch, isFalse);

    final strictCorrect =
        AnswerChecker.check(q, 'enseño', allowSpecialCharOmission: false);
    expect(strictCorrect.exactMatch, isTrue);

    const qTambien = Question(
      questionId: 'q_tambien',
      promptJa: '〜も',
      answerEs: 'también',
      explanationJa: '',
      targetItemIds: ['adv_tambien'],
      targetWordForms: {
        'adv_tambien': ['también'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.word,
    );
    expect(
      AnswerChecker.check(qTambien, 'tambien', allowSpecialCharOmission: false)
          .exactMatch,
      isFalse,
    );
    expect(
      AnswerChecker.check(qTambien, 'también', allowSpecialCharOmission: false)
          .exactMatch,
      isTrue,
    );
  });

  test('キーボード入力では特殊文字省略を許容し、誤アクセントや別スペルは不正解にする', () {
    const q = Question(
      questionId: 'q_enseno_kbd',
      promptJa: '私は教える',
      answerEs: 'enseño',
      explanationJa: '',
      targetItemIds: ['verb_ensenar'],
      targetWordForms: {
        'verb_ensenar': ['enseño'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.word,
    );

    final omitted = AnswerChecker.check(q, 'enseno');
    expect(omitted.exactMatch, isTrue);
    expect(omitted.specialCharOmitted, isTrue);
    expect(omitted.omittedSpecialChars, contains('ñ'));

    final exact = AnswerChecker.check(q, 'enseño');
    expect(exact.exactMatch, isTrue);
    expect(exact.specialCharOmitted, isFalse);

    // 明示的に異なるアクセント（enseñó = 過去形3sg）は不正解
    final wrongTense = AnswerChecker.check(q, 'enseñó');
    expect(wrongTense.exactMatch, isFalse);

    // 特殊文字以外のスペルミスは不正解
    final typo = AnswerChecker.check(q, 'ensena');
    expect(typo.exactMatch, isFalse);
  });

  testWidgets('SpanishCharBar はカーソル位置へ特殊文字を挿入できる', (tester) async {
    final controller = TextEditingController(text: 'enseno');
    controller.selection = const TextSelection(baseOffset: 4, extentOffset: 5);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SpanishCharBar(controller: controller),
      ),
    ));

    await tester.tap(find.byKey(const Key('spanishChar_ñ')));
    await tester.pump();
    expect(controller.text, 'enseño');
    expect(controller.selection.baseOffset, 5);
    controller.dispose();
  });

  test('空白を含む表現では空白が固定され文字スロットだけが生成される', () {
    final plan = LetterChoiceBuilder.build('me llamo.', random: Random(1));
    expect(plan.targetText, 'me llamo');
    expect(plan.slotCount, 7);
    final assembled = plan.assemble(plan.slots.map((s) => s.targetChar).toList());
    expect(assembled, 'me llamo');
  });

  testWidgets('LetterChoicePanel は回答途中で選択肢固定・1文字戻し修正・確定前正誤非表示・確定後厳密判定',
      (tester) async {
    const q = Question(
      questionId: 'q_lc_widget',
      promptJa: 'はい',
      answerEs: 'sí',
      explanationJa: '',
      targetItemIds: ['adv_si'],
      targetWordForms: {
        'adv_si': ['sí'],
      },
      sentenceLevel: 1,
      questionType: QuestionType.word,
    );
    const itemSi = LearningItem(
      itemId: 'adv_si',
      word: 'sí',
      meaningJa: 'はい',
      type: 'adverb',
      difficultyLevel: 1,
      forms: ['sí'],
    );
    final content =
        ContentRepository(items: const [itemSi], questions: const [q]);
    final service = await ProgressService.load(_MemStore());
    final session = StudySession(
      entries: const [
        SessionEntry(
          question: q,
          reason: EntryReason.due,
          anchorItemId: 'adv_si',
          evaluatedItemIds: ['adv_si'],
          answerFormat: AnswerFormat.letterChoice,
        ),
      ],
      progressService: service,
    );
    ({String answer, AnswerCheckResult result})? submitted;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => LetterChoicePanel(
              question: q,
              session: session,
              content: content,
              autoAdvanceOnCorrect: false,
              onSubmitted: (ev) {
                submitted = ev;
                setState(() => session.checkWithResult(
                      ev.result,
                      allowSpecialCharOmission: false,
                    ));
              },
              onConfirm: () {},
              feedbackBuilder: (_) => [
                Text(
                  submitted!.result.exactMatch ? '厳密正解' : '厳密不正解',
                  key: const Key('lcVerdict'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));

    // 1文字目の4択を記録
    List<String> readOptions() => [
          for (var i = 0; i < 4; i++)
            tester
                .widget<Text>(find.descendant(
                  of: find.byKey(Key('letterOption_$i')),
                  matching: find.byType(Text),
                ))
                .data!,
        ];
    final firstOpts = readOptions();
    expect(firstOpts, contains('s'));

    // 1文字目を選択 → 確定前は正誤非表示
    await tester.tap(find.byKey(Key('letterOption_${firstOpts.indexOf('s')}')));
    await tester.pump();
    expect(find.byKey(const Key('lcVerdict')), findsNothing);
    expect(submitted, isNull);

    // 1文字戻すと選択肢は再生成されず同じまま
    await tester.tap(find.byKey(const Key('letterBackButton')));
    await tester.pump();
    expect(readOptions(), equals(firstOpts));

    // 's' を選び直し、2文字目でアクセントなしの 'i' を選ぶ → 厳密不正解になる
    await tester.tap(find.byKey(Key('letterOption_${firstOpts.indexOf('s')}')));
    await tester.pump();
    final secondOpts = readOptions();
    expect(secondOpts, contains('í'));
    expect(secondOpts, contains('i'));
    await tester.tap(find.byKey(Key('letterOption_${secondOpts.indexOf('i')}')));
    await tester.pump();
    expect(find.byKey(const Key('lcVerdict')), findsNothing);

    await tester.tap(find.byKey(const Key('letterSubmitButton')));
    await tester.pump();
    expect(submitted, isNotNull);
    expect(submitted!.answer, 'si');
    expect(submitted!.result.exactMatch, isFalse);
    expect(find.text('厳密不正解'), findsOneWidget);
  });

  // ダミー利用で未使用警告回避
  test('ContentRepository 型が正しく参照できる', () {
    expect(ContentRepository, isNotNull);
  });
}
