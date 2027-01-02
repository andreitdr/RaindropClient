package com.raindrop.client.calls

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.util.Log
import androidx.activity.result.contract.ActivityResultContracts
import com.raindrop.client.core.AndroidPlatform
import com.raindrop.media.MediaLibrary
import com.sun.jna.Native
import com.sun.jna.Pointer
import java.nio.ByteBuffer
import uniffi.raindrop_app.CallFilm
import uniffi.raindrop_app.CallSystem
import uniffi.raindrop_app.CameraWish
import uniffi.raindrop_app.PictureFormat
import uniffi.raindrop_app.PicturePlane
import uniffi.raindrop_app.PlatformException
import uniffi.raindrop_app.ScreenBegun
import uniffi.raindrop_app.ScreenWish
import uniffi.raindrop_app.SoundFormat
import uniffi.raindrop_app.SystemBrowser
import uniffi.raindrop_app.SystemScreen
import uniffi.raindrop_app.WithoutSound

/** What a call needs of the phone: the camera, the screen, and room for its sound. */
class AndroidCalls(private val context: Context, private val platform: AndroidPlatform) : CallSystem {
    private val projections = context.getSystemService(MediaProjectionManager::class.java)
    private val camera = CameraFilmer(context)
    private val screen = ScreenFilmer(context, projections)
    private val sound = CallSound(context)

    /** What the person has said to the system's question whether the screen may be seen. It is good for once. */
    private var consent: Intent? = null

    /** Whether that is surely the whole screen. An app that is shared alone is not named, and all would be heard of it. */
    private var isWhole = false

    override fun loadEngine() {
        if (!MediaLibrary.load(context)) Log.e("Raindrop", "WebRTC did not find the sound devices")
    }

    override suspend fun cameras() = camera.cameras()

    override suspend fun startCamera(wanted: CameraWish, film: CallFilm) {
        if (!platform.mayUse(Manifest.permission.CAMERA)) {
            throw PlatformException.Failed("Raindrop is not allowed to use it")
        }
        camera.start(wanted, film)
    }

    override suspend fun stopCamera() = camera.stop()

    /** Everything on the screen is shared, so there is nothing to choose from. */
    override suspend fun screens() = emptyList<SystemScreen>()

    override suspend fun prepareScreen(withSound: Boolean): Boolean {
        val asking = when {
            // Up to then there was nothing but the whole screen.
            Build.VERSION.SDK_INT < 34 || !withSound -> projections.createScreenCaptureIntent()
            Build.VERSION.SDK_INT < 37 ->
                projections.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
            else -> projections.createScreenCaptureIntent(
                MediaProjectionConfig.Builder().setSourceEnabled(MediaProjectionConfig.PROJECTION_SOURCE_APP, false)
                    .setSourceEnabled(MediaProjectionConfig.PROJECTION_SOURCE_APP_CONTENT, false)
                    .setAudioRequested(true).build(),
            )
        }
        isWhole = Build.VERSION.SDK_INT < 34 || withSound
        val answer = platform.launch(ActivityResultContracts.StartActivityForResult(), asking)
        consent = answer.data.takeIf { answer.resultCode == Activity.RESULT_OK }
        return consent != null
    }

    override suspend fun startScreen(wanted: ScreenWish, film: CallFilm): ScreenBegun {
        val given = consent ?: throw PlatformException.Failed("the person was not asked")
        consent = null
        // Android hands out the screen only while a notification says so.
        if (!CallService.begin(context, CallUse.SCREEN)) throw PlatformException.Failed("the system did not allow it")
        try {
            screen.start(given, wanted, film)
            val hasSound = wanted.withSound && isWhole && screen.setSound(true)
            return ScreenBegun(hasSound, noScreenSound() ?: WithoutSound.ONLY_FROM_THE_START.takeIf { !isWhole })
        } catch (error: SecurityException) {
            stopScreen()
            throw PlatformException.Failed(error.message ?: "the system did not allow it")
        }
    }

    override suspend fun setScreenSound(on: Boolean) = screen.setSound(on && isWhole)

    override fun noScreenSound() = WithoutSound.NEEDS_NEWER_SYSTEM.takeIf { Build.VERSION.SDK_INT < 29 }

    override fun browsers() = emptyList<SystemBrowser>()

    override fun openPage(path: String, url: String) = throw PlatformException.Failed("a phone shares no tabs")

    override suspend fun stopScreen() {
        consent = null
        screen.stop()
        CallService.end(context, CallUse.SCREEN)
    }

    override suspend fun beginSound(isLoud: Boolean): Boolean {
        val mayBeHeard = platform.mayUse(Manifest.permission.RECORD_AUDIO)
        // Without it a call goes on only for as long as the app is on the screen.
        if (mayBeHeard) CallService.begin(context, CallUse.MICROPHONE)
        sound.begin(isLoud)
        return mayBeHeard
    }

    override fun setLoud(isLoud: Boolean) = sound.setLoud(isLoud)

    override fun endSound() {
        sound.end()
        CallService.end(context, CallUse.MICROPHONE)
    }
}

/** Hands on sound of several channels in turns, with 16 bits each. */
internal fun CallFilm.hear(frames: Int, channels: Int, sound: ByteBuffer) {
    val address = Pointer.nativeValue(Native.getDirectBufferPointer(sound))
    hear(frames.toUInt(), channels.toUInt(), SoundFormat.WHOLE, listOf(address.toULong()))
}

/** Hands on a picture of four bytes for each pixel, with red first. */
internal fun CallFilm.take(width: Int, height: Int, pixels: ByteBuffer, stride: Int) {
    val address = Pointer.nativeValue(Native.getDirectBufferPointer(pixels))
    val plane = PicturePlane(address.toULong(), stride.toUInt())
    take(width.toUInt(), height.toUInt(), PictureFormat.RGBA, listOf(plane))
}
