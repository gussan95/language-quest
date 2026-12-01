/// Android など（ネイティブ）の音声機能と、アプリ内の形式の対応づけ。
/// プラグインに依存しない純粋な関数なので、テストで確認できる。
library;

import 'speech_engine.dart';

/// 端末の音声一覧（flutter_tts の getVoices の各要素）を [SpeechVoice] にする。
/// 例：{name: es-mx-x-esc-local, locale: es-MX, network_required: 0}
SpeechVoice? voiceFromNative(Object? raw) {
  if (raw is! Map) {
    return null;
  }
  final name = raw['name']?.toString() ?? '';
  final locale = (raw['locale'] ?? raw['language'])?.toString() ?? '';
  if (name.isEmpty || locale.isEmpty) {
    return null;
  }
  final network = raw['network_required']?.toString();
  return SpeechVoice(
    id: name,
    name: name,
    lang: normalizeLocale(locale),
    localService: network == null || network == '0' || network == 'false',
  );
}

/// es_MX / es-mx → es-MX
String normalizeLocale(String locale) {
  final parts = locale.replaceAll('_', '-').split('-');
  if (parts.length == 1) {
    return parts.first.toLowerCase();
  }
  return '${parts.first.toLowerCase()}-${parts[1].toUpperCase()}';
}

/// 音声認識の言語（es-MX）を、端末の言語ID（es_MX など）から探す。
/// 見つからなければ null（その言語に対応していない）。
String? findRecognitionLocale(String wanted, List<String> available) {
  final w = normalizeLocale(wanted);
  for (final id in available) {
    if (normalizeLocale(id) == w) {
      return id;
    }
  }
  return null;
}

/// 端末の音声認識のエラー（speech_to_text の errorMsg）を、
/// アプリ内のエラーコード（Web Speech API と同じ名前）に変換する。
String recognitionErrorCode(String nativeError) {
  switch (nativeError) {
    case 'error_no_match':
    case 'error_speech_timeout':
      return 'no-speech';
    case 'error_network':
    case 'error_network_timeout':
    case 'error_server':
    case 'error_server_disconnected':
      return 'network';
    case 'error_audio':
    case 'error_audio_error':
      return 'audio-capture';
    case 'error_permission':
    case 'error_insufficient_permissions':
      return 'not-allowed';
    case 'error_language_not_supported':
    case 'error_language_unavailable':
      return 'language-not-supported';
    default:
      return nativeError.isEmpty ? 'error' : nativeError;
  }
}

/// 読み上げ速度：アプリ内（1.0 が標準）→ Android の flutter_tts（0.5 が標準）
double nativeSpeechRate(double rate) => (rate * 0.5).clamp(0.1, 1.0);
