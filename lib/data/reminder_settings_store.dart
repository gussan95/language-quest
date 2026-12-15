import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/reminder_settings.dart';

/// 学習コース・復習通知設定の保存先。学習データ（Progress v5）とは別キーで管理する。
abstract class ReminderSettingsStore {
  Future<ReminderSettings> load();

  Future<bool> save(ReminderSettings settings);
}

class InMemoryReminderSettingsStore implements ReminderSettingsStore {
  InMemoryReminderSettingsStore([
    ReminderSettings initial = const ReminderSettings(),
  ]) : _settings = initial;

  ReminderSettings _settings;

  @override
  Future<ReminderSettings> load() async => _settings;

  @override
  Future<bool> save(ReminderSettings settings) async {
    _settings = settings;
    return true;
  }
}

class SharedPreferencesReminderSettingsStore implements ReminderSettingsStore {
  static const String storageKey = 'language_quest.reminder_settings.v1';

  @override
  Future<ReminderSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      return const ReminderSettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const ReminderSettings();
      }
      return ReminderSettings.fromJson(decoded);
    } catch (_) {
      return const ReminderSettings();
    }
  }

  @override
  Future<bool> save(ReminderSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(storageKey, jsonEncode(settings.toJson()));
    } catch (_) {
      return false;
    }
  }
}

/// 学習コース・通知・一時停止・おやすみ時間設定を保持・保存するサービス。
class ReminderSettingsService extends ChangeNotifier {
  ReminderSettingsService._(this._store, this._settings);

  factory ReminderSettingsService.inMemory({
    ReminderSettings initial = const ReminderSettings(),
  }) {
    return ReminderSettingsService._(
      InMemoryReminderSettingsStore(initial),
      initial,
    );
  }

  static Future<ReminderSettingsService> load(
    ReminderSettingsStore store,
  ) async {
    final loaded = await store.load();
    return ReminderSettingsService._(store, loaded);
  }

  final ReminderSettingsStore _store;
  ReminderSettings _settings;

  ReminderSettings get settings => _settings;

  LearningCourse get course => _settings.course;

  bool get courseSelected => _settings.courseSelected;

  QuietHours get quietHours => _settings.quietHours;

  bool get widgetPromptDismissed => _settings.widgetPromptDismissed;

  Future<bool> _update(ReminderSettings next) async {
    final ok = await _store.save(next);
    if (!ok) {
      return false;
    }
    _settings = next;
    notifyListeners();
    return true;
  }

  Future<bool> setCourse(LearningCourse course) {
    return _update(_settings.copyWith(
      course: course,
      courseSelected: true,
    ));
  }

  Future<bool> pauseFor(PauseDuration duration, DateTime now) {
    if (duration == PauseDuration.untilManual) {
      return _update(_settings.copyWith(
        pausedIndefinitely: true,
        pauseUntil: () => null,
      ));
    }
    final until = duration.resolveUntil(now);
    return _update(_settings.copyWith(
      pausedIndefinitely: false,
      pauseUntil: () => until,
    ));
  }

  Future<bool> resumePause() {
    return _update(_settings.copyWith(
      pausedIndefinitely: false,
      pauseUntil: () => null,
    ));
  }

  Future<bool> setQuietHours(QuietHours quietHours) {
    return _update(_settings.copyWith(quietHours: quietHours));
  }

  Future<bool> recordActivePrompt(DateTime at) {
    return _update(_settings.copyWith(lastActivePromptAt: () => at));
  }

  Future<bool> dismissWidgetPrompt() {
    if (_settings.widgetPromptDismissed) {
      return Future.value(true);
    }
    return _update(_settings.copyWith(widgetPromptDismissed: true));
  }

  Future<void> reload() async {
    final loaded = await _store.load();
    if (loaded != _settings) {
      _settings = loaded;
      notifyListeners();
    }
  }
}
