package com.example.language_quest

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import java.util.Calendar
import java.util.Locale

data class ReminderSnapshot(
    val course: String = "relaxed",
    val pauseUntilMs: Long? = null,
    val pausedIndefinitely: Boolean = false,
    val quietEnabled: Boolean = false,
    val quietStartMinutes: Int = 23 * 60,
    val quietEndMinutes: Int = 8 * 60,
    val lastActivePromptMs: Long? = null,
    val syncedAtMs: Long = 0L,
    val dueNotificationCount: Int = 0,
    val upcomingNotificationTimesMs: List<Long> = emptyList(),
    val nextScheduledPromptMs: Long? = null,
    val widgetDueCount: Int = 0,
    val widgetDueFormCount: Int = 0,
    val widgetLearnedCount: Int = 0,
    val widgetNextReviewMs: Long? = null,
    val widgetUpcomingTimesMs: List<Long> = emptyList(),
    val inAppStudyActive: Boolean = false,
    val quickReviewOpen: Boolean = false,
) {
    fun notificationsEnabled(): Boolean = course != "relaxed"

    fun isEffortCourse(): Boolean = course == "effort"

    fun isPausedAt(nowMs: Long): Boolean {
        if (pausedIndefinitely) return true
        val until = pauseUntilMs ?: return false
        return nowMs < until
    }

    fun isInQuietHours(nowMs: Long): Boolean {
        if (!quietEnabled) return false
        val start = normalizeMinutes(quietStartMinutes)
        val end = normalizeMinutes(quietEndMinutes)
        if (start == end) return false
        val cal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val minutes = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
        return if (start < end) {
            minutes in start until end
        } else {
            minutes >= start || minutes < end
        }
    }

    fun nextQuietEndAfter(nowMs: Long): Long? {
        if (!isInQuietHours(nowMs)) return null
        val start = normalizeMinutes(quietStartMinutes)
        val end = normalizeMinutes(quietEndMinutes)
        val cal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val minutes = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
        val addDay = if (start > end && minutes >= start) 1 else 0
        cal.add(Calendar.DAY_OF_YEAR, addDay)
        cal.set(Calendar.HOUR_OF_DAY, end / 60)
        cal.set(Calendar.MINUTE, end % 60)
        cal.set(Calendar.SECOND, 0)
        cal.set(Calendar.MILLISECOND, 0)
        return cal.timeInMillis
    }

    fun isCooldownActive(nowMs: Long): Boolean {
        val last = lastActivePromptMs ?: return false
        return (nowMs - last) < MIN_PROMPT_COOLDOWN_MS
    }

    fun computeNotificationDueCount(nowMs: Long): Int {
        return dueNotificationCount + upcomingNotificationTimesMs.count { it <= nowMs }
    }

    fun nextNotificationCandidateAt(nowMs: Long): Long? {
        if (computeNotificationDueCount(nowMs) > 0) return nowMs
        return upcomingNotificationTimesMs.firstOrNull { it > nowMs }
    }

    fun nextAllowedPromptAt(nowMs: Long): Long? {
        if (!notificationsEnabled() || pausedIndefinitely) return null
        val candidate = nextNotificationCandidateAt(nowMs) ?: return null
        var target = maxOf(candidate, nowMs)
        repeat(4) {
            var adjusted = false
            val pauseUntil = pauseUntilMs
            if (pauseUntil != null && target < pauseUntil) {
                target = pauseUntil
                adjusted = true
            }
            val last = lastActivePromptMs
            if (last != null) {
                val cooldownEnd = last + MIN_PROMPT_COOLDOWN_MS
                if (target < cooldownEnd) {
                    target = cooldownEnd
                    adjusted = true
                }
            }
            val quietEnd = nextQuietEndAfter(target)
            if (quietEnd != null && target < quietEnd) {
                target = quietEnd
                adjusted = true
            }
            if (!adjusted) return target
        }
        return target
    }

    fun computeWidgetDueCount(nowMs: Long): Int {
        return widgetDueCount + widgetUpcomingTimesMs.count { it <= nowMs }
    }

    fun nextWidgetReviewAt(nowMs: Long): Long? {
        val upcoming = widgetUpcomingTimesMs.firstOrNull { it > nowMs }
        if (upcoming != null) return upcoming
        val fallback = widgetNextReviewMs
        return if (fallback != null && fallback > nowMs) fallback else null
    }

    companion object {
        const val MIN_PROMPT_COOLDOWN_MS = 15L * 60L * 1000L

        fun formatTimeHHmm(timeMs: Long): String {
            val cal = Calendar.getInstance().apply { timeInMillis = timeMs }
            val h = cal.get(Calendar.HOUR_OF_DAY)
            val m = cal.get(Calendar.MINUTE)
            return String.format(Locale.US, "%02d:%02d", h, m)
        }

        fun formatNextReviewLabel(nowMs: Long, targetMs: Long): String {
            val nowCal = Calendar.getInstance().apply { timeInMillis = nowMs }
            val targetCal = Calendar.getInstance().apply { timeInMillis = targetMs }
            val sameDay = nowCal.get(Calendar.YEAR) == targetCal.get(Calendar.YEAR) &&
                nowCal.get(Calendar.DAY_OF_YEAR) == targetCal.get(Calendar.DAY_OF_YEAR)
            val within24h = (targetMs - nowMs) < 24L * 60L * 60L * 1000L
            return if (sameDay || within24h) {
                "${formatTimeHHmm(targetMs)}頃"
            } else {
                val month = targetCal.get(Calendar.MONTH) + 1
                val day = targetCal.get(Calendar.DAY_OF_MONTH)
                "${month}/${day} ${formatTimeHHmm(targetMs)}頃"
            }
        }

        private fun normalizeMinutes(m: Int): Int {
            val day = 24 * 60
            val mod = m % day
            return if (mod < 0) mod + day else mod
        }
    }
}

object ReminderStateStore {
    private const val PREFS_NAME = "language_quest_native_reminder"
    private const val KEY_COURSE = "course"
    private const val KEY_PAUSE_UNTIL = "pause_until_ms"
    private const val KEY_PAUSED_INDEFINITELY = "paused_indefinitely"
    private const val KEY_QUIET_ENABLED = "quiet_enabled"
    private const val KEY_QUIET_START = "quiet_start_minutes"
    private const val KEY_QUIET_END = "quiet_end_minutes"
    private const val KEY_LAST_PROMPT = "last_active_prompt_ms"
    private const val KEY_SYNCED_AT = "synced_at_ms"
    private const val KEY_DUE_NOTIF_COUNT = "due_notification_count"
    private const val KEY_UPCOMING_NOTIF_TIMES = "upcoming_notification_times"
    private const val KEY_NEXT_SCHEDULED = "next_scheduled_prompt_ms"
    private const val KEY_WIDGET_DUE = "widget_due_count"
    private const val KEY_WIDGET_DUE_FORMS = "widget_due_form_count"
    private const val KEY_WIDGET_LEARNED = "widget_learned_count"
    private const val KEY_WIDGET_NEXT = "widget_next_review_ms"
    private const val KEY_WIDGET_UPCOMING = "widget_upcoming_times"
    private const val KEY_IN_APP_STUDY = "in_app_study_active"
    private const val KEY_QUICK_REVIEW_OPEN = "quick_review_open"
    private const val KEY_NOTIFICATION_ACTIVE = "notification_active"

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun saveSyncPayload(context: Context, args: Map<String, Any?>) {
        val editor = prefs(context).edit()
        editor.putString(KEY_COURSE, (args["course"] as? String) ?: "relaxed")
        putOptionalLong(editor, KEY_PAUSE_UNTIL, args["pauseUntilMs"])
        editor.putBoolean(KEY_PAUSED_INDEFINITELY, args["pausedIndefinitely"] == true)
        editor.putBoolean(KEY_QUIET_ENABLED, args["quietEnabled"] == true)
        editor.putInt(KEY_QUIET_START, (args["quietStartMinutes"] as? Number)?.toInt() ?: 23 * 60)
        editor.putInt(KEY_QUIET_END, (args["quietEndMinutes"] as? Number)?.toInt() ?: 8 * 60)

        val incomingLastPrompt = (args["lastActivePromptMs"] as? Number)?.toLong()
        val storedLastPrompt = if (prefs(context).contains(KEY_LAST_PROMPT)) {
            prefs(context).getLong(KEY_LAST_PROMPT, -1L).takeIf { it >= 0L }
        } else {
            null
        }
        val mergedLastPrompt = listOfNotNull(incomingLastPrompt, storedLastPrompt).maxOrNull()
        putOptionalLong(editor, KEY_LAST_PROMPT, mergedLastPrompt)

        editor.putLong(KEY_SYNCED_AT, (args["syncedAtMs"] as? Number)?.toLong() ?: System.currentTimeMillis())
        editor.putInt(KEY_DUE_NOTIF_COUNT, (args["dueNotificationCount"] as? Number)?.toInt() ?: 0)
        editor.putString(KEY_UPCOMING_NOTIF_TIMES, encodeLongList(args["upcomingNotificationTimesMs"]))
        putOptionalLong(editor, KEY_NEXT_SCHEDULED, args["nextScheduledPromptMs"])
        editor.putInt(KEY_WIDGET_DUE, (args["widgetDueCount"] as? Number)?.toInt() ?: 0)
        editor.putInt(KEY_WIDGET_DUE_FORMS, (args["widgetDueFormCount"] as? Number)?.toInt() ?: 0)
        editor.putInt(KEY_WIDGET_LEARNED, (args["widgetLearnedCount"] as? Number)?.toInt() ?: 0)
        putOptionalLong(editor, KEY_WIDGET_NEXT, args["widgetNextReviewMs"])
        editor.putString(KEY_WIDGET_UPCOMING, encodeLongList(args["widgetUpcomingTimesMs"]))
        editor.putBoolean(KEY_IN_APP_STUDY, args["inAppStudyActive"] == true)
        editor.putBoolean(KEY_QUICK_REVIEW_OPEN, args["quickReviewOpen"] == true)
        editor.apply()
    }

    fun load(context: Context): ReminderSnapshot {
        val p = prefs(context)
        return ReminderSnapshot(
            course = p.getString(KEY_COURSE, "relaxed") ?: "relaxed",
            pauseUntilMs = getOptionalLong(p, KEY_PAUSE_UNTIL),
            pausedIndefinitely = p.getBoolean(KEY_PAUSED_INDEFINITELY, false),
            quietEnabled = p.getBoolean(KEY_QUIET_ENABLED, false),
            quietStartMinutes = p.getInt(KEY_QUIET_START, 23 * 60),
            quietEndMinutes = p.getInt(KEY_QUIET_END, 8 * 60),
            lastActivePromptMs = getOptionalLong(p, KEY_LAST_PROMPT),
            syncedAtMs = p.getLong(KEY_SYNCED_AT, 0L),
            dueNotificationCount = p.getInt(KEY_DUE_NOTIF_COUNT, 0),
            upcomingNotificationTimesMs = decodeLongList(p.getString(KEY_UPCOMING_NOTIF_TIMES, "[]")),
            nextScheduledPromptMs = getOptionalLong(p, KEY_NEXT_SCHEDULED),
            widgetDueCount = p.getInt(KEY_WIDGET_DUE, 0),
            widgetDueFormCount = p.getInt(KEY_WIDGET_DUE_FORMS, 0),
            widgetLearnedCount = p.getInt(KEY_WIDGET_LEARNED, 0),
            widgetNextReviewMs = getOptionalLong(p, KEY_WIDGET_NEXT),
            widgetUpcomingTimesMs = decodeLongList(p.getString(KEY_WIDGET_UPCOMING, "[]")),
            inAppStudyActive = p.getBoolean(KEY_IN_APP_STUDY, false),
            quickReviewOpen = p.getBoolean(KEY_QUICK_REVIEW_OPEN, false),
        )
    }

    fun setRuntimeFlags(context: Context, inAppStudyActive: Boolean?, quickReviewOpen: Boolean?) {
        val editor = prefs(context).edit()
        if (inAppStudyActive != null) {
            editor.putBoolean(KEY_IN_APP_STUDY, inAppStudyActive)
        }
        if (quickReviewOpen != null) {
            editor.putBoolean(KEY_QUICK_REVIEW_OPEN, quickReviewOpen)
        }
        editor.apply()
    }

    fun recordLastActivePrompt(context: Context, atMs: Long) {
        prefs(context).edit().putLong(KEY_LAST_PROMPT, atMs).apply()
    }

    fun getLastActivePromptMs(context: Context): Long? =
        getOptionalLong(prefs(context), KEY_LAST_PROMPT)

    fun setNotificationActive(context: Context, active: Boolean) {
        prefs(context).edit().putBoolean(KEY_NOTIFICATION_ACTIVE, active).apply()
    }

    fun isNotificationActive(context: Context): Boolean =
        prefs(context).getBoolean(KEY_NOTIFICATION_ACTIVE, false)

    private fun putOptionalLong(editor: SharedPreferences.Editor, key: String, value: Any?) {
        val num = (value as? Number)?.toLong()
        if (num == null) {
            editor.remove(key)
        } else {
            editor.putLong(key, num)
        }
    }

    private fun getOptionalLong(p: SharedPreferences, key: String): Long? =
        if (p.contains(key)) p.getLong(key, -1L).takeIf { it >= 0L } else null

    private fun encodeLongList(raw: Any?): String {
        val array = JSONArray()
        when (raw) {
            is List<*> -> {
                for (item in raw) {
                    val n = (item as? Number)?.toLong()
                    if (n != null) array.put(n)
                }
            }
            is LongArray -> {
                for (n in raw) array.put(n)
            }
            is IntArray -> {
                for (n in raw) array.put(n.toLong())
            }
        }
        return array.toString()
    }

    private fun decodeLongList(raw: String?): List<Long> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList(array.length()) {
                for (i in 0 until array.length()) {
                    add(array.getLong(i))
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }
}
