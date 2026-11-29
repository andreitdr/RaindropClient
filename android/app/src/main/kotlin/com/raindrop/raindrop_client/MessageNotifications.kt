package com.raindrop.raindrop_client

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.NotificationCompat
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Message notifications on Android, shared by the app (over `raindrop/notifications`, see
 * `lib/core/notifications/notification_host.dart`) and by [RaindropMessagingService], which
 * posts them from a push with no Flutter engine running at all.
 *
 * Says who wrote where, never what. One notification per channel, tagged with the server, so a
 * channel's next message replaces it and reading the channel (or the server) takes it down.
 * Tapping one opens [MainActivity] at the message; it stays until it is opened or dismissed.
 */
object MessageNotifications {
    const val CHANNEL_ID = "raindrop.messages"
    const val EXTRA_SERVER_TAG = "raindrop.serverTag"
    const val EXTRA_CHANNEL_ID = "raindrop.channelId"
    const val EXTRA_MESSAGE_ID = "raindrop.messageId"

    private const val PREFS = "raindrop.push"
    private const val KEYSTORE_ALIAS = "raindrop.push.wrapping"

    fun ensureChannel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Messages",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply { description = "New messages in channels you have not muted" }
        manager.createNotificationChannel(channel)
    }

    /** The notification's id within its server's tag: one per channel. */
    private fun idFor(channelId: String) = channelId.hashCode()

    fun show(
        context: Context,
        serverTag: String,
        channelId: String,
        messageId: String,
        title: String,
        body: String,
    ) {
        ensureChannel(context)
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (!manager.areNotificationsEnabled()) return

        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_SERVER_TAG, serverTag)
            putExtra(EXTRA_CHANNEL_ID, channelId)
            putExtra(EXTRA_MESSAGE_ID, messageId)
        }
        val pending = PendingIntent.getActivity(
            context,
            "$serverTag/$channelId".hashCode(),
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(title)
            .setContentText(body)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setGroup(serverTag)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .build()
        manager.notify(serverTag, idFor(channelId), notification)
    }

    fun cancelChannel(context: Context, serverTag: String, channelId: String) {
        context.getSystemService(NotificationManager::class.java)?.cancel(serverTag, idFor(channelId))
    }

    fun cancelServer(context: Context, serverTag: String) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        for (shown in manager.activeNotifications) {
            if (shown.tag == serverTag) manager.cancel(shown.tag, shown.id)
        }
    }

    // ── Push keys ────────────────────────────────────────────────────────────
    //
    // Each server encrypts its pushes to this device with a key of the device's own. The push
    // handler needs it with the app closed, so it is kept here, wrapped by a key that never
    // leaves the Android Keystore, together with the server's name to show.

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun wrappingKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEYSTORE_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                KEYSTORE_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun setPushKey(context: Context, serverTag: String, key: ByteArray, serverName: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey())
        val wrapped = cipher.iv + cipher.doFinal(key)
        prefs(context).edit()
            .putString("key.$serverTag", Base64.encodeToString(wrapped, Base64.NO_WRAP))
            .putString("name.$serverTag", serverName)
            .apply()
    }

    fun removePushKey(context: Context, serverTag: String) {
        prefs(context).edit().remove("key.$serverTag").remove("name.$serverTag").apply()
    }

    fun serverName(context: Context, serverTag: String): String =
        prefs(context).getString("name.$serverTag", null) ?: "Raindrop"

    /** Every server's push key, by tag. */
    private fun pushKeys(context: Context): Map<String, ByteArray> {
        val wrapping = wrappingKey()
        val keys = mutableMapOf<String, ByteArray>()
        for ((name, value) in prefs(context).all) {
            if (!name.startsWith("key.") || value !is String) continue
            val wrapped = Base64.decode(value, Base64.NO_WRAP)
            if (wrapped.size <= 12) continue
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, wrapping, GCMParameterSpec(128, wrapped, 0, 12))
            runCatching { cipher.doFinal(wrapped, 12, wrapped.size - 12) }
                .onSuccess { keys[name.removePrefix("key.")] = it }
        }
        return keys
    }

    /**
     * Opens a push's payload — nonce (12) ‖ ciphertext ‖ tag (16), AES-256-GCM — with whichever
     * server's key it was sealed under. Null when none of them opens it.
     */
    fun open(context: Context, sealed: ByteArray): String? {
        if (sealed.size <= 28) return null
        for (key in pushKeys(context).values) {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(key, "AES"),
                GCMParameterSpec(128, sealed, 0, 12),
            )
            val plaintext = runCatching { cipher.doFinal(sealed, 12, sealed.size - 12) }.getOrNull()
            if (plaintext != null) return String(plaintext, Charsets.UTF_8)
        }
        return null
    }
}
