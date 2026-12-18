package com.example.language_quest

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.core.content.ContextCompat

/**
 * ウィジェット配置中に画面点灯中だけ次の復習期限に合わせた単発ジャストタイマーを張り、
 * 画面点灯・ロック解除時にも即座にウィジェット表示を最新化する。
 *
 * 毎秒ポーリングや常駐フォアグラウンドサービスは行わず、
 * 画面消灯中は Handler コールバックを完全に解除してバッテリー消費を抑える。
 */
object WidgetRealtimeUpdater {
    private const val TRIGGER_BUFFER_MS = 150L
    private const val MIN_DELAY_MS = 250L

    private val handler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var receiverRegistered = false
    private var pendingRunnable: Runnable? = null

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_ON,
                Intent.ACTION_USER_PRESENT -> {
                    if (!LanguageQuestWidgetProvider.hasWidgets(context)) {
                        stop(context)
                        return
                    }
                    LanguageQuestWidgetProvider.updateAllWidgets(context)
                    ReminderScheduler.scheduleWidgetRefresh(context)
                    refreshSchedule(context)
                }
                Intent.ACTION_SCREEN_OFF -> {
                    cancelPendingTimer()
                }
            }
        }
    }

    fun ensureStarted(context: Context) {
        val app = context.applicationContext
        appContext = app
        if (!LanguageQuestWidgetProvider.hasWidgets(app)) {
            stop(app)
            return
        }
        if (!receiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            try {
                ContextCompat.registerReceiver(
                    app,
                    screenReceiver,
                    filter,
                    ContextCompat.RECEIVER_EXPORTED
                )
                receiverRegistered = true
            } catch (_: Exception) {
                receiverRegistered = false
            }
        }
        refreshSchedule(app)
    }

    fun refreshSchedule(context: Context) {
        val app = context.applicationContext
        appContext = app
        cancelPendingTimer()
        if (!LanguageQuestWidgetProvider.hasWidgets(app)) {
            stop(app)
            return
        }
        if (!isScreenInteractive(app)) {
            return
        }
        val nowMs = System.currentTimeMillis()
        val snapshot = ReminderStateStore.load(app)
        val nextWidgetMs = snapshot.nextWidgetReviewAt(nowMs) ?: return
        val delayMs = maxOf(nextWidgetMs - nowMs + TRIGGER_BUFFER_MS, MIN_DELAY_MS)
        val runnable = Runnable {
            pendingRunnable = null
            val ctx = appContext ?: return@Runnable
            if (!LanguageQuestWidgetProvider.hasWidgets(ctx)) {
                stop(ctx)
                return@Runnable
            }
            LanguageQuestWidgetProvider.updateAllWidgets(ctx)
            ReminderScheduler.scheduleWidgetRefresh(ctx)
            refreshSchedule(ctx)
        }
        pendingRunnable = runnable
        handler.postDelayed(runnable, delayMs)
    }

    fun stop(context: Context) {
        cancelPendingTimer()
        if (receiverRegistered) {
            try {
                context.applicationContext.unregisterReceiver(screenReceiver)
            } catch (_: Exception) {}
            receiverRegistered = false
        }
    }

    private fun cancelPendingTimer() {
        pendingRunnable?.let { handler.removeCallbacks(it) }
        pendingRunnable = null
    }

    private fun isScreenInteractive(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT_WATCH) {
            pm?.isInteractive ?: true
        } else {
            @Suppress("DEPRECATION")
            pm?.isScreenOn ?: true
        }
    }
}
