// ブラウザの Web Speech API（SpeechSynthesis・SpeechRecognition）を使う音声エンジン。
// 追加のパッケージは使わず、Dart 標準の dart:js_interop で直接呼び出す。
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'speech_engine.dart';

TtsEngine createTtsEngine() => WebTtsEngine();

RecognitionEngine createRecognitionEngine() => WebRecognitionEngine();

String? _string(JSAny? value) => value?.dartify() as String?;

/// SpeechSynthesis による読み上げ
class WebTtsEngine implements TtsEngine {
  JSObject? get _synth => globalContext.has('speechSynthesis')
      ? globalContext['speechSynthesis'] as JSObject?
      : null;

  /// voiceURI → ブラウザの音声オブジェクト
  final Map<String, JSObject> _jsVoices = {};

  /// 読み上げ中の発話（参照を保持しないと、ブラウザによっては終了イベントが来ない）
  JSObject? _current;

  @override
  bool get isSupported =>
      _synth != null && globalContext.has('SpeechSynthesisUtterance');

  List<SpeechVoice> _readVoices() {
    final synth = _synth;
    if (synth == null) {
      return const [];
    }
    final list = synth.callMethod<JSArray<JSObject>>('getVoices'.toJS).toDart;
    _jsVoices.clear();
    final result = <SpeechVoice>[];
    for (final v in list) {
      final name = _string(v['name']) ?? '';
      final uri = _string(v['voiceURI']) ?? name;
      _jsVoices[uri] = v;
      result.add(SpeechVoice(
        id: uri,
        name: name,
        lang: _string(v['lang']) ?? '',
        localService: v['localService']?.dartify() == true,
      ));
    }
    return result;
  }

  @override
  Future<List<SpeechVoice>> voices() async {
    var voices = _readVoices();
    if (voices.isNotEmpty || _synth == null) {
      return voices;
    }
    // 音声一覧は非同期で読み込まれる（Chrome など）。最大2秒待つ。
    final loaded = Completer<void>();
    _synth!['onvoiceschanged'] = ((JSAny? _) {
      if (!loaded.isCompleted) {
        loaded.complete();
      }
    }).toJS;
    for (var i = 0; i < 8 && voices.isEmpty; i++) {
      await Future.any<void>([
        loaded.future,
        Future<void>.delayed(const Duration(milliseconds: 250)),
      ]);
      voices = _readVoices();
    }
    return voices;
  }

  @override
  Future<void> speak(
    String text, {
    required SpeechVoice voice,
    required double rate,
  }) {
    final synth = _synth;
    if (synth == null) {
      return Future.error(StateError('speechSynthesis is not available'));
    }
    final ctor = globalContext['SpeechSynthesisUtterance'] as JSFunction;
    final utterance = ctor.callAsConstructor<JSObject>(text.toJS);
    utterance['lang'] = voice.lang.toJS;
    final jsVoice = _jsVoices[voice.id];
    if (jsVoice != null) {
      utterance['voice'] = jsVoice;
    }
    utterance['rate'] = rate.toJS;

    final done = Completer<void>();
    utterance['onend'] = ((JSAny? _) {
      if (!done.isCompleted) {
        done.complete();
      }
    }).toJS;
    utterance['onerror'] = ((JSObject event) {
      if (done.isCompleted) {
        return;
      }
      final code = _string(event['error']) ?? 'error';
      // 停止・次の読み上げによる中断はエラーにしない
      if (code == 'interrupted' || code == 'canceled') {
        done.complete();
      } else {
        done.completeError(StateError(code));
      }
    }).toJS;

    _current = utterance;
    // 一部のブラウザで一時停止状態のまま残ることがあるので解除してから読む
    synth.callMethod<JSAny?>('resume'.toJS);
    synth.callMethod<JSAny?>('speak'.toJS, utterance);
    return done.future.whenComplete(() {
      if (identical(_current, utterance)) {
        _current = null;
      }
    });
  }

  @override
  void cancel() {
    _synth?.callMethod<JSAny?>('cancel'.toJS);
  }
}

/// SpeechRecognition（Chrome・Edge・Safari は webkitSpeechRecognition）による音声認識
class WebRecognitionEngine implements RecognitionEngine {
  JSObject? _recognition;

  JSFunction? get _constructor {
    for (final name in const ['SpeechRecognition', 'webkitSpeechRecognition']) {
      if (globalContext.has(name)) {
        return globalContext[name] as JSFunction?;
      }
    }
    return null;
  }

  @override
  bool get isSupported => _constructor != null;

  @override
  Future<MicPermission> requestPermission() async {
    final navigator = globalContext['navigator'] as JSObject?;
    final devices = navigator?['mediaDevices'] as JSObject?;
    if (devices == null || !devices.has('getUserMedia')) {
      // 事前に確認できない場合は、音声認識の開始時にブラウザが確認する
      return MicPermission.unknown;
    }
    final options = JSObject();
    options['audio'] = true.toJS;
    final result = Completer<MicPermission>();
    try {
      final promise =
          devices.callMethod<JSPromise<JSObject>>('getUserMedia'.toJS, options);
      promise.callMethod<JSAny?>(
        'then'.toJS,
        ((JSObject stream) {
          // 許可の確認だけが目的なので、マイクはすぐに解放する
          final tracks =
              stream.callMethod<JSArray<JSObject>>('getTracks'.toJS).toDart;
          for (final track in tracks) {
            track.callMethod<JSAny?>('stop'.toJS);
          }
          result.complete(MicPermission.granted);
        }).toJS,
        ((JSAny? error) {
          final name =
              error == null ? '' : _string((error as JSObject)['name']) ?? '';
          result.complete(switch (name) {
            'NotFoundError' ||
            'OverconstrainedError' =>
              MicPermission.noMicrophone,
            'NotAllowedError' ||
            'PermissionDeniedError' ||
            'SecurityError' =>
              MicPermission.denied,
            _ => MicPermission.unknown,
          });
        }).toJS,
      );
    } catch (_) {
      return MicPermission.unknown;
    }
    return result.future;
  }

  @override
  void start({required String lang, required RecognitionCallbacks callbacks}) {
    final ctor = _constructor;
    if (ctor == null) {
      callbacks.onError('not-supported');
      callbacks.onEnd();
      return;
    }
    abort();
    final r = ctor.callAsConstructor<JSObject>();
    r['lang'] = lang.toJS;
    r['interimResults'] = true.toJS;
    // 1回話し終わったら自動で終了する（意図しない連続録音を防ぐ）
    r['continuous'] = false.toJS;
    r['maxAlternatives'] = 1.toJS;

    r['onresult'] = ((JSObject event) {
      final results = event['results'] as JSObject;
      final length = (results['length'] as JSNumber).toDartInt;
      final text = StringBuffer();
      var isFinal = false;
      for (var i = 0; i < length; i++) {
        final result = results['$i'] as JSObject;
        final alternative = result['0'] as JSObject?;
        text.write(_string(alternative?['transcript']) ?? '');
        isFinal = result['isFinal']?.dartify() == true;
      }
      callbacks.onResult(text.toString(), isFinal);
    }).toJS;
    r['onerror'] = ((JSObject event) {
      callbacks.onError(_string(event['error']) ?? 'error');
    }).toJS;
    r['onend'] = ((JSAny? _) {
      if (identical(_recognition, r)) {
        _recognition = null;
      }
      callbacks.onEnd();
    }).toJS;

    _recognition = r;
    r.callMethod<JSAny?>('start'.toJS);
  }

  @override
  void stop() {
    _recognition?.callMethod<JSAny?>('stop'.toJS);
  }

  @override
  void abort() {
    final r = _recognition;
    _recognition = null;
    r?.callMethod<JSAny?>('abort'.toJS);
  }
}
