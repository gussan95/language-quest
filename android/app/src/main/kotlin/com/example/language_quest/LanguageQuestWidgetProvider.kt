package com.example.language_quest

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews

class LanguageQuestWidgetProvider : AppWidgetProvider() {
    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        WidgetRealtimeUpdater.ensureStarted(context)
        ReminderScheduler.scheduleWidgetRefresh(context)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateSingleWidget(context, appWidgetManager, appWidgetId)
        }
        WidgetRealtimeUpdater.ensureStarted(context)
        ReminderScheduler.scheduleWidgetRefresh(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        WidgetRealtimeUpdater.stop(context)
        ReminderScheduler.cancelWidgetRefresh(context)
    }

    companion object {
        private const val REQUEST_WIDGET_CLICK_OPEN_APP = 5301
        private const val ONE_DAY_MS = 24L * 60L * 60L * 1000L

        fun hasWidgets(context: Context): Boolean {
            val manager = AppWidgetManager.getInstance(context) ?: return false
            val component = ComponentName(context, LanguageQuestWidgetProvider::class.java)
            return manager.getAppWidgetIds(component).isNotEmpty()
        }

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val component = ComponentName(context, LanguageQuestWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (id in ids) {
                updateSingleWidget(context, manager, id)
            }
        }

        private fun createOpenAppIntent(context: Context): Intent {
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            return if (launch != null) {
                launch.apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
                    )
                }
            } else {
                Intent(context, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
                    )
                }
            }
        }

        private fun updateSingleWidget(
            context: Context,
            manager: AppWidgetManager,
            widgetId: Int
        ) {
            val nowMs = System.currentTimeMillis()
            val snapshot = ReminderStateStore.load(context)
            val dueCount = snapshot.computeWidgetDueCount(nowMs)
            val dueFormCount = maxOf(snapshot.widgetDueFormCount, dueCount)
            val learnedCount = snapshot.widgetLearnedCount
            val nextReviewMs = snapshot.nextWidgetReviewAt(nowMs)

            val primaryText: String
            val secondaryText: String

            when {
                dueCount > 0 -> {
                    primaryText = if (snapshot.widgetDueFormCount > 0) {
                        "復習待ち：${dueCount}単語・${dueFormCount}形態"
                    } else {
                        "${dueCount}語の復習単語があります"
                    }
                    secondaryText = "タップしてアプリを開く"
                }
                learnedCount <= 0 -> {
                    primaryText = "新しい単語を学習しよう！"
                    secondaryText = "タップしてアプリを開く"
                }
                else -> {
                    primaryText = "すべての復習が完了しました！"
                    secondaryText = if (nextReviewMs != null) {
                        "次の復習は${ReminderSnapshot.formatNextReviewLabel(nowMs, nextReviewMs)}"
                    } else {
                        "タップしてアプリを開く"
                    }
                }
            }

            val showCountdown = nextReviewMs != null &&
                nextReviewMs > nowMs &&
                (nextReviewMs - nowMs) < ONE_DAY_MS

            val views = RemoteViews(context.packageName, R.layout.widget_review).apply {
                setTextViewText(R.id.widget_primary_text, primaryText)
                setTextViewText(R.id.widget_secondary_text, secondaryText)

                if (showCountdown && nextReviewMs != null) {
                    val remainingMs = nextReviewMs - nowMs
                    val base = SystemClock.elapsedRealtime() + remainingMs
                    setViewVisibility(R.id.widget_countdown_container, View.VISIBLE)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        setChronometerCountDown(R.id.widget_countdown, true)
                    }
                    setChronometer(R.id.widget_countdown, base, "%s", true)
                } else {
                    setChronometer(R.id.widget_countdown, SystemClock.elapsedRealtime(), "%s", false)
                    setViewVisibility(R.id.widget_countdown_container, View.GONE)
                }

                val intent = createOpenAppIntent(context)
                val pending = PendingIntent.getActivity(
                    context,
                    REQUEST_WIDGET_CLICK_OPEN_APP,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                setOnClickPendingIntent(R.id.widget_root, pending)
            }
            manager.updateAppWidget(widgetId, views)
        }
    }
}
