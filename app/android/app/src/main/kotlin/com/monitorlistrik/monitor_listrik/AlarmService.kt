package com.monitorlistrik.monitor_listrik

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.media.AudioAttributes
import android.os.Build
import android.provider.Settings

// Keeps the operator's live SSE session in a foreground process while minimized.
// The service receives only display text and changes in alarm/connection state.
class AlarmService : Service() {
    companion object {
        const val DANGER = "electrical_danger"
        const val ALERT_ID = 202
        const val BUDGET_ID = 203
        private const val BUDGET = "terminal_budget"
        private const val MONITOR = "live_monitor"
        private const val STATUS_ID = 201
        private val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()

        fun channels(manager: NotificationManager) {
            if (Build.VERSION.SDK_INT < 26) return
            manager.createNotificationChannel(
                NotificationChannel(MONITOR, "Pemantauan ESP32", NotificationManager.IMPORTANCE_LOW)
                    .apply { setSound(null, null); setShowBadge(false) }
            )
            manager.createNotificationChannel(
                NotificationChannel(BUDGET, "Anggaran listrik terminal", NotificationManager.IMPORTANCE_DEFAULT)
            )
            manager.createNotificationChannel(
                NotificationChannel(DANGER, "Bahaya daya dan suhu", NotificationManager.IMPORTANCE_HIGH)
                    .apply {
                        description = "Daya mendekati batas, beban berlebih atau colokan panas"
                        setSound(Settings.System.DEFAULT_ALARM_ALERT_URI, audio)
                        enableVibration(true)
                    }
            )
        }
    }

    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private var online: Boolean? = null
    private var alertActive = false
    private var alertChannel = DANGER

    override fun onBind(intent: Intent) = null

    @Suppress("DEPRECATION")
    private fun builder(id: String): Notification.Builder {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, id)
                else Notification.Builder(this)
        return b.setSmallIcon(R.drawable.ic_warning).setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
    }

    override fun onCreate() {
        super.onCreate()
        channels(manager)
        manager.cancel(ALERT_ID)
        manager.cancel(BUDGET_ID)
        startForeground(STATUS_ID, status())
    }

    private fun status() = builder(MONITOR)
        .setContentTitle("Monitor Listrik")
        .setContentText(if (online == true) "Memantau daya dan suhu ESP32" else "Menunggu data terbaru ESP32")
        .setShowWhen(false).setOngoing(true).setOnlyAlertOnce(true).build()

    @Suppress("DEPRECATION")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "budget") {
            val title = intent.getStringExtra("title").orEmpty()
            val detail = intent.getStringExtra("detail").orEmpty()
            if (title.isEmpty()) manager.cancel(BUDGET_ID)
            else manager.notify(BUDGET_ID, builder(BUDGET)
                .setContentTitle(title).setContentText(detail)
                .setStyle(Notification.BigTextStyle().bigText(detail))
                .setAutoCancel(true).build())
            return START_NOT_STICKY
        }
        if (intent == null || !intent.hasExtra("online")) return START_NOT_STICKY
        val connected = intent.getBooleanExtra("online", false)
        if (online != connected) {
            online = connected
            manager.notify(STATUS_ID, status())
        }
        val title = intent.getStringExtra("title").orEmpty()
        val detail = intent.getStringExtra("detail").orEmpty()
        val ring = intent.getBooleanExtra("ring", false)
        if (!connected || title.isEmpty()) {
            manager.cancel(ALERT_ID)
            alertActive = false
        } else {
            // A recross inside the hysteresis band still needs a visible warning.
            // onlyAlertOnce cannot silence a first post after cancellation.
            if (ring) {
                if (alertChannel != DANGER) manager.cancel(ALERT_ID)
                alertChannel = DANGER
            } else if (!alertActive) {
                alertChannel = MONITOR
            } else if (manager.activeNotifications.none { it.id == ALERT_ID }) {
                // Respect an operator dismissal until the next escalation.
                return START_NOT_STICKY
            }
            alertActive = true
            val alarm = builder(alertChannel).setCategory(Notification.CATEGORY_ALARM)
                .setContentTitle(title).setContentText(detail)
                .setStyle(Notification.BigTextStyle().bigText(detail))
                .setOnlyAlertOnce(!ring).setAutoCancel(true)
            if (Build.VERSION.SDK_INT < 26 && ring) {
                alarm.setPriority(Notification.PRIORITY_HIGH)
                    .setSound(Settings.System.DEFAULT_ALARM_ALERT_URI, audio)
                    .setDefaults(Notification.DEFAULT_VIBRATE)
            }
            manager.notify(ALERT_ID, alarm.build())
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        manager.cancel(ALERT_ID)
        manager.cancel(BUDGET_ID)
        super.onDestroy()
    }
}
