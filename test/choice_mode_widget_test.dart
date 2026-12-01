import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/choice_question_builder.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/choice_question.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/study_settings.dart';
import 'package:language_quest/screens/study_screen.dart';
import 'package:language_quest/speech/speech_services.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  ContentRepository buildTestContent() {
    const items = [
      LearningItem(
        itemId: 'verb_querer',
        type: 'verb',
        word: 'querer',
        meaningJa: '欲しい',
        forms: ['querer', 'quiero', 'quieres', 'quiere'],
      ),
      LearningItem(
        itemId: 'verb_beber',
        type: 'verb',
        word: 'beber',
        meaningJa: '飲む',
        forms: ['beber', 'bebo', 'bebes', 'bebe'],
      ),
      LearningItem(
        itemId: 'verb_comer',
        type: 'verb',
        word: 'comer',
        meaningJa: '食べる',
        forms: ['comer', 'como', 'comes', 'come'],
      ),
      LearningItem(
        itemId: 'verb_vivir',
        type: 'verb',
        word: 'vivir',
        meaningJa: '住む',
        forms: ['vivir', 'vivo', 'vives', 'vive'],
      ),
      LearningItem(
        itemId: 'noun_agua',
        type: 'noun',
        word: 'agua',
        meaningJa: '水',
        forms: ['agua'],
        gender: NounGender.feminine,
        article: 'el',
      ),
      LearningItem(
        itemId: 'noun_casa',
        type: 'noun',
        word: 'casa',
        meaningJa: '家',
        forms: ['casa'],
        gender: NounGender.feminine,
        article: 'la',
      ),
      LearningItem(
        itemId: 'noun_pan',
        type: 'noun',
        word: 'pan',
        meaningJa: 'パン',
        forms: ['pan'],
        gender: NounGender.masculine,
        article: 'el',
      ),
      LearningItem(
        itemId: 'noun_cafe',
        type: 'noun',
        word: 'café',
        meaningJa: 'コーヒー',
        forms: ['café'],
        gender: NounGender.masculine,
        article: 'el',
      ),
    ];

    const longSentence = Question(
      questionId: 'q_long',
      promptJa: 'マリアは家で水を飲みます。',
      answerEs: 'María bebe agua en la casa.',
      explanationJa: 'María は固有名詞のまま固定されます',
      targetItemIds: ['verb_beber', 'noun_agua', 'noun_casa'],
      targetWordForms: {
        'verb_beber': ['bebe'],
        'noun_agua': ['agua'],
        'noun_casa': ['casa'],
      },
      sentenceLevel: 1,
    );

    return ContentRepository(
      items: items,
      questions: [longSentence],
    );
  }

  void usePortraitPhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpAppWithMode(
    WidgetTester tester, {
    required ContentRepository content,
    required StudySettingsService settingsService,
    Progress initialProgress = Progress.empty,
  }) async {
    usePortraitPhoneViewport(tester);
    final progressService = await ProgressService.load(
      InMemoryProgressStore(initialProgress),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: progressService,
      settingsService: settingsService,
      random: Random(1),
      speech: fakeSpeech(),
    ));
  }

  testWidgets('[25][26] モバイルでは選択式が初期値になり、定着モードでキーボードが開かず設定が保持される',
      (tester) async {
    final content = buildTestContent();
    final store = InMemoryStudySettingsStore();
    final mobileSettings =
        await StudySettingsService.load(store, isMobile: true);
    final t = DateTime.utc(2026, 2, 1, 12);

    await pumpAppWithMode(
      tester,
      content: content,
      settingsService: mobileSettings,
      initialProgress: Progress(states: {
        'noun_agua': learnedState('noun_agua', stage: 0, nextReviewAt: t),
      }),
    );
    expect(find.byKey(const Key('autoAdvanceSwitch')), findsOneWidget);

    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();

    // 選択式で開始し、キーボードを開く TextField / EditableText が存在しない
    expect(find.byKey(const Key('answerInput')), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);

    // 選択肢ボタンのタップ高さが 48dp 以上あること
    final btnSize = tester.getSize(find.byKey(const Key('choiceOption_0')));
    expect(btnSize.height, greaterThanOrEqualTo(48));
  });

  testWidgets('[25] ホーム画面での選択モード変更と自動進行設定が保存される', (tester) async {
    final content = buildTestContent();
    final store = InMemoryStudySettingsStore();
    // デスクトップ初期状態（入力式）
    final settings = await StudySettingsService.load(store, isMobile: false);

    await pumpAppWithMode(
      tester,
      content: content,
      settingsService: settings,
    );
    expect(settings.mode, StudyMode.typing);
    expect(find.byKey(const Key('autoAdvanceSwitch')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('modeChoice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('modeChoice')));
    await tester.pumpAndSettle();
    expect(settings.mode, StudyMode.choice);
    expect(find.byKey(const Key('autoAdvanceSwitch')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('autoAdvanceSwitch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('autoAdvanceSwitch')));
    await tester.pumpAndSettle();
    expect(settings.autoAdvanceOnCorrect, isTrue);

    final reloaded = await StudySettingsService.load(store, isMobile: false);
    expect(reloaded.mode, StudyMode.choice);
    expect(reloaded.autoAdvanceOnCorrect, isTrue);
  });

  testWidgets('[28] 単一単語問題：タップ即採点・単語別判定修正・確定して結果画面遷移', (tester) async {
    final content = buildTestContent();
    final wordQ =
        WordQuestionGenerator.generate(content.itemById('verb_querer')!);
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: wordQ,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );
    final settings = StudySettingsService.inMemory(isMobile: true);

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: settings,
            random: Random(2),
          ),
        ),
      ),
    );

    // 4択のうち正解（Querer）以外をあえて選ぶ
    final optionFinders = [
      for (var i = 0; i < 4; i++) find.byKey(Key('choiceOption_$i')),
    ];
    for (final f in optionFinders) {
      expect(f, findsOneWidget);
    }
    Finder? wrongFinder;
    for (final f in optionFinders) {
      final textWidget = tester.widget<Text>(find.descendant(
        of: f,
        matching: find.byType(Text),
      ));
      if (textWidget.data != 'Querer') {
        wrongFinder = f;
        break;
      }
    }
    await tester.tap(wrongFinder!);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('verdictText')), findsOneWidget);
    expect(find.text('間違いがあります'), findsOneWidget);
    expect(find.byKey(const Key('answerText')), findsOneWidget);

    // 単語ごとの判定修正が動作する
    await tester.tap(find.byKey(const Key('item_verb_querer')));
    await tester.pump();
    expect(session.judgments['verb_querer'], isTrue);

    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();
    expect(session.isFinished, isTrue);
  });

  testWidgets('[29][27] 文章問題：固有名詞固定・左から選択・1つ戻る・途中修正しても他選択維持・一括採点（狭小縦画面）',
      (tester) async {
    final content = buildTestContent();
    final sentenceQ = content.questions.first;
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_beber',
          evaluatedItemIds: const ['verb_beber', 'noun_agua', 'noun_casa'],
          question: sentenceQ,
          reason: EntryReason.due,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );
    final settings = StudySettingsService.inMemory(isMobile: true);

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: settings,
            random: Random(3),
          ),
        ),
      ),
    );

    // 固有名詞 María は固定スロット (index 0)
    expect(find.byKey(const Key('choiceSlotFixed_0')), findsOneWidget);
    expect(find.byKey(const Key('choiceSlotChip_1')), findsOneWidget);

    Future<void> tapOptionText(String targetText) async {
      final f = find.descendant(
        of: find.byType(OutlinedButton),
        matching: find.text(targetText),
      );
      expect(f, findsWidgets, reason: '選択肢 "$targetText" が見つかりません');
      await tester.tap(f.first);
      await tester.pump();
    }

    // 最初は slot 1 ('bebe') を避けて別の誤答選択肢を動的に選んでみる
    String? wrongFirst;
    for (var i = 0; i < 4; i++) {
      final f = find.byKey(Key('choiceOption_$i'));
      if (f.evaluate().isEmpty) continue;
      final t = tester
          .widget<Text>(find.descendant(of: f, matching: find.byType(Text)))
          .data;
      if (t != null && t != 'bebe') {
        wrongFirst = t;
        break;
      }
    }
    expect(wrongFirst, isNotNull);
    await tapOptionText(wrongFirst!);
    // 次は slot 2 ('agua') を選ぶ
    await tapOptionText('agua');
    // 今 slot 3 ('en') がアクティブ。「1つ戻る」で slot 2 をやり直す
    await tester.tap(find.byKey(const Key('choiceBackButton')));
    await tester.pump();
    expect(find.textContaining('2/5'), findsOneWidget);
    await tapOptionText('agua');

    // slot 3 ('en'), slot 4 ('la'), slot 5 ('casa') を選択して全埋め
    await tapOptionText('en');
    await tapOptionText('la');
    await tapOptionText('casa');

    // 途中位置 slot 1 をタップして 'bebe' に修正。他の選択(agua, en, la, casa)は維持される！
    await tester.tap(find.byKey(const Key('choiceSlotChip_1')));
    await tester.pump();
    await tapOptionText('bebe');

    // 2〜5番目のチップがそのまま残っていることを確認
    expect(
      tester
          .widget<Text>(find.descendant(
            of: find.byKey(const Key('choiceSlotChip_2')),
            matching: find.byType(Text),
          ))
          .data,
      'agua',
    );
    expect(
      tester
          .widget<Text>(find.descendant(
            of: find.byKey(const Key('choiceSlotChip_5')),
            matching: find.byType(Text),
          ))
          .data,
      'casa.',
    );

    // 「回答する」で一括採点 → 全問正解！
    await tester.tap(find.byKey(const Key('choiceSubmitButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('verdictText')), findsOneWidget);
    expect(find.text('正解！'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('[27] 長い日本語訳の西→日選択問題では1列レイアウトになりオーバーフローしない', (tester) async {
    const longItem = LearningItem(
      itemId: 'greet_long',
      type: 'greeting',
      word: 'encantado',
      meaningJa: 'はじめまして、お会いできてとても嬉しいです',
      forms: ['encantado'],
    );
    const other1 = LearningItem(
      itemId: 'greet_1',
      type: 'greeting',
      word: 'hola',
      meaningJa: 'こんにちは、調子はいかがですか',
      forms: ['hola'],
    );
    const other2 = LearningItem(
      itemId: 'greet_2',
      type: 'greeting',
      word: 'gracias',
      meaningJa: '本当にどうもありがとうございます',
      forms: ['gracias'],
    );
    const other3 = LearningItem(
      itemId: 'greet_3',
      type: 'greeting',
      word: 'adiós',
      meaningJa: 'さようなら、また今度会いましょう',
      forms: ['adiós'],
    );
    final content = ContentRepository(
      items: const [longItem, other1, other2, other3],
      questions: const [],
    );
    final wq = WordQuestionGenerator.generate(longItem);
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'greet_long',
          evaluatedItemIds: const ['greet_long'],
          question: wq,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: progressService,
    );
    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: StudySettingsService.inMemory(isMobile: true),
            choiceDirection: ChoiceDirection.esToJa,
            random: Random(1),
          ),
        ),
      ),
    );

    final y0 = tester.getTopLeft(find.byKey(const Key('choiceOption_0'))).dy;
    final y1 = tester.getTopLeft(find.byKey(const Key('choiceOption_1'))).dy;
    // 14文字以上あるため 2列ではなく 1列縦並びになっていること
    expect(y1, greaterThan(y0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('[30] 自動進行ONで全問正解後に自動進行し、ユーザー操作でキャンセルされる', (tester) async {
    final content = buildTestContent();
    final q1 = WordQuestionGenerator.generate(content.itemById('verb_querer')!);
    final q2 = WordQuestionGenerator.generate(content.itemById('verb_comer')!);
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: q1,
          reason: EntryReason.newItem,
        ),
        SessionEntry(
          anchorItemId: 'verb_comer',
          evaluatedItemIds: const ['verb_comer'],
          question: q2,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );
    final settings = StudySettingsService.inMemory(
      isMobile: true,
      initial: const StudySettings(
        preferredMode: StudyMode.choice,
        autoAdvanceOnCorrect: true,
      ),
    );

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: settings,
            random: Random(1),
          ),
        ),
      ),
    );

    // 第1問に正解するとバナーが出、一定時間経過後に第2問へ自動進行する
    await tester.tap(find.text('Querer'));
    await tester.pump();
    expect(find.byKey(const Key('autoAdvanceBanner')), findsOneWidget);
    expect(session.currentIndex, 0);

    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    expect(session.currentIndex, 1);

    // 第2問に正解後、自動進行前に画面操作（解説やボタン等へのポインタ操作）をすると自動進行が止まる
    await tester.tap(find.text('Comer'));
    await tester.pump();
    expect(find.byKey(const Key('autoAdvanceBanner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('verdictText')));
    await tester.pump();
    expect(find.byKey(const Key('autoAdvanceBanner')), findsNothing);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(session.isFinished, isFalse);
  });

  testWidgets('[31] 学習途中で選択式⇔入力式を切り替えるとき確認ダイアログと次問切替／破棄切替が動作する',
      (tester) async {
    final content = buildTestContent();
    final q1 = WordQuestionGenerator.generate(content.itemById('verb_beber')!);
    final q2 = WordQuestionGenerator.generate(content.itemById('verb_querer')!);
    final qSentence = content.questions.first;
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_beber',
          evaluatedItemIds: const ['verb_beber', 'noun_agua', 'noun_casa'],
          question: qSentence,
          reason: EntryReason.newItem,
        ),
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: q2,
          reason: EntryReason.newItem,
        ),
        SessionEntry(
          anchorItemId: 'verb_comer',
          evaluatedItemIds: const ['verb_comer'],
          question: q1,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );
    final settings = StudySettingsService.inMemory(isMobile: true);

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: settings,
            random: Random(1),
          ),
        ),
      ),
    );

    // 1つ選んで回答途中の状態にしてから切替ボタンを押す → ダイアログ表示
    await tester.tap(find.byKey(const Key('choiceOption_0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('studyModeToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('modeSwitchConfirmDialog')), findsOneWidget);

    // 「次の問題から切替」を選択すると、上部にバナーが表示され現問題は選択式のまま維持される
    await tester.tap(find.byKey(const Key('modeSwitchNextButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pendingModeBanner')), findsOneWidget);
    expect(find.byKey(const Key('answerInput')), findsNothing);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);
    expect(settings.mode, StudyMode.typing);

    // 現問題を埋め切って確定すると、第2問目から入力式に切り替わる
    Future<void> tapOption(String text) async {
      await tester.tap(find
          .descendant(
            of: find.byType(OutlinedButton),
            matching: find.text(text),
          )
          .first);
      await tester.pump();
    }

    await tapOption('agua');
    await tapOption('en');
    await tapOption('la');
    await tapOption('casa');
    await tester.tap(find.byKey(const Key('choiceSubmitButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();
    expect(session.currentIndex, 1);
    expect(find.byKey(const Key('answerInput')), findsOneWidget);

    // 第2問（入力式）に途中入力してから切替 → 確認ダイアログで「破棄して今すぐ切替」で選択式に戻る
    await tester.enterText(find.byKey(const Key('answerInput')), 'que');
    await tester.pump();
    await tester.tap(find.byKey(const Key('studyModeToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('modeSwitchConfirmDialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('modeSwitchDiscardButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('answerInput')), findsNothing);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);

    // 第2問を解いた後の第3問はそのまま選択式で、今すぐ切替で破棄すれば入力式に戻る
    await tester.tap(find.byKey(const Key('choiceOption_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();
    expect(session.currentIndex, 2);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);
  });

  testWidgets('[27] 実データの最大長11語例文をスマホ縦幅390x844で組み立ててもオーバーフローしない',
      (tester) async {
    final content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
    final longestQ = content.questions.reduce(
      (a, b) =>
          a.answerEs.split(' ').length >= b.answerEs.split(' ').length ? a : b,
    );
    final progressService = await ProgressService.load(
      InMemoryProgressStore(const Progress(states: {}, unlockedLevel: 3)),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: longestQ.targetItemIds.first,
          evaluatedItemIds: longestQ.targetItemIds,
          question: longestQ,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: StudySettingsService.inMemory(isMobile: true),
            random: Random(1),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('choiceConstructionArea')), findsOneWidget);
    expect(find.byKey(const Key('choiceOption_0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('[30] 定着モードの同じ問題再出題・モード切替やり直しで正解ボタン位置が直前と重複しない', (tester) async {
    final content = buildTestContent();
    final quererQ =
        WordQuestionGenerator.generate(content.itemById('verb_querer')!);
    final beberQ =
        WordQuestionGenerator.generate(content.itemById('verb_beber')!);
    final progressService = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(DateTime.utc(2026, 2, 1, 12)).call,
      content: content,
    );
    final history = ChoicePositionHistory();
    final settings = StudySettingsService.inMemory(isMobile: true);
    final session1 = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: quererQ,
          reason: EntryReason.due,
        ),
        SessionEntry(
          anchorItemId: 'verb_beber',
          evaluatedItemIds: const ['verb_beber'],
          question: beberQ,
          reason: EntryReason.due,
        ),
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: quererQ,
          reason: EntryReason.immediate,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );

    int findCorrectIndex(String expectedText) {
      for (var i = 0; i < 4; i++) {
        final text = tester
            .widget<Text>(find.descendant(
              of: find.byKey(Key('choiceOption_$i')),
              matching: find.byType(Text),
            ))
            .data;
        if (text == expectedText) {
          return i;
        }
      }
      fail('正解テキスト "$expectedText" が見つかりません');
    }

    usePortraitPhoneViewport(tester);
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: StudyScreen(
            session: session1,
            content: content,
            settingsService: settings,
            random: Random(5),
            choicePositionHistory: history,
          ),
        ),
      ),
    );

    // 1問目: verb_querer（Querer）の位置を確認して解答確定
    final quererPos1 = findCorrectIndex('Querer');
    await tester.tap(find.byKey(Key('choiceOption_$quererPos1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();

    // 2問目: verb_beber（Beber）→ 入力式へ切替 → 選択式へ戻すとキャッシュ破棄で位置が変わる
    final beberPosBefore = findCorrectIndex('Beber');
    await tester.tap(find.byKey(const Key('studyModeToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('answerInput')), findsOneWidget);
    await tester.tap(find.byKey(const Key('studyModeToggle')));
    await tester.pumpAndSettle();
    final beberPosAfter = findCorrectIndex('Beber');
    expect(beberPosAfter, isNot(beberPosBefore));

    await tester.tap(find.byKey(Key('choiceOption_$beberPosAfter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();

    // 3問目: 同一セッション内で再び verb_querer が出題 → 1回目と異なる位置になる
    final quererPos2 = findCorrectIndex('Querer');
    expect(quererPos2, isNot(quererPos1));

    await tester.tap(find.byKey(Key('choiceOption_$quererPos2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choiceConfirmButton')));
    await tester.pumpAndSettle();
    expect(session1.isFinished, isTrue);

    // 別セッションで同じ history を渡して再度 verb_querer を出題 → さらに直前（pos2）を避ける
    final session2 = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'verb_querer',
          evaluatedItemIds: const ['verb_querer'],
          question: quererQ,
          reason: EntryReason.due,
        ),
      ],
      progressService: progressService,
      nouns: content.nouns,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          key: const ValueKey('session2App'),
          home: StudyScreen(
            session: session2,
            content: content,
            settingsService: settings,
            random: Random(6),
            choicePositionHistory: history,
          ),
        ),
      ),
    );
    final quererPos3 = findCorrectIndex('Querer');
    expect(quererPos3, isNot(quererPos2));
  });
}
