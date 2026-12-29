package app.velaria.velaria

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.content.ContextCompat

// Main-thread transitions only. Each heartbeat renews a bounded lease.
object WakeLockArbiter {
    private var requested = false

    fun setActive(context: Context, active: Boolean) {
        val intent = Intent(context, VelariaKeepAliveService::class.java)
        if (active) {
            ContextCompat.startForegroundService(context, intent)
            requested = true
        } else if (requested) {
            requested = false
            context.stopService(intent)
        }
    }
}

class VelariaKeepAliveService : Service() {
    private var foreground = false
    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { stopSelf() }
    private val lock by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Velaria:Stage")
            .apply { setReferenceCounted(false) }
    }

    override fun onCreate() {
        super.onCreate()
        try {
            promote()
            foreground = true
        } catch (_: RuntimeException) {
            stopSelf()
        }
    }

    private fun promote() {
        val channel = "velaria_tasks"
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channel, "舞台任务", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        startForeground(31, builder.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Velaria")
            .setOngoing(true).setOnlyAlertOnce(true).build())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!foreground) return START_NOT_STICKY
        handler.removeCallbacks(expire)
        lock.acquire(120_000L)
        handler.postDelayed(expire, 120_000L)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        if (foreground && lock.isHeld) lock.release()
        super.onDestroy()
    }
}
