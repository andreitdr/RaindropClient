package com.raindrop.client.calls

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.raindrop.client.MainActivity
import com.raindrop.client.R
import com.raindrop.client.RaindropApplication
import com.raindrop.client.look.symbol
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import uniffi.raindrop_app.PageIcon

/** What a call does that Android wants to be told of. */
enum class CallUse { MICROPHONE, SCREEN }

/**
 * Keeps a call going while the app is not on the screen. Android stops an app soon after that, with its microphone,
 * unless a service with a notification says what goes on.
 */
class CallService : Service() {
    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        running = this
    }

    override fun onDestroy() {
        running = null
        shown.value = emptySet()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // It has to show itself even when the call has ended since.
        show()
        if (wanted.value.isEmpty()) stopSelf()
        return START_NOT_STICKY
    }

    /** Swiping the app away ends its call, as on an iPhone. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        (application as RaindropApplication).running?.client?.leaveCall()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    private fun show() {
        val uses = wanted.value
        var type = 0
        if (Build.VERSION.SDK_INT >= 30 && (CallUse.MICROPHONE in uses || uses.isEmpty())) {
            type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        if (Build.VERSION.SDK_INT >= 29 && CallUse.SCREEN in uses) {
            type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        }
        try {
            ServiceCompat.startForeground(this, NOTIFICATION, notification(uses), type)
            shown.value = uses
        } catch (error: SecurityException) {
            Log.w("Raindrop", "the system does not let the call go on in the background", error)
        }
    }

    private fun notification(uses: Set<CallUse>) = run {
        val channel = NotificationChannel(CALLS, getString(R.string.calls), NotificationManager.IMPORTANCE_LOW)
        channel.description = getString(R.string.calls_hint)
        channel.setShowBadge(false)
        // Nothing changes when it is there already.
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        val open = Intent(this, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        NotificationCompat.Builder(this, CALLS)
            .setSmallIcon(PageIcon.SPEAKER.symbol)
            .setContentTitle(getString(R.string.in_a_call))
            .setContentText(if (CallUse.SCREEN in uses) getString(R.string.sharing_screen) else null)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .build()
    }

    companion object {
        private const val CALLS = "raindrop.call"
        private const val NOTIFICATION = 1
        private val wanted = MutableStateFlow(emptySet<CallUse>())

        /** What the system has been told of. */
        private val shown = MutableStateFlow(emptySet<CallUse>())

        /** Only touched on the main thread. */
        private var running: CallService? = null

        /** Returns whether the system lets it. */
        suspend fun begin(context: Context, use: CallUse): Boolean {
            wanted.updateAndGet { it + use }
            withContext(Dispatchers.Main) {
                running?.show() ?: context.startForegroundService(Intent(context, CallService::class.java))
            }
            val isShown = withTimeoutOrNull(5.seconds) { shown.first { use in it } } != null
            if (!isShown) end(context, use)
            return isShown
        }

        fun end(context: Context, use: CallUse) {
            val before = wanted.value
            val left = wanted.updateAndGet { it - use }
            if (use !in before) return
            ContextCompat.getMainExecutor(context).execute {
                if (left.isEmpty()) context.stopService(Intent(context, CallService::class.java)) else running?.show()
            }
        }
    }
}
