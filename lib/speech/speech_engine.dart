/// 音声機能のプラットフォーム層（ブラウザの Web Speech API など）の抽象。
///
/// 画面や学習ロジックはこのインターフェースだけを使う。テストでは偽物に差し替える。
library;

/// 端末・ブラウザで使える読み上げ音声
class SpeechVoice {
  const SpeechVoice({
    required this.id,
    required this.name,
    required this.lang,
    this.localService = false,
  });

  /// 音声を特定するID（ブラウザでは voiceURI）
  final String id;
  final String name;

  /// 言語タグ（例：es-ES、es-MX、ja-JP）
  final String lang;

  /// 端末内の音声か（false はネットワーク経由の音声）
  final bool localService;

  @override
  String toString() => 'SpeechVoice($name, $lang)';
}

/// 読み上げ（Text to Speech）のエンジン
abstract class TtsEngine {
  /// 読み上げ機能そのものが使えるか
  bool get isSupported;

  /// 使える音声の一覧（ブラウザによっては読み込みに少し時間がかかる）
  Future<List<SpeechVoice>> voices();

  /// [text] を読み上げ、読み終わる（または中断される）と完了する。
  Future<void> speak(
    String text, {
    required SpeechVoice voice,
    required double rate,
  });

  /// 読み上げ中・待機中の音声をすべて止める
  void cancel();
}

/// マイクの使用許可の結果
enum MicPermission {
  granted,
  denied,

  /// マイクが見つからない
  noMicrophone,

  /// 事前に確認できない（音声認識の開始時にブラウザが確認する）
  unknown,
}

/// 音声認識のイベントの受け取り先
class RecognitionCallbacks {
  const RecognitionCallbacks({
    required this.onResult,
    required this.onError,
    required this.onEnd,
  });

  /// 認識途中・確定の文字列（[isFinal] が true なら確定）
  final void Function(String transcript, bool isFinal) onResult;

  /// エラー（Web Speech API のエラーコード：not-allowed、no-speech、network など）
  final void Function(String code) onError;

  /// 認識の終了（成功・失敗・停止のいずれでも最後に1回呼ばれる）
  final void Function() onEnd;
}

/// 音声認識（Speech to Text）のエンジン
abstract class RecognitionEngine {
  bool get isSupported;

  /// マイクの使用許可をブラウザに求める
  Future<MicPermission> requestPermission();

  /// 1回分の認識を始める（話し終わると自動で終了する）
  void start({required String lang, required RecognitionCallbacks callbacks});

  /// 録音をやめて、それまでの音声を認識する
  void stop();

  /// 認識結果を使わずに中止する
  void abort();
}
