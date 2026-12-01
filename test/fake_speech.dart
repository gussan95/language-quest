import 'dart:async';

import 'package:language_quest/speech/speech_engine.dart';
import 'package:language_quest/speech/speech_services.dart';

const esES = SpeechVoice(id: 'es-es', name: 'Spanish (Spain)', lang: 'es-ES');
const esMX = SpeechVoice(id: 'es-mx', name: 'Spanish (Mexico)', lang: 'es-MX');
const enUS = SpeechVoice(id: 'en-us', name: 'English', lang: 'en-US');
const jaJP = SpeechVoice(id: 'ja-jp', name: 'Japanese', lang: 'ja-JP');
const es419 =
    SpeechVoice(id: 'es-419', name: 'Spanish (Latin America)', lang: 'es-419');
const esUS = SpeechVoice(id: 'es-us', name: 'Spanish (US)', lang: 'es-US');
const esCL = SpeechVoice(id: 'es-cl', name: 'Spanish (Chile)', lang: 'es-CL');
const esPlain = SpeechVoice(id: 'es', name: 'Spanish', lang: 'es');
const esMXLocal = SpeechVoice(
    id: 'es-mx-local', name: 'Sabina', lang: 'es-MX', localService: true);

class Spoken {
  Spoken(this.text, this.voice, this.rate);

  final String text;
  final SpeechVoice voice;
  final double rate;
}

/// 偽の読み上げエンジン。[autoFinish] が false なら [finish] するまで読み上げ中。
class FakeTtsEngine implements TtsEngine {
  FakeTtsEngine({
    this.supported = true,
    this.voiceList = const [enUS, esMX, esES, jaJP],
    this.autoFinish = true,
  });

  bool supported;
  List<SpeechVoice> voiceList;
  bool autoFinish;

  /// 次の読み上げを失敗させる
  bool failNext = false;

  final List<Spoken> spoken = [];
  int cancelCount = 0;
  Completer<void>? _current;

  /// 今鳴っている音声の数（重なっていないことの確認用）
  int get activeCount => _current == null ? 0 : 1;

  @override
  bool get isSupported => supported;

  @override
  Future<List<SpeechVoice>> voices() async => voiceList;

  @override
  Future<void> speak(
    String text, {
    required SpeechVoice voice,
    required double rate,
  }) {
    // 前の音声が残っていたら重なっている
    if (_current != null) {
      throw StateError('音声が重なっています');
    }
    spoken.add(Spoken(text, voice, rate));
    if (failNext) {
      failNext = false;
      return Future.error(StateError('synthesis-failed'));
    }
    if (autoFinish) {
      return Future.value();
    }
    final c = Completer<void>();
    _current = c;
    return c.future;
  }

  void finish() {
    final c = _current;
    _current = null;
    c?.complete();
  }

  @override
  void cancel() {
    cancelCount++;
    finish(); // ブラウザでは中断された発話も終了扱いになる
  }
}

/// 偽の音声認識エンジン。テストから結果・エラー・終了を発生させる。
class FakeRecognitionEngine implements RecognitionEngine {
  FakeRecognitionEngine({
    this.supported = true,
    this.permission = MicPermission.granted,
  });

  bool supported;
  MicPermission permission;

  int permissionRequests = 0;
  final List<String> startedLangs = [];
  int stopCount = 0;
  int abortCount = 0;
  RecognitionCallbacks? _callbacks;

  /// 停止ボタンで録音をやめたときに確定する文字列（null なら何も聞き取れていない）
  String? textOnStop;

  /// 対応していない認識言語（開始すると language-not-supported のエラーになる）
  Set<String> unsupportedLangs = {};

  bool get isListening => _callbacks != null;

  @override
  bool get isSupported => supported;

  @override
  Future<MicPermission> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  void start({required String lang, required RecognitionCallbacks callbacks}) {
    if (_callbacks != null) {
      throw StateError('すでに録音中です');
    }
    startedLangs.add(lang);
    _callbacks = callbacks;
    if (unsupportedLangs.contains(lang)) {
      // ブラウザと同じく、開始の直後にエラーが届く
      scheduleMicrotask(() {
        if (identical(_callbacks, callbacks)) {
          callbacks.onError('language-not-supported');
        }
      });
    }
  }

  void emitResult(String text, {bool isFinal = true}) =>
      _callbacks?.onResult(text, isFinal);

  void emitError(String code) => _callbacks?.onError(code);

  void emitEnd() {
    final c = _callbacks;
    _callbacks = null;
    c?.onEnd();
  }

  /// 話し終わって認識が確定したときの流れ（結果 → 終了）
  void say(String text) {
    emitResult(text);
    emitEnd();
  }

  @override
  void stop() {
    stopCount++;
    final text = textOnStop;
    if (text != null) {
      emitResult(text);
    }
    emitEnd();
  }

  @override
  void abort() {
    abortCount++;
    final c = _callbacks;
    _callbacks = null;
    c?.onError('aborted');
    c?.onEnd();
  }
}

SpeechServices fakeSpeech({
  FakeTtsEngine? tts,
  FakeRecognitionEngine? recognition,
}) =>
    SpeechServices(
      ttsEngine: tts ?? FakeTtsEngine(),
      recognitionEngine: recognition ?? FakeRecognitionEngine(),
      ttsTapInterval: Duration.zero,
    );
