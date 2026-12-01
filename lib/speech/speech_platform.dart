/// 実行環境に合った音声エンジンを選ぶ。
/// Web はブラウザの Web Speech API、Android は端末の読み上げ・音声認識。
library;

export 'speech_platform_stub.dart'
    if (dart.library.js_interop) 'speech_platform_web.dart'
    if (dart.library.io) 'speech_platform_native.dart';
