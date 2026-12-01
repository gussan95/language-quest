import 'speech_engine.dart';

/// 音声機能が使えない環境用。音声機能は「非対応」として扱う。
/// （Android 以外のネイティブ環境・テストでも、このエンジンが使われる）
TtsEngine createTtsEngine() => UnsupportedTtsEngine();

RecognitionEngine createRecognitionEngine() => UnsupportedRecognitionEngine();

class UnsupportedTtsEngine implements TtsEngine {
  @override
  bool get isSupported => false;

  @override
  Future<List<SpeechVoice>> voices() async => const [];

  @override
  Future<void> speak(
    String text, {
    required SpeechVoice voice,
    required double rate,
  }) async {}

  @override
  void cancel() {}
}

class UnsupportedRecognitionEngine implements RecognitionEngine {
  @override
  bool get isSupported => false;

  @override
  Future<MicPermission> requestPermission() async => MicPermission.unknown;

  @override
  void start({
    required String lang,
    required RecognitionCallbacks callbacks,
  }) {}

  @override
  void stop() {}

  @override
  void abort() {}
}
