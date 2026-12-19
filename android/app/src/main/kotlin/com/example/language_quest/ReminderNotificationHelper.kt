package com.example.language_quest

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

object ReminderNotificationHelper {
    const val CHANNEL_ID = "language_quest_review_reminders"
    const val NOTIFICATION_ID = 5001

    private const val REQUEST_OPEN_QUICK_REVIEW = 5201
    private const val REQUEST_ACTION_NOW = 5202
    private const val REQUEST_ACTION_LATER = 5203
    private const val REQUEST_ACTION_PAUSE = 5204
    private const val REQUEST_ACTION_DISMISSED = 5205

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "復習リマインダー",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = "15分以上の復習周期に達した単語の復習タイミングをお知らせします"
                }
                nm.createNotificationChannel(channel)
            }
        }
    }

    /** すでにスマホの通知欄に復習通知が表示されているか（スワイプ消去も反映）。 */
    fun isCurrentlyDisplayed(context: Context): Boolean {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val active = nm.activeNotifications.any { it.id == NOTIFICATION_ID }
                ReminderStateStore.setNotificationActive(context, active)
                active
            } catch (_: Exception) {
                ReminderStateStore.isNotificationActive(context)
            }
        } else {
            ReminderStateStore.isNotificationActive(context)
        }
    }

    /**
     * 通知が表示されていない場合のみ新規通知を送信する。
     * すでに通知がスマホ上に表示されている場合は新たな通知を送らない。
     * 実際に送信した場合のみ true を返す。
     */
    fun showIfNotDisplayed(context: Context, dueCount: Int): Boolean {
        if (dueCount <= 0 || !DeviceConditionChecker.hasNotificationPermission(context)) {
            cancel(context)
            return false
        }
        if (isCurrentlyDisplayed(context)) {
            return false
        }
        ensureChannel(context)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return false

        val quickReviewIntent = MainActivity.createLaunchIntent(
            context = context,
            action = "quick_review",
            source = "notification"
        )
        val contentPending = PendingIntent.getActivity(
            context,
            REQUEST_OPEN_QUICK_REVIEW,
            quickReviewIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val nowPending = PendingIntent.getActivity(
            context,
            REQUEST_ACTION_NOW,
            MainActivity.createLaunchIntent(
                context = context,
                action = "quick_review",
                source = "notification"
            ),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val laterPending = PendingIntent.getBroadcast(
            context,
            REQUEST_ACTION_LATER,
            Intent(context, ReminderReceiver::class.java).apply {
                action = ReminderReceiver.ACTION_DEFER_NOTIFICATION
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val pausePending = PendingIntent.getActivity(
            context,
            REQUEST_ACTION_PAUSE,
            MainActivity.createLaunchIntent(
                context = context,
                action = "pause_sheet",
                source = "notification"
            ),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val dismissedPending = PendingIntent.getBroadcast(
            context,
            REQUEST_ACTION_DISMISSED,
            Intent(context, ReminderReceiver::class.java).apply {
                action = ReminderReceiver.ACTION_NOTIFICATION_DISMISSED
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val body = "復習待ちの単語が${dueCount}語あります！"
        val detail = "隙間時間に復習して、記憶を定着させましょう。"

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Language Quest")
            .setContentText(body)
            .setSubText(detail)
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("$body\n$detail")
            )
            .setContentIntent(contentPending)
            .setDeleteIntent(dismissedPending)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .addAction(0, "今すぐ復習", nowPending)
            .addAction(0, "後で復習", laterPending)
            .addAction(0, "一時停止", pausePending)
            .build()

        nm.notify(NOTIFICATION_ID, notification)
        ReminderStateStore.setNotificationActive(context, true)
        return true
    }

    fun cancel(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.cancel(NOTIFICATION_ID)
        ReminderStateStore.setNotificationActive(context, false)
    }
}
