package com.example.language_quest

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat

data class NativeDeviceStatus(
    val screenInteractive: Boolean,
    val deviceUnlocked: Boolean,
    val inCall: Boolean,
    val doNotDisturb: Boolean,
    val hasNotificationPermission: Boolean,
    val hasOverlayPermission: Boolean,
)

object DeviceConditionChecker {
    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
        }
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        return nm?.areNotificationsEnabled() ?: true
    }

    fun hasOverlayPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context)
        } else {
            true
        }
    }

    fun inspect(context: Context): NativeDeviceStatus {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val screenInteractive = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT_WATCH) {
            pm?.isInteractive ?: true
        } else {
            @Suppress("DEPRECATION")
            pm?.isScreenOn ?: true
        }

        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val deviceUnlocked = !(km?.isKeyguardLocked ?: false)

        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val mode = am?.mode ?: AudioManager.MODE_NORMAL
        val inCall = mode == AudioManager.MODE_IN_CALL ||
            mode == AudioManager.MODE_IN_COMMUNICATION ||
            mode == AudioManager.MODE_RINGTONE

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val doNotDisturb = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && nm != null) {
            val filter = nm.currentInterruptionFilter
            filter != NotificationManager.INTERRUPTION_FILTER_ALL &&
                filter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN
        } else {
            false
        }

        return NativeDeviceStatus(
            screenInteractive = screenInteractive,
            deviceUnlocked = deviceUnlocked,
            inCall = inCall,
            doNotDisturb = doNotDisturb,
            hasNotificationPermission = hasNotificationPermission(context),
            hasOverlayPermission = hasOverlayPermission(context),
        )
    }
}
