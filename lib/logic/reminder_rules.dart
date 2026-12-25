import '../data/content_repository.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/reminder_settings.dart';
import 'form_catalog.dart';
import 'session_builder.dart';
import 'srs_rules.dart';

/// ウィジェット表示用の集計状態。
enum WidgetDisplayState {
  hasReviews,
  allCompleted,
  noLearnedWords,
}

/// ウィジェットおよび共有待ちカウントの集計結果。
class WidgetReviewSnapshot {
  const WidgetReviewSnapshot({
    required this.dueCount,
    this.dueFormCount = 0,
    required this.learnedCount,
    required this.nextReviewAt,
    required this.upcomingReviewTimes,
  });

  /// 復習待ち単語数（親単語単位・重複なし）
  final int dueCount;

  /// 復習待ち形態数（形態別SRS有効時）
  final int dueFormCount;
  final int learnedCount;
  final DateTime? nextReviewAt;

  /// 今後の復習到達時刻（昇順、短期・長期を問わず）。
  final List<DateTime> upcomingReviewTimes;

  WidgetDisplayState get state {
    if (dueCount > 0) {
      return WidgetDisplayState.hasReviews;
    }
    if (learnedCount <= 0) {
      return WidgetDisplayState.noLearnedWords;
    }
    return WidgetDisplayState.allCompleted;
  }
}

/// 通知・自動ポップアップの判定に使う端末・アプリ側の現在状態。
class DevicePromptState {
  const DevicePromptState({
    this.screenInteractive = true,
    this.deviceUnlocked = true,
    this.inCall = false,
    this.doNotDisturb = false,
    this.inAppStudyActive = false,
    this.quickReviewOpen = false,
    this.hasNotificationPermission = true,
    this.hasOverlayPermission = false,
    this.notificationAlreadyDisplayed = false,
  });

  final bool screenInteractive;
  final bool deviceUnlocked;
  final bool inCall;
  final bool doNotDisturb;
  final bool inAppStudyActive;
  final bool quickReviewOpen;
  final bool hasNotificationPermission;
  final bool hasOverlayPermission;
  final bool notificationAlreadyDisplayed;
}

/// 能動的な復習案内の判定結果。
enum ActivePromptAction {
  none,
  notify,
  autoPopup,
}

/// 復習通知・自動ポップアップ・ウィジェット集計の純粋ロジック。
///
/// 既存の 15 段階 SRS は変更せず、現在の定着段階に対応する復習周期を基準として
/// 通知・自動ポップアップ対象を判定する。
class ReminderRules {
  ReminderRules._();

  /// 通知・自動ポップアップの対象となる最小の SRS 復習周期（15分以上 ＝ 段階6以上）。
  static const Duration minNotificationSrsInterval = Duration(minutes: 15);

  /// 通知・自動ポップアップの最短間隔（15分）。
  static const Duration minPromptCooldown = Duration(minutes: 15);

  /// 現在の記憶状態 [state] が通知・自動ポップアップ対象（段階6以上・周期15分以上）か。
  ///
  /// 初回復習待ち・即復習キュー・短期段階1〜5・未学習・学習途中は、
  /// 復習期限からの経過時間にかかわらず常に false を返す。
  static bool isNotificationEligibleState(MemoryState state) {
    if (!state.isSrsStarted || state.inImmediateQueue) {
      return false;
    }
    final safeStage = state.reviewStage < 0
        ? 0
        : (state.reviewStage > SrsRules.lastStage
            ? SrsRules.lastStage
            : state.reviewStage);
    return SrsRules.intervalForStage(safeStage) >= minNotificationSrsInterval;
  }

  /// [now] 時点で通知・自動ポップアップ対象かつ復習期限に到達している単語 ID 集合。
  /// 形態別SRSが有効な場合は、段階6〜15の期限到達形態を持つ親単語を集約する。
  static Set<String> notificationEligibleDueIds({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    final ids = <String>{};
    final catalog = FormCatalog.of(content);
    final useForms = progress.formStates.isNotEmpty;
    for (final item in content.items) {
      if (!SessionBuilder.isItemReviewable(
        content: content,
        progress: progress,
        itemId: item.itemId,
      )) {
        continue;
      }
      if (useForms) {
        final hasEligibleDue = catalog.formsFor(item.itemId).any((form) {
          final fs = progress.formStateFor(form.formId);
          return isNotificationEligibleState(fs) && fs.isDue(now);
        });
        if (hasEligibleDue) {
          ids.add(item.itemId);
        }
      } else {
        final state = progress.stateFor(item.itemId);
        if (isNotificationEligibleState(state) && state.isDue(now)) {
          ids.add(item.itemId);
        }
      }
    }
    return ids;
  }

  /// [now] より後に復習期限が到来する通知対象単語・形態の予定時刻一覧（昇順）。
  static List<DateTime> upcomingNotificationDueTimes({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    final times = <DateTime>[];
    final catalog = FormCatalog.of(content);
    final useForms = progress.formStates.isNotEmpty;
    for (final item in content.items) {
      if (!SessionBuilder.isItemReviewable(
        content: content,
        progress: progress,
        itemId: item.itemId,
      )) {
        continue;
      }
      if (useForms) {
        for (final form in catalog.formsFor(item.itemId)) {
          final fs = progress.formStateFor(form.formId);
          final next = fs.nextReviewAt;
          if (isNotificationEligibleState(fs) &&
              next != null &&
              next.isAfter(now)) {
            times.add(next);
          }
        }
      } else {
        final state = progress.stateFor(item.itemId);
        final next = state.nextReviewAt;
        if (isNotificationEligibleState(state) &&
            next != null &&
            next.isAfter(now)) {
          times.add(next);
        }
      }
    }
    times.sort();
    return List.unmodifiable(times);
  }

  /// 次に通知対象が存在する最も早い時刻（すでに期限到達していれば [now]）。
  static DateTime? nextNotificationEligibleAt({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    if (notificationEligibleDueIds(
      content: content,
      progress: progress,
      now: now,
    ).isNotEmpty) {
      return now;
    }
    final upcoming = upcomingNotificationDueTimes(
      content: content,
      progress: progress,
      now: now,
    );
    return upcoming.isEmpty ? null : upcoming.first;
  }

  /// ウィジェット用の復習待ち状況を集計する。
  ///
  /// ウィジェットはユーザー自身の操作で開かれるため 15分制限を適用せず、
  /// 初回復習待ち・即復習・短期/中期/長期の期限到達を重複なく集計する。
  static WidgetReviewSnapshot buildWidgetSnapshot({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    final breakdown = SessionBuilder.retentionBreakdown(
      content: content,
      progress: progress,
      now: now,
    );
    final learnedCount = SessionBuilder.learnedCount(
      content: content,
      progress: progress,
    );
    final nextReviewAt = SessionBuilder.nextAvailableAt(
      content: content,
      progress: progress,
    );
    final catalog = FormCatalog.of(content);
    final useForms = progress.formStates.isNotEmpty;
    final upcoming = <DateTime>[];
    for (final item in content.items) {
      if (!SessionBuilder.isItemReviewable(
        content: content,
        progress: progress,
        itemId: item.itemId,
      )) {
        continue;
      }
      if (useForms) {
        for (final form in catalog.formsFor(item.itemId)) {
          final fs = progress.formStateFor(form.formId);
          final next = fs.nextReviewAt;
          if (fs.isSrsStarted &&
              !fs.inImmediateQueue &&
              next != null &&
              next.isAfter(now)) {
            upcoming.add(next);
          }
        }
      } else {
        final state = progress.stateFor(item.itemId);
        final next = state.nextReviewAt;
        if (state.isSrsStarted &&
            !state.inImmediateQueue &&
            next != null &&
            next.isAfter(now)) {
          upcoming.add(next);
        }
      }
    }
    upcoming.sort();
    return WidgetReviewSnapshot(
      dueCount: breakdown.allDueWords,
      dueFormCount: breakdown.allDueForms,
      learnedCount: learnedCount,
      nextReviewAt: nextReviewAt,
      upcomingReviewTimes: List.unmodifiable(upcoming),
    );
  }

  /// 能動的通知／自動ポップアップの最短 15 分クールダウン中か。
  static bool isCooldownActive(ReminderSettings settings, DateTime now) {
    final last = settings.lastActivePromptAt;
    if (last == null) {
      return false;
    }
    final elapsed = now.difference(last);
    return elapsed < minPromptCooldown;
  }

  /// 候補時刻 [candidateAt] に対し、一時停止・クールダウン・おやすみ時間を考慮した
  /// 最も早い案内可能日時を返す。通知不可（のんびり・手動再開待ち）の場合は null。
  static DateTime? nextAllowedPromptAt({
    required ReminderSettings settings,
    required DateTime? candidateAt,
    required DateTime now,
  }) {
    if (!settings.course.notificationsEnabled ||
        settings.pausedIndefinitely ||
        candidateAt == null) {
      return null;
    }
    var target = candidateAt.isBefore(now) ? now : candidateAt;
    for (var i = 0; i < 4; i++) {
      var adjusted = false;
      final pauseUntil = settings.pauseUntil;
      if (pauseUntil != null && target.isBefore(pauseUntil)) {
        target = pauseUntil;
        adjusted = true;
      }
      final last = settings.lastActivePromptAt;
      if (last != null) {
        final cooldownEnd = last.add(minPromptCooldown);
        if (target.isBefore(cooldownEnd)) {
          target = cooldownEnd;
          adjusted = true;
        }
      }
      final quietEnd = settings.quietHours.nextEndAfter(target.toLocal());
      if (quietEnd != null && target.isBefore(quietEnd)) {
        target = quietEnd;
        adjusted = true;
      }
      if (!adjusted) {
        break;
      }
    }
    return target;
  }

  /// [now] 時点で通知・自動ポップアップのいずれを実行すべきかを判定する。
  static ActivePromptAction evaluateActivePrompt({
    required ReminderSettings settings,
    required int eligibleDueCount,
    required DateTime now,
    required DevicePromptState device,
  }) {
    if (eligibleDueCount <= 0 ||
        !settings.course.notificationsEnabled ||
        settings.isPausedAt(now) ||
        settings.quietHours.contains(now.toLocal()) ||
        isCooldownActive(settings, now)) {
      return ActivePromptAction.none;
    }

    // アプリ内学習・他のクイック復習画面が前面に出ている間は通知・ポップアップとも抑止する
    if (device.inAppStudyActive || device.quickReviewOpen) {
      return ActivePromptAction.none;
    }

    if (settings.course == LearningCourse.effort) {
      final canPopup = device.screenInteractive &&
          device.deviceUnlocked &&
          !device.inCall &&
          !device.doNotDisturb &&
          device.hasOverlayPermission;
      if (canPopup) {
        return ActivePromptAction.autoPopup;
      }
      // 権限不足または画面消灯・ロック・通話・DND 時は通常通知へフォールバック
      // 既に通知が表示されている場合は新たな通知を送らない
      return (device.hasNotificationPermission &&
              !device.notificationAlreadyDisplayed)
          ? ActivePromptAction.notify
          : ActivePromptAction.none;
    }

    return (device.hasNotificationPermission &&
            !device.notificationAlreadyDisplayed)
        ? ActivePromptAction.notify
        : ActivePromptAction.none;
  }
}
