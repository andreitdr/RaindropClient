package com.raindrop.raindrop_client

import android.util.Base64
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONObject

/**
 * A push from a Raindrop server, through its push gateway and FCM. Runs whether or not the app
 * is: everything it needs — the server's key and name — is kept by [MessageNotifications], so
 * no Flutter engine starts.
 *
 * The push is FCM data only, `rd` holding the server's sealed `raindrop.v1.PushPayload` (proto3
 * JSON). Google sees nothing of who wrote where; only this device can open it.
 */
class RaindropMessagingService : FirebaseMessagingService() {

    override fun onMessageReceived(message: RemoteMessage) {
        val sealed = message.data["rd"] ?: return
        val bytes = runCatching { Base64.decode(sealed, Base64.DEFAULT) }.getOrNull() ?: return
        val json = MessageNotifications.open(applicationContext, bytes) ?: return
        val payload = runCatching { JSONObject(json) }.getOrNull() ?: return
        val tag = payload.optString("tag")
        if (tag.isEmpty()) return

        payload.optJSONObject("message")?.let { said ->
            val channelId = said.optString("channelId")
            if (channelId.isEmpty()) return
            MessageNotifications.show(
                applicationContext,
                serverTag = tag,
                channelId = channelId,
                messageId = said.optString("messageId"),
                title = said.optString("authorName", "Raindrop"),
                // A direct channel's name is reserved and means nothing to a person.
                body = (if (said.optBoolean("direct")) "Direct message" else "#${said.optString("channelName")}") +
                    " · " +
                    MessageNotifications.serverName(applicationContext, tag),
            )
            return
        }
        payload.optJSONObject("clear")?.let { clear ->
            MessageNotifications.cancelChannel(applicationContext, tag, clear.optString("channelId"))
        }
    }

    override fun onNewToken(token: String) {
        onToken?.invoke(token)
    }

    companion object {
        /** Told of a new token while the app is running, so Dart registers it with every server. */
        @Volatile
        var onToken: ((String) -> Unit)? = null
    }
}
