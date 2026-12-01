import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_settings.dart';
import 'platform_info.dart';

/// 学習設定の保存先。学習データ（Progress v4）とは別キーで管理する。
abstract class StudySettingsStore {
  Future<StudySettings> load();

  Future<bool> save(StudySettings settings);
}

class InMemoryStudySettingsStore implements StudySettingsStore {
  InMemoryStudySettingsStore([StudySettings initial = const StudySettings()])
      : _settings = initial;

  StudySettings _settings;

  @override
  Future<StudySettings> load() async => _settings;

  @override
  Future<bool> save(StudySettings settings) async {
    _settings = settings;
    return true;
  }
}

class SharedPreferencesStudySettingsStore implements StudySettingsStore {
  static const String storageKey = 'language_quest.study_settings.v1';

  @override
  Future<StudySettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      return const StudySettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const StudySettings();
      }
      return StudySettings.fromJson(decoded);
    } catch (_) {
      return const StudySettings();
    }
  }

  @override
  Future<bool> save(StudySettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(storageKey, jsonEncode(settings.toJson()));
    } catch (_) {
      return false;
    }
  }
}

/// 学習モード設定を保持・保存するサービス。
class StudySettingsService extends ChangeNotifier {
  StudySettingsService._(
    this._store,
    this._settings, {
    required bool isMobile,
  }) : _isMobile = isMobile;

  factory StudySettingsService.inMemory({
    StudySettings initial = const StudySettings(),
    bool? isMobile,
  }) {
    return StudySettingsService._(
      InMemoryStudySettingsStore(initial),
      initial,
      isMobile: isMobile ?? isMobileDevice(),
    );
  }

  static Future<StudySettingsService> load(
    StudySettingsStore store, {
    bool? isMobile,
  }) async {
    final loaded = await store.load();
    return StudySettingsService._(
      store,
      loaded,
      isMobile: isMobile ?? isMobileDevice(),
    );
  }

  final StudySettingsStore _store;
  final bool _isMobile;
  StudySettings _settings;

  bool get isMobile => _isMobile;

  StudySettings get settings => _settings;

  StudyMode get mode => _settings.resolvedMode(isMobile: _isMobile);

  bool get autoAdvanceOnCorrect => _settings.autoAdvanceOnCorrect;

  Future<bool> setMode(StudyMode mode) async {
    final next = _settings.copyWith(preferredMode: () => mode);
    final ok = await _store.save(next);
    if (!ok) {
      return false;
    }
    _settings = next;
    notifyListeners();
    return true;
  }

  Future<bool> setAutoAdvanceOnCorrect(bool value) async {
    final next = _settings.copyWith(autoAdvanceOnCorrect: value);
    final ok = await _store.save(next);
    if (!ok) {
      return false;
    }
    _settings = next;
    notifyListeners();
    return true;
  }
}
