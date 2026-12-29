import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/backup/backup_file_service.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/screens/study_screen.dart';
import 'package:language_quest/speech/speech_services.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final content = ContentRepository(
    items: [
      item('quiero', forms: ['quiero']),
      item('agua', forms: ['agua']),
      item('leche', forms: ['leche']),
      item('hablo', level: 2), // Lv.2（プレイヤーLv.1では出題されない）
    ],
    questions: [
      question('q1', ['quiero', 'agua'], answer: 'Quiero agua.'),
      question('q2', ['leche'], answer: 'Leche.'),
      question('q3', ['hablo'], answer: 'Hablo.', level: 2),
    ],
  );

  Progress sentenceReadyProgress() {
    final t = DateTime.utc(2026, 1, 1, 12);
    return Progress(states: {
      'quiero': learnedState('quiero', stage: 4, nextReviewAt: t), // 段階5 (10分)
      'agua': learnedState('agua', stage: 4, nextReviewAt: t),
      'leche': learnedState('leche', stage: 4, nextReviewAt: t),
    });
  }

  Progress wordReviewReadyProgress() {
    final t = DateTime.utc(2026, 1, 1, 12);
    return Progress(states: {
      'quiero': learnedState('quiero', stage: 1, nextReviewAt: t), // 段階2 (30秒)
      'agua': learnedState('agua', stage: 1, nextReviewAt: t),
      'leche': learnedState('leche', stage: 1, nextReviewAt: t),
    });
  }

  Future<ProgressService> pumpApp(
    WidgetTester tester, {
    Progress initial = Progress.empty,
  }) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final service = await ProgressService.load(
      InMemoryProgressStore(initial),
      clock: FakeClock(DateTime.utc(2026, 1, 1, 12)).call,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      random: Random(1),
      speech: fakeSpeech(),
    ));
    return service;
  }

  Future<void> startRetention(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
  }

  Future<void> enterAndCheck(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('answerInput')), text);
    await tester.tap(find.text('解答を確認'));
    await tester.pump();
  }

  bool isQ1(WidgetTester tester) => find.text('問題文_q1').evaluate().isNotEmpty;

  testWidgets('ホーム画面に学習モード・定着モード・レベル・方式切替が表示され、EXPや単語数選択UIはない', (tester) async {
    await pumpApp(tester);
    expect(find.text('Language Quest'), findsOneWidget);
    expect(find.byKey(const Key('learnModeCard')), findsOneWidget);
    expect(find.byKey(const Key('retentionModeCard')), findsOneWidget);
    expect(find.text('新しい3単語を学習する'), findsOneWidget); // Lv.1 の残り3語
    expect(find.text('復習を開始する（0単語・0形態）'), findsOneWidget);
    expect(find.text('Lv.1'), findsOneWidget);
    expect(find.textContaining('EXP'), findsNothing);
    expect(find.text('経験値'), findsNothing);
    expect(find.textContaining('％'), findsNothing);
    expect(find.text('Lv.1の単語・文章を習得しよう'), findsOneWidget);
    expect(find.byKey(const Key('levelProgressPercent')), findsOneWidget);
    expect(find.textContaining('次のレベルまで'), findsOneWidget);
  });

  testWidgets('[1][2] 日本語の問題が表示され、確認前は正解文が見えない', (tester) async {
    await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);
    expect(find.text('問題 1'), findsOneWidget);
    expect(find.textContaining('問題文_'), findsOneWidget);
    expect(find.textContaining('文レベル'), findsOneWidget);
    expect(find.byKey(const Key('answerInput')), findsOneWidget);
    expect(find.byKey(const Key('answerText')), findsNothing);
    expect(find.text('Quiero agua.'), findsNothing);
    expect(find.text('Leche.'), findsNothing);
  });

  testWidgets('[3] 入力すると単語ごとの正誤・正解文・解説が表示される', (tester) async {
    await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);
    if (!isQ1(tester)) {
      await enterAndCheck(tester, 'leche');
      await tester.tap(find.text('確定して次へ'));
      await tester.pumpAndSettle();
    }
    await enterAndCheck(tester, 'Quiero leche');

    expect(find.byKey(const Key('answerText')), findsOneWidget);
    expect(find.text('間違いがあります'), findsOneWidget);
    final quiero = find.byKey(const Key('item_quiero'));
    final agua = find.byKey(const Key('item_agua'));
    await tester.ensureVisible(agua);
    await tester.pump();
    expect(
        find.descendant(of: quiero, matching: find.text('正解')), findsOneWidget);
    expect(
        find.descendant(of: agua, matching: find.text('不正解')), findsOneWidget);

    // タップで判定を修正できる
    await tester.tap(agua);
    await tester.pump();
    expect(
        find.descendant(of: agua, matching: find.text('正解')), findsOneWidget);

    // 解説は下にスクロールすると表示される
    await tester.scrollUntilVisible(
      find.byKey(const Key('explanationText')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('explanationText')), findsOneWidget);
  });

  testWidgets('[12] 最後まで解くと完了画面が表示され、ホームに反映される', (tester) async {
    final service = await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);

    for (var i = 0; i < 2; i++) {
      final text = isQ1(tester) ? 'quiero agua' : 'leche';
      await enterAndCheck(tester, text);
      expect(find.text('正解！'), findsOneWidget);
      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
    }

    expect(find.text('復習結果'), findsOneWidget);
    expect(find.text('全ての復習単語を終えました！'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('3 / 0 語'), findsOneWidget);
    expect(find.textContaining('EXP'), findsNothing);
    expect(service.progress.states.length, 3);

    await tester.tap(find.byKey(const Key('backToHomeButton')));
    await tester.pumpAndSettle();
    expect(find.text('Language Quest'), findsOneWidget);
  });

  testWidgets('学習データをリセットすると、確認後に初期状態へ戻る', (tester) async {
    final service = await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);
    final text = isQ1(tester) ? 'quiero agua' : 'leche';
    await enterAndCheck(tester, text);
    await tester.tap(find.textContaining('確定して'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(service.progress.states, isNotEmpty);

    await tester.ensureVisible(find.byKey(const Key('resetButton')));
    await tester.tap(find.byKey(const Key('resetButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();
    expect(service.progress.states, isNotEmpty);

    await tester.tap(find.byKey(const Key('resetButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmReset')));
    await tester.pumpAndSettle();
    expect(service.progress.states, isEmpty);
    expect(service.progress.sentenceRecords, isEmpty);
    expect(service.playerLevel, 1);
    expect(find.text('学習データをリセットしました'), findsOneWidget);
  });

  testWidgets('入力欄の Enter で解答を確認し、もう一度 Enter で次の問題へ進む', (tester) async {
    final service = await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);
    final text = isQ1(tester) ? 'quiero agua' : 'leche';
    await tester.enterText(find.byKey(const Key('answerInput')), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('正解！'), findsOneWidget);
    expect(find.text('問題 1'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('問題 2'), findsOneWidget);
    expect(find.byKey(const Key('answerText')), findsNothing);
    expect(service.progress.sentenceRecords.length, 1);
  });

  testWidgets('キーボードだけで入力・確認・確定・次問移動ができる', (tester) async {
    final service = await pumpApp(tester, initial: sentenceReadyProgress());
    await startRetention(tester);

    bool inputHasFocus() => tester
        .widget<TextField>(find.byKey(const Key('answerInput')))
        .focusNode!
        .hasFocus;

    expect(find.text('問題 1'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      expect(inputHasFocus(), isTrue, reason: '問題${i + 1}');
      final text = isQ1(tester) ? 'quiero agua' : 'leche';
      tester.testTextInput.enterText(text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('正解！'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    expect(find.text('復習結果'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Language Quest'), findsOneWidget);
    expect(service.progress.sentenceRecords.length, 2);
  });

  testWidgets('単語一覧で定着段階（1〜15・分類）が見られ、判定・結果画面で変化がわかる（習熟度%は非表示）',
      (tester) async {
    await pumpApp(tester, initial: wordReviewReadyProgress());

    await tester.tap(find.byKey(const Key('wordListButton')));
    await tester.pumpAndSettle();
    expect(find.text('単語一覧'), findsOneWidget);
    expect(find.text('未学習 1'), findsOneWidget); // hablo
    expect(find.text('短期(1〜4) 3'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('％'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await startRetention(tester);
    for (var i = 0; i < 3; i++) {
      if (find.text('意味_agua').evaluate().isNotEmpty) {
        await enterAndCheck(tester, 'zzz'); // agua を間違える
        expect(
          find.text('定着段階 段階2 → 段階1 / 15（15秒）　※15秒後に再出題'),
          findsOneWidget,
        );
      } else {
        final answer =
            find.text('意味_quiero').evaluate().isNotEmpty ? 'quiero' : 'leche';
        await enterAndCheck(tester, answer);
        expect(find.text('定着段階 段階2 → 段階3 / 15（1分）'), findsOneWidget);
      }
      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
    }

    expect(find.text('単語の定着段階の変化'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('change_agua')),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(
          of: find.byKey(const Key('change_agua')),
          matching: find.text('段階2 → 段階1 / 15（15秒）　※15秒後に再出題')),
      findsOneWidget,
    );

    // 単語一覧へ戻ると段階表示が反映されている
    await tester.tap(find.byKey(const Key('backToHomeButton')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('wordListButton')));
    await tester.tap(find.byKey(const Key('wordListButton')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('word_quiero')),
        matching: find.textContaining('定着段階：3 / 15（1分）'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('単語単体問題では AppBar に「単語 Lv.N」と表示される', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final wordContent = ContentRepository(
      items: [item('agua')],
      questions: [
        const Question(
          questionId: 'w_agua',
          promptJa: '水',
          answerEs: 'Agua.',
          explanationJa: 'agua = 水',
          targetItemIds: ['agua'],
          targetWordForms: {
            'agua': ['agua'],
          },
          sentenceLevel: 1,
          questionType: QuestionType.word,
        ),
      ],
    );
    final service = await ProgressService.load(
      InMemoryProgressStore(
        Progress(states: {'agua': readyForReviewState('agua')}),
      ),
      clock: FakeClock(DateTime.utc(2026, 1, 1, 12)).call,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: wordContent,
      progressService: service,
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await startRetention(tester);
    expect(find.text('単語 Lv.1'), findsOneWidget);
    expect(find.textContaining('文レベル'), findsNothing);
  });

  testWidgets('自動生成の単語問題では動詞・名詞に応じた案内文が表示される', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final now = DateTime.utc(2026, 1, 1, 12);
    const verb = LearningItem(
      itemId: 'verb_querer',
      type: 'verb',
      word: 'querer',
      meaningJa: '欲しい',
      forms: ['quiero', 'quieres', 'quiere', 'queremos', 'quieren', 'querer'],
    );
    const noun = LearningItem(
      itemId: 'noun_leche',
      type: 'noun',
      word: 'leche',
      meaningJa: '牛乳',
      forms: ['leche'],
      gender: NounGender.feminine,
      article: 'la',
    );
    final c1 = ContentRepository(
      items: [verb],
      questions: [
        question('q_verb', ['verb_querer'])
      ],
    );
    final s1 = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: StudySession(
              entries: [
                SessionEntry(
                  question: c1.wordQuestionsFor('verb_querer').single,
                  reason: EntryReason.firstReview,
                  anchorItemId: 'verb_querer',
                  evaluatedItemIds: const ['verb_querer'],
                ),
              ],
              progressService: s1,
            ),
            content: c1,
            random: Random(1),
          ),
        ),
      ),
    );
    expect(find.text('次の意味のスペイン語（動詞の原形）を入力してください。'), findsOneWidget);

    final c2 = ContentRepository(
      items: [noun],
      questions: [
        question('q_noun', ['noun_leche'])
      ],
    );
    final s2 = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: StudySession(
              entries: [
                SessionEntry(
                  question: c2.wordQuestionsFor('noun_leche').single,
                  reason: EntryReason.firstReview,
                  anchorItemId: 'noun_leche',
                  evaluatedItemIds: const ['noun_leche'],
                ),
              ],
              progressService: s2,
            ),
            content: c2,
            random: Random(1),
          ),
        ),
      ),
    );
    expect(find.text('次の意味のスペイン語を定冠詞つきで入力してください。'), findsOneWidget);
  });

  testWidgets('ホーム画面のバックアップ／復元ダイアログでデータ検証と復元ができる', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final now = DateTime.utc(2026, 1, 1, 12);
    final service = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      random: Random(1),
      speech: fakeSpeech(),
    ));

    await tester.ensureVisible(find.byKey(const Key('backupButton')));
    await tester.tap(find.byKey(const Key('backupButton')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('importBackupInput')),
      'invalid json',
    );
    await tester.tap(find.byKey(const Key('importBackupButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('importErrorText')), findsOneWidget);
    expect(find.textContaining('データの形式が正しくありません'), findsOneWidget);

    final valid = jsonEncode(
      Progress(
        unlockedLevel: 2,
        states: {
          'quiero': learnedState('quiero', stage: 9, nextReviewAt: now),
        },
      ).toJson(),
    );
    await tester.enterText(find.byKey(const Key('importBackupInput')), valid);
    await tester.tap(find.byKey(const Key('importBackupButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirmRestoreDialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirmRestoreButton')));
    await tester.pumpAndSettle();
    expect(find.text('学習データを復元しました'), findsOneWidget);
    expect(find.text('Lv.2'), findsOneWidget);
    expect(service.stateFor('quiero').reviewStage, 9);
  });

  testWidgets('JSONファイルでのエクスポートと確認ダイアログ経由のインポートができる', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final now = DateTime.utc(2026, 1, 1, 12);
    final fakeFile = _FakeBackupFileService();
    final service = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      random: Random(1),
      backupFileService: fakeFile,
      speech: fakeSpeech(),
    ));

    await tester.ensureVisible(find.byKey(const Key('backupButton')));
    await tester.tap(find.byKey(const Key('backupButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('exportBackupFileButton')));
    await tester.pumpAndSettle();
    expect(fakeFile.savedFileName, startsWith('language_quest_backup_'));
    expect(fakeFile.savedFileName, endsWith('.json'));
    final savedMap = jsonDecode(fakeFile.savedContent!) as Map<String, dynamic>;
    expect(savedMap['app'], 'language_quest');
    expect(savedMap['backupVersion'], 1);
    expect(savedMap['dataVersion'], 6);
    expect(find.text('バックアップファイルを保存しました'), findsOneWidget);

    final source = await ProgressService.load(
      InMemoryProgressStore(Progress(
        unlockedLevel: 2,
        states: {
          'agua': learnedState('agua', stage: 10, nextReviewAt: now),
        },
      )),
      clock: FakeClock(now).call,
    );
    fakeFile.pickedContent = source.exportJson();

    await tester.tap(find.byKey(const Key('importBackupFileButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirmRestoreDialog')), findsOneWidget);
    expect(find.text('学習済み単語数: 1 語'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('confirmRestoreDialog')),
        matching: find.text('キャンセル'),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.stateFor('agua').learned, isFalse);

    await tester.tap(find.byKey(const Key('importBackupFileButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmRestoreButton')));
    await tester.pumpAndSettle();
    expect(find.text('学習データを復元しました'), findsOneWidget);
    expect(service.stateFor('agua').reviewStage, 10);
    expect(service.playerLevel, 2);
  });

  testWidgets('復習待ちのホーム画面は期限到来で復習件数が自動更新される', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final clock = FakeClock(DateTime.utc(2026, 1, 1, 12));
    final single = sampleContent(1);
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'item_1': learnedState(
          'item_1',
          stage: 0,
          nextReviewAt: clock.now.add(const Duration(seconds: 15)),
        ),
      })),
      clock: clock.call,
      content: single,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: single,
      progressService: service,
      random: Random(1),
      speech: fakeSpeech(),
    ));

    expect(find.byKey(const Key('waitingMessage')), findsOneWidget);
    expect(find.text('復習を開始する（0単語・0形態）'), findsOneWidget);

    clock.advance(const Duration(seconds: 16));
    await tester.pump(const Duration(seconds: 16));

    expect(find.byKey(const Key('waitingMessage')), findsNothing);
    expect(find.text('復習を開始する（1単語・1形態）'), findsOneWidget);
  });

  testWidgets('問題表示直後に空欄で「解答を確認」ボタンを押すと即座に確認できる', (tester) async {
    await pumpApp(
      tester,
      initial: Progress(states: {'quiero': readyForReviewState('quiero')}),
    );
    await startRetention(tester);
    await tester.tap(find.text('解答を確認'));
    await tester.pump();
    expect(find.byKey(const Key('verdictText')), findsOneWidget);
    expect(find.text('間違いがあります'), findsOneWidget);
  });
}

class _FakeBackupFileService implements BackupFileService {
  String? savedFileName;
  String? savedContent;
  String? pickedContent;

  @override
  bool get isSupported => true;

  @override
  Future<bool> saveJsonFile({
    required String fileName,
    required String content,
  }) async {
    savedFileName = fileName;
    savedContent = content;
    return true;
  }

  @override
  Future<bool> saveTextFile({
    required String fileName,
    required String content,
    required String mimeType,
  }) =>
      saveJsonFile(fileName: fileName, content: content);

  @override
  Future<String?> pickJsonFile() async => pickedContent;
}
