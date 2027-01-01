package com.raindrop.client.core

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.RequiresApi
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.raindrop.client.calls.CallService
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.UUID
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import uniffi.raindrop_app.HeardServices
import uniffi.raindrop_app.Host
import uniffi.raindrop_app.HostSystem
import uniffi.raindrop_app.LanDiscovery
import uniffi.raindrop_app.LogLevel
import uniffi.raindrop_app.MessageNotification
import uniffi.raindrop_app.NetworkService
import uniffi.raindrop_app.PickedFile
import uniffi.raindrop_app.Platform
import uniffi.raindrop_app.PlatformException
import uniffi.raindrop_app.PushKey
import uniffi.raindrop_app.PushToken
import uniffi.raindrop_app.SavePlace
import uniffi.raindrop_app.VideoStill

/** What the core asks of the system. */
class AndroidPlatform(private val context: Context) : Platform {
    /** The activity in front, if there is one: the system's prompts are shown over it. */
    val window = MutableStateFlow<FragmentActivity?>(null)
    private val secrets = Secrets(context)
    private val notifications = Notifications(context)
    private val pushes = Pushes(context)

    val host = Host(
        system = HostSystem.ANDROID,
        name = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL,
        // Kept out of backups: what is in it opens only with keys that never leave this device.
        folder = context.noBackupFilesDir.resolve("raindrop").apply { mkdirs() }.path,
        cache = context.cacheDir.resolve("raindrop").path,
        showsCalls = true,
    )

    override fun readSecret(key: String) = secrets.read(key)

    override fun writeSecret(key: String, value: String) = secrets.write(key, value)

    override fun deleteSecret(key: String) = secrets.delete(key)

    private val backup by lazy { GoogleBackup(context) }

    override suspend fun isCloudEncrypted() = backup.isEncrypted()

    override suspend fun readCloud() = backup.read()

    override suspend fun writeCloud(bytes: ByteArray) = backup.write(bytes)

    override suspend fun deleteCloud() = backup.delete()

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
        Build.VERSION.SDK_INT >= 37 && isLocal(host) && !has(Manifest.permission.ACCESS_LOCAL_NETWORK) &&
            mayUse(Manifest.permission.ACCESS_LOCAL_NETWORK)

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

    /** While it looks for the person's other devices. Without the lock a phone passes over what was sent to all. */
    private var discovery: LanDiscovery? = null
    private val hearsAll = context.getSystemService(WifiManager::class.java).createMulticastLock("raindrop")

    override suspend fun startDiscovery(kind: String, own: NetworkService, heard: HeardServices) {
        if (Build.VERSION.SDK_INT >= 37 && !mayUse(Manifest.permission.ACCESS_LOCAL_NETWORK)) {
            throw PlatformException.Failed("the person did not allow it")
        }
        hearsAll.acquire()
        discovery = try {
            LanDiscovery.start(kind, own, heard)
        } catch (error: PlatformException) {
            hearsAll.release()
            throw error
        }
    }

    override suspend fun stopDiscovery() {
        discovery?.close() ?: return
        discovery = null
        hearsAll.release()
    }

    private fun has(permission: String) = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Asks for a permission unless it was given before. */
    internal suspend fun mayUse(permission: String) =
        has(permission) || launch(ActivityResultContracts.RequestPermission(), permission)

    /** Has something of the system's come up over the app, and waits for what the person does there. */
    internal suspend fun <I, O> launch(contract: ActivityResultContract<I, O>, input: I): O {
        val window = window.filterNotNull().first()
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { waiting ->
                var asking: ActivityResultLauncher<I>? = null
                asking = window.activityResultRegistry.register(UUID.randomUUID().toString(), contract) { answer ->
                    asking?.unregister()
                    if (waiting.isActive) waiting.resume(answer)
                }
                asking.launch(input)
            }
        }
    }

    override suspend fun pickFiles(folder: String): List<PickedFile> {
        val chosen = launch(ActivityResultContracts.OpenMultipleDocuments(), arrayOf("*/*"))
        return withContext(Dispatchers.IO) {
            chosen.mapIndexedNotNull { index, uri ->
                val name = nameOf(uri)
                // Two of them may have the same name.
                val copy = File(folder, "$index/${name.replace('/', '_')}")
                if (copy(uri, copy)) PickedFile(name, copy.path) else null
            }
        }
    }

    override suspend fun pickPicture(folder: String): String? {
        val pictures = PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
        val chosen = launch(ActivityResultContracts.PickVisualMedia(), pictures) ?: return null
        val copy = File(folder, "picture")
        val isHere = withContext(Dispatchers.IO) {
            Build.VERSION.SDK_INT >= 28 && draw(chosen, copy) || copy(chosen, copy)
        }
        return if (isHere) copy.path else null
    }

    /** As a JPEG, which what cameras make is not always. */
    @RequiresApi(28)
    private fun draw(from: Uri, to: File) = try {
        val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, from)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = maxOf(info.size.width, info.size.height)
            if (longest > 1024) decoder.setTargetSampleSize((longest + 1023) / 1024)
        }
        to.parentFile?.mkdirs()
        to.outputStream().use { picture.compress(Bitmap.CompressFormat.JPEG, 90, it) }
    } catch (error: IOException) {
        Log.i("Raindrop", "a picture could not be drawn", error)
        false
    }

    private fun copy(from: Uri, to: File) = try {
        to.parentFile?.mkdirs()
        context.contentResolver.openInputStream(from)?.use { chosen -> to.outputStream().use(chosen::copyTo) } != null
    } catch (error: IOException) {
        Log.w("Raindrop", "what was chosen could not be read", error)
        false
    }

    private fun nameOf(uri: Uri): String {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME)
        val name = context.contentResolver.query(uri, columns, null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
        return name ?: uri.lastPathSegment ?: "file"
    }

    override suspend fun choosePlace(name: String): SavePlace = SavePlace.Later

    override suspend fun exportFile(path: String, name: String, mimeType: String): Boolean {
        val place = launch(ActivityResultContracts.CreateDocument(mimeType), name) ?: return false
        try {
            withContext(Dispatchers.IO) {
                val to = context.contentResolver.openOutputStream(place) ?: throw IOException("nowhere to write to")
                to.use { File(path).inputStream().use { from -> from.copyTo(to) } }
            }
        } catch (error: IOException) {
            throw PlatformException.Failed(error.message ?: "The file could not be written.")
        }
        return true
    }

    override suspend fun videoStill(path: String): VideoStill? = withContext(Dispatchers.IO) {
        val video = MediaMetadataRetriever()
        try {
            video.setDataSource(path)
            fun number(key: Int) = video.extractMetadata(key)?.toLongOrNull()
            val length = number(MediaMetadataRetriever.METADATA_KEY_DURATION)
            // The very first is often black.
            val at = minOf(1_000_000, (length ?: 0) * 100)
            val still = video.getFrameAtTime(at) ?: return@withContext null
            val jpeg = ByteArrayOutputStream().also { still.compress(Bitmap.CompressFormat.JPEG, 80, it) }
            // As it is shown, however the camera was held.
            VideoStill(jpeg.toByteArray(), still.width.toUInt(), still.height.toUInt(), length)
        } catch (error: RuntimeException) {
            Log.i("Raindrop", "no still of a video", error)
            null
        } finally {
            video.release()
        }
    }

    override suspend fun allowNotifications(): Boolean {
        if (Build.VERSION.SDK_INT >= 33) mayUse(Manifest.permission.POST_NOTIFICATIONS)
        // What a call has said before that is lost.
        ContextCompat.getMainExecutor(context).execute(CallService::refresh)
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    override fun showNotification(notification: MessageNotification) = notifications.show(notification)

    override fun clearNotifications(server: String, channel: String?) = notifications.clear(server, channel)

    override suspend fun pushToken(): PushToken? = pushes.token()

    override fun keepPushKey(server: String, key: PushKey?) = pushes.keep(server, key)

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
