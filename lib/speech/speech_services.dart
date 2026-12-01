import 'package:flutter/widgets.dart';

import 'recognition_controller.dart';
import 'speech_config.dart';
import 'speech_engine.dart';
import 'speech_platform.dart' as platform;
import 'tts_controller.dart';

/// アプリ全体で共有する音声機能（読み上げ・音声入力）
class SpeechServices {
  SpeechServices({
    required TtsEngine ttsEngine,
    required RecognitionEngine recognitionEngine,
    this.config = const SpeechConfig(),
    Duration ttsTapInterval = const Duration(milliseconds: 300),
  })  : tts = TtsController(
          ttsEngine,
          config: config,
          tapInterval: ttsTapInterval,
        ),
        recognition = RecognitionController(recognitionEngine, config: config);

  /// 実行環境の音声エンジン（Web はブラウザの Web Speech API）を使う
  factory SpeechServices.platform(
          {SpeechConfig config = const SpeechConfig()}) =>
      SpeechServices(
        ttsEngine: platform.createTtsEngine(),
        recognitionEngine: platform.createRecognitionEngine(),
        config: config,
      );

  final SpeechConfig config;
  final TtsController tts;
  final RecognitionController recognition;

  void dispose() {
    tts.dispose();
    recognition.dispose();
  }
}

/// 画面から [SpeechServices] を取り出すための入れ物
class SpeechScope extends InheritedWidget {
  const SpeechScope({super.key, required this.services, required super.child});

  final SpeechServices services;

  static SpeechServices? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SpeechScope>()?.services;

  @override
  bool updateShouldNotify(SpeechScope oldWidget) =>
      services != oldWidget.services;
}
