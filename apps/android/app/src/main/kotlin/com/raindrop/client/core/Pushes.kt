package com.raindrop.client.core

import android.content.Context
import android.util.Base64
import android.util.Log
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.raindrop.client.R
import com.raindrop.client.RaindropApplication
import java.security.GeneralSecurityException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONException
import org.json.JSONObject
import uniffi.raindrop_app.MessageNotification
import uniffi.raindrop_app.PlatformException
import uniffi.raindrop_app.PushKey
import uniffi.raindrop_app.PushService
import uniffi.raindrop_app.PushToken

/**
 * What pushes need on this phone: the app's address at Google, and what each server encrypts them with, which is read
 * without the rest of the app.
 */
class Pushes(private val context: Context) {
    private val keys = Secrets(context, "pushes")

    /** `null` in an app that was built without a Firebase project, and where Google's services are missing. */
    suspend fun token(): PushToken? {
        if (!connect(context)) return null
        return suspendCancellableCoroutine { waiting ->
            FirebaseMessaging.getInstance().token.addOnCompleteListener { answer ->
                if (!answer.isSuccessful) Log.i("Raindrop", "no address for pushes: ${answer.exception?.message}")
                val token = if (answer.isSuccessful) answer.result else null
                waiting.resume(token?.let { PushToken(PushService.GOOGLE, it, context.packageName) })
            }
        }
    }

    fun keep(server: String, key: PushKey?) {
        if (key == null) return keys.delete(server)
        keys.write(server, "${Base64.encodeToString(key.key, Base64.NO_WRAP)} ${key.serverName}")
    }

    /** What a server sealed, with the name this phone has for the server. Only one of the keys opens it. */
    fun open(sealed: ByteArray): Pair<JSONObject, String>? {
        if (sealed.size <= NONCE_BYTES + TAG_BITS / 8) return null
        for (server in keys.names()) try {
            val kept = keys.read(server) ?: continue
            val key = SecretKeySpec(Base64.decode(kept.substringBefore(' '), Base64.NO_WRAP), "AES")
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, sealed, 0, NONCE_BYTES))
            val opened = cipher.doFinal(sealed, NONCE_BYTES, sealed.size - NONCE_BYTES).decodeToString()
            return JSONObject(opened) to kept.substringAfter(' ')
        } catch (_: GeneralSecurityException) {
            // Another server's.
        } catch (error: PlatformException) {
            Log.w("Raindrop", "a push key could not be read", error)
        } catch (error: JSONException) {
            Log.w("Raindrop", "a push could not be read", error)
        }
        return null
    }

    companion object {
        private const val NONCE_BYTES = 12
        private const val TAG_BITS = 128

        /** Names the Firebase project that the app was built with. False when there is none. */
        fun connect(context: Context): Boolean {
            if (FirebaseApp.getApps(context).isNotEmpty()) return true
            val named = listOf(R.string.fcm_project, R.string.fcm_app, R.string.fcm_key, R.string.fcm_sender)
            val (project, app, key, sender) = named.map(context::getString)
            if (listOf(project, app, key, sender).any(String::isEmpty)) return false
            val options = FirebaseOptions.Builder()
                .setProjectId(project).setApplicationId(app).setApiKey(key).setGcmSenderId(sender)
            FirebaseApp.initializeApp(context, options.build())
            return true
        }
    }
}

/**
 * Shows what a server pushed, without starting the app. Google sees neither who wrote nor where: a push is only data,
 * sealed for this phone.
 */
class PushListener : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val sealed = try {
            Base64.decode(message.data["rd"] ?: return, Base64.DEFAULT)
        } catch (_: IllegalArgumentException) {
            return
        }
        val (push, serverName) = Pushes(this).open(sealed) ?: return
        val server = push.optString("tag").ifEmpty { return }
        val notifications = Notifications(this)
        push.optJSONObject("message")?.let { said ->
            val channel = said.optString("channelId").ifEmpty { return }
            // What a direct channel is called means nothing to a person.
            val place = if (said.optBoolean("direct")) getString(R.string.direct_message) else "#${said.optString("channelName")}"
            val author = said.optString("authorName", getString(R.string.app_name))
            val text = "$place · $serverName"
            notifications.show(MessageNotification(server, channel, said.optString("messageId"), author, text))
        }
        push.optJSONObject("clear")?.let { notifications.clear(server, it.optString("channelId")) }
    }

    override fun onNewToken(token: String) {
        (application as RaindropApplication).running?.client?.pushTokenChanged()
    }
}
