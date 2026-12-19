import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/reminder_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/reminder_rules.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/reminder_settings.dart';
import 'package:language_quest/reminder/reminder_bridge.dart';
import 'package:language_quest/reminder/reminder_coordinator.dart';
import 'package:language_quest/reminder/reminder_models.dart';

import 'helpers.dart';

class FakeReminderBridge implements ReminderBridge {
  bool supported = true;
  bool notificationsGranted = true;
  bool overlayGranted = false;
  bool canPinWidget = true;
  final List<ReminderSyncPayload> syncedPayloads = [];
  int cancelCount = 0;
  int? lastNativePromptAtMs;

  final StreamController<PendingLaunchAction> _actions =
      StreamController<PendingLaunchAction>.broadcast();

  @override
  bool get isSupported => supported;

  @override
  Stream<PendingLaunchAction> get launchActions => _actions.stream;

  void emitAction(PendingLaunchAction action) => _actions.add(action);

  @override
  Future<PendingLaunchAction?> consumeInitialLaunchAction() async => null;

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async =>
      ReminderPermissionStatus(
        isSupported: supported,
        notificationsGranted: notificationsGranted,
        overlayGranted: overlayGranted,
        canPinWidget: canPinWidget,
      );

  @override
  Future<bool> requestNotificationPermission() async => notificationsGranted;

  @override
  Future<bool> openNotificationSettings() async => true;

  @override
  Future<bool> openOverlayPermissionSettings() async => true;

  @override
  Future<bool> openExactAlarmSettings() async => true;

  @override
  Future<bool> requestPinWidget() async => canPinWidget;

  @override
  Future<void> syncState(ReminderSyncPayload payload) async {
    syncedPayloads.add(payload);
  }

  @override
  Future<void> cancelNotification() async {
    cancelCount++;
  }

  @override
  Future<void> setRuntimeFlags({
    bool? inAppStudyActive,
    bool? quickReviewOpen,
  }) async {}

  @override
  Future<void> finishQuickReviewHost() async {}

  @override
  Future<int?> pullLastNativePromptAtMs() async => lastNativePromptAtMs;

  @override
  void dispose() {
    _actions.close();
  }
}

void main() {
  final content = ContentRepository(
    items: [
      for (var i = 1; i <= 10; i++) item('item_$i'),
    ],
    questions: [
      for (var i = 1; i <= 10; i++) question('q_$i', ['item_$i']),
    ],
  );

  test('段階1〜5・初回復習待ち・即復習・未学習・学習途中・出題しないは通知対象にならず段階6〜15のみ対象になる', () {
    final now = DateTime.utc(2026, 6, 1, 12);
    // 段階1〜5（index 0〜4）は数日期限超過していても通知対象外
    final overdueShort = now.subtract(const Duration(days: 5));
    final progress = Progress(
      states: {
        // item_1: 段階1 (15秒) 期限超過
        'item_1': learnedState('item_1', stage: 0, nextReviewAt: overdueShort),
        // item_2: 段階5 (10分) 期限超過
        'item_2': learnedState('item_2', stage: 4, nextReviewAt: overdueShort),
        // item_3: 初回復習待ち
        'item_3': readyForReviewState('item_3'),
        // item_4: 即復習キュー
        'item_4': queuedState('item_4', queuedAt: overdueShort),
        // item_5: 段階6 (30分) 期限到達 -> 通知対象!
        'item_5': learnedState('item_5', stage: 5, nextReviewAt: now),
        // item_6: 段階9 (8時間) 期限到達 -> 通知対象!
        'item_6': learnedState('item_6', stage: 8, nextReviewAt: overdueShort),
        // item_7: 段階15 (90日) 期限到達だが「出題しない」 -> 除外!
        'item_7': learnedState('item_7', stage: 14, nextReviewAt: now),
        // item_8: 段階7 (1時間) だがまだ期限前 -> 非対象
        'item_8': learnedState(
          'item_8',
          stage: 6,
          nextReviewAt: now.add(const Duration(minutes: 20)),
        ),
        // item_9: 未学習（状態なし）
        // item_10: 学習途中（learned=false）
        'item_10': MemoryState.initial('item_10'),
      },
      excludedItemIds: const {'item_7'},
    );

    final eligibleDue = ReminderRules.notificationEligibleDueIds(
      content: content,
      progress: progress,
      now: now,
    );
    expect(eligibleDue, {'item_5', 'item_6'});

    final upcoming = ReminderRules.upcomingNotificationDueTimes(
      content: content,
      progress: progress,
      now: now,
    );
    expect(upcoming, [now.add(const Duration(minutes: 20))]);
  });

  test('ウィジェット集計は短期・初回復習・即復習を含み重複カウントせず未学習・出題しないを除外する', () {
    final now = DateTime.utc(2026, 6, 1, 12);
    final progress = Progress(
      states: {
        'item_1': learnedState('item_1', stage: 0, nextReviewAt: now), // 段階1到達
        'item_2': readyForReviewState('item_2'), // 初回復習待ち
        'item_3': queuedState('item_3', queuedAt: now), // 即復習
        'item_4': learnedState('item_4', stage: 8, nextReviewAt: now), // 段階9到達
        'item_5': learnedState('item_5', stage: 6, nextReviewAt: now), // 出題しない
        'item_6': learnedState(
          'item_6',
          stage: 3,
          nextReviewAt: now.add(const Duration(minutes: 2)),
        ),
      },
      excludedItemIds: const {'item_5'},
    );

    final snap = ReminderRules.buildWidgetSnapshot(
      content: content,
      progress: progress,
      now: now,
    );
    expect(snap.dueCount, 4); // item_1..item_4
    expect(snap.learnedCount, 5); // item_1..item_4 + item_6
    expect(snap.state, WidgetDisplayState.hasReviews);
    expect(snap.upcomingReviewTimes, [now.add(const Duration(minutes: 2))]);

    // すべて完了時は次回予定時刻を表示
    final doneSnap = ReminderRules.buildWidgetSnapshot(
      content: content,
      progress: Progress(states: {
        'item_6': learnedState(
          'item_6',
          stage: 3,
          nextReviewAt: now.add(const Duration(minutes: 3)),
        ),
      }),
      now: now,
    );
    expect(doneSnap.dueCount, 0);
    expect(doneSnap.learnedCount, 1);
    expect(doneSnap.state, WidgetDisplayState.allCompleted);
    expect(doneSnap.nextReviewAt, now.add(const Duration(minutes: 3)));

    // 学習済み単語 0 語時は新規学習案内
    final emptySnap = ReminderRules.buildWidgetSnapshot(
      content: content,
      progress: Progress.empty,
      now: now,
    );
    expect(emptySnap.state, WidgetDisplayState.noLearnedWords);
  });

  test('のんびり・通常・努力コースの案内判定、15分間隔制限、端末条件・フォールバックが仕様どおり動作する', () {
    final now = DateTime(2026, 6, 1, 14, 0);
    const readyDevice = DevicePromptState(
      screenInteractive: true,
      deviceUnlocked: true,
      inCall: false,
      doNotDisturb: false,
      inAppStudyActive: false,
      quickReviewOpen: false,
      hasNotificationPermission: true,
      hasOverlayPermission: true,
    );

    // のんびりコース: 通知・ポップアップなし
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.relaxed),
        eligibleDueCount: 3,
        now: now,
        device: readyDevice,
      ),
      ActivePromptAction.none,
    );

    // 通常コース: 通知のみ
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.standard),
        eligibleDueCount: 3,
        now: now,
        device: readyDevice,
      ),
      ActivePromptAction.notify,
    );

    // 努力コース: 全条件一致で自動ポップアップ
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.effort),
        eligibleDueCount: 3,
        now: now,
        device: readyDevice,
      ),
      ActivePromptAction.autoPopup,
    );

    // 15分間隔制限: 14分後は none、15分後は再開
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: ReminderSettings(
          course: LearningCourse.effort,
          lastActivePromptAt: now.subtract(const Duration(minutes: 14)),
        ),
        eligibleDueCount: 3,
        now: now,
        device: readyDevice,
      ),
      ActivePromptAction.none,
    );
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: ReminderSettings(
          course: LearningCourse.effort,
          lastActivePromptAt: now.subtract(const Duration(minutes: 15)),
        ),
        eligibleDueCount: 3,
        now: now,
        device: readyDevice,
      ),
      ActivePromptAction.autoPopup,
    );

    // 画面消灯 / ロック / 通話中 / DND / オーバーレイ権限不足 -> 通知へフォールバック
    for (final restricted in [
      const DevicePromptState(screenInteractive: false, hasOverlayPermission: true),
      const DevicePromptState(deviceUnlocked: false, hasOverlayPermission: true),
      const DevicePromptState(inCall: true, hasOverlayPermission: true),
      const DevicePromptState(doNotDisturb: true, hasOverlayPermission: true),
      const DevicePromptState(hasOverlayPermission: false),
    ]) {
      expect(
        ReminderRules.evaluateActivePrompt(
          settings: const ReminderSettings(course: LearningCourse.effort),
          eligibleDueCount: 3,
          now: now,
          device: restricted,
        ),
        ActivePromptAction.notify,
      );
    }

    // アプリ内学習中・クイック復習表示中は通知もポップアップも抑止
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.effort),
        eligibleDueCount: 3,
        now: now,
        device: const DevicePromptState(
          inAppStudyActive: true,
          hasOverlayPermission: true,
        ),
      ),
      ActivePromptAction.none,
    );
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.standard),
        eligibleDueCount: 3,
        now: now,
        device: const DevicePromptState(quickReviewOpen: true),
      ),
      ActivePromptAction.none,
    );

    // 既に通知が表示されている場合は通常コース・努力コース（フォールバック）とも新規通知を送らない
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.standard),
        eligibleDueCount: 3,
        now: now,
        device: const DevicePromptState(notificationAlreadyDisplayed: true),
      ),
      ActivePromptAction.none,
    );
    expect(
      ReminderRules.evaluateActivePrompt(
        settings: const ReminderSettings(course: LearningCourse.effort),
        eligibleDueCount: 3,
        now: now,
        device: const DevicePromptState(
          hasOverlayPermission: false,
          notificationAlreadyDisplayed: true,
        ),
      ),
      ActivePromptAction.none,
    );
  });

  test('おやすみ時間・一時停止を考慮した次回案内予定時刻と集約・消去同期を検証する', () async {
    final now = DateTime(2026, 6, 1, 23, 10);
    final settings = ReminderSettings(
      course: LearningCourse.standard,
      courseSelected: true,
      quietHours: const QuietHours(
        enabled: true,
        startMinutes: 23 * 60,
        endMinutes: 8 * 60,
      ),
      lastActivePromptAt: now.subtract(const Duration(minutes: 20)),
    );
    // おやすみ時間中は翌朝 08:00 に集約スケジュールされる
    expect(
      ReminderRules.nextAllowedPromptAt(
        settings: settings,
        candidateAt: now,
        now: now,
      ),
      DateTime(2026, 6, 2, 8, 0),
    );

    final progressService = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'item_1': learnedState('item_1', stage: 6, nextReviewAt: now),
        'item_2': learnedState('item_2', stage: 7, nextReviewAt: now),
      })),
      clock: FakeClock(now).call,
    );
    final reminderService = ReminderSettingsService.inMemory(initial: settings);
    final bridge = FakeReminderBridge();
    final coordinator = ReminderCoordinator(
      content: content,
      progressService: progressService,
      settingsService: reminderService,
      bridge: bridge,
    );
    addTearDown(coordinator.dispose);

    await coordinator.syncAll();
    expect(bridge.syncedPayloads.last.dueNotificationCount, 2);
    expect(bridge.cancelCount, 0);

    // 学習データリセットで 0 語になると自動同期で通知キャンセルが呼ばれる
    await progressService.reset();
    await coordinator.syncAll();
    expect(bridge.syncedPayloads.last.dueNotificationCount, 0);
    expect(bridge.cancelCount, greaterThanOrEqualTo(1));
  });
}
