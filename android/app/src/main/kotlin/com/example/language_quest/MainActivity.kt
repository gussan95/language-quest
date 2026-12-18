package com.example.language_quest

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "language_quest/backup_file"
        private const val UPDATE_CHANNEL = "language_quest/app_update"
        private const val REMINDER_CHANNEL = "language_quest/reminder"
        private const val REQUEST_SAVE_JSON = 4101
        private const val REQUEST_PICK_JSON = 4102
        private const val REQUEST_POST_NOTIFICATIONS = 4103

        const val EXTRA_LAUNCH_ACTION = "launch_action"
        const val EXTRA_LAUNCH_SOURCE = "launch_source"

        fun createLaunchIntent(
            context: Context,
            action: String,
            source: String
        ): Intent {
            return Intent(context, MainActivity::class.java).apply {
                putExtra(EXTRA_LAUNCH_ACTION, action)
                putExtra(EXTRA_LAUNCH_SOURCE, source)
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                )
            }
        }
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingContent: String? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var reminderChannel: MethodChannel? = null
    private var pendingLaunchAction: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractLaunchAction(intent)?.let { pendingLaunchAction = it }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val actionMap = extractLaunchAction(intent) ?: return
        val channel = reminderChannel
        if (channel != null) {
            channel.invokeMethod("onLaunchAction", actionMap)
        } else {
            pendingLaunchAction = actionMap
        }
    }

    private fun extractLaunchAction(intent: Intent?): Map<String, String>? {
        val action = intent?.getStringExtra(EXTRA_LAUNCH_ACTION) ?: return null
        if (action.isBlank() || action == "none") return null
        val source = intent.getStringExtra(EXTRA_LAUNCH_SOURCE) ?: "in_app"
        return mapOf("action" to action, "source" to source)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (pendingResult != null) {
                    result.error("BUSY", "File operation already in progress", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "saveJsonFile" -> {
                        val fileName = call.argument<String>("fileName") ?: "language_quest_backup.json"
                        val content = call.argument<String>("content")
                        if (content == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        pendingResult = result
                        pendingContent = content
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(Intent.EXTRA_TITLE, fileName)
                        }
                        try {
                            startActivityForResult(intent, REQUEST_SAVE_JSON)
                        } catch (_: Exception) {
                            pendingResult = null
                            pendingContent = null
                            result.success(false)
                        }
                    }

                    "pickJsonFile" -> {
                        pendingResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        try {
                            startActivityForResult(intent, REQUEST_PICK_JSON)
                        } catch (_: Exception) {
                            pendingResult = null
                            result.success(null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        try {
                            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0)
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val versionName = info.versionName ?: "0.1.0"
                            val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode.toInt()
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode
                            }
                            result.success(
                                mapOf(
                                    "versionName" to versionName,
                                    "buildNumber" to buildNumber
                                )
                            )
                        } catch (_: Exception) {
                            result.success(null)
                        }
                    }

                    "getUpdateCacheDir" -> {
                        try {
                            val dir = File(cacheDir, "updates")
                            if (!dir.exists()) {
                                dir.mkdirs()
                            }
                            result.success(dir.absolutePath)
                        } catch (_: Exception) {
                            result.success(null)
                        }
                    }

                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }

                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            try {
                                startActivity(intent)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        } else {
                            result.success(true)
                        }
                    }

                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val file = File(path)
                        if (!file.exists()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    uri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_ACTIVITY_NEW_TASK
                                )
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        val rChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, REMINDER_CHANNEL)
        reminderChannel = rChannel
        rChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialLaunchAction" -> {
                    val action = pendingLaunchAction
                    pendingLaunchAction = null
                    result.success(action)
                }

                "getPermissionStatus" -> {
                    val canPin = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val appWidgetManager = AppWidgetManager.getInstance(this)
                        appWidgetManager?.isRequestPinAppWidgetSupported ?: false
                    } else {
                        false
                    }
                    val exactAlarmAllowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                        am?.canScheduleExactAlarms() ?: false
                    } else {
                        true
                    }
                    result.success(
                        mapOf(
                            "notificationsGranted" to DeviceConditionChecker.hasNotificationPermission(this),
                            "overlayGranted" to DeviceConditionChecker.hasOverlayPermission(this),
                            "canPinWidget" to canPin,
                            "exactAlarmAllowed" to exactAlarmAllowed
                        )
                    )
                }

                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        if (DeviceConditionChecker.hasNotificationPermission(this)) {
                            result.success(true)
                        } else if (pendingNotificationPermissionResult != null) {
                            result.success(false)
                        } else {
                            pendingNotificationPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQUEST_POST_NOTIFICATIONS
                            )
                        }
                    } else {
                        result.success(DeviceConditionChecker.hasNotificationPermission(this))
                    }
                }

                "openNotificationSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            }
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.parse("package:$packageName")
                            }
                        }
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "openOverlayPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(true)
                    }
                }

                "openExactAlarmSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        try {
                            val intent = Intent(
                                Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.parse("package:$packageName")
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(true)
                    }
                }

                "requestPinWidget" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val manager = AppWidgetManager.getInstance(this)
                            if (manager != null && manager.isRequestPinAppWidgetSupported) {
                                val provider = ComponentName(
                                    this,
                                    LanguageQuestWidgetProvider::class.java
                                )
                                val ok = manager.requestPinAppWidget(provider, null, null)
                                result.success(ok)
                            } else {
                                result.success(false)
                            }
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }

                "syncState" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    ReminderStateStore.saveSyncPayload(this, args)
                    LanguageQuestWidgetProvider.updateAllWidgets(this)
                    ReminderScheduler.rescheduleAll(this)
                    result.success(null)
                }

                "cancelNotification" -> {
                    ReminderNotificationHelper.cancel(this)
                    result.success(null)
                }

                "setRuntimeFlags" -> {
                    val inAppStudyActive = call.argument<Boolean>("inAppStudyActive")
                    val quickReviewOpen = call.argument<Boolean>("quickReviewOpen")
                    ReminderStateStore.setRuntimeFlags(
                        context = this,
                        inAppStudyActive = inAppStudyActive,
                        quickReviewOpen = quickReviewOpen
                    )
                    result.success(null)
                }

                "finishQuickReviewHost" -> {
                    try {
                        moveTaskToBack(true)
                    } catch (_: Exception) {}
                    result.success(null)
                }

                "pullLastNativePromptAtMs" -> {
                    result.success(ReminderStateStore.getLastActivePromptMs(this))
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == REQUEST_POST_NOTIFICATIONS) {
            val pending = pendingNotificationPermissionResult
            pendingNotificationPermissionResult = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                pending.success(granted)
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_SAVE_JSON) {
            val result = pendingResult
            val content = pendingContent
            pendingResult = null
            pendingContent = null
            if (result != null) {
                if (resultCode != Activity.RESULT_OK || data?.data == null || content == null) {
                    result.success(false)
                } else {
                    try {
                        val uri = data.data!!
                        val stream = contentResolver.openOutputStream(uri, "wt")
                            ?: contentResolver.openOutputStream(uri)
                        if (stream == null) {
                            result.success(false)
                        } else {
                            stream.use { out ->
                                out.write(content.toByteArray(Charsets.UTF_8))
                                out.flush()
                            }
                            result.success(true)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
            }
            return
        }
        if (requestCode == REQUEST_PICK_JSON) {
            val result = pendingResult
            pendingResult = null
            if (result != null) {
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    result.success(null)
                } else {
                    try {
                        val uri = data.data!!
                        val text = contentResolver.openInputStream(uri)
                            ?.bufferedReader(Charsets.UTF_8)
                            ?.use { it.readText() }
                        result.success(text)
                    } catch (_: Exception) {
                        result.success(null)
                    }
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
