import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/reminder_settings_store.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/reminder_settings.dart';
import 'package:language_quest/models/study_settings.dart';
import 'package:language_quest/reminder/reminder_bridge.dart';
import 'package:language_quest/reminder/reminder_models.dart';

import 'fake_speech.dart';
import 'helpers.dart';

class _TestSettingsBridge implements ReminderBridge {
  _TestSettingsBridge({
    this.notificationsGranted = false,
    this.overlayGranted = false,
    this.canPinWidget = true,
    this.exactAlarmAllowed = false,
  });

  bool notificationsGranted;
  bool overlayGranted;
  bool canPinWidget;
  bool exactAlarmAllowed;
  int requestPermissionCalls = 0;
  int openOverlaySettingsCalls = 0;
  int openExactAlarmSettingsCalls = 0;
  int pinWidgetCalls = 0;
  final List<ReminderSyncPayload> syncPayloads = [];
  final StreamController<PendingLaunchAction> _controller =
      StreamController<PendingLaunchAction>.broadcast();

  @override
  bool get isSupported => true;

  @override
  Stream<PendingLaunchAction> get launchActions => _controller.stream;

  @override
  Future<PendingLaunchAction?> consumeInitialLaunchAction() async => null;

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async =>
      ReminderPermissionStatus(
        isSupported: true,
        notificationsGranted: notificationsGranted,
        overlayGranted: overlayGranted,
        canPinWidget: canPinWidget,
        exactAlarmAllowed: exactAlarmAllowed,
      );

  @override
  Future<bool> requestNotificationPermission() async {
    requestPermissionCalls++;
    return notificationsGranted;
  }

  @override
  Future<bool> openNotificationSettings() async => true;

  @override
  Future<bool> openOverlayPermissionSettings() async {
    openOverlaySettingsCalls++;
    return true;
  }

  @override
  Future<bool> openExactAlarmSettings() async {
    openExactAlarmSettingsCalls++;
    return true;
  }

  @override
  Future<bool> requestPinWidget() async {
    pinWidgetCalls++;
    return canPinWidget;
  }

  @override
  Future<void> syncState(ReminderSyncPayload payload) async {
    syncPayloads.add(payload);
  }

  @override
  Future<void> cancelNotification() async {}

  @override
  Future<void> setRuntimeFlags({
    bool? inAppStudyActive,
    bool? quickReviewOpen,
  }) async {}

  @override
  Future<void> finishQuickReviewHost() async {}

  @override
  Future<int?> pullLastNativePromptAtMs() async => null;

  @override
  void dispose() {
    _controller.close();
  }
}

void main() {
  final content = ContentRepository(
    items: [item('agua'), item('pan')],
    questions: [
      question('q_agua', ['agua'], answer: 'agua'),
      question('q_pan', ['pan'], answer: 'pan'),
    ],
  );

  testWidgets('設定画面でコース変更・権限拒否時も学習可能・一時停止・おやすみ時間・ウィジェット却下が動作する', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 2880);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final clock = FakeClock(DateTime(2026, 6, 1, 14));
    final progressService = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'agua': learnedState('agua', stage: 6, nextReviewAt: clock.now),
      })),
      clock: clock.call,
      content: content,
    );
    final reminderSettings = ReminderSettingsService.inMemory();
    final bridge = _TestSettingsBridge(
      notificationsGranted: false,
      overlayGranted: false,
      canPinWidget: true,
      exactAlarmAllowed: false,
    );
    addTearDown(bridge.dispose);

    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: progressService,
      settingsService: StudySettingsService.inMemory(
        initial: const StudySettings(preferredMode: StudyMode.typing),
      ),
      reminderSettingsService: reminderSettings,
      reminderBridge: bridge,
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.pumpAndSettle();

    // 学習済み単語あり＆未却下なのでホーム画面にウィジェット案内が表示され、後で設定で消える
    expect(find.byKey(const Key('homeWidgetPromptCard')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('homeDismissWidgetButton')));
    await tester.tap(find.byKey(const Key('homeDismissWidgetButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeWidgetPromptCard')), findsNothing);
    expect(reminderSettings.widgetPromptDismissed, isTrue);

    // 設定画面を開く
    await tester.tap(find.byKey(const Key('settingsButton')));
    await tester.pumpAndSettle();

    // 初回選択時は通常コースにおすすめバッジが出ている
    expect(find.text('初回おすすめ'), findsOneWidget);
    expect(find.text('もっと気軽に復習しませんか？'), findsOneWidget);

    // 通常コースをタップ -> 説明ダイアログが出るが「今は許可しない」を選んでも設定完了し学習も継続可能
    await tester.tap(find.byKey(const Key('courseCard_standard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notificationPermissionExplainDialog')),
        findsOneWidget);
    await tester.tap(find.text('今は許可しない'));
    await tester.pumpAndSettle();
    expect(reminderSettings.course, LearningCourse.standard);
    expect(reminderSettings.courseSelected, isTrue);

    // 努力コースをタップ -> 通知・オーバーレイの両方説明が表示される
    await tester.tap(find.byKey(const Key('courseCard_effort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今は許可しない'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('overlayPermissionExplainDialog')), findsOneWidget);
    await tester.tap(find.text('設定を開く'));
    await tester.pumpAndSettle();
    expect(bridge.openOverlaySettingsCalls, 1);
    expect(reminderSettings.course, LearningCourse.effort);

    // おやすみ時間をオンにできる
    await tester.ensureVisible(find.byKey(const Key('quietHoursSwitch')));
    await tester.tap(find.byKey(const Key('quietHoursSwitch')));
    await tester.pumpAndSettle();
    expect(reminderSettings.quietHours.enabled, isTrue);
    expect(find.byKey(const Key('quietStartButton')), findsOneWidget);
    expect(find.byKey(const Key('quietEndButton')), findsOneWidget);

    // 一時停止を設定・解除できる
    await tester.ensureVisible(find.byKey(const Key('pauseNotificationsTile')));
    await tester.tap(find.byKey(const Key('pauseNotificationsTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pauseOption_minutes30')));
    await tester.pumpAndSettle();
    expect(reminderSettings.settings.isPausedAt(clock.now), isTrue);

    await tester.ensureVisible(find.byKey(const Key('resumePauseTile')));
    await tester.tap(find.byKey(const Key('resumePauseTile')));
    await tester.pumpAndSettle();
    expect(reminderSettings.settings.isPausedAt(clock.now), isFalse);

    // 正確な時刻での自動更新（アラームとリマインダー）設定を開ける
    await tester.ensureVisible(find.byKey(const Key('exactAlarmPermissionTile')));
    expect(find.byKey(const Key('exactAlarmPermissionTile')), findsOneWidget);
    await tester.tap(find.byKey(const Key('exactAlarmPermissionTile')));
    await tester.pumpAndSettle();
    expect(bridge.openExactAlarmSettingsCalls, 1);

    // 戻る（通知権限拒否でもホーム画面から通常学習が問題なく開始できる）
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('startRetentionButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    expect(find.text('問題 1'), findsOneWidget);
  });

  testWidgets('Webなど非Android環境では非対応カードを表示し、Android専用APIを呼ばない', (tester) async {
    tester.view.physicalSize = const Size(1440, 2880);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final clock = FakeClock(DateTime(2026, 6, 1, 14));
    final progressService = await ProgressService.load(
      InMemoryProgressStore(Progress.empty),
      clock: clock.call,
      content: content,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: progressService,
      speech: fakeSpeech(),
    ));
    await tester.pumpAndSettle();

    // NoOp bridge のためホームに Android 専用チップやウィジェットカードは出ない
    expect(find.byKey(const Key('courseStatusChip')), findsNothing);
    expect(find.byKey(const Key('homeWidgetPromptCard')), findsNothing);

    await tester.tap(find.byKey(const Key('settingsButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('platformNoticeCard')), findsOneWidget);
  });

  testWidgets('バックアップ復元後にウィジェットと通知状態が最新データへ自動再同期される', (tester) async {
    tester.view.physicalSize = const Size(1440, 2880);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final clock = FakeClock(DateTime(2026, 6, 1, 14));
    final backupSource = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'agua': learnedState('agua', stage: 6, nextReviewAt: clock.now),
        'pan': learnedState('pan', stage: 0, nextReviewAt: clock.now),
      })),
      clock: clock.call,
      content: content,
    );
    final backupJson = backupSource.exportJson();

    final progressService = await ProgressService.load(
      InMemoryProgressStore(Progress.empty),
      clock: clock.call,
      content: content,
    );
    final bridge = _TestSettingsBridge(
      notificationsGranted: true,
      overlayGranted: false,
      canPinWidget: true,
    );
    addTearDown(bridge.dispose);

    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: progressService,
      reminderSettingsService: ReminderSettingsService.inMemory(
        initial: const ReminderSettings(
          course: LearningCourse.standard,
          courseSelected: true,
        ),
      ),
      reminderBridge: bridge,
      speech: fakeSpeech(),
    ));
    await tester.pumpAndSettle();

    expect(bridge.syncPayloads.last.widgetDueCount, 0);
    expect(bridge.syncPayloads.last.dueNotificationCount, 0);

    await progressService.importJson(backupJson);
    await tester.pumpAndSettle();

    // 復元後の最新データ（ウィジェット 2語、通知対象 段階7 1語）が自動再同期される
    expect(bridge.syncPayloads.last.widgetDueCount, 2);
    expect(bridge.syncPayloads.last.dueNotificationCount, 1);
  });
}
