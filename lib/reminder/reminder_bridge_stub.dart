import 'dart:async';

import 'reminder_bridge.dart';
import 'reminder_models.dart';

ReminderBridge createReminderBridge() => NoOpReminderBridge();

class NoOpReminderBridge implements ReminderBridge {
  final StreamController<PendingLaunchAction> _controller =
      StreamController<PendingLaunchAction>.broadcast();

  @override
  bool get isSupported => false;

  @override
  Stream<PendingLaunchAction> get launchActions => _controller.stream;

  @override
  Future<PendingLaunchAction?> consumeInitialLaunchAction() async => null;

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async =>
      ReminderPermissionStatus.unsupported;

  @override
  Future<bool> requestNotificationPermission() async => false;

  @override
  Future<bool> openNotificationSettings() async => false;

  @override
  Future<bool> openOverlayPermissionSettings() async => false;

  @override
  Future<bool> openExactAlarmSettings() async => false;

  @override
  Future<bool> requestPinWidget() async => false;

  @override
  Future<void> syncState(ReminderSyncPayload payload) async {}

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
