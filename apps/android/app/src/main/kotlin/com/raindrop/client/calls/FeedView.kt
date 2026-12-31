package com.raindrop.client.calls

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.view.Surface
import androidx.compose.foundation.AndroidEmbeddedExternalSurface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.core.graphics.createBitmap
import com.raindrop.client.core.AppModel
import com.sun.jna.Pointer
import kotlin.math.max
import kotlin.math.min
import uniffi.raindrop_app.FeedCanvas
import uniffi.raindrop_app.FeedPicture

/**
 * Somebody's camera, a share, or the person's own. It covers its place, with what does not fit cut off, if it [fills], or
 * all of it is seen.
 */
@Composable
fun FeedView(app: AppModel, feed: ULong, modifier: Modifier = Modifier, isMirrored: Boolean = false, fills: Boolean = true) {
    key(feed.toLong(), isMirrored, fills) {
        AndroidEmbeddedExternalSurface(modifier, isOpaque = false) {
            onSurface { surface, width, height ->
                val canvas = SurfaceCanvas(surface, isMirrored, fills, width, height)
                val drawing = app.client.drawFeed(feed, width.toUInt(), height.toUInt(), canvas)
                surface.onChanged { nowWide, nowHigh ->
                    canvas.resize(nowWide, nowHigh)
                    drawing.resize(nowWide.toUInt(), nowHigh.toUInt())
                }
                surface.onDestroyed {
                    canvas.end()
                    drawing.destroy()
                }
            }
        }
    }
}

/** Draws on the threads that the call engine brings its pictures on. */
private class SurfaceCanvas(
    private val surface: Surface,
    private val isMirrored: Boolean,
    private val fills: Boolean,
    private var width: Int,
    private var height: Int,
) : FeedCanvas {
    private var bitmap: Bitmap? = null
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
    private var isOver = false

    @Synchronized
    fun resize(width: Int, height: Int) {
        this.width = width
        this.height = height
    }

    /** Nothing is drawn any more once this returns. */
    @Synchronized
    fun end() {
        isOver = true
    }

    @Synchronized
    override fun draw(picture: FeedPicture) {
        if (isOver || !surface.isValid) return
        val (across, down) = picture.width.toInt() to picture.height.toInt()
        val drawn = bitmap?.takeIf { it.width == across && it.height == down }
            ?: createBitmap(across, down).also { bitmap = it }
        drawn.copyPixelsFromBuffer(Pointer(picture.address.toLong()).getByteBuffer(0, picture.length.toLong()))
        val turned = picture.turned.toInt()
        val (wide, high) = if (turned % 180 == 0) across to down else down to across
        val scales = width.toFloat() / wide to height.toFloat() / high
        val scale = if (fills) max(scales.first, scales.second) else min(scales.first, scales.second)
        val place = Matrix().apply {
            postTranslate(-across / 2f, -down / 2f)
            postRotate(turned.toFloat())
            postScale(if (isMirrored) -scale else scale, scale)
            postTranslate(width / 2f, height / 2f)
        }
        val canvas = surface.lockHardwareCanvas()
        try {
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            canvas.drawBitmap(drawn, place, smooth)
        } finally {
            surface.unlockCanvasAndPost(canvas)
        }
    }
}
