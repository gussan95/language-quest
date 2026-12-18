import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'reminder_bridge.dart';
import 'reminder_models.dart';

ReminderBridge createReminderBridge() => _NativeReminderBridge();

class _NativeReminderBridge implements ReminderBridge {
  _NativeReminderBridge() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(_handleCall);
    }
  }

  static const MethodChannel _channel =
      MethodChannel('language_quest/reminder');

  final StreamController<PendingLaunchAction> _controller =
      StreamController<PendingLaunchAction>.broadcast();

  @override
  bool get isSupported => Platform.isAndroid;

  Future<dynamic> _handleCall(MethodCall call) async {
    if (call.method == 'onLaunchAction') {
      final raw = call.arguments;
      if (raw is Map<Object?, Object?>) {
        final action = PendingLaunchAction.fromMap(raw);
        if (action != null && !_controller.isClosed) {
          _controller.add(action);
        }
      }
    }
    return null;
  }

  @override
  Stream<PendingLaunchAction> get launchActions => _controller.stream;

  @override
  Future<PendingLaunchAction?> consumeInitialLaunchAction() async {
    if (!isSupported) {
      return null;
    }
    try {
      final raw =
          await _channel.invokeMethod<dynamic>('consumeInitialLaunchAction');
      if (raw is Map<Object?, Object?>) {
        return PendingLaunchAction.fromMap(raw);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async {
    if (!isSupported) {
      return ReminderPermissionStatus.unsupported;
    }
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('getPermissionStatus');
      if (raw == null) {
        return ReminderPermissionStatus.unsupported;
      }
      return ReminderPermissionStatus(
        isSupported: true,
        notificationsGranted: raw['notificationsGranted'] == true,
        overlayGranted: raw['overlayGranted'] == true,
        canPinWidget: raw['canPinWidget'] == true,
        exactAlarmAllowed: raw['exactAlarmAllowed'] == true,
      );
    } catch (_) {
      return ReminderPermissionStatus.unsupported;
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!isSupported) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>(
            'requestNotificationPermission',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openNotificationSettings() async {
    if (!isSupported) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>(
            'openNotificationSettings',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openOverlayPermissionSettings() async {
    if (!isSupported) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>(
            'openOverlayPermissionSettings',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openExactAlarmSettings() async {
    if (!isSupported) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>(
            'openExactAlarmSettings',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPinWidget() async {
    if (!isSupported) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>('requestPinWidget')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> syncState(ReminderSyncPayload payload) async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('syncState', payload.toMap());
    } catch (_) {}
  }

  @override
  Future<void> cancelNotification() async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('cancelNotification');
    } catch (_) {}
  }

  @override
  Future<void> setRuntimeFlags({
    bool? inAppStudyActive,
    bool? quickReviewOpen,
  }) async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setRuntimeFlags', {
        if (inAppStudyActive != null) 'inAppStudyActive': inAppStudyActive,
        if (quickReviewOpen != null) 'quickReviewOpen': quickReviewOpen,
      });
    } catch (_) {}
  }

  @override
  Future<void> finishQuickReviewHost() async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('finishQuickReviewHost');
    } catch (_) {}
  }

  @override
  Future<int?> pullLastNativePromptAtMs() async {
    if (!isSupported) {
      return null;
    }
    try {
      return await _channel.invokeMethod<int>('pullLastNativePromptAtMs');
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
    _controller.close();
  }
}
