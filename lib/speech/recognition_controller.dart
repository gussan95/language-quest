import 'dart:async';

import 'package:flutter/foundation.dart';

import 'speech_config.dart';
import 'speech_engine.dart';

/// 音声入力の状態
enum RecognitionStatus {
  /// 待機中
  idle,

  /// マイクの使用許可を確認中
  requestingPermission,

  /// 録音・認識中
  listening,

  /// 認識できた（入力欄に反映済み）
  done,

  /// 音声が聞き取れなかった
  noSpeech,

  /// マイクの使用が許可されていない
  permissionDenied,

  /// マイクが見つからない
  noMicrophone,

  /// ネットワークに接続できない（認識サービスはオンラインが必要）
  network,

  /// このブラウザは音声入力に対応していない
  unsupported,

  /// その他の失敗
  failed,
}

/// 音声入力（1回ずつ）の状態を管理する。
///
/// 認識結果は [onTranscript] で入力欄に渡すだけで、採点はしない。
/// 採点はいつもどおり「解答を確認」で、手入力と同じ処理を通る。
class RecognitionController extends ChangeNotifier {
  RecognitionController(
    this.engine, {
    this.config = const SpeechConfig(),
    this.isWeb = kIsWeb,
  });

  final RecognitionEngine engine;
  final SpeechConfig config;
  final bool isWeb;

  RecognitionStatus _status = RecognitionStatus.idle;
  String _interim = '';
  String _errorCode = '';
  int _session = 0;

  /// 試している音声認識の言語（recognitionLocales の位置）。
  /// 対応していない言語だった場合は次に進み、その後も同じ言語を使う。
  int _localeIndex = 0;
  Timer? _timeout;
  void Function(String transcript)? _onTranscript;
  String? _final;

  /// 初回の説明（マイク許可・ネットワークが必要なこと）を確認済みか
  bool noticeAcknowledged = false;

  RecognitionStatus get status => _status;

  /// 現在使う音声認識の言語（例：es-419、対応していなければ es-MX）
  String get activeLocale => config.recognitionLocales[_localeIndex];

  bool get isSupported => engine.isSupported;

  /// 録音中・許可の確認中（この間はマイクボタンが停止ボタンになる）
  bool get isActive =>
      _status == RecognitionStatus.listening ||
      _status == RecognitionStatus.requestingPermission;

  /// 認識途中の文字列
  String get interim => _interim;

  /// 状態の説明（画面に表示する）
  String? get message => switch (_status) {
        RecognitionStatus.idle => null,
        RecognitionStatus.requestingPermission => isWeb
            ? 'マイクの使用許可を確認しています…（ブラウザの表示で「許可」を選んでください）'
            : 'マイクの使用許可を確認しています…（画面の表示で「許可」を選んでください）',
        RecognitionStatus.listening =>
          _interim.isEmpty ? '録音中… スペイン語で話してください（停止ボタンで終了）' : '認識中… $_interim',
        RecognitionStatus.done => '認識結果を入力欄に入れました。確認・修正してから「解答を確認」を押してください',
        RecognitionStatus.noSpeech => '音声を聞き取れませんでした。もう一度試すか、キーボードで入力してください',
        RecognitionStatus.permissionDenied => isWeb
            ? 'マイクの使用が許可されていません。ブラウザのアドレスバー横のマイク設定から許可するか、キーボードで入力してください'
            : 'マイクの使用が許可されていません。端末のアプリ設定からマイクを許可するか、キーボードで入力してください',
        RecognitionStatus.noMicrophone => 'マイクが見つかりません。キーボードで入力してください',
        RecognitionStatus.network =>
          '音声認識サービスに接続できませんでした（インターネット接続が必要です）。キーボードで入力してください',
        RecognitionStatus.unsupported => isWeb
            ? 'このブラウザは音声入力に対応していません。キーボードで入力してください（Chrome・Edge・Safari で利用できます）'
            : 'この端末は音声入力に対応していません。キーボードで入力してください',
        RecognitionStatus.failed => _errorCode == 'language-not-supported'
            ? (isWeb
                ? 'このブラウザはスペイン語（${config.recognitionLocales.join('・')}）の音声認識に対応していません。キーボードで入力してください'
                : 'この端末はスペイン語（${config.recognitionLocales.join('・')}）の音声認識に対応していません。キーボードで入力してください')
            : '音声を認識できませんでした（$_errorCode）。もう一度試すか、キーボードで入力してください',
      };

  /// 状態がエラーか（表示を赤くする）
  bool get isError => switch (_status) {
        RecognitionStatus.noSpeech ||
        RecognitionStatus.permissionDenied ||
        RecognitionStatus.noMicrophone ||
        RecognitionStatus.network ||
        RecognitionStatus.unsupported ||
        RecognitionStatus.failed =>
          true,
        _ => false,
      };

  /// 録音を始める。認識が確定すると [onTranscript] に文字列を渡す。
  /// 録音中・許可の確認中に呼ばれた場合は何もしない（二重録音の防止）。
  Future<void> start(void Function(String transcript) onTranscript) async {
    if (isActive) {
      return;
    }
    if (!engine.isSupported) {
      _set(RecognitionStatus.unsupported);
      return;
    }
    final session = ++_session;
    _onTranscript = onTranscript;
    _interim = '';
    _final = null;
    _errorCode = '';
    _set(RecognitionStatus.requestingPermission);

    final permission = await engine.requestPermission();
    if (session != _session) {
      return; // 確認中に停止・画面移動された
    }
    switch (permission) {
      case MicPermission.denied:
        _set(RecognitionStatus.permissionDenied);
        return;
      case MicPermission.noMicrophone:
        _set(RecognitionStatus.noMicrophone);
        return;
      case MicPermission.granted:
      case MicPermission.unknown:
        break;
    }

    _set(RecognitionStatus.listening);
    _timeout = Timer(config.maxListenDuration, () {
      if (_status == RecognitionStatus.listening) {
        engine.stop();
      }
    });
    _listen(session);
  }

  /// [activeLocale] で認識を始める
  void _listen(int session) {
    try {
      engine.start(
        lang: activeLocale,
        callbacks: RecognitionCallbacks(
          onResult: (text, isFinal) => _onResult(session, text, isFinal),
          onError: (code) => _onError(session, code),
          onEnd: () => _onEnd(session),
        ),
      );
    } catch (_) {
      _errorCode = 'start';
      _end(RecognitionStatus.failed);
    }
  }

  /// 停止ボタン：録音をやめて、それまでの音声を認識する
  void stop() {
    if (_status == RecognitionStatus.requestingPermission) {
      _session++;
      _end(RecognitionStatus.idle);
      return;
    }
    if (_status == RecognitionStatus.listening) {
      engine.stop();
    }
  }

  /// 認識結果を使わずに中止する（問題の切り替え・画面を閉じるとき）
  void cancel() {
    final wasListening = _status == RecognitionStatus.listening;
    _session++;
    _timeout?.cancel();
    if (wasListening) {
      engine.abort();
    }
    _interim = '';
    _onTranscript = null;
    if (_status != RecognitionStatus.idle) {
      _set(RecognitionStatus.idle);
    }
  }

  /// 状態の表示を消す（次の問題へ進んだときなど）
  void clearMessage() {
    if (!isActive && _status != RecognitionStatus.idle) {
      _set(RecognitionStatus.idle);
    }
  }

  void _onResult(int session, String text, bool isFinal) {
    if (session != _session) {
      return;
    }
    final t = text.trim();
    if (isFinal) {
      if (t.isNotEmpty) {
        _final = t;
      }
      _interim = t;
    } else {
      _interim = t;
    }
    notifyListeners();
  }

  void _onError(int session, String code) {
    if (session != _session) {
      return;
    }
    // 対応していない言語なら、次の言語で自動的にやり直す（es-419 → es-MX → …）
    if (code == 'language-not-supported' &&
        _localeIndex < config.recognitionLocales.length - 1) {
      _localeIndex++;
      final next = ++_session;
      engine.abort();
      notifyListeners();
      _listen(next);
      return;
    }
    _errorCode = code;
    final status = switch (code) {
      'not-allowed' => RecognitionStatus.permissionDenied,
      'service-not-allowed' => RecognitionStatus.unsupported,
      'no-speech' => RecognitionStatus.noSpeech,
      'audio-capture' => RecognitionStatus.noMicrophone,
      'network' => RecognitionStatus.network,
      'aborted' => RecognitionStatus.idle,
      _ => RecognitionStatus.failed,
    };
    _end(status);
  }

  void _onEnd(int session) {
    if (session != _session || _status != RecognitionStatus.listening) {
      return;
    }
    final text = _final ?? (_interim.isNotEmpty ? _interim : null);
    if (text == null) {
      _end(RecognitionStatus.noSpeech);
      return;
    }
    final callback = _onTranscript;
    _end(RecognitionStatus.done);
    callback?.call(text);
  }

  void _end(RecognitionStatus status) {
    _timeout?.cancel();
    _timeout = null;
    _session++;
    _onTranscript = null;
    _set(status);
  }

  void _set(RecognitionStatus status) {
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}
