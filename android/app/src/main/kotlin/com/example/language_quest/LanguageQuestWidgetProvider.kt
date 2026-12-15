package com.example.language_quest

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.widget.RemoteViews

class LanguageQuestWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateSingleWidget(context, appWidgetManager, appWidgetId)
        }
        ReminderScheduler.scheduleWidgetRefresh(context)
    }

    companion object {
        private const val REQUEST_WIDGET_CLICK_REVIEW = 5301
        private const val REQUEST_WIDGET_CLICK_LEARN = 5302

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val component = ComponentName(context, LanguageQuestWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (id in ids) {
                updateSingleWidget(context, manager, id)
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
            val learnedCount = snapshot.widgetLearnedCount
            val nextReviewMs = snapshot.nextWidgetReviewAt(nowMs)

            val primaryText: String
            val secondaryText: String
            val action: String
            val requestCode: Int

            when {
                dueCount > 0 -> {
                    primaryText = "${dueCount}語の復習単語があります"
                    secondaryText = "タップして復習を開始"
                    action = "quick_review"
                    requestCode = REQUEST_WIDGET_CLICK_REVIEW
                }
                learnedCount <= 0 -> {
                    primaryText = "新しい単語を学習しよう！"
                    secondaryText = "タップして学習を開始"
                    action = "learn"
                    requestCode = REQUEST_WIDGET_CLICK_LEARN
                }
                else -> {
                    primaryText = "すべての復習が完了しました！"
                    secondaryText = if (nextReviewMs != null) {
                        "次の復習は${ReminderSnapshot.formatTimeHHmm(nextReviewMs)}頃"
                    } else {
                        "タップして復習状況を確認"
                    }
                    action = "quick_review"
                    requestCode = REQUEST_WIDGET_CLICK_REVIEW
                }
            }

            val views = RemoteViews(context.packageName, R.layout.widget_review).apply {
                setTextViewText(R.id.widget_primary_text, primaryText)
                setTextViewText(R.id.widget_secondary_text, secondaryText)
                val intent = MainActivity.createLaunchIntent(
                    context = context,
                    action = action,
                    source = "widget"
                )
                val pending = PendingIntent.getActivity(
                    context,
                    requestCode,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                setOnClickPendingIntent(R.id.widget_root, pending)
            }
            manager.updateAppWidget(widgetId, views)
        }
    }
}
