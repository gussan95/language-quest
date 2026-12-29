import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// 認証済みユーザーの最小情報（必要以上の個人情報は保持しない）。
class CloudUser {
  const CloudUser({
    required this.uid,
    this.email,
    this.displayName,
    this.photoUrl,
  });

  final String uid;
  final String? email;
  final String? displayName;
  final String? photoUrl;

  String get displayLabel {
    if (displayName != null && displayName!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (email != null && email!.trim().isNotEmpty) {
      return email!.trim();
    }
    return uid;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CloudUser &&
          runtimeType == other.runtimeType &&
          uid == other.uid &&
          email == other.email &&
          displayName == other.displayName;

  @override
  int get hashCode => Object.hash(uid, email, displayName);
}

enum CloudSignInStatus {
  signedIn,
  cancelled,
  notConfigured,
  failed,
}

class CloudSignInResult {
  const CloudSignInResult({
    required this.status,
    this.user,
    this.messageJa,
  });

  final CloudSignInStatus status;
  final CloudUser? user;
  final String? messageJa;

  bool get isSuccess => status == CloudSignInStatus.signedIn && user != null;
}

/// 認証処理と同期処理を分離するインターフェース。
abstract class CloudAuthProvider {
  bool get isConfigured;

  CloudUser? get currentUser;

  Stream<CloudUser?> get authStateChanges;

  Future<CloudSignInResult> signInWithGoogle();

  Future<void> signOut();

  void dispose() {}
}

/// Firebase 未設定時にローカルモードを維持する安全なスタブ。
class UnconfiguredCloudAuthProvider implements CloudAuthProvider {
  const UnconfiguredCloudAuthProvider();

  @override
  bool get isConfigured => false;

  @override
  CloudUser? get currentUser => null;

  @override
  Stream<CloudUser?> get authStateChanges => const Stream<CloudUser?>.empty();

  @override
  Future<CloudSignInResult> signInWithGoogle() async {
    return const CloudSignInResult(
      status: CloudSignInStatus.notConfigured,
      messageJa: 'Firebase の設定が未完了のためローカルモードで動作しています。'
          '設定手順（docs/firebase_sync_setup.md）を完了すると Google ログインが利用できます。',
    );
  }

  @override
  Future<void> signOut() async {}

  @override
  void dispose() {}
}

/// Firebase Authentication + Google Sign-In を用いた本番実装。
class FirebaseCloudAuthProvider implements CloudAuthProvider {
  FirebaseCloudAuthProvider({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _googleSignIn = googleSignIn ?? GoogleSignIn();

  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;

  static CloudUser? _fromFirebase(User? user) {
    if (user == null) {
      return null;
    }
    return CloudUser(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      photoUrl: user.photoURL,
    );
  }

  @override
  bool get isConfigured => true;

  @override
  CloudUser? get currentUser => _fromFirebase(_auth.currentUser);

  @override
  Stream<CloudUser?> get authStateChanges =>
      _auth.authStateChanges().map(_fromFirebase);

  @override
  Future<CloudSignInResult> signInWithGoogle() async {
    try {
      UserCredential credential;
      if (kIsWeb) {
        final provider = GoogleAuthProvider();
        provider.addScope('email');
        provider.addScope('profile');
        credential = await _auth.signInWithPopup(provider);
      } else {
        final account = await _googleSignIn.signIn();
        if (account == null) {
          return const CloudSignInResult(
            status: CloudSignInStatus.cancelled,
            messageJa: 'ログインをキャンセルしました。',
          );
        }
        final googleAuth = await account.authentication;
        final oauthCredential = GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        credential = await _auth.signInWithCredential(oauthCredential);
      }
      final user = _fromFirebase(credential.user);
      if (user == null) {
        return const CloudSignInResult(
          status: CloudSignInStatus.failed,
          messageJa: 'ユーザー情報を取得できませんでした。',
        );
      }
      return CloudSignInResult(
        status: CloudSignInStatus.signedIn,
        user: user,
      );
    } on FirebaseAuthException catch (e) {
      if (e.code == 'popup-closed-by-user' ||
          e.code == 'cancelled-popup-request' ||
          e.code == 'canceled') {
        return const CloudSignInResult(
          status: CloudSignInStatus.cancelled,
          messageJa: 'ログインをキャンセルしました。',
        );
      }
      return CloudSignInResult(
        status: CloudSignInStatus.failed,
        messageJa: 'ログインに失敗しました（${e.code}）。時間をおいて再度お試しください。',
      );
    } catch (_) {
      return const CloudSignInResult(
        status: CloudSignInStatus.failed,
        messageJa: 'Google ログイン中にエラーが発生しました。通信環境と Firebase 設定を確認してください。',
      );
    }
  }

  @override
  Future<void> signOut() async {
    try {
      if (!kIsWeb) {
        await _googleSignIn.signOut();
      }
    } catch (_) {
      // GoogleSignIn 側のサインアウト失敗でも Firebase Auth のサインアウトを継続する
    }
    await _auth.signOut();
  }

  @override
  void dispose() {}
}

/// テスト用のインメモリ認証プロバイダー。
class InMemoryCloudAuthProvider implements CloudAuthProvider {
  InMemoryCloudAuthProvider({
    this.isConfigured = true,
    CloudUser? initialUser,
    this.nextSignInUser,
    this.signInResultOverride,
  }) : _currentUser = initialUser;

  @override
  final bool isConfigured;
  CloudUser? _currentUser;
  CloudUser? nextSignInUser;
  CloudSignInResult? signInResultOverride;
  final StreamController<CloudUser?> _controller =
      StreamController<CloudUser?>.broadcast();

  @override
  CloudUser? get currentUser => _currentUser;

  @override
  Stream<CloudUser?> get authStateChanges => _controller.stream;

  void emitUser(CloudUser? user) {
    _currentUser = user;
    _controller.add(user);
  }

  @override
  Future<CloudSignInResult> signInWithGoogle() async {
    if (signInResultOverride != null) {
      final res = signInResultOverride!;
      if (res.isSuccess) {
        emitUser(res.user);
      }
      return res;
    }
    if (!isConfigured) {
      return const CloudSignInResult(
        status: CloudSignInStatus.notConfigured,
        messageJa: 'Firebase 未設定です',
      );
    }
    final user = nextSignInUser ??
        const CloudUser(
          uid: 'test_user_1',
          email: 'test@example.com',
          displayName: 'Test User',
        );
    emitUser(user);
    return CloudSignInResult(
      status: CloudSignInStatus.signedIn,
      user: user,
    );
  }

  @override
  Future<void> signOut() async {
    emitUser(null);
  }

  @override
  void dispose() {
    _controller.close();
  }
}
