import 'dart:async';

import '../data/content_repository.dart';
import '../data/reminder_settings_store.dart';
import '../logic/progress_service.dart';
import '../logic/reminder_rules.dart';
import '../models/reminder_settings.dart';
import 'reminder_bridge.dart';
import 'reminder_models.dart';

/// 学習データ・コース設定・Android ネイティブ連携（通知・ウィジェット・自動ポップアップ）を
/// 単一正本から一元的に同期するコーディネーター。
class ReminderCoordinator {
  ReminderCoordinator({
    required this.content,
    required this.progressService,
    required this.settingsService,
    required this.bridge,
    this.ownsBridge = false,
  }) {
    progressService.addListener(_onStateChanged);
    settingsService.addListener(_onStateChanged);
  }

  final ContentRepository content;
  final ProgressService progressService;
  final ReminderSettingsService settingsService;
  final ReminderBridge bridge;
  final bool ownsBridge;

  bool _inAppStudyActive = false;
  bool _quickReviewOpen = false;
  bool _disposed = false;
  Future<void> _syncTail = Future<void>.value();

  bool get isSupported => bridge.isSupported;

  bool get inAppStudyActive => _inAppStudyActive;

  bool get quickReviewOpen => _quickReviewOpen;

  void _onStateChanged() {
    if (_disposed) {
      return;
    }
    unawaited(syncAll());
  }

  /// アプリ起動・復帰時にネイティブ側で更新された案内時刻を取り込み、全体を再同期する。
  Future<void> onAppResumed() async {
    if (_disposed || !bridge.isSupported) {
      return;
    }
    final nativePromptMs = await bridge.pullLastNativePromptAtMs();
    if (nativePromptMs != null) {
      final nativeAt =
          DateTime.fromMillisecondsSinceEpoch(nativePromptMs);
      final current = settingsService.settings.lastActivePromptAt;
      if (current == null || nativeAt.isAfter(current)) {
        await settingsService.recordActivePrompt(nativeAt);
      }
    }
    await syncAll();
  }

  Future<void> setInAppStudyActive(bool active) async {
    _inAppStudyActive = active;
    await bridge.setRuntimeFlags(inAppStudyActive: active);
    if (!active) {
      await syncAll();
    }
  }

  Future<void> setQuickReviewOpen(bool open) async {
    _quickReviewOpen = open;
    await bridge.setRuntimeFlags(quickReviewOpen: open);
    if (!open) {
      await syncAll();
    }
  }

  /// 現在の状態から同期ペイロードを構築する（テスト検証用にも公開）。
  ReminderSyncPayload buildPayload([DateTime? at]) {
    final now = at ?? progressService.now();
    final progress = progressService.progress;
    final settings = settingsService.settings;

    final dueNotificationIds = ReminderRules.notificationEligibleDueIds(
      content: content,
      progress: progress,
      now: now,
    );
    final upcomingNotificationTimes =
        ReminderRules.upcomingNotificationDueTimes(
      content: content,
      progress: progress,
      now: now,
    );
    final earliestNotificationCandidate = dueNotificationIds.isNotEmpty
        ? now
        : (upcomingNotificationTimes.isNotEmpty
            ? upcomingNotificationTimes.first
            : null);
    final nextScheduledPromptAt = ReminderRules.nextAllowedPromptAt(
      settings: settings,
      candidateAt: earliestNotificationCandidate,
      now: now,
    );
    final widgetSnapshot = ReminderRules.buildWidgetSnapshot(
      content: content,
      progress: progress,
      now: now,
    );

    return ReminderSyncPayload(
      courseId: settings.course.id,
      pauseUntilMs: settings.pauseUntil?.millisecondsSinceEpoch,
      pausedIndefinitely: settings.pausedIndefinitely,
      quietEnabled: settings.quietHours.enabled,
      quietStartMinutes: settings.quietHours.normalizedStart,
      quietEndMinutes: settings.quietHours.normalizedEnd,
      lastActivePromptMs: settings.lastActivePromptAt?.millisecondsSinceEpoch,
      syncedAtMs: now.millisecondsSinceEpoch,
      dueNotificationCount: dueNotificationIds.length,
      upcomingNotificationTimesMs: [
        for (final dt in upcomingNotificationTimes) dt.millisecondsSinceEpoch,
      ],
      nextScheduledPromptMs: nextScheduledPromptAt?.millisecondsSinceEpoch,
      widgetDueCount: widgetSnapshot.dueCount,
      widgetDueFormCount: widgetSnapshot.dueFormCount,
      widgetLearnedCount: widgetSnapshot.learnedCount,
      widgetNextReviewMs: widgetSnapshot.nextReviewAt?.millisecondsSinceEpoch,
      widgetUpcomingTimesMs: [
        for (final dt in widgetSnapshot.upcomingReviewTimes)
          dt.millisecondsSinceEpoch,
      ],
      inAppStudyActive: _inAppStudyActive,
      quickReviewOpen: _quickReviewOpen,
    );
  }

  /// ネイティブ側へ最新の通知・ウィジェット状態を同期する（直列実行）。
  Future<void> syncAll() {
    if (_disposed) {
      return Future<void>.value();
    }
    _syncTail = _syncTail.then((_) async {
      if (_disposed || !bridge.isSupported) {
        return;
      }
      final payload = buildPayload();
      await bridge.syncState(payload);
      if (payload.dueNotificationCount <= 0 ||
          !settingsService.course.notificationsEnabled) {
        await bridge.cancelNotification();
      }
    });
    return _syncTail;
  }

  Future<ActivePromptAction> evaluateCurrentPrompt(
    DevicePromptState device, [
    DateTime? at,
  ]) async {
    final now = at ?? progressService.now();
    final dueIds = ReminderRules.notificationEligibleDueIds(
      content: content,
      progress: progressService.progress,
      now: now,
    );
    return ReminderRules.evaluateActivePrompt(
      settings: settingsService.settings,
      eligibleDueCount: dueIds.length,
      now: now,
      device: device,
    );
  }

  Future<bool> pauseFor(PauseDuration duration) =>
      settingsService.pauseFor(duration, progressService.now());

  void dispose() {
    _disposed = true;
    progressService.removeListener(_onStateChanged);
    settingsService.removeListener(_onStateChanged);
    if (ownsBridge) {
      bridge.dispose();
    }
  }
}
