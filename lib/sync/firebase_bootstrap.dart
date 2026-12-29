import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase 実行環境の状態。
enum FirebaseRuntimeStatus {
  /// Firebase 設定が揃っており初期化に成功した（クラウド同期利用可）
  ready,

  /// Firebase 設定（--dart-define 等）が未指定のためローカルモードで動作
  notConfigured,

  /// 設定は指定されたが初期化に失敗したためローカルモードへフォールバック
  initFailed,
}

/// 起動時の Firebase 初期化結果。
class FirebaseBootstrapResult {
  const FirebaseBootstrapResult({
    required this.status,
    this.projectId,
    this.errorMessage,
  });

  final FirebaseRuntimeStatus status;
  final String? projectId;
  final String? errorMessage;

  bool get isReady => status == FirebaseRuntimeStatus.ready;
}

/// Firebase の安全な初期化ヘルパー。
///
/// - `--dart-define` でクライアント設定が渡されている場合のみ `Firebase.initializeApp` を呼ぶ。
/// - 未設定・初期化失敗時は例外を投げずローカルモードで継続できるようにする。
/// - サービスアカウント秘密鍵や管理者トークンは一切扱わない。
class FirebaseBootstrap {
  FirebaseBootstrap._();

  static const String _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const String _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const String _appIdAndroid =
      String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const String _appIdWeb = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  static const String _messagingSenderId =
      String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const String _projectId =
      String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const String _authDomain =
      String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const String _storageBucket =
      String.fromEnvironment('FIREBASE_STORAGE_BUCKET');

  static FirebaseRuntimeStatus _lastStatus =
      FirebaseRuntimeStatus.notConfigured;

  static FirebaseRuntimeStatus get lastStatus => _lastStatus;

  static FirebaseOptions? buildOptionsFromEnvironment() {
    final resolvedAppId = kIsWeb
        ? (_appIdWeb.isNotEmpty ? _appIdWeb : _appId)
        : (_appIdAndroid.isNotEmpty ? _appIdAndroid : _appId);
    if (_apiKey.trim().isEmpty ||
        resolvedAppId.trim().isEmpty ||
        _messagingSenderId.trim().isEmpty ||
        _projectId.trim().isEmpty) {
      return null;
    }
    return FirebaseOptions(
      apiKey: _apiKey.trim(),
      appId: resolvedAppId.trim(),
      messagingSenderId: _messagingSenderId.trim(),
      projectId: _projectId.trim(),
      authDomain: _authDomain.trim().isEmpty ? null : _authDomain.trim(),
      storageBucket:
          _storageBucket.trim().isEmpty ? null : _storageBucket.trim(),
    );
  }

  /// Firebase を安全に初期化する。設定未完了時は例外を出さず `notConfigured` を返す。
  static Future<FirebaseBootstrapResult> tryInitialize({
    FirebaseOptions? options,
  }) async {
    final effectiveOptions = options ?? buildOptionsFromEnvironment();
    if (effectiveOptions == null) {
      _lastStatus = FirebaseRuntimeStatus.notConfigured;
      return const FirebaseBootstrapResult(
        status: FirebaseRuntimeStatus.notConfigured,
      );
    }
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: effectiveOptions);
      }
      _lastStatus = FirebaseRuntimeStatus.ready;
      return FirebaseBootstrapResult(
        status: FirebaseRuntimeStatus.ready,
        projectId: effectiveOptions.projectId,
      );
    } catch (e) {
      _lastStatus = FirebaseRuntimeStatus.initFailed;
      return FirebaseBootstrapResult(
        status: FirebaseRuntimeStatus.initFailed,
        projectId: effectiveOptions.projectId,
        errorMessage: 'Firebase の初期化に失敗したためローカルモードで起動しました',
      );
    }
  }
}
