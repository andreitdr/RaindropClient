package com.raindrop.raindrop_client

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The app's one activity, plus the channel Dart keeps a call alive over.
 *
 * A fragment activity because unlocking the app with a fingerprint or face (local_auth) shows the
 * system's biometric prompt, which is a fragment.
 *
 * Everything else is plugins; this exists only because Android has no
 * plugin-free way to run a microphone in the background, or to capture the
 * screen from there — and to reach Block Store ([BlockStoreChannel]). See
 * [CallForegroundService] for why a service is needed at all, and
 * `core/voice/call_session_host.dart` for the Dart end of this channel.
 */
class MainActivity : FlutterFragmentActivity() {

    private companion object {
        const val CHANNEL = "raindrop/call_session"
        const val NOTIFICATIONS_CHANNEL = "raindrop/notifications"
        const val NOTIFICATIONS_REQUEST = 4101
    }

    private var notifications: MethodChannel? = null

    /** Dart asked whether it may notify, and is waiting for the answer. */
    private var permissionAnswer: MethodChannel.Result? = null

    /** The notification the app was opened from, until Dart takes it. */
    private var launchTap: Map<String, String>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BlockStoreChannel.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        registerNotifications(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        // The one thing the service says back: a screen capture ended from
        // outside the app — its notification's Stop sharing, or the system
        // closing it. Dart ends the share; the service only noticed.
        val main = Handler(Looper.getMainLooper())
        CallForegroundService.onCaptureEnded = {
            main.post { channel.invokeMethod("captureEnded", null) }
        }
        // And the notification's Mute and Leave, which Dart carries out as the
        // call bar's buttons would.
        CallForegroundService.onAction = { action ->
            main.post { channel.invokeMethod("action", action) }
        }

        channel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // `begin` and `update` are the same request here:
                    // starting an already-started foreground service just
                    // re-issues its notification. Dart keeps the two apart
                    // because iOS and desktop hosts may not.
                    "begin", "update" -> {
                        CallForegroundService.start(applicationContext, describe(call))
                        if (call.method == "begin") askForNotifications()
                        result.success(null)
                    }

                    "end" -> {
                        CallForegroundService.stop(applicationContext)
                        result.success(null)
                    }

                    // The call starts or stops capturing the screen. Answered
                    // with whether the service took (or dropped) the type,
                    // because the capture that follows needs it in place.
                    "capture" -> result.success(
                        CallForegroundService.setCapturing(
                            call.argument<Boolean>("capturing") ?: false,
                        ),
                    )

                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Message notifications and pushes, over `raindrop/notifications` — see
     * `lib/core/notifications/notification_host.dart` and [MessageNotifications].
     */
    private fun registerNotifications(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL)
        notifications = channel
        launchTap = tapOf(intent)
        val main = Handler(Looper.getMainLooper())
        RaindropMessagingService.onToken = { token ->
            main.post { channel.invokeMethod("pushToken", pushToken(token)) }
        }

        channel.setMethodCallHandler { call, result ->
            val serverTag = call.argument<String>("serverTag").orEmpty()
            when (call.method) {
                "requestPermission" -> requestNotifications(result)
                "show" -> {
                    MessageNotifications.show(
                        applicationContext,
                        serverTag = serverTag,
                        channelId = call.argument<String>("channelId").orEmpty(),
                        messageId = call.argument<String>("messageId").orEmpty(),
                        title = call.argument<String>("title").orEmpty(),
                        body = call.argument<String>("body").orEmpty(),
                    )
                    result.success(null)
                }
                "cancelChannel" -> {
                    MessageNotifications.cancelChannel(
                        applicationContext,
                        serverTag,
                        call.argument<String>("channelId").orEmpty(),
                    )
                    result.success(null)
                }
                "cancelServer" -> {
                    MessageNotifications.cancelServer(applicationContext, serverTag)
                    result.success(null)
                }
                "takeLaunchTap" -> {
                    result.success(launchTap)
                    launchTap = null
                }
                "pushToken" -> {
                    if (!RaindropApplication.pushConfigured(applicationContext)) {
                        result.success(null)
                    } else {
                        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                            result.success(if (task.isSuccessful) pushToken(task.result) else null)
                        }
                    }
                }
                "setPushKey" -> {
                    val key = runCatching {
                        Base64.decode(call.argument<String>("key").orEmpty(), Base64.DEFAULT)
                    }.getOrNull()
                    if (key != null && key.size == 32) {
                        MessageNotifications.setPushKey(
                            applicationContext,
                            serverTag,
                            key,
                            call.argument<String>("serverName").orEmpty(),
                        )
                    }
                    result.success(null)
                }
                "removePushKey" -> {
                    MessageNotifications.removePushKey(applicationContext, serverTag)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pushToken(token: String) =
        mapOf("platform" to "fcm", "token" to token, "appId" to packageName)

    /** The notification an intent was opened from, if it was one of ours. */
    private fun tapOf(intent: Intent?): Map<String, String>? {
        val serverTag = intent?.getStringExtra(MessageNotifications.EXTRA_SERVER_TAG) ?: return null
        val channelId = intent.getStringExtra(MessageNotifications.EXTRA_CHANNEL_ID) ?: return null
        return mapOf(
            "serverTag" to serverTag,
            "channelId" to channelId,
            "messageId" to intent.getStringExtra(MessageNotifications.EXTRA_MESSAGE_ID).orEmpty(),
        )
    }

    /** A notification opened while the app was already running (the activity is single-top). */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val tap = tapOf(intent) ?: return
        notifications?.invokeMethod("tap", tap)
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        permissionAnswer?.success(false)
        permissionAnswer = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
    }

    /**
     * The call as Dart sent it (`CallSessionDescription.toMap()`), read
     * leniently: a missing or mistyped key is the quiet default.
     */
    private fun describe(call: MethodCall) = CallDescription(
        title = call.argument<String>("title").orEmpty(),
        body = call.argument<String>("body").orEmpty(),
        connectedAt = call.argument<Number>("connectedAt")?.toLong() ?: 0L,
        micOn = call.argument<Boolean>("micOn") ?: true,
        deafened = call.argument<Boolean>("deafened") ?: false,
        reconnecting = call.argument<Boolean>("reconnecting") ?: false,
        prominent = call.argument<Boolean>("showOutsideApp") ?: true,
    )

    /**
     * Asks to show notifications, the first time a call starts.
     *
     * From Android 13 an app shows none until the user has said it may, and
     * that includes the ongoing-call one: the service still runs without it,
     * but the call is then invisible outside the app — and so is the only way
     * to stop sharing a screen without coming back. Asked when a call begins
     * because that is the moment the notification means something. Android
     * itself stops asking after two refusals, so this never nags.
     */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        // Plugins take their own answers from here too.
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATIONS_REQUEST) return
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        permissionAnswer?.success(granted)
        permissionAnswer = null
        if (granted) {
            // The notification was posted before it was allowed, and dropped.
            CallForegroundService.refresh()
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Nothing left to tell: the engine it would be told through is going.
        CallForegroundService.onCaptureEnded = null
        CallForegroundService.onAction = null
        RaindropMessagingService.onToken = null
        notifications = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
