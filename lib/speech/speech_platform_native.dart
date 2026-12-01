// Android 版の音声エンジン。端末の読み上げ（TextToSpeech）と音声認識を使う。
// Windows などの Android 以外（テストを含む）では「非対応」として扱う。
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'speech_engine.dart';
import 'speech_native_mapping.dart';
import 'speech_platform_stub.dart';

TtsEngine createTtsEngine() =>
    Platform.isAndroid ? NativeTtsEngine() : UnsupportedTtsEngine();

RecognitionEngine createRecognitionEngine() => Platform.isAndroid
    ? NativeRecognitionEngine()
    : UnsupportedRecognitionEngine();

/// 端末の読み上げ（Android の TextToSpeech）
class NativeTtsEngine implements TtsEngine {
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) {
      return;
    }
    _ready = true;
    // speak() が読み終わるまで待つようにする
    await _tts.awaitSpeakCompletion(true);
  }

  @override
  bool get isSupported => true;

  @override
  Future<List<SpeechVoice>> voices() async {
    await _init();
    // 端末の読み上げエンジンの準備ができるまで少し待つことがある
    for (var i = 0; i < 6; i++) {
      final raw = await _tts.getVoices;
      final list = raw is List
          ? raw.map(voiceFromNative).whereType<SpeechVoice>().toList()
          : <SpeechVoice>[];
      if (list.isNotEmpty) {
        return list;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return const [];
  }

  @override
  Future<void> speak(
    String text, {
    required SpeechVoice voice,
    required double rate,
  }) async {
    await _init();
    await _tts.setVoice({'name': voice.name, 'locale': voice.lang});
    await _tts.setSpeechRate(nativeSpeechRate(rate));
    await _tts.speak(text);
  }

  @override
  void cancel() {
    _tts.stop();
  }
}

/// 端末の音声認識（Android の SpeechRecognizer）
class NativeRecognitionEngine implements RecognitionEngine {
  final SpeechToText _stt = SpeechToText();
  bool _initialized = false;
  bool _available = false;
  List<String>? _locales;
  RecognitionCallbacks? _callbacks;
  bool _ended = true;

  /// 今回の認識で「聞き取り中」になったか（前回の終了通知を今回のものと誤らない）
  bool _heardListening = false;
  Timer? _endGraceTimer;

  @override
  bool get isSupported => true;

  Future<bool> _init() async {
    if (_initialized) {
      return _available;
    }
    _initialized = true;
    // 初回はここで Android のマイク許可ダイアログが表示される
    _available = await _stt.initialize(
      onError: _onError,
      onStatus: _onStatus,
    );
    return _available;
  }

  @override
  Future<MicPermission> requestPermission() async {
    try {
      if (await _init()) {
        return MicPermission.granted;
      }
      // 初期化に失敗：許可がない場合は「拒否」、それ以外は開始時に確認する
      final hasPermission = await _stt.hasPermission;
      _initialized = false; // 許可された後に再試行できるようにする
      return hasPermission ? MicPermission.unknown : MicPermission.denied;
    } catch (_) {
      return MicPermission.unknown;
    }
  }

  @override
  void start({required String lang, required RecognitionCallbacks callbacks}) {
    _endGraceTimer?.cancel();
    _endGraceTimer = null;
    _callbacks = callbacks;
    _ended = false;
    _heardListening = false;
    unawaited(_start(lang, callbacks));
  }

  Future<void> _start(String lang, RecognitionCallbacks callbacks) async {
    try {
      if (!await _init()) {
        _fail(callbacks, 'not-allowed');
        return;
      }
      _locales ??= (await _stt.locales()).map((l) => l.localeId).toList();
      final localeId = findRecognitionLocale(lang, _locales!);
      if (localeId == null) {
        // この言語に対応していない → アプリ側で次の言語（es-MX など）を試す
        _fail(callbacks, 'language-not-supported');
        return;
      }
      if (!identical(_callbacks, callbacks)) {
        return; // 開始前に中止・やり直しされた
      }
      await _stt.listen(
        onResult: (r) {
          if (identical(_callbacks, callbacks)) {
            callbacks.onResult(r.recognizedWords, r.finalResult);
            if (r.finalResult && _endGraceTimer != null) {
              _end(callbacks);
            }
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          partialResults: true,
          cancelOnError: true,
        ),
      );
    } catch (_) {
      _fail(callbacks, 'start');
    }
  }

  void _fail(RecognitionCallbacks callbacks, String code) {
    if (!identical(_callbacks, callbacks)) {
      return;
    }
    callbacks.onError(code);
    _end(callbacks);
  }

  void _onError(SpeechRecognitionError error) {
    final callbacks = _callbacks;
    if (callbacks == null) {
      return;
    }
    callbacks.onError(recognitionErrorCode(error.errorMsg));
    _end(callbacks);
  }

  void _onStatus(String status) {
    final callbacks = _callbacks;
    if (callbacks == null) {
      return;
    }
    if (status == SpeechToText.listeningStatus) {
      _heardListening = true;
      _endGraceTimer?.cancel();
      _endGraceTimer = null;
      return;
    }
    if (_heardListening && status == SpeechToText.doneStatus) {
      _end(callbacks);
      return;
    }
    if (_heardListening &&
        !_ended &&
        status == SpeechToText.notListeningStatus) {
      // 一部端末では finalResult の直前に notListening が届くため少し待つ
      _endGraceTimer?.cancel();
      _endGraceTimer = Timer(
        const Duration(milliseconds: 300),
        () => _end(callbacks),
      );
    }
  }

  /// 終了の通知は1回だけ
  void _end(RecognitionCallbacks callbacks) {
    if (_ended || !identical(_callbacks, callbacks)) {
      return;
    }
    _endGraceTimer?.cancel();
    _endGraceTimer = null;
    _ended = true;
    callbacks.onEnd();
  }

  @override
  void stop() {
    _stt.stop();
  }

  @override
  void abort() {
    // Web 版と同じく、中止した認識からはもう通知しない
    _callbacks = null;
    _endGraceTimer?.cancel();
    _endGraceTimer = null;
    _ended = true;
    _stt.cancel();
  }
}
