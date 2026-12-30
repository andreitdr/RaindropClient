package com.raindrop.client.core

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.net.InetAddress
import java.net.UnknownHostException
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import uniffi.raindrop_app.Host
import uniffi.raindrop_app.HostSystem
import uniffi.raindrop_app.LogLevel
import uniffi.raindrop_app.Platform

/** What the core asks of the system. */
class AndroidPlatform(private val context: Context) : Platform {
    /** The activity in front, if there is one: the system's prompts are shown over it. */
    val window = MutableStateFlow<FragmentActivity?>(null)
    private val secrets = Secrets(context)

    val host = Host(
        system = HostSystem.ANDROID,
        name = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL,
        // Kept out of backups: what is in it opens only with keys that never leave this device.
        folder = context.noBackupFilesDir.resolve("raindrop").apply { mkdirs() }.path,
        cache = context.cacheDir.resolve("raindrop").path,
    )

    override fun readSecret(key: String) = secrets.read(key)

    override fun writeSecret(key: String, value: String) = secrets.write(key, value)

    override fun deleteSecret(key: String) = secrets.delete(key)

    override fun canCheckOwner() =
        BiometricManager.from(context).canAuthenticate(OWNER) == BiometricManager.BIOMETRIC_SUCCESS

    override suspend fun isOwner(reason: String): Boolean {
        val window = window.filterNotNull().first()
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { waiting ->
                val answer = object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) =
                        waiting.resume(true)

                    override fun onAuthenticationError(code: Int, message: CharSequence) = waiting.resume(false)
                }
                val prompt = BiometricPrompt(window, ContextCompat.getMainExecutor(context), answer)
                val asked = BiometricPrompt.PromptInfo.Builder().setTitle(reason).setAllowedAuthenticators(OWNER)
                prompt.authenticate(asked.build())
                waiting.invokeOnCancellation { window.runOnUiThread(prompt::cancelAuthentication) }
            }
        }
    }

    override suspend fun allowReaching(host: String): Boolean =
        Build.VERSION.SDK_INT >= 37 && isLocal(host) && ask(Manifest.permission.ACCESS_LOCAL_NETWORK)

    /** Whether [host] is a machine on the network this phone is in. */
    private suspend fun isLocal(host: String) = host.endsWith(".local", ignoreCase = true) || try {
        withContext(Dispatchers.IO) { InetAddress.getAllByName(host) }.any { address ->
            val first = address.address.map(Byte::toUByte)
            val isShared = first.size == 4 && first[0] == 100.toUByte() && first[1] in 64.toUByte()..127.toUByte()
            val isUnique = first.size == 16 && first[0] in 0xFC.toUByte()..0xFD.toUByte()
            address.isSiteLocalAddress || address.isLinkLocalAddress || isShared || isUnique
        }
    } catch (_: UnknownHostException) {
        false
    }

    /** Asks for a permission unless it was given before. Returns whether it is given now and was not before. */
    private suspend fun ask(permission: String): Boolean {
        if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return false
        val window = window.filterNotNull().first()
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { waiting ->
                var asking: ActivityResultLauncher<String>? = null
                val contract = ActivityResultContracts.RequestPermission()
                asking = window.activityResultRegistry.register(permission, contract) { isGiven ->
                    asking?.unregister()
                    if (waiting.isActive) waiting.resume(isGiven)
                }
                asking.launch(permission)
            }
        }
    }

    override fun copy(text: String) =
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(null, text))

    override fun log(level: LogLevel, line: String) {
        val priority = when (level) {
            LogLevel.ERROR -> Log.ERROR
            LogLevel.WARNING -> Log.WARN
            LogLevel.INFO -> Log.INFO
        }
        Log.println(priority, "Raindrop", line)
    }

    private companion object {
        /** A face, a fingerprint, or the phone's own PIN, pattern or password. */
        const val OWNER = Authenticators.BIOMETRIC_WEAK or Authenticators.DEVICE_CREDENTIAL
    }
}
