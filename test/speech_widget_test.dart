import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/speech/speech_engine.dart';
import 'package:language_quest/speech/speech_services.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final content = ContentRepository(
    items: [
      item('quiero', forms: ['quiero']),
      item('agua', forms: ['agua']),
      item('leche', forms: ['leche']),
    ],
    questions: [
      question('q1', ['quiero', 'agua'], answer: 'Quiero agua.'),
      question('q2', ['leche'], answer: 'Leche.', accepted: ['La leche.']),
    ],
  );

  late FakeTtsEngine tts;
  late FakeRecognitionEngine mic;
  late SpeechServices speech;

  setUp(() {
    tts = FakeTtsEngine();
    mic = FakeRecognitionEngine();
    speech = fakeSpeech(tts: tts, recognition: mic);
  });

  Future<ProgressService> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 1, 1, 12);
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'quiero': learnedState('quiero', stage: 4, nextReviewAt: now),
        'agua': learnedState('agua', stage: 4, nextReviewAt: now),
        'leche': learnedState('leche', stage: 4, nextReviewAt: now),
      })),
      clock: FakeClock(now).call,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      random: Random(1),
      speech: speech,
    ));
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    return service;
  }

  bool isQ1() => find.text('問題文_q1').evaluate().isNotEmpty;

  String inputText(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('answerInput')))
      .controller!
      .text;

  Future<void> tapMicAndAccept(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('micButton')));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('micNoticeContinue')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('micNoticeContinue')));
      await tester.pumpAndSettle();
    }
  }

  group('読み上げ', () {
    testWidgets('正解例・単語のスピーカーで、スペイン語の文・単語だけを読み上げる', (tester) async {
      await pumpApp(tester);
      final q1 = isQ1();

      // 問題文（日本語）は読み上げない。確認前は正解例のスピーカーもない（答えが聞こえない）
      expect(find.byKey(const Key('speakPrompt')), findsNothing);
      expect(find.byTooltip('読み上げを停止'), findsNothing);
      expect(find.byKey(const Key('speakAnswer')), findsNothing);

      await tester.enterText(
          find.byKey(const Key('answerInput')), q1 ? 'quiero agua' : 'leche');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();

      // 正解例：スペイン語の文だけ（解説・日本語訳は読まない）
      await tester.tap(find.byKey(const Key('speakAnswer')));
      await tester.pump();
      expect(tts.spoken.last.text, q1 ? 'Quiero agua.' : 'Leche.');
      expect(tts.spoken.last.voice, esMX);

      // 単語：その単語だけ
      final word = q1 ? 'agua' : 'leche';
      await tester.ensureVisible(find.byKey(Key('speakWord_$word')));
      await tester.tap(find.byKey(Key('speakWord_$word')));
      await tester.pump();
      expect(tts.spoken.last.text, word);
      expect(
          tts.spoken.map((s) => s.text), everyElement(isNot(contains('解説'))));
      expect(
          tts.spoken.map((s) => s.text), everyElement(isNot(contains('意味'))));
      expect(tts.spoken.map((s) => s.voice), everyElement(esMX));
      expect(
          tts.spoken.map((s) => s.text), everyElement(isNot(contains('問題文'))));
    });

    testWidgets('読み上げ中はスピーカーが停止ボタンになり、押すと止まる', (tester) async {
      tts.autoFinish = false;
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('answerInput')), 'x');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('speakAnswer')));
      await tester.pump();
      expect(find.byTooltip('読み上げを停止'), findsOneWidget);

      await tester.tap(find.byKey(const Key('speakAnswer')));
      await tester.pump();
      expect(find.byTooltip('読み上げを停止'), findsNothing);
      expect(tts.spoken.length, 1);
    });

    testWidgets('スペイン語の音声がなければ、利用できないことを伝える', (tester) async {
      tts.voiceList = [enUS];
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('answerInput')), 'x');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('speakAnswer')));
      await tester.pumpAndSettle();
      expect(find.textContaining('スペイン語の音声が見つかりません'), findsOneWidget);
      expect(tts.spoken, isEmpty);
    });

    testWidgets('読み上げ非対応のブラウザでは、その旨を表示する', (tester) async {
      tts.supported = false;
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('answerInput')), 'x');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('speakAnswer')));
      await tester.pumpAndSettle();
      expect(find.text('この端末は音声の読み上げに対応していません'), findsOneWidget);
    });

    testWidgets('単語一覧でも単語ごとに読み上げられる（意味は読まない）', (tester) async {
      await pumpApp(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('speak_agua')));
      await tester.pump();
      expect(tts.spoken.single.text, 'agua');
    });

    testWidgets('単語一覧画面と結果画面を閉じると読み上げが止まる', (tester) async {
      tts.autoFinish = false;
      await pumpApp(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 単語一覧画面で読み上げ中に戻る
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('speak_agua')));
      await tester.pump();
      expect(speech.tts.isSpeaking, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(speech.tts.isSpeaking, isFalse);

      // 結果画面まで進み、読み上げ中に「ホームに戻る」を押す
      await tester.tap(find.byKey(const Key('startRetentionButton')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        final text = isQ1() ? 'quiero agua' : 'leche';
        await tester.enterText(find.byKey(const Key('answerInput')), text);
        await tester.tap(find.text('解答を確認'));
        await tester.pump();
        await tester.tap(find.textContaining('確定して'));
        await tester.pumpAndSettle();
      }
      expect(find.text('復習結果'), findsOneWidget);
      await tester.tap(find.byKey(const Key('speakChange_leche')));
      await tester.pump();
      expect(speech.tts.isSpeaking, isTrue);
      await tester.tap(find.byKey(const Key('backToHomeButton')));
      await tester.pumpAndSettle();
      expect(speech.tts.isSpeaking, isFalse);
    });
  });

  group('音声入力', () {
    testWidgets('初回は説明を出し、認識結果は入力欄に入るだけで採点はしない。確認後は手入力と同じ判定', (tester) async {
      final service = await pumpApp(tester);
      final q1 = isQ1();

      await tester.tap(find.byKey(const Key('micButton')));
      await tester.pumpAndSettle();
      expect(find.text('音声入力について'), findsOneWidget);
      expect(find.textContaining('インターネット'), findsOneWidget);
      expect(mic.permissionRequests, 0); // 説明の前には許可を求めない
      await tester.tap(find.byKey(const Key('micNoticeContinue')));
      await tester.pumpAndSettle();

      expect(mic.permissionRequests, 1);
      expect(mic.startedLangs, ['es-419']);
      expect(find.byKey(const Key('micStopButton')), findsOneWidget);
      expect(find.textContaining('録音中'), findsOneWidget);

      mic.emitResult('quiero', isFinal: false);
      await tester.pump();
      expect(find.textContaining('認識中… quiero'), findsOneWidget);

      mic.say(q1 ? 'Quiero agua' : 'Leche');
      await tester.pumpAndSettle();
      expect(inputText(tester), q1 ? 'Quiero agua' : 'Leche');
      expect(find.byKey(const Key('micButton')), findsOneWidget);
      expect(find.textContaining('確認・修正してから'), findsOneWidget);
      // まだ採点されていない（自動で確定しない）
      expect(find.byKey(const Key('verdictText')), findsNothing);
      expect(service.stateFor(q1 ? 'quiero' : 'leche').correctCount, 1);

      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(find.text('正解！'), findsOneWidget);
    });

    testWidgets('認識ミスは確認・修正してから採点でき、修正後の文で判定する', (tester) async {
      await pumpApp(tester);
      final q1 = isQ1();
      await tapMicAndAccept(tester);
      mic.say(q1 ? 'Quiero lecho' : 'Lecho'); // 認識ミス
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('answerInput')), q1 ? 'Quiero agua' : 'Leche');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(find.text('正解！'), findsOneWidget);
    });

    testWidgets('音声入力の誤りは手入力と同じく単語ごとに判定される', (tester) async {
      await pumpApp(tester);
      if (!isQ1()) {
        await tester.enterText(find.byKey(const Key('answerInput')), 'leche');
        await tester.tap(find.text('解答を確認'));
        await tester.pump();
        await tester.tap(find.textContaining('確定して'));
        await tester.pumpAndSettle();
      }
      await tapMicAndAccept(tester);
      mic.say('Quiero leche');
      await tester.pumpAndSettle();
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();

      // 手入力の 'Quiero leche' と同じ結果（[3] のテストと同じ判定）
      expect(find.text('間違いがあります'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('item_quiero')),
              matching: find.text('正解')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('item_agua')),
              matching: find.text('不正解')),
          findsOneWidget);
    });

    testWidgets('停止ボタンで録音を止められる。2回目は説明を出さない', (tester) async {
      await pumpApp(tester);
      await tapMicAndAccept(tester);
      await tester.tap(find.byKey(const Key('micStopButton')));
      await tester.pumpAndSettle();
      expect(mic.stopCount, 1);
      expect(find.textContaining('聞き取れませんでした'), findsOneWidget);
      expect(find.byKey(const Key('micButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('micButton')));
      await tester.pumpAndSettle();
      expect(find.text('音声入力について'), findsNothing);
      expect(mic.startedLangs.length, 2);
      await tester.tap(find.byKey(const Key('micStopButton')));
      await tester.pumpAndSettle();
    });

    testWidgets('マイクの許可が拒否されたら理由を表示し、キーボードで入力して採点できる', (tester) async {
      mic.permission = MicPermission.denied;
      await pumpApp(tester);
      final q1 = isQ1();
      await tapMicAndAccept(tester);
      expect(find.textContaining('マイクの使用が許可されていません'), findsOneWidget);
      expect(mic.startedLangs, isEmpty);

      await tester.enterText(
          find.byKey(const Key('answerInput')), q1 ? 'quiero agua' : 'leche');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(find.text('正解！'), findsOneWidget);
    });

    testWidgets('音声認識に非対応のブラウザでは案内を表示し、手入力で続けられる', (tester) async {
      mic.supported = false;
      await pumpApp(tester);
      final q1 = isQ1();
      expect(find.byTooltip('音声入力（この端末は非対応）'), findsOneWidget);
      await tester.tap(find.byKey(const Key('micButton')));
      await tester.pumpAndSettle();
      expect(find.text('音声入力について'), findsNothing);
      expect(find.textContaining('この端末は音声入力に対応していません'), findsOneWidget);

      await tester.enterText(
          find.byKey(const Key('answerInput')), q1 ? 'quiero agua' : 'leche');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(find.text('正解！'), findsOneWidget);
    });

    testWidgets('録音中に「解答を確認」を押すと録音を中止し、入力欄の内容で採点する', (tester) async {
      await pumpApp(tester);
      final q1 = isQ1();
      await tester.enterText(
          find.byKey(const Key('answerInput')), q1 ? 'quiero agua' : 'leche');
      await tapMicAndAccept(tester);
      expect(mic.isListening, isTrue);
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      expect(mic.abortCount, 1);
      expect(find.text('正解！'), findsOneWidget);
      // 確認後はマイクを使えない（入力欄は読み取り専用）
      final button =
          tester.widget<IconButton>(find.byKey(const Key('micButton')));
      expect(button.onPressed, isNull);
    });

    testWidgets('次の問題へ進むと入力欄と音声入力の表示がリセットされる', (tester) async {
      await pumpApp(tester);
      final q1 = isQ1();
      await tapMicAndAccept(tester);
      mic.say(q1 ? 'quiero agua' : 'leche');
      await tester.pumpAndSettle();
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
      expect(inputText(tester), isEmpty);
      expect(find.byKey(const Key('recognitionStatus')), findsNothing);
    });
  });
}
