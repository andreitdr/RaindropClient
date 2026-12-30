package com.raindrop.client.look

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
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

/** What stands for a member. */
@Composable
fun AvatarView(avatar: Avatar, modifier: Modifier = Modifier, size: Dp = 36.dp, tone: Color = Color(avatar.tone.toInt())) {
    Box(modifier.size(size).background(tone, CircleShape).clearAndSetSemantics {}, Alignment.Center) {
        // It does not grow with the person's text, as its circle does not.
        val letter = with(LocalDensity.current) { (size * 0.42f).toSp() }
        Text(avatar.initial, color = Color.White, fontSize = letter, fontWeight = FontWeight.Bold)
    }
}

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
