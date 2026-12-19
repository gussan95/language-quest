package com.example.language_quest

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_REMINDER_TRIGGER -> handleReminderTrigger(context)
            ACTION_DEFER_NOTIFICATION -> handleDeferNotification(context)
            ACTION_NOTIFICATION_DISMISSED -> {
                ReminderStateStore.setNotificationActive(context, false)
            }
            ACTION_WIDGET_REFRESH -> {
                LanguageQuestWidgetProvider.updateAllWidgets(context)
                ReminderScheduler.scheduleWidgetRefresh(context)
            }
        }
    }

    private fun handleReminderTrigger(context: Context) {
        val nowMs = System.currentTimeMillis()
        val snapshot = ReminderStateStore.load(context)
        val dueCount = snapshot.computeNotificationDueCount(nowMs)

        LanguageQuestWidgetProvider.updateAllWidgets(context)

        if (!snapshot.notificationsEnabled() || dueCount <= 0) {
            ReminderNotificationHelper.cancel(context)
            ReminderScheduler.rescheduleAll(context)
            return
        }

        if (snapshot.isPausedAt(nowMs) ||
            snapshot.isInQuietHours(nowMs) ||
            snapshot.isCooldownActive(nowMs)
        ) {
            ReminderScheduler.rescheduleAll(context)
            return
        }

        if (snapshot.inAppStudyActive || snapshot.quickReviewOpen) {
            ReminderScheduler.rescheduleAll(context)
            return
        }

        val device = DeviceConditionChecker.inspect(context)

        if (snapshot.isEffortCourse()) {
            val canAutoPopup = device.screenInteractive &&
                device.deviceUnlocked &&
                !device.inCall &&
                !device.doNotDisturb &&
                device.hasOverlayPermission
            if (canAutoPopup) {
                try {
                    val launchIntent = MainActivity.createLaunchIntent(
                        context = context,
                        action = "quick_review",
                        source = "auto_popup"
                    )
                    context.startActivity(launchIntent)
                    ReminderStateStore.recordLastActivePrompt(context, nowMs)
                    ReminderScheduler.rescheduleAll(context)
                    return
                } catch (_: Exception) {
                    // Android バックグラウンド起動制限等で失敗した場合は通常通知へフォールバック
                }
            }
        }

        if (device.hasNotificationPermission) {
            val sent = ReminderNotificationHelper.showIfNotDisplayed(
                context = context,
                dueCount = dueCount
            )
            if (sent) {
                ReminderStateStore.recordLastActivePrompt(context, nowMs)
            }
        }
        ReminderScheduler.rescheduleAll(context)
    }

    private fun handleDeferNotification(context: Context) {
        val nowMs = System.currentTimeMillis()
        ReminderNotificationHelper.cancel(context)
        ReminderStateStore.recordLastActivePrompt(context, nowMs)
        ReminderScheduler.rescheduleAll(context)
    }

    companion object {
        const val ACTION_REMINDER_TRIGGER = "com.example.language_quest.ACTION_REMINDER_TRIGGER"
        const val ACTION_DEFER_NOTIFICATION = "com.example.language_quest.ACTION_DEFER_NOTIFICATION"
        const val ACTION_NOTIFICATION_DISMISSED = "com.example.language_quest.ACTION_NOTIFICATION_DISMISSED"
        const val ACTION_WIDGET_REFRESH = "com.example.language_quest.ACTION_WIDGET_REFRESH"
    }
}
