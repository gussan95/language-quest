import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'analytics/analytics_service.dart';
import 'analytics/analytics_store.dart';
import 'app.dart';
import 'data/content_repository.dart';
import 'data/progress_store.dart';
import 'data/reminder_settings_store.dart';
import 'data/study_settings_store.dart';
import 'logic/progress_service.dart';
import 'sync/cloud_auth_provider.dart';
import 'sync/cloud_sync_backend.dart';
import 'sync/firebase_bootstrap.dart';
import 'sync/sync_coordinator.dart';
import 'sync/sync_outbox_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final content = await ContentRepository.loadFromAssets(rootBundle);
  final progressService = await ProgressService.load(
    SharedPreferencesProgressStore(),
    content: content,
  );
  final settingsService = await StudySettingsService.load(
    SharedPreferencesStudySettingsStore(),
  );
  final reminderSettingsService = await ReminderSettingsService.load(
    SharedPreferencesReminderSettingsStore(),
  );

  // Firebase はクライアント設定（--dart-define）が揃っている場合のみ初期化する。
  // 未設定時は例外を出さず、完全なローカルモードで起動する。
  final firebaseResult = await FirebaseBootstrap.tryInitialize();
  final CloudAuthProvider authProvider = firebaseResult.isReady
      ? FirebaseCloudAuthProvider()
      : const UnconfiguredCloudAuthProvider();
  final CloudSyncBackend syncBackend = firebaseResult.isReady
      ? FirestoreSyncBackend()
      : const UnconfiguredCloudSyncBackend();
  final outboxStore = SharedPreferencesSyncOutboxStore();
  final syncCoordinator = SyncCoordinator(
    content: content,
    progressService: progressService,
    authProvider: authProvider,
    backend: syncBackend,
    outboxStore: outboxStore,
  );
  await syncCoordinator.initialize();

  final analyticsService = AnalyticsService(
    store: SharedPreferencesAnalyticsStore(),
    deviceId: syncCoordinator.deviceId,
  );
  await analyticsService.load();

  runApp(
    LanguageQuestApp(
      content: content,
      progressService: progressService,
      settingsService: settingsService,
      reminderSettingsService: reminderSettingsService,
      syncCoordinator: syncCoordinator,
      analyticsService: analyticsService,
    ),
  );
}
