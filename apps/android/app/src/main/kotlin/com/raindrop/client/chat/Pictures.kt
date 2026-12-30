package com.raindrop.client.chat

import android.content.res.Resources
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.widget.ImageView
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.graphics.drawable.toDrawable
import com.raindrop.client.R
import com.raindrop.client.look.Gap
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.Viewer

/**
 * A picture that is read from the disk, away from the thread that draws. One that moves does. Nothing is kept in memory
 * that is longer than [longestEdge], in pixels. It covers its place, if it [fills], or all of it is seen.
 */
@Composable
fun DiskPicture(path: String, longestEdge: Int, modifier: Modifier = Modifier, fills: Boolean = false) {
    val picture by produceState<Drawable?>(null, path) {
        value = withContext(Dispatchers.IO) { read(path, longestEdge) }
    }
    AndroidView(
        { ImageView(it).apply { scaleType = if (fills) ImageView.ScaleType.CENTER_CROP else ImageView.ScaleType.FIT_CENTER } },
        modifier.clearAndSetSemantics {},
    ) {
        if (it.drawable !== picture) {
            it.setImageDrawable(picture)
            if (Build.VERSION.SDK_INT >= 28) (picture as? AnimatedImageDrawable)?.start()
        }
    }
}

private fun read(path: String, longestEdge: Int): Drawable? = try {
    if (Build.VERSION.SDK_INT >= 28) {
        ImageDecoder.decodeDrawable(ImageDecoder.createSource(File(path))) { decoder, info, _ ->
            val longest = maxOf(info.size.width, info.size.height)
            if (longest > longestEdge) decoder.setTargetSampleSize((longest + longestEdge - 1) / longestEdge)
        }
    } else {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, size)
        val sample = BitmapFactory.Options().apply {
            inSampleSize = maxOf(1, maxOf(size.outWidth, size.outHeight) / longestEdge)
        }
        BitmapFactory.decodeFile(path, sample)?.toDrawable(Resources.getSystem())
    }
} catch (_: IOException) {
    null
}

/** A picture over the whole window, to be looked at closely. */
@Composable
fun PictureViewer(viewer: Viewer, close: () -> Unit) {
    val properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    Dialog(close, properties) {
        var zoom by remember { mutableFloatStateOf(1f) }
        var place by remember { mutableStateOf(Offset.Zero) }
        Box(
            Modifier.fillMaxSize().background(Color.Black)
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, pinch, _ ->
                        zoom = (zoom * pinch).coerceIn(1f, 8f)
                        val (across, down) = size.width * (zoom - 1) / 2 to size.height * (zoom - 1) / 2
                        val moved = place + pan
                        place = Offset(moved.x.coerceIn(-across, across), moved.y.coerceIn(-down, down))
                    }
                }
                .pointerInput(Unit) {
                    detectTapGestures(onDoubleTap = {
                        zoom = if (zoom > 1f) 1f else 2.5f
                        place = Offset.Zero
                    })
                }
                .semantics { contentDescription = viewer.name },
        ) {
            val zoomed = Modifier.fillMaxSize().graphicsLayer {
                scaleX = zoom
                scaleY = zoom
                translationX = place.x
                translationY = place.y
            }
            DiskPicture(viewer.path, 4096, zoomed)
            val corner = Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(Gap.s)
                .background(Color.Black.copy(alpha = 0.4f), CircleShape)
            SymbolButton(PageIcon.CLOSE.symbol, stringResource(R.string.close), corner, tint = Color.White, press = close)
        }
    }
}
