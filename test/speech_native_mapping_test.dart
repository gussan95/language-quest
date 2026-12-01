import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/speech/speech_native_mapping.dart';

void main() {
  group('Android の音声一覧の変換', () {
    test('端末内の音声', () {
      final v = voiceFromNative({
        'name': 'es-mx-x-esc-local',
        'locale': 'es-MX',
        'network_required': '0',
      });
      expect(v, isNotNull);
      expect(v!.lang, 'es-MX');
      expect(v.name, 'es-mx-x-esc-local');
      expect(v.localService, isTrue);
    });

    test('ネットワーク音声・アンダースコア区切り', () {
      final v = voiceFromNative({
        'name': 'es-us-x-sfb-network',
        'locale': 'es_us',
        'network_required': '1',
      });
      expect(v!.lang, 'es-US');
      expect(v.localService, isFalse);
    });

    test('不正なデータは無視', () {
      expect(voiceFromNative(null), isNull);
      expect(voiceFromNative('x'), isNull);
      expect(voiceFromNative({'name': 'a'}), isNull);
    });
  });

  group('言語タグ', () {
    test('正規化', () {
      expect(normalizeLocale('es_MX'), 'es-MX');
      expect(normalizeLocale('es-mx'), 'es-MX');
      expect(normalizeLocale('ES'), 'es');
      expect(normalizeLocale('es-419'), 'es-419');
    });

    test('音声認識の言語を端末の一覧から探す', () {
      final ids = ['ja_JP', 'es_MX', 'es_US', 'en_US'];
      expect(findRecognitionLocale('es-MX', ids), 'es_MX');
      expect(findRecognitionLocale('es-US', ids), 'es_US');
      expect(findRecognitionLocale('es-419', ids), isNull);
      expect(findRecognitionLocale('es-ES', ids), isNull);
    });
  });

  group('音声認識のエラー', () {
    test('アプリ内のエラーコードに変換', () {
      expect(recognitionErrorCode('error_no_match'), 'no-speech');
      expect(recognitionErrorCode('error_speech_timeout'), 'no-speech');
      expect(recognitionErrorCode('error_network'), 'network');
      expect(recognitionErrorCode('error_audio'), 'audio-capture');
      expect(recognitionErrorCode('error_permission'), 'not-allowed');
      expect(
        recognitionErrorCode('error_language_not_supported'),
        'language-not-supported',
      );
      expect(recognitionErrorCode(''), 'error');
      expect(recognitionErrorCode('error_busy'), 'error_busy');
    });
  });

  test('読み上げ速度（Android は 0.5 が標準）', () {
    expect(nativeSpeechRate(1.0), 0.5);
    expect(nativeSpeechRate(0.8), closeTo(0.4, 1e-9));
    expect(nativeSpeechRate(0.0), 0.1);
    expect(nativeSpeechRate(5.0), 1.0);
  });
}
