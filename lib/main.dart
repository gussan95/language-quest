import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'data/content_repository.dart';
import 'data/progress_store.dart';
import 'data/reminder_settings_store.dart';
import 'data/study_settings_store.dart';
import 'logic/progress_service.dart';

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
  runApp(
    LanguageQuestApp(
      content: content,
      progressService: progressService,
      settingsService: settingsService,
      reminderSettingsService: reminderSettingsService,
    ),
  );
}
