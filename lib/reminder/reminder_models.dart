/// クイック復習・通知・ウィジェット連携用のデータモデル。
enum QuickReviewLaunchSource {
  widget('widget'),
  notification('notification'),
  autoPopup('auto_popup'),
  inApp('in_app');

  const QuickReviewLaunchSource(this.id);

  final String id;

  static QuickReviewLaunchSource fromId(String? raw) {
    for (final v in QuickReviewLaunchSource.values) {
      if (v.id == raw) {
        return v;
      }
    }
    return QuickReviewLaunchSource.inApp;
  }
}

enum PendingLaunchActionType {
  none('none'),
  quickReview('quick_review'),
  learn('learn'),
  pauseSheet('pause_sheet');

  const PendingLaunchActionType(this.id);

  final String id;

  static PendingLaunchActionType fromId(String? raw) {
    for (final v in PendingLaunchActionType.values) {
      if (v.id == raw) {
        return v;
      }
    }
    return PendingLaunchActionType.none;
  }
}

class PendingLaunchAction {
  const PendingLaunchAction({
    required this.type,
    this.source = QuickReviewLaunchSource.inApp,
  });

  final PendingLaunchActionType type;
  final QuickReviewLaunchSource source;

  static PendingLaunchAction? fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return null;
    }
    final type = PendingLaunchActionType.fromId(map['action'] as String?);
    if (type == PendingLaunchActionType.none) {
      return null;
    }
    return PendingLaunchAction(
      type: type,
      source: QuickReviewLaunchSource.fromId(map['source'] as String?),
    );
  }
}

class ReminderPermissionStatus {
  const ReminderPermissionStatus({
    required this.isSupported,
    required this.notificationsGranted,
    required this.overlayGranted,
    required this.canPinWidget,
    this.exactAlarmAllowed = false,
  });

  static const ReminderPermissionStatus unsupported = ReminderPermissionStatus(
    isSupported: false,
    notificationsGranted: false,
    overlayGranted: false,
    canPinWidget: false,
    exactAlarmAllowed: false,
  );

  final bool isSupported;
  final bool notificationsGranted;
  final bool overlayGranted;
  final bool canPinWidget;
  final bool exactAlarmAllowed;
}

/// Android ネイティブ（通知・アラーム・ウィジェット）へ渡す読み取り専用スナップショット。
class ReminderSyncPayload {
  const ReminderSyncPayload({
    required this.courseId,
    required this.pauseUntilMs,
    required this.pausedIndefinitely,
    required this.quietEnabled,
    required this.quietStartMinutes,
    required this.quietEndMinutes,
    required this.lastActivePromptMs,
    required this.syncedAtMs,
    required this.dueNotificationCount,
    required this.upcomingNotificationTimesMs,
    required this.nextScheduledPromptMs,
    required this.widgetDueCount,
    this.widgetDueFormCount = 0,
    required this.widgetLearnedCount,
    required this.widgetNextReviewMs,
    required this.widgetUpcomingTimesMs,
    required this.inAppStudyActive,
    required this.quickReviewOpen,
  });

  final String courseId;
  final int? pauseUntilMs;
  final bool pausedIndefinitely;
  final bool quietEnabled;
  final int quietStartMinutes;
  final int quietEndMinutes;
  final int? lastActivePromptMs;
  final int syncedAtMs;
  final int dueNotificationCount;
  final List<int> upcomingNotificationTimesMs;
  final int? nextScheduledPromptMs;
  final int widgetDueCount;
  final int widgetDueFormCount;
  final int widgetLearnedCount;
  final int? widgetNextReviewMs;
  final List<int> widgetUpcomingTimesMs;
  final bool inAppStudyActive;
  final bool quickReviewOpen;

  Map<String, dynamic> toMap() => {
        'course': courseId,
        'pauseUntilMs': pauseUntilMs,
        'pausedIndefinitely': pausedIndefinitely,
        'quietEnabled': quietEnabled,
        'quietStartMinutes': quietStartMinutes,
        'quietEndMinutes': quietEndMinutes,
        'lastActivePromptMs': lastActivePromptMs,
        'syncedAtMs': syncedAtMs,
        'dueNotificationCount': dueNotificationCount,
        'upcomingNotificationTimesMs': upcomingNotificationTimesMs,
        'nextScheduledPromptMs': nextScheduledPromptMs,
        'widgetDueCount': widgetDueCount,
        'widgetDueFormCount': widgetDueFormCount,
        'widgetLearnedCount': widgetLearnedCount,
        'widgetNextReviewMs': widgetNextReviewMs,
        'widgetUpcomingTimesMs': widgetUpcomingTimesMs,
        'inAppStudyActive': inAppStudyActive,
        'quickReviewOpen': quickReviewOpen,
      };
}
