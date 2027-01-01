package com.raindrop.client.pages

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import uniffi.raindrop_app.Paint
import uniffi.raindrop_app.ThemeCard

/** Themes to choose from, up to four beside each other. */
@Composable
internal fun ThemesView(themes: List<ThemeCard>, press: (String) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val columns = (maxWidth / 200.dp).toInt().coerceIn(1, 4)
        Column(verticalArrangement = Arrangement.spacedBy(Gap.m)) {
            for (line in themes.chunked(columns)) {
                // Each as high as the highest of its line.
                Row(Modifier.height(IntrinsicSize.Max), Arrangement.spacedBy(Gap.m)) {
                    for (theme in line) ThemeCardView(theme, Modifier.weight(1f).fillMaxHeight(), press)
                    repeat(columns - line.size) { Box(Modifier.weight(1f)) }
                }
            }
        }
    }
}

@Composable
private fun ThemeCardView(theme: ThemeCard, modifier: Modifier, press: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val pressed = modifier.clip(Corner.card).selectable(theme.chosen, role = Role.RadioButton) { press(theme.id) }
    Surface(pressed, Corner.card, LocalColors.current.raised, border = edge(theme.chosen)) {
        Column(Modifier.padding(Gap.s), Arrangement.spacedBy(Gap.s)) {
            val line = Modifier.border(edge(false), Corner.control)
            Box(Modifier.fillMaxWidth().height(104.dp).clip(Corner.control).then(line)) {
                theme.paints.forEachIndexed { index, paint ->
                    ThemeMiniature(paint, Modifier.fillMaxSize().clip(if (index == 0) RectangleShape else farSide))
                }
            }
            Row(Modifier.padding(start = Gap.xs).heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).align(Alignment.Top)) {
                    Text(theme.name, overflow = TextOverflow.Ellipsis, maxLines = 1, style = type.titleSmall)
                    theme.detail?.let {
                        Text(it, color = scheme.onSurfaceVariant, maxLines = 2, style = type.labelSmall)
                    }
                }
                for (button in theme.buttons) SymbolButton(button, Modifier.size(36.dp), 18.dp) { press(button.id) }
                if (theme.chosen) Icon(painterResource(R.drawable.symbol_done), null, tint = scheme.primary)
            }
        }
    }
}

/** What is right of a slanted line. */
private val farSide = GenericShape { size, _ ->
    moveTo(size.width * 0.62f, 0f)
    lineTo(size.width, 0f)
    lineTo(size.width, size.height)
    lineTo(size.width * 0.38f, size.height)
    close()
}

/** The main view in a theme's colours, small: the rail, the channels and a conversation. */
@Composable
internal fun ThemeMiniature(paint: Paint, modifier: Modifier = Modifier) = Canvas(modifier) {
    // Drawn on a grid a hundred high.
    val unit = size.height / 100
    scale(unit, Offset.Zero) { draw(paint, size.width / unit) }
}

private fun DrawScope.draw(paint: Paint, width: Float) {
    fun box(x: Float, y: Float, width: Float, height: Float, color: Color, radius: Float) =
        drawRoundRect(color, Offset(x, y), Size(width, height), CornerRadius(radius))

    fun dot(x: Float, y: Float, radius: Float, color: Color) = drawCircle(color, radius, Offset(x, y))

    val accent = Color(paint.accent.toInt())
    val chat = Color(paint.chat.toInt())
    val ink = Color(paint.ink.toInt())
    val muted = Color(paint.muted.toInt()).copy(alpha = 0.7f)
    val raised = Color(paint.raised.toInt())
    val sheet = width - 68
    box(0f, 0f, width, 100f, Color(paint.sidebar.toInt()), 0f)
    box(0f, 0f, 22f, 100f, Color(paint.rail.toInt()), 0f)
    dot(11f, 14f, 6f, accent)
    dot(11f, 31f, 6f, raised)
    dot(11f, 48f, 6f, raised)
    box(26f, 10f, 22f, 5f, ink, 2.5f)
    box(24f, 24f, 36f, 12f, chat, 4f)
    box(28f, 28.5f, 18f, 3f, ink, 1.5f)
    box(28f, 43.5f, 22f, 3f, muted, 1.5f)
    dot(55f, 45f, 2.2f, Color(paint.lamp.toInt()))
    box(28f, 57.5f, 15f, 3f, muted, 1.5f)
    dot(30f, 88f, 4.5f, raised)
    dot(33f, 91f, 2f, Color(paint.online.toInt()))
    box(64f, 4f, sheet, 92f, chat, 7f)
    for ((y, name, words) in listOf(Triple(16f, 0.22f, 0.6f), Triple(40f, 0.16f, 0.42f))) {
        dot(75f, y + 4, 5f, muted)
        box(84f, y, sheet * name, 3.4f, ink, 1.7f)
        box(84f, y + 7, sheet * words, 3f, muted, 1.5f)
    }
    box(84f, 53f, sheet * 0.3f, 3f, accent, 1.5f)
    box(69f, 76f, sheet - 10, 14f, raised, 5f)
    box(width - 20, 79f, 8f, 8f, accent, 3f)
}
