package com.raindrop.client.calls

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.util.Size
import android.view.Display
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.InitializationException
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import com.raindrop.client.R
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import uniffi.raindrop_app.CallFilm
import uniffi.raindrop_app.CameraWish
import uniffi.raindrop_app.PlatformException
import uniffi.raindrop_app.SystemCamera

/** The camera, for as long as somebody wants its pictures. */
class CameraFilmer(private val context: Context) {
    private var filming: Filming? = null

    suspend fun cameras() = known().map { it.first }

    /** Android has no names for them, so they go by the side they are on. */
    private suspend fun known(): List<Pair<SystemCamera, CameraInfo>> {
        val found = try {
            ProcessCameraProvider.awaitInstance(context).availableCameraInfos
        } catch (_: InitializationException) {
            emptyList()
        }
        val counts = mutableMapOf<Int, Int>()
        return found.map { camera ->
            val (id, name) = when (camera.lensFacing) {
                CameraSelector.LENS_FACING_FRONT -> "front" to R.string.camera_front
                CameraSelector.LENS_FACING_BACK -> "back" to R.string.camera_back
                else -> "other" to R.string.camera_other
            }
            val count = counts.merge(name, 1, Int::plus) ?: 1
            val number = if (count > 1) " $count" else ""
            val isFront = camera.lensFacing != CameraSelector.LENS_FACING_BACK
            SystemCamera(id + number, context.getString(name) + number, isFront) to camera
        }
    }

    suspend fun start(wanted: CameraWish, film: CallFilm) = withContext(Dispatchers.Main) {
        stop()
        val known = known()
        val camera = when (val id = wanted.camera) {
            null -> known.firstOrNull { it.first.isFront } ?: known.firstOrNull()
            else -> known.firstOrNull { it.first.id == id }
        } ?: throw PlatformException.Failed("no such camera was found")
        val started = Filming(context, ProcessCameraProvider.awaitInstance(context), film)
        filming = started
        if (!started.open(camera.second, Size(wanted.width.toInt(), wanted.height.toInt()))) {
            stop()
            throw PlatformException.Failed("another app may be using it")
        }
    }

    suspend fun stop() = withContext(Dispatchers.Main) {
        filming?.end()
        filming = null
    }
}

/** What CameraX films for. It goes on whatever becomes of the window. Only touched on the main thread. */
private class Filming(
    context: Context,
    private val cameras: ProcessCameraProvider,
    private val film: CallFilm,
) : LifecycleOwner, Observer<CameraState> {
    override val lifecycle = LifecycleRegistry(this)
    private val displays = context.getSystemService(DisplayManager::class.java)
    private val pictures = Executors.newSingleThreadExecutor()
    private val opened = CompletableDeferred<Boolean>()
    private var state: LiveData<CameraState>? = null
    private var analysis: ImageAnalysis? = null

    /** Keeps the pictures upright, however the phone is held. */
    private val turning = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit
        override fun onDisplayRemoved(id: Int) = Unit
        override fun onDisplayChanged(id: Int) {
            if (id == Display.DEFAULT_DISPLAY) analysis?.targetRotation = displays.getDisplay(id).rotation
        }
    }

    suspend fun open(camera: CameraInfo, size: Size): Boolean {
        // No smaller than what is wanted, as the rest is made to fit later.
        val fits = ResolutionStrategy(size, ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)
        val sizes = ResolutionSelector.Builder().setResolutionStrategy(fits)
            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
        val analysis = ImageAnalysis.Builder()
            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
            .setOutputImageRotationEnabled(true)
            .setTargetRotation(displays.getDisplay(Display.DEFAULT_DISPLAY).rotation)
            .setResolutionSelector(sizes.build())
            .build()
        analysis.setAnalyzer(pictures) { picture ->
            picture.use { film.take(it.width, it.height, it.planes[0].buffer, it.planes[0].rowStride) }
        }
        this.analysis = analysis
        displays.registerDisplayListener(turning, Handler(Looper.getMainLooper()))
        lifecycle.currentState = Lifecycle.State.RESUMED
        val bound = try {
            cameras.bindToLifecycle(this, camera.cameraSelector, analysis)
        } catch (_: IllegalArgumentException) {
            return false
        }
        state = bound.cameraInfo.cameraState.also { it.observeForever(this) }
        return withTimeoutOrNull(5.seconds) { opened.await() } == true
    }

    override fun onChanged(value: CameraState) {
        if (value.type == CameraState.Type.OPEN) opened.complete(true)
        // It tries again by itself after all the others.
        if (value.error?.type == CameraState.ErrorType.CRITICAL && !opened.complete(false)) film.ended()
    }

    fun end() {
        state?.removeObserver(this)
        displays.unregisterDisplayListener(turning)
        analysis?.let {
            it.clearAnalyzer()
            cameras.unbind(it)
        }
        lifecycle.currentState = Lifecycle.State.DESTROYED
        pictures.shutdown()
    }
}
