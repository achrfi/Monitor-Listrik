package com.monitorlistrik.monitor_listrik

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    private var running = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "monitor_listrik/alerts")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    if (call.arguments == true && Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED && permissionResult == null
                    ) {
                        permissionResult = result
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 734)
                    } else {
                        activate(result)
                    }
                }
                "stop" -> {
                    stopMonitoring()
                    result.success(null)
                }
                "settings" -> {
                    val manager = getSystemService(NotificationManager::class.java)
                    val intent = if (Build.VERSION.SDK_INT >= 26) {
                        if (manager.areNotificationsEnabled()) {
                            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_CHANNEL_ID, AlarmService.DANGER)
                        } else {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        }.putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else {
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                    }
                    startActivity(intent)
                    result.success(null)
                }
                "update", "budget" -> {
                    if (running) {
                        startService(Intent(this, AlarmService::class.java)
                            .setAction(call.method)
                            .putExtra("online", call.argument<Boolean>("online") == true)
                            .putExtra("ring", call.argument<Boolean>("ring") == true)
                            .putExtra("title", call.argument<String>("title"))
                            .putExtra("detail", call.argument<String>("detail")))
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun activate(result: MethodChannel.Result) {
        val manager = getSystemService(NotificationManager::class.java)
        AlarmService.channels(manager)
        val alert = if (Build.VERSION.SDK_INT >= 26) manager.getNotificationChannel(AlarmService.DANGER) else null
        if (!manager.areNotificationsEnabled() || alert?.importance == NotificationManager.IMPORTANCE_NONE) {
            stopMonitoring()
            result.success("blocked")
            return
        }
        if (!running) {
            try {
                val service = Intent(this, AlarmService::class.java)
                if (Build.VERSION.SDK_INT >= 26) startForegroundService(service) else startService(service)
                running = true
            } catch (_: IllegalStateException) {
                result.success("error")
                return
            }
        }
        val quiet = alert != null &&
            (alert.importance < NotificationManager.IMPORTANCE_DEFAULT || alert.sound == null)
        result.success(if (quiet) "quiet" else "on")
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 734) {
            val result = permissionResult ?: return
            permissionResult = null
            activate(result)
        }
    }

    override fun onResume() {
        super.onResume()
        channel?.invokeMethod("resume", null)
    }

    private fun stopMonitoring() {
        permissionResult?.success("blocked")
        permissionResult = null
        running = false
        stopService(Intent(this, AlarmService::class.java))
        getSystemService(NotificationManager::class.java).cancel(AlarmService.ALERT_ID)
        getSystemService(NotificationManager::class.java).cancel(AlarmService.BUDGET_ID)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stopMonitoring()
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
