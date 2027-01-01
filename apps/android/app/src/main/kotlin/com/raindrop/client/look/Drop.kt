package com.raindrop.client.look

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan
import kotlinx.coroutines.launch

/** Of the drop on the canvas of its icon, which is 1024 each way. */
private val bounds = Rect(276f, 150f, 748f, 862f)

/**
 * A shape between a circle ([amount] 0) and the drop from the app's icon (1): a raindrop that is also a speech bubble,
 * its tail at the lower right. Only servers are drops, and only the one being looked at is a whole one.
 *
 * The same path as `DROP` in `tool/icons/make_svgs.py`; change them together.
 */
class DropShape(private val amount: Float = 1f) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline =
        Outline.Generic(dropPath(size, amount, size.minDimension / 2 * CIRCLE))

    companion object {
        /** How much of the place it is given the circle takes: the drop is taller, and is cut off at the edge. */
        const val CIRCLE = 48 / 56f
    }
}

private fun dropPath(size: Size, amount: Float, radius: Float): Path {
    // A drop as tall as the circle has much less to it, so it stands a little taller to look the same size.
    val scale = 2.28f * radius / bounds.height

    // Every point of the drop has one on the circle it grows out of: x and y on the icon's canvas, and the angle
    // clockwise from the bottom, with a handle along the circle from there.
    fun at(x: Int, y: Int, angle: Float, handle: Float = 0f): Offset {
        val (sine, cosine) = sin(angle) to cos(angle)
        val round = Offset(sine + cosine * handle, cosine - sine * handle) * radius
        val drop = Offset(x - bounds.center.x, y - bounds.center.y) * scale
        return Offset(size.width / 2, size.height / 2) + round + (drop - round) * amount
    }

    val whole = PI.toFloat()
    val half = whole / 2
    val quarter = 0.5523f // The handle of a quarter circle.
    // Where the tail leaves the drop and comes back to it.
    val out = 0.44f
    val back = 0.91f
    val toTail = 4 / 3f * tan(out / 4)
    val toSide = 4 / 3f * tan((half - back) / 4)
    return Path().apply {
        fun curve(a: Offset, b: Offset, to: Offset) = cubicTo(a.x, a.y, b.x, b.y, to.x, to.y)
        fun line(to: Offset) = lineTo(to.x, to.y)
        at(512, 150, whole).let { moveTo(it.x, it.y) }
        curve(at(452, 250, whole, quarter), at(276, 420, -half, -quarter), at(276, 600, -half))
        curve(at(276, 730, -half, quarter), at(381, 836, 0f, -quarter), at(512, 836, 0f))
        curve(at(548, 836, 0f, toTail), at(582, 828, out, -toTail), at(612, 814, out))
        line(at(728, 862, (out + back) / 2))
        line(at(702, 748, back))
        curve(at(731, 707, back, toSide), at(748, 656, half, -toSide), at(748, 600, half))
        curve(at(748, 420, half, quarter), at(572, 250, whole, -quarter), at(512, 150, whole))
        close()
    }
}

/** The app's mark, with its three dots. */
@Composable
fun DropMark(modifier: Modifier = Modifier, size: Dp = 72.dp) {
    val color = MaterialTheme.colorScheme.primary
    val dots = MaterialTheme.colorScheme.onPrimary
    Canvas(modifier.size(size)) {
        val scale = this.size.height / bounds.height
        // The shape makes itself that much larger than a circle would be.
        drawPath(dropPath(this.size, 1f, this.size.height / 2.28f), color)
        for (x in listOf(420f, 512f, 604f)) {
            val place = Offset((x - bounds.center.x) * scale, (610 - bounds.center.y) * scale)
            drawCircle(dots, 40 * scale, center + place)
        }
    }
}

/**
 * The mark landing, once, when it first shows: it falls the last of its way and the ground ripples under it. Already
 * landed where the system asks for less motion.
 */
@Composable
fun FallingDrop(size: Dp = 88.dp) {
    val context = LocalContext.current
    val isCalm = remember {
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
    }
    val fallen = remember { Animatable(if (isCalm) 1f else 0f) }
    val spread = remember { Animatable(if (isCalm) 1f else 0f) }
    LaunchedEffect(Unit) {
        launch { fallen.animateTo(1f, tween(450, easing = FastOutLinearInEasing)) }
        spread.animateTo(1f, tween(1080, 420, LinearOutSlowInEasing))
    }
    val color = MaterialTheme.colorScheme.primary
    Box(Modifier.size(size * 2.2f, size * 1.35f), Alignment.TopCenter) {
        Canvas(Modifier.matchParentSize()) {
            // Rings seen at a slant, as on water.
            for (ring in 1..3) {
                val width = this.size.width * ring / 3 * spread.value
                val oval = Size(width, width * 0.22f)
                val middle = Offset(this.size.width / 2, this.size.height * 0.78f)
                val stroke = Stroke(max(1f, 2.4f - ring * 0.5f).dp.toPx())
                val corner = middle - Offset(oval.width, oval.height) / 2f
                drawOval(color.copy(alpha = 0.5f - ring * 0.12f), corner, oval, style = stroke)
            }
        }
        DropMark(
            Modifier.alpha(fallen.value).graphicsLayer { translationY = -size.toPx() * 0.8f * (1 - fallen.value) },
            size,
        )
    }
}
