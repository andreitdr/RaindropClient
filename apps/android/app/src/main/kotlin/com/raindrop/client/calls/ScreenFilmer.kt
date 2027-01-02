package com.raindrop.client.calls

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Size
import android.view.Display
import android.view.Surface
import kotlin.math.max
import kotlin.math.min
import uniffi.raindrop_app.CallFilm
import uniffi.raindrop_app.ScreenWish

/** What is on the phone's screen, or of the one app that the person has chosen. */
class ScreenFilmer(private val context: Context, private val projections: MediaProjectionManager) {
    private var filming: ScreenFilming? = null

    @Synchronized
    fun start(consent: Intent, wanted: ScreenWish, film: CallFilm) {
        stop()
        val projection = projections.getMediaProjection(Activity.RESULT_OK, consent) ?: throw SecurityException()
        filming = ScreenFilming(context, projection, wanted, film)
    }

    /** The picture goes on. Returns whether its sound comes. */
    @Synchronized
    fun setSound(isOn: Boolean) = filming?.setSound(isOn) ?: false

    @Synchronized
    fun stop() {
        filming?.end()
        filming = null
    }
}

private class ScreenFilming(
    context: Context,
    private val projection: MediaProjection,
    private val wanted: ScreenWish,
    private val film: CallFilm,
) : MediaProjection.Callback(), DisplayManager.DisplayListener {
    private val displays = context.getSystemService(DisplayManager::class.java)
    private val density = context.resources.configuration.densityDpi
    private val thread = HandlerThread("raindrop-screen").apply { start() }

    /** Everything but the beginning and the end happens there. */
    private val handler = Handler(thread.looper)
    private var size = fitted(whole())
    private var reader = read(size)
    private val display: VirtualDisplay

    /** When the last picture was taken, and whether another is about to be. */
    private var takenAt = 0L
    private var isDue = false

    @Volatile
    private var isOver = false
    private var listener: ScreenListener? = null

    init {
        projection.registerCallback(this, handler)
        val flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR
        display = projection.createVirtualDisplay(
            "Raindrop", size.width, size.height, density, flags, reader.surface, null, handler,
        ) ?: throw SecurityException()
        displays.registerDisplayListener(this, handler)
    }

    private fun read(size: Size) = ImageReader.newInstance(size.width, size.height, PixelFormat.RGBA_8888, 3).apply {
        setOnImageAvailableListener({ due() }, handler)
    }

    /** Takes the newest picture as soon as it is time for one, so that the last before a pause is never left out. */
    private fun due() {
        if (isDue) return
        isDue = true
        val next = takenAt + 1000 / wanted.frameRate.toLong()
        handler.postAtTime(::take, max(next, SystemClock.uptimeMillis()))
    }

    private fun take() {
        isDue = false
        if (isOver) return
        val picture = reader.acquireLatestImage() ?: return
        takenAt = SystemClock.uptimeMillis()
        picture.use { film.take(it.width, it.height, it.planes[0].buffer, it.planes[0].rowStride) }
    }

    /** As large as the screen is, the way it is held. */
    private fun whole(): Size {
        val screen = displays.getDisplay(Display.DEFAULT_DISPLAY)
        val (width, height) = screen.mode.run { physicalWidth to physicalHeight }
        val isOnItsSide = screen.rotation == Surface.ROTATION_90 || screen.rotation == Surface.ROTATION_270
        return if (isOnItsSide) Size(height, width) else Size(width, height)
    }

    /** No larger than what is wanted, whichever way it is held, and even. */
    private fun fitted(size: Size): Size {
        val (long, short) = max(size.width, size.height) to min(size.width, size.height)
        val (width, height) = wanted.width.toFloat() to wanted.height.toFloat()
        val scale = minOf(1f, max(width, height) / long, min(width, height) / short)
        fun part(edge: Int) = max(2, (edge * scale).toInt() / 2 * 2)
        return Size(part(size.width), part(size.height))
    }

    private fun resize(to: Size) {
        val fitted = fitted(to)
        if (isOver || fitted == size) return
        size = fitted
        val before = reader
        reader = read(fitted)
        display.resize(fitted.width, fitted.height, density)
        display.surface = reader.surface
        before.close()
    }

    override fun onDisplayAdded(id: Int) = Unit
    override fun onDisplayRemoved(id: Int) = Unit
    override fun onDisplayChanged(id: Int) {
        if (id == Display.DEFAULT_DISPLAY) resize(whole())
    }

    /** From Android 14, where it may be one app that is shared. */
    override fun onCapturedContentResize(width: Int, height: Int) = resize(Size(width, height))

    /** The person has ended it from the system's own notice, or has locked the phone. */
    override fun onStop() {
        if (!isOver) film.ended()
    }

    fun setSound(isOn: Boolean): Boolean {
        listener?.close()
        listener = if (isOn && Build.VERSION.SDK_INT >= 29) ScreenListener.start(projection, film) else null
        return listener != null
    }

    fun end() {
        isOver = true
        listener?.close()
        listener = null
        displays.unregisterDisplayListener(this)
        projection.unregisterCallback(this)
        projection.stop()
        handler.post {
            display.release()
            reader.close()
            thread.quit()
        }
    }
}
