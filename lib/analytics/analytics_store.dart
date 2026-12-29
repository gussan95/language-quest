import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'analytics_models.dart';

abstract class AnalyticsStore {
  Future<AnalyticsSnapshot> load();

  Future<void> save(AnalyticsSnapshot snapshot);
}

class SharedPreferencesAnalyticsStore implements AnalyticsStore {
  static const String storageKey = 'language_quest.analytics.v1';

  @override
  Future<AnalyticsSnapshot> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      return AnalyticsSnapshot.empty;
    }
    try {
      return AnalyticsSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      // 分析データの破損で学習機能を停止させない
      return AnalyticsSnapshot.empty;
    }
  }

  @override
  Future<void> save(AnalyticsSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(snapshot.toJson()));
  }
}

class InMemoryAnalyticsStore implements AnalyticsStore {
  InMemoryAnalyticsStore({AnalyticsSnapshot? initial})
      : _snapshot = initial ?? AnalyticsSnapshot.empty;

  AnalyticsSnapshot _snapshot;

  AnalyticsSnapshot get current => _snapshot;

  @override
  Future<AnalyticsSnapshot> load() async => _snapshot;

  @override
  Future<void> save(AnalyticsSnapshot snapshot) async {
    _snapshot = snapshot;
  }
}
