import 'package:flutter/widgets.dart';

import 'reminder_bridge_platform.dart' as platform;
import 'reminder_coordinator.dart';
import 'reminder_models.dart';

/// Android ネイティブの通知・ウィジェット・オーバーレイ連携ブリッジ。
abstract class ReminderBridge {
  factory ReminderBridge.platform() => platform.createReminderBridge();

  bool get isSupported;

  Stream<PendingLaunchAction> get launchActions;

  Future<PendingLaunchAction?> consumeInitialLaunchAction();

  Future<ReminderPermissionStatus> getPermissionStatus();

  Future<bool> requestNotificationPermission();

  Future<bool> openNotificationSettings();

  Future<bool> openOverlayPermissionSettings();

  Future<bool> openExactAlarmSettings();

  Future<bool> requestPinWidget();

  Future<void> syncState(ReminderSyncPayload payload);

  Future<void> cancelNotification();

  Future<void> setRuntimeFlags({
    bool? inAppStudyActive,
    bool? quickReviewOpen,
  });

  Future<void> finishQuickReviewHost();

  /// 通知の「後で復習」などネイティブ側で記録された最新の案内時刻を取得する（ミリ秒）。
  Future<int?> pullLastNativePromptAtMs();

  void dispose();
}

/// 画面から [ReminderCoordinator] を取得するための InheritedWidget。
class ReminderScope extends InheritedWidget {
  const ReminderScope({
    super.key,
    required this.coordinator,
    required super.child,
  });

  final ReminderCoordinator coordinator;

  static ReminderCoordinator? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReminderScope>()?.coordinator;

  @override
  bool updateShouldNotify(ReminderScope oldWidget) =>
      coordinator != oldWidget.coordinator;
}
