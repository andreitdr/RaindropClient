package com.raindrop.client.core

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.raindrop.client.MainActivity
import com.raindrop.client.R
import uniffi.raindrop_app.MessageNotification

/**
 * That somebody wrote, whether the app runs or a push has woken no more than this. There is one for each channel, so the
 * next takes its place, and it stays until it is opened, put away or read elsewhere.
 */
class Notifications(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    fun show(shown: MessageNotification) {
        if (!manager.areNotificationsEnabled()) return
        val channel = NotificationChannel(MESSAGES, context.getString(R.string.messages), NotificationManager.IMPORTANCE_HIGH)
        channel.description = context.getString(R.string.messages_hint)
        // Nothing changes when it is there already.
        manager.createNotificationChannel(channel)
        val open = Intent(context, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(SERVER, shown.server).putExtra(CHANNEL, shown.channel).putExtra(MESSAGE, shown.message)
        val request = "${shown.server}/${shown.channel}".hashCode()
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val notification = NotificationCompat.Builder(context, MESSAGES)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(shown.title)
            .setContentText(shown.text)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setGroup(shown.server)
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(context, request, open, flags))
        manager.notify(shown.server, shown.channel.hashCode(), notification.build())
    }

    /** Takes down what is shown for a channel, or for a whole server. */
    fun clear(server: String, channel: String?) {
        if (channel != null) return manager.cancel(server, channel.hashCode())
        for (shown in manager.activeNotifications) if (shown.tag == server) manager.cancel(shown.tag, shown.id)
    }

    companion object {
        private const val MESSAGES = "raindrop.messages"
        private const val SERVER = "raindrop.server"
        private const val CHANNEL = "raindrop.channel"
        private const val MESSAGE = "raindrop.message"

        /** What an intent opens, if it is from one of these. */
        fun opened(intent: Intent?, open: (server: String, channel: String, message: String?) -> Unit) {
            val server = intent?.getStringExtra(SERVER) ?: return
            val channel = intent.getStringExtra(CHANNEL) ?: return
            open(server, channel, intent.getStringExtra(MESSAGE)?.ifEmpty { null })
        }
    }
}
