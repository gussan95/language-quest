import 'dart:async';

import 'package:flutter/foundation.dart';

import 'speech_config.dart';
import 'speech_engine.dart';

/// 読み上げボタンを押した結果
enum TtsOutcome {
  /// 読み上げ終わった
  finished,

  /// 停止ボタン・別の読み上げ・画面の移動で止まった
  stopped,

  /// 連打（直前の操作から間もない）なので無視した
  ignored,

  /// ブラウザが読み上げに対応していない
  unsupported,

  /// その言語の音声がない
  noVoice,

  /// 読み上げ中にエラーが起きた
  failed,
}

/// 読み上げの状態を管理する。
///
/// - 同時に読み上げるのは1つだけ（新しい読み上げは前の音声を止めてから始める）
/// - 読み上げ中のボタンをもう一度押すと停止
/// - 短時間の連打は無視する
class TtsController extends ChangeNotifier {
  TtsController(
    this.engine, {
    this.config = const SpeechConfig(),
    this.tapInterval = const Duration(milliseconds: 300),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final TtsEngine engine;
  final SpeechConfig config;

  /// この間隔より短い連打は無視する
  final Duration tapInterval;
  final DateTime Function() _clock;

  String? _speakingKey;
  int _token = 0;
  DateTime? _lastTap;
  SpeechVoice? _voice;

  /// 読み上げ中のボタンのキー（なければ null）
  String? get speakingKey => _speakingKey;

  bool get isSpeaking => _speakingKey != null;

  bool get isSupported => engine.isSupported;

  /// 読み上げボタンのキー（同じ文なら同じボタンとして扱う）
  static String keyFor(String text) => text;

  /// [text] を読み上げる。読み上げ中の同じボタンなら停止する。
  Future<TtsOutcome> toggle(String text) async {
    if (!engine.isSupported) {
      return TtsOutcome.unsupported;
    }
    final now = _clock();
    final last = _lastTap;
    if (last != null && now.difference(last) < tapInterval) {
      return TtsOutcome.ignored;
    }
    _lastTap = now;

    final key = keyFor(text);
    if (_speakingKey == key) {
      stop();
      return TtsOutcome.stopped;
    }

    final token = ++_token;
    final voice = await _spanishVoice();
    if (_token != token) {
      return TtsOutcome.stopped;
    }
    if (voice == null) {
      return TtsOutcome.noVoice;
    }

    // 前の音声を止めてから次を読む（重なり防止）
    engine.cancel();
    _speakingKey = key;
    notifyListeners();

    // ブラウザによっては終了イベントが来ないことがあるので、目安の時間で解除する
    final guard = Timer(_maxDurationFor(text), () {
      if (_token == token) {
        _finish(token);
      }
    });
    try {
      await engine.speak(
        text,
        voice: voice,
        rate: config.spanishRate,
      );
    } catch (_) {
      if (_token == token) {
        _finish(token);
        return TtsOutcome.failed;
      }
      return TtsOutcome.stopped;
    } finally {
      guard.cancel();
    }
    if (_token != token) {
      return TtsOutcome.stopped;
    }
    _finish(token);
    return TtsOutcome.finished;
  }

  /// 読み上げを止める
  void stop() {
    _token++;
    if (_speakingKey == null) {
      return;
    }
    engine.cancel();
    _speakingKey = null;
    notifyListeners();
  }

  void _finish(int token) {
    if (_token != token || _speakingKey == null) {
      return;
    }
    _speakingKey = null;
    notifyListeners();
  }

  Duration _maxDurationFor(String text) =>
      Duration(milliseconds: 5000 + text.length * 200);

  Future<SpeechVoice?> _spanishVoice() async {
    if (_voice != null) {
      return _voice;
    }
    final voices = await engine.voices();
    // 見つからなかった場合は、後で音声が追加されることもあるのでキャッシュしない
    return _voice = pickVoice(voices, config.spanishVoiceLocales);
  }

  @override
  void dispose() {
    _token++;
    engine.cancel();
    super.dispose();
  }
}
