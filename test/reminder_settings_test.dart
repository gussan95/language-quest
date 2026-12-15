import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/reminder_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/reminder_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  test('既存ユーザー（未設定）は安全既定値（のんびり・未選択）で通知・ポップアップ無効', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPreferencesReminderSettingsStore();
    final service = await ReminderSettingsService.load(store);

    expect(service.course, LearningCourse.relaxed);
    expect(service.courseSelected, isFalse);
    expect(service.course.notificationsEnabled, isFalse);
    expect(service.course.autoPopupEnabled, isFalse);
  });

  test('コース選択・一時停止・おやすみ時間・ウィジェット案内却下が再起動後も維持される', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPreferencesReminderSettingsStore();
    final now = DateTime(2026, 6, 1, 14, 0);

    final s1 = await ReminderSettingsService.load(store);
    expect(await s1.setCourse(LearningCourse.effort), isTrue);
    expect(await s1.pauseFor(PauseDuration.hours3, now), isTrue);
    expect(
      await s1.setQuietHours(
        const QuietHours(
          enabled: true,
          startMinutes: 23 * 60,
          endMinutes: 8 * 60,
        ),
      ),
      isTrue,
    );
    expect(await s1.recordActivePrompt(now), isTrue);
    expect(await s1.dismissWidgetPrompt(), isTrue);

    // 再起動を想定して新しいサービスで再読み込み
    final s2 = await ReminderSettingsService.load(store);
    expect(s2.course, LearningCourse.effort);
    expect(s2.courseSelected, isTrue);
    expect(s2.settings.isPausedAt(now.add(const Duration(hours: 2))), isTrue);
    expect(s2.settings.isPausedAt(now.add(const Duration(hours: 3))), isFalse);
    expect(s2.quietHours.enabled, isTrue);
    expect(s2.quietHours.startMinutes, 23 * 60);
    expect(s2.quietHours.endMinutes, 8 * 60);
    expect(s2.settings.lastActivePromptAt, now);
    expect(s2.widgetPromptDismissed, isTrue);
  });

  test('一時停止の全期間（30分/1時間/3時間/今日いっぱい/手動再開）と解除が正しく動作する', () async {
    final service = ReminderSettingsService.inMemory();
    final now = DateTime(2026, 6, 1, 21, 30);

    await service.pauseFor(PauseDuration.minutes30, now);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 1, 21, 59)), isTrue);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 1, 22, 0)), isFalse);

    await service.pauseFor(PauseDuration.hours1, now);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 1, 22, 29)), isTrue);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 1, 22, 30)), isFalse);

    await service.pauseFor(PauseDuration.hours3, now);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 2, 0, 29)), isTrue);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 2, 0, 30)), isFalse);

    await service.pauseFor(PauseDuration.restOfToday, now);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 1, 23, 59)), isTrue);
    expect(service.settings.isPausedAt(DateTime(2026, 6, 2, 0, 0)), isFalse);

    await service.pauseFor(PauseDuration.untilManual, now);
    expect(service.settings.pausedIndefinitely, isTrue);
    expect(service.settings.isPausedAt(DateTime(2030, 1, 1)), isTrue);

    await service.resumePause();
    expect(service.settings.pausedIndefinitely, isFalse);
    expect(service.settings.isPausedAt(now), isFalse);
  });

  test('おやすみ時間（通常時間帯および日付またぎ 23:00〜翌08:00）を正確に判定する', () {
    const overnight = QuietHours(
      enabled: true,
      startMinutes: 23 * 60,
      endMinutes: 8 * 60,
    );
    expect(overnight.isOvernight, isTrue);
    expect(overnight.contains(DateTime(2026, 6, 1, 22, 59)), isFalse);
    expect(overnight.contains(DateTime(2026, 6, 1, 23, 0)), isTrue);
    expect(overnight.contains(DateTime(2026, 6, 2, 3, 15)), isTrue);
    expect(overnight.contains(DateTime(2026, 6, 2, 7, 59)), isTrue);
    expect(overnight.contains(DateTime(2026, 6, 2, 8, 0)), isFalse);

    expect(
      overnight.nextEndAfter(DateTime(2026, 6, 1, 23, 30)),
      DateTime(2026, 6, 2, 8, 0),
    );
    expect(
      overnight.nextEndAfter(DateTime(2026, 6, 2, 5, 10)),
      DateTime(2026, 6, 2, 8, 0),
    );
    expect(overnight.nextEndAfter(DateTime(2026, 6, 2, 8, 0)), isNull);

    const daytime = QuietHours(
      enabled: true,
      startMinutes: 12 * 60,
      endMinutes: 13 * 60,
    );
    expect(daytime.isOvernight, isFalse);
    expect(daytime.contains(DateTime(2026, 6, 1, 12, 30)), isTrue);
    expect(daytime.contains(DateTime(2026, 6, 1, 13, 0)), isFalse);
  });

  test('コース変更しても SRS・定着段階・学習履歴は一切変化しない', () async {
    final now = DateTime.utc(2026, 6, 1, 12);
    final initial = Progress(states: {
      'item_1': learnedState('item_1', stage: 6, nextReviewAt: now),
    });
    final progressService = await ProgressService.load(
      InMemoryProgressStore(initial),
      clock: FakeClock(now).call,
    );
    final reminderService = ReminderSettingsService.inMemory();

    await reminderService.setCourse(LearningCourse.standard);
    await reminderService.setCourse(LearningCourse.effort);
    await reminderService.setCourse(LearningCourse.relaxed);

    expect(progressService.progress, initial);
    expect(progressService.stateFor('item_1').reviewStage, 6);
    expect(progressService.stateFor('item_1').nextReviewAt, now);
  });
}
