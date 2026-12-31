package com.raindrop.client.look

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import kotlin.math.roundToInt
import uniffi.raindrop_app.Avatar
import uniffi.raindrop_app.PageButton
import uniffi.raindrop_app.TextSpan
import uniffi.raindrop_app.TextSpanLook

/** A button that is only a drawing. */
@Composable
fun SymbolButton(
    @DrawableRes symbol: Int,
    label: String,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tint: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    size: Dp = 22.dp,
    press: () -> Unit,
) {
    IconButton(press, modifier, enabled) {
        val color = if (enabled) tint else tint.copy(alpha = 0.5f)
        Icon(painterResource(symbol), label, Modifier.size(size), color)
    }
}

@Composable
fun SymbolButton(button: PageButton, modifier: Modifier = Modifier, size: Dp = 22.dp, press: () -> Unit) =
    SymbolButton(button.icon?.symbol ?: R.drawable.symbol_unknown, button.label, modifier, button.enabled, size = size, press = press)

/** From nothing to [most], in steps. It follows the finger at once, whatever comes of it. */
@Composable
fun SteppedSlider(
    value: Double,
    most: Double,
    step: Double,
    label: String,
    shown: String,
    modifier: Modifier = Modifier,
    slide: (Double) -> Unit,
) {
    val state = remember(most) { SliderState(value.toFloat(), trackRange = 0f..most.toFloat()) }
    LaunchedEffect(value, state.isDragging) { if (!state.isDragging) state.value = value.toFloat() }
    val said = modifier.semantics {
        contentDescription = label
        stateDescription = shown
    }
    Slider(
        state,
        { at ->
            state.value = at
            val stepped = (at / step).roundToInt() * step
            if (stepped != value) slide(stepped)
        },
        said,
    )
}

/** Finds the pictures of members, by the names that the core gives them. */
val LocalPictures = staticCompositionLocalOf<(String) -> ImageBitmap?> { { null } }

/** What stands for a member: their picture, or the first letter of their name. */
@Composable
fun AvatarView(avatar: Avatar, modifier: Modifier = Modifier, size: Dp = 36.dp, tone: Color = Color(avatar.tone.toInt())) {
    val picture = avatar.picture?.let(LocalPictures.current)
    if (picture != null) {
        val round = modifier.size(size).clip(CircleShape).clearAndSetSemantics {}
        return Image(picture, null, round, contentScale = ContentScale.Crop, filterQuality = FilterQuality.Medium)
    }
    Box(modifier.size(size).background(tone, CircleShape).clearAndSetSemantics {}, Alignment.Center) {
        // It does not grow with the person's text, as its circle does not.
        val letter = with(LocalDensity.current) { (size * 0.42f).toSp() }
        Text(avatar.initial, color = Color.White, fontSize = letter, fontWeight = FontWeight.Bold)
    }
}

/** With a mark that says whether they are there. */
@Composable
fun PresentAvatar(avatar: Avatar, isOnline: Boolean, modifier: Modifier = Modifier) {
    val colors = LocalColors.current
    val mark = if (isOnline) colors.online else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)
    Box(modifier) {
        AvatarView(avatar, Modifier.alpha(if (isOnline) 1f else 0.5f), 32.dp)
        val dot = Modifier.align(Alignment.BottomEnd).size(10.dp)
        Box(dot.background(colors.sidebar, CircleShape).padding(2.dp).background(mark, CircleShape))
    }
}

/** Something here was not read. */
@Composable
fun UnreadMark(modifier: Modifier = Modifier) =
    Box(modifier.size(8.dp).background(MaterialTheme.colorScheme.tertiary, CircleShape))

/** As one text, which breaks into lines as one. */
@Composable
fun List<TextSpan>.drawn(): AnnotatedString {
    val scheme = MaterialTheme.colorScheme
    val bold = SpanStyle(fontWeight = FontWeight.Bold)
    return buildAnnotatedString {
        for (span in this@drawn) {
            when (span.look) {
                TextSpanLook.PLAIN -> append(span.text)
                TextSpanLook.BOLD -> withStyle(bold) { append(span.text) }
                TextSpanLook.MENTION -> withStyle(bold.copy(scheme.primary)) { append(span.text) }
                TextSpanLook.MENTION_OF_YOU -> withStyle(bold.copy(scheme.tertiary)) { append(span.text) }
            }
        }
    }
}
