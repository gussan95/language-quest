package com.example.language_quest

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

object ReminderScheduler {
    private const val REQUEST_CODE_REMINDER = 5101
    private const val REQUEST_CODE_WIDGET = 5102

    /** 短期15秒・30秒単位の常時バックグラウンド起動を避ける最小ウィジェットアラーム間隔（2分）。 */
    private const val MIN_WIDGET_ALARM_DELAY_MS = 2L * 60L * 1000L

    fun rescheduleAll(context: Context) {
        val nowMs = System.currentTimeMillis()
        val snapshot = ReminderStateStore.load(context)

        val dueNotifCount = snapshot.computeNotificationDueCount(nowMs)
        if (!snapshot.notificationsEnabled() || dueNotifCount <= 0) {
            ReminderNotificationHelper.cancel(context)
        } else if (ReminderStateStore.isNotificationActive(context)) {
            // 既に表示中の通知がある場合は、音や振動なしで語数を更新する
            ReminderNotificationHelper.showOrUpdate(
                context = context,
                dueCount = dueNotifCount,
                silent = true
            )
        }

        val nextPromptMs = snapshot.nextAllowedPromptAt(nowMs)
        if (nextPromptMs != null) {
            setAlarm(
                context = context,
                requestCode = REQUEST_CODE_REMINDER,
                action = ReminderReceiver.ACTION_REMINDER_TRIGGER,
                triggerAtMs = maxOf(nextPromptMs, nowMs + 1000L)
            )
        } else {
            cancelAlarm(
                context = context,
                requestCode = REQUEST_CODE_REMINDER,
                action = ReminderReceiver.ACTION_REMINDER_TRIGGER
            )
        }

        scheduleWidgetRefresh(context)
    }

    fun scheduleWidgetRefresh(context: Context) {
        val nowMs = System.currentTimeMillis()
        val snapshot = ReminderStateStore.load(context)
        val nextWidgetMs = snapshot.nextWidgetReviewAt(nowMs)
        if (nextWidgetMs != null && (nextWidgetMs - nowMs) >= MIN_WIDGET_ALARM_DELAY_MS) {
            setAlarm(
                context = context,
                requestCode = REQUEST_CODE_WIDGET,
                action = ReminderReceiver.ACTION_WIDGET_REFRESH,
                triggerAtMs = nextWidgetMs + 1000L
            )
        } else {
            cancelAlarm(
                context = context,
                requestCode = REQUEST_CODE_WIDGET,
                action = ReminderReceiver.ACTION_WIDGET_REFRESH
            )
        }
    }

    private fun setAlarm(
        context: Context,
        requestCode: Int,
        action: String,
        triggerAtMs: Long
    ) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            this.action = action
        }
        val pending = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pending)
        } else {
            alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pending)
        }
    }

    private fun cancelAlarm(context: Context, requestCode: Int, action: String) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            this.action = action
        }
        val pending = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (pending != null) {
            alarmManager.cancel(pending)
            pending.cancel()
        }
    }
}
