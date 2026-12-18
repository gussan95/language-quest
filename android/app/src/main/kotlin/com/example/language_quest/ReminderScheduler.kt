package com.example.language_quest

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

object ReminderScheduler {
    private const val REQUEST_CODE_REMINDER = 5101
    private const val REQUEST_CODE_WIDGET = 5102
    private const val FALLBACK_WINDOW_MS = 10_000L
    private const val WIDGET_TRIGGER_BUFFER_MS = 150L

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
                triggerAtMs = maxOf(nextPromptMs, nowMs + 1000L),
                useExact = true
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
        if (!LanguageQuestWidgetProvider.hasWidgets(context)) {
            cancelWidgetRefresh(context)
            WidgetRealtimeUpdater.stop(context)
            return
        }
        val nowMs = System.currentTimeMillis()
        val snapshot = ReminderStateStore.load(context)
        val nextWidgetMs = snapshot.nextWidgetReviewAt(nowMs)
        if (nextWidgetMs != null) {
            // 15秒・30秒・1分後の短期復習を含め、次回期限に必ずアラームを設定する
            setAlarm(
                context = context,
                requestCode = REQUEST_CODE_WIDGET,
                action = ReminderReceiver.ACTION_WIDGET_REFRESH,
                triggerAtMs = maxOf(nextWidgetMs + WIDGET_TRIGGER_BUFFER_MS, nowMs + 1000L),
                useExact = true
            )
        } else {
            cancelWidgetRefresh(context)
        }
        WidgetRealtimeUpdater.ensureStarted(context)
    }

    fun cancelWidgetRefresh(context: Context) {
        cancelAlarm(
            context = context,
            requestCode = REQUEST_CODE_WIDGET,
            action = ReminderReceiver.ACTION_WIDGET_REFRESH
        )
    }

    private fun setAlarm(
        context: Context,
        requestCode: Int,
        action: String,
        triggerAtMs: Long,
        useExact: Boolean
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
        try {
            when {
                useExact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
                    if (alarmManager.canScheduleExactAlarms()) {
                        alarmManager.setExactAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            pending
                        )
                    } else {
                        alarmManager.setWindow(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            FALLBACK_WINDOW_MS,
                            pending
                        )
                    }
                }
                useExact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMs,
                        pending
                    )
                }
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMs,
                        pending
                    )
                }
                useExact -> {
                    alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerAtMs, pending)
                }
                else -> {
                    alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pending)
                }
            }
        } catch (_: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMs,
                    pending
                )
            } else {
                alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pending)
            }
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
