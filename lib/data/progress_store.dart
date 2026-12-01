import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/progress.dart';

class ProgressLoadException implements Exception {
  const ProgressLoadException([this.cause]);

  final Object? cause;

  @override
  String toString() => 'ProgressLoadException: ${cause ?? '学習データを読み込めませんでした'}';
}

class ProgressSaveException implements Exception {
  const ProgressSaveException([this.message = '学習データを保存できませんでした']);

  final String message;

  @override
  String toString() => 'ProgressSaveException: $message';
}

/// 学習状況の保存先。テストでは差し替えられる。
abstract class ProgressStore {
  Future<Progress> load();

  /// 失敗した場合は例外を投げる。
  Future<void> save(Progress progress);
}

/// 復元を実行する直前に現在の学習データを自動退避する補助インターフェース。
abstract class PreRestoreBackupStore {
  Future<void> savePreRestoreBackup(Progress progress);
}

/// SharedPreferencesに学習状況全体を1つのJSON文字列として保存する。
/// 1回の書き込みで学習状況全体を同時に保存できる。
class SharedPreferencesProgressStore
    implements ProgressStore, PreRestoreBackupStore {
  static const String storageKey = 'language_quest.progress.v1';
  static const String corruptedBackupKey =
      'language_quest.progress.corrupted_backup';
  static const String preRestoreBackupKey =
      'language_quest.progress.pre_restore_backup';

  @override
  Future<Progress> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null) {
      return Progress.empty;
    }
    try {
      return Progress.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      await prefs.setString(corruptedBackupKey, raw);
      throw ProgressLoadException(e);
    }
  }

  @override
  Future<void> save(Progress progress) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(storageKey, jsonEncode(progress.toJson()));
    if (!ok) {
      throw const ProgressSaveException();
    }
  }

  @override
  Future<void> savePreRestoreBackup(Progress progress) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(
      preRestoreBackupKey,
      jsonEncode(progress.toJson()),
    );
    if (!ok) {
      throw const ProgressSaveException('復元前の学習データを退避できませんでした');
    }
  }
}
