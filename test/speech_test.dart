import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/speech/recognition_controller.dart';
import 'package:language_quest/speech/speech_config.dart';
import 'package:language_quest/speech/speech_engine.dart';
import 'package:language_quest/speech/tts_controller.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  group('スペイン語の音声の選択', () {
    const config = SpeechConfig();

    test('中南米（es-MX）を優先し、一覧の先頭が es-ES でもスペインの音声は選ばない', () {
      expect(pickVoice([enUS, esES, esMX], config.spanishVoiceLocales), esMX);
    });

    test('優先する地域がなければ、ほかの es 系の音声を使う', () {
      const ar = SpeechVoice(id: 'ar', name: 'Argentina', lang: 'es-AR');
      expect(pickVoice([enUS, ar], config.spanishVoiceLocales), ar);
    });

    test('es_ES のような表記や大文字・小文字の違いも扱える', () {
      const v = SpeechVoice(id: 'x', name: 'x', lang: 'ES_es');
      expect(pickVoice([enUS, v], config.spanishVoiceLocales), v);
    });

    test('スペイン語の音声がなければ null（利用できない）', () {
      expect(pickVoice([enUS, jaJP], config.spanishVoiceLocales), isNull);
      expect(pickVoice(const [], config.spanishVoiceLocales), isNull);
    });

    test('設定で地域を変えられる（メキシコ優先）', () {
      const mx = SpeechConfig(spanishVoiceLocales: ['es-MX', 'es']);
      expect(pickVoice([esES, esMX], mx.spanishVoiceLocales), esMX);
    });
  });

  group('読み上げ', () {
    late FakeTtsEngine engine;
    late FakeClock clock;
    late TtsController tts;

    setUp(() {
      engine = FakeTtsEngine(autoFinish: false);
      clock = FakeClock(DateTime.utc(2026, 1, 1));
      tts = TtsController(engine, clock: clock.call);
    });

    Future<void> flush() => Future<void>.delayed(Duration.zero);

    test('スペイン語の文だけを中南米（es-MX）の音声で読み上げ、終わると状態が戻る', () async {
      final future = tts.toggle('Quiero agua.');
      await flush();
      expect(engine.spoken.single.text, 'Quiero agua.');
      expect(engine.spoken.single.voice, esMX);
      expect(engine.spoken.single.rate, const SpeechConfig().spanishRate);
      expect(tts.speakingKey, TtsController.keyFor('Quiero agua.'));
      engine.finish();
      expect(await future, TtsOutcome.finished);
      expect(tts.isSpeaking, isFalse);
    });

    test('読み上げ中に同じボタンを押すと停止し、二重に読まない', () async {
      final first = tts.toggle('leche');
      await flush();
      clock.advance(const Duration(seconds: 1));
      expect(await tts.toggle('leche'), TtsOutcome.stopped);
      expect(await first, TtsOutcome.stopped);
      expect(engine.spoken.length, 1);
      expect(tts.isSpeaking, isFalse);
    });

    test('読み上げ中に別のボタンを押すと、前の音声を止めてから次を読む（重ならない）', () async {
      final first = tts.toggle('agua');
      await flush();
      clock.advance(const Duration(seconds: 1));
      final second = tts.toggle('leche');
      await flush();
      expect(await first, TtsOutcome.stopped);
      expect(engine.spoken.map((s) => s.text), ['agua', 'leche']);
      expect(engine.activeCount, 1);
      expect(tts.speakingKey, TtsController.keyFor('leche'));
      engine.finish();
      expect(await second, TtsOutcome.finished);
    });

    test('短時間の連打は無視する', () async {
      final first = tts.toggle('agua');
      await flush();
      clock.advance(const Duration(milliseconds: 100));
      expect(await tts.toggle('agua'), TtsOutcome.ignored);
      expect(await tts.toggle('leche'), TtsOutcome.ignored);
      expect(engine.spoken.length, 1);
      expect(tts.isSpeaking, isTrue);
      engine.finish();
      expect(await first, TtsOutcome.finished);
    });

    test('停止すると読み上げ中の音声が止まる', () async {
      final first = tts.toggle('agua');
      await flush();
      tts.stop();
      expect(await first, TtsOutcome.stopped);
      expect(tts.isSpeaking, isFalse);
      expect(engine.cancelCount, greaterThanOrEqualTo(2));
    });

    test('日本語の音声しかない端末では、日本語の音声でスペイン語を読まない', () async {
      engine.voiceList = [jaJP];
      expect(await tts.toggle('agua'), TtsOutcome.noVoice);
      expect(engine.spoken, isEmpty);
    });

    test('スペイン語の音声がなければ noVoice（読み上げない）', () async {
      engine.voiceList = [enUS, jaJP];
      expect(await tts.toggle('agua'), TtsOutcome.noVoice);
      expect(engine.spoken, isEmpty);
    });

    test('読み上げに対応していないブラウザでは unsupported', () async {
      engine.supported = false;
      expect(await tts.toggle('agua'), TtsOutcome.unsupported);
      expect(engine.spoken, isEmpty);
    });

    test('読み上げに失敗したら failed になり、状態が戻る', () async {
      engine.failNext = true;
      expect(await tts.toggle('agua'), TtsOutcome.failed);
      expect(tts.isSpeaking, isFalse);
    });
  });

  group('音声入力', () {
    late FakeRecognitionEngine engine;
    late RecognitionController rec;
    late List<String> received;

    setUp(() {
      engine = FakeRecognitionEngine();
      rec = RecognitionController(engine);
      received = [];
    });

    Future<void> start() => rec.start(received.add);

    test('マイクの許可を確認してから es-419（中南米）で録音を始める', () async {
      final future = start();
      expect(rec.status, RecognitionStatus.requestingPermission);
      await future;
      expect(engine.permissionRequests, 1);
      expect(engine.startedLangs, ['es-419']);
      expect(rec.activeLocale, 'es-419');
      expect(rec.status, RecognitionStatus.listening);
      expect(rec.isActive, isTrue);
    });

    test('認識途中は表示だけ、確定すると入力欄用に1回だけ渡す（採点はしない）', () async {
      await start();
      engine.emitResult('quiero', isFinal: false);
      expect(rec.message, contains('quiero'));
      expect(received, isEmpty);
      engine.say('Quiero agua');
      expect(received, ['Quiero agua']);
      expect(rec.status, RecognitionStatus.done);
      expect(rec.message, contains('確認・修正'));
      expect(rec.isActive, isFalse);
    });

    test('録音中にもう一度押しても二重に録音しない', () async {
      await start();
      await start();
      expect(engine.startedLangs.length, 1);
    });

    test('停止ボタンで録音をやめ、それまでの音声を認識する', () async {
      await start();
      engine.textOnStop = 'leche';
      rec.stop();
      expect(engine.stopCount, 1);
      expect(received, ['leche']);
      expect(rec.status, RecognitionStatus.done);
    });

    test('何も聞き取れずに終わったら noSpeech', () async {
      await start();
      rec.stop();
      expect(received, isEmpty);
      expect(rec.status, RecognitionStatus.noSpeech);
      expect(rec.isError, isTrue);
    });

    test('マイクの使用を拒否されたら permissionDenied（録音しない）', () async {
      engine.permission = MicPermission.denied;
      await start();
      expect(rec.status, RecognitionStatus.permissionDenied);
      expect(engine.startedLangs, isEmpty);
      expect(rec.message, contains('許可'));
      expect(rec.message, contains('キーボード'));
    });

    test('認識開始後にブラウザが拒否した場合（not-allowed）も permissionDenied', () async {
      engine.permission = MicPermission.unknown;
      await start();
      engine.emitError('not-allowed');
      engine.emitEnd();
      expect(rec.status, RecognitionStatus.permissionDenied);
      expect(received, isEmpty);
    });

    test('マイクがない場合は noMicrophone', () async {
      engine.permission = MicPermission.noMicrophone;
      await start();
      expect(rec.status, RecognitionStatus.noMicrophone);
    });

    test('音声認識に対応していないブラウザでは unsupported（手入力に切り替える案内）', () async {
      engine.supported = false;
      await start();
      expect(rec.status, RecognitionStatus.unsupported);
      expect(engine.permissionRequests, 0);
      expect(rec.message, contains('キーボードで入力'));
    });

    test('エラーの種類ごとに状態と説明を表示する', () async {
      const cases = {
        'no-speech': RecognitionStatus.noSpeech,
        'network': RecognitionStatus.network,
        'audio-capture': RecognitionStatus.noMicrophone,
        'service-not-allowed': RecognitionStatus.unsupported,
        // language-not-supported は次の言語で再試行する。
        // すべて非対応の場合は「中南米優先の音声選択とフォールバック」で確認する。
        'some-unknown-error': RecognitionStatus.failed,
      };
      for (final MapEntry(key: code, value: status) in cases.entries) {
        await start();
        engine.emitError(code);
        engine.emitEnd();
        expect(rec.status, status, reason: code);
        expect(rec.message, isNotNull, reason: code);
      }
      expect(received, isEmpty);
    });

    test('ネットワークエラーではインターネット接続が必要なことを伝える', () async {
      await start();
      engine.emitError('network');
      expect(rec.message, contains('インターネット接続'));
    });

    test('一定時間たつと自動で録音を止める（止め忘れ防止）', () async {
      rec = RecognitionController(
        engine,
        config:
            const SpeechConfig(maxListenDuration: Duration(milliseconds: 20)),
      );
      await start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(engine.stopCount, 1);
      expect(rec.isActive, isFalse);
    });

    test('中止すると、後から届いた結果は入力欄に入れない', () async {
      await start();
      rec.cancel();
      expect(engine.abortCount, 1);
      engine.emitResult('agua');
      expect(received, isEmpty);
      expect(rec.status, RecognitionStatus.idle);
    });

    test('Web と非 Web（端末）で案内・エラー文言が切り替わる', () async {
      final webEngine = FakeRecognitionEngine();
      final web = RecognitionController(webEngine, isWeb: true);
      final webFuture = web.start((_) {});
      expect(web.message, contains('ブラウザの表示'));
      await webFuture;
      webEngine.emitError('not-allowed');
      webEngine.emitEnd();
      expect(web.message, contains('ブラウザのアドレスバー'));

      final webLang = RecognitionController(
        FakeRecognitionEngine()
          ..unsupportedLangs = {'es-419', 'es-MX', 'es-US', 'es-ES'},
        isWeb: true,
      );
      await webLang.start((_) {});
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(webLang.message, contains('このブラウザはスペイン語'));

      final webUnsupported = RecognitionController(
          FakeRecognitionEngine(supported: false),
          isWeb: true);
      await webUnsupported.start((_) {});
      expect(webUnsupported.message, contains('このブラウザは音声入力に対応していません'));

      final nativeEngine = FakeRecognitionEngine();
      final native = RecognitionController(nativeEngine, isWeb: false);
      final nativeFuture = native.start((_) {});
      expect(native.message, contains('画面の表示'));
      await nativeFuture;
      nativeEngine.emitError('not-allowed');
      nativeEngine.emitEnd();
      expect(native.message, contains('端末のアプリ設定'));

      final nativeLang = RecognitionController(
        FakeRecognitionEngine()
          ..unsupportedLangs = {'es-419', 'es-MX', 'es-US', 'es-ES'},
        isWeb: false,
      );
      await nativeLang.start((_) {});
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(nativeLang.message, contains('この端末はスペイン語'));

      final nativeUnsupported = RecognitionController(
          FakeRecognitionEngine(supported: false),
          isWeb: false);
      await nativeUnsupported.start((_) {});
      expect(nativeUnsupported.message, contains('この端末は音声入力に対応していません'));
    });
  });

  group('中南米優先の音声選択とフォールバック', () {
    const config = SpeechConfig();
    SpeechVoice? pick(List<SpeechVoice> voices) =>
        pickVoice(voices, config.spanishVoiceLocales);

    test('優先順の初期値は es-419 から始まり、スペイン（es-ES）は含めない', () {
      expect(config.spanishVoiceLocales.first, 'es-419');
      expect(config.spanishVoiceLocales, isNot(contains('es-ES')));
      expect(config.recognitionLocales.first, 'es-419');
    });

    test('es-419 があれば es-419', () {
      expect(pick([esES, esMX, es419]), es419);
    });

    test('es-419 がなければ es-MX（次は es-US）', () {
      expect(pick([esES, esUS, esMX]), esMX);
      expect(pick([esES, esUS]), esUS);
    });

    test('優先リストにない中南米の国（es-CL）でも、es-ES より先に選ぶ', () {
      expect(pick([esES, enUS, esCL]), esCL);
    });

    test('同じ地域なら端末内の音声を優先する', () {
      expect(pick([esES, esMX, esMXLocal]), esMXLocal);
    });

    test('中南米の音声がなければ es-ES、それもなければ地域なしの es', () {
      expect(pick([enUS, esES]), esES);
      expect(pick([enUS, esPlain]), esPlain);
    });

    test('スペイン語の音声がなければ null', () {
      expect(pick([enUS, jaJP]), isNull);
    });

    test('実際の読み上げで使われた音声も、フォールバック先の es-MX になっている', () async {
      final engine = FakeTtsEngine(voiceList: [jaJP, esES, esMX]);
      final tts = TtsController(engine, tapInterval: Duration.zero);
      await tts.toggle('Hola.');
      expect(engine.spoken.single.voice, esMX);
      expect(engine.spoken.single.text, 'Hola.');
    });

    test('中南米の音声がない端末では、実際に es-ES で読み上げる', () async {
      final engine = FakeTtsEngine(voiceList: [jaJP, esES]);
      final tts = TtsController(engine, tapInterval: Duration.zero);
      await tts.toggle('Hola.');
      expect(engine.spoken.single.voice, esES);
    });

    test('音声認識：es-419 に対応していなければ es-MX で自動的にやり直す', () async {
      final engine = FakeRecognitionEngine()..unsupportedLangs = {'es-419'};
      final rec = RecognitionController(engine);
      final received = <String>[];
      await rec.start(received.add);
      await Future<void>.delayed(Duration.zero);
      expect(engine.startedLangs, ['es-419', 'es-MX']);
      expect(rec.activeLocale, 'es-MX');
      expect(rec.status, RecognitionStatus.listening);

      engine.say('Hola');
      expect(received, ['Hola']);
      expect(rec.status, RecognitionStatus.done);

      // 次からは最初から es-MX を使う
      await rec.start(received.add);
      expect(engine.startedLangs.last, 'es-MX');
      expect(engine.startedLangs.length, 3);
      rec.cancel();
    });

    test('音声認識：すべての言語に対応していなければ、非対応を表示する', () async {
      final engine = FakeRecognitionEngine()
        ..unsupportedLangs = {'es-419', 'es-MX', 'es-US', 'es-ES'};
      final rec = RecognitionController(engine);
      await rec.start((_) {});
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(engine.startedLangs, ['es-419', 'es-MX', 'es-US', 'es-ES']);
      expect(rec.status, RecognitionStatus.failed);
      expect(rec.message, contains('対応していません'));
      expect(rec.message, contains('キーボード'));
    });
  });
}
