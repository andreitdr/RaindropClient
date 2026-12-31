package com.raindrop.client.calls

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ServerModel
import com.raindrop.client.look.AvatarView
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.CallBar
import uniffi.raindrop_app.CallMark
import uniffi.raindrop_app.CallPerson
import uniffi.raindrop_app.CallTone
import uniffi.raindrop_app.Tool

/**
 * Rings that spread this far from somebody who speaks: a voice, and nothing else. What is in it is round, unless it has a
 * [corner].
 */
@Composable
fun Rippling(isActive: Boolean, reach: Dp, corner: Dp? = null, content: @Composable () -> Unit) = Box {
    content()
    if (!isActive) return@Box
    val spread = infiniteRepeatable<Float>(tween(1600, easing = LinearEasing))
    val turn by rememberInfiniteTransition(label = "voice").animateFloat(0f, 1f, spread, label = "ring")
    val ink = LocalColors.current.online
    Canvas(Modifier.matchParentSize()) {
        fun ring(out: Float, opacity: Float) {
            val round = CornerRadius((corner?.toPx() ?: (size.minDimension / 2)) + out)
            val whole = Size(size.width + 2 * out, size.height + 2 * out)
            drawRoundRect(ink, Offset(-out, -out), whole, round, Stroke(2.dp.toPx()), opacity)
        }
        // Always there meanwhile, so that it is seen at a glance.
        ring(1.dp.toPx(), 1f)
        for (start in listOf(0f, 0.5f)) {
            val at = (turn + start) % 1f
            ring(1.dp.toPx() + at * reach.toPx(), (1 - at) * 0.6f)
        }
    }
}

/** What there is to know about somebody in a call. */
@Composable
fun MarksView(marks: List<CallMark>, modifier: Modifier = Modifier, size: Dp = 16.dp, ink: Color? = null) {
    val scheme = MaterialTheme.colorScheme
    Row(modifier, Arrangement.spacedBy(Gap.xs)) {
        for (mark in marks) {
            val tint = if (mark.isWrong) scheme.error else ink ?: scheme.onSurfaceVariant
            Icon(painterResource(mark.icon.symbol), mark.label, Modifier.size(size), tint)
        }
    }
}

/** A button that shows what is on or off, or under way. */
@Composable
fun ToolButton(tool: Tool, app: AppModel, modifier: Modifier = Modifier, size: Dp = 22.dp, ink: Color? = null) {
    val scheme = MaterialTheme.colorScheme
    if (tool.isBusy) {
        Box(modifier.size(40.dp).semantics { contentDescription = tool.label }, Alignment.Center) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        }
    } else {
        val tint = if (tool.isWrong) scheme.error else ink ?: scheme.onSurfaceVariant
        SymbolButton(tool.icon.symbol, tool.label, modifier.size(40.dp), tool.enabled, tint, size) {
            app.client.pressTool(tool.id)
        }
    }
}

/** At the end of a conversation's head. */
@Composable
fun HeadTools(app: AppModel) {
    for (tool in app.bars.value.head) key(tool.id) { ToolButton(tool, app) }
}

/**
 * The call that this device is in, whichever server it is on. In a narrow window it is one line, with the [tools] that the
 * person panel has otherwise.
 */
@Composable
fun CallBarView(bar: CallBar, app: AppModel, modifier: Modifier = Modifier, tools: List<Tool>? = null) {
    val colors = LocalColors.current
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val place = @Composable { inside: Modifier ->
        Text(
            bar.place, inside, scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 1,
            style = type.bodySmall,
        )
    }
    val ground = if (tools == null) Modifier.background(colors.chat, Corner.control) else Modifier.background(colors.raised)
    Row(
        modifier.fillMaxWidth().then(ground).padding(start = Gap.m, end = Gap.xs, top = 2.dp, bottom = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(Gap.xs), verticalAlignment = Alignment.CenterVertically) {
                Text(bar.label, color = bar.tone.ink(), maxLines = 1, style = type.titleSmall)
                Icon(painterResource(bar.lock.symbol), bar.lockLabel, Modifier.size(14.dp), bar.lockTone.ink())
                if (tools != null) place(Modifier.weight(1f))
            }
            if (tools == null) place(Modifier)
        }
        for (tool in tools.orEmpty()) ToolButton(tool, app, size = 20.dp)
        ToolButton(bar.hangUp, app, size = 20.dp)
    }
}

@Composable
private fun CallTone.ink() = when (this) {
    CallTone.GOOD -> LocalColors.current.online
    CallTone.WAITING -> MaterialTheme.colorScheme.tertiary
    CallTone.MUTED -> MaterialTheme.colorScheme.onSurfaceVariant
}

/** Somebody in the call of the channel above, in the channel list. */
@Composable
fun CallerRow(caller: CallPerson, server: ServerModel, app: AppModel) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.fillMaxWidth().padding(start = Gap.s, end = Gap.s)
            .clickable(!caller.isYou, role = Role.Button) { server.view.openCaller(caller.id) }
            .graphicsLayer { alpha = if (caller.isConnected) 1f else 0.55f }
            .heightIn(min = 36.dp)
            .padding(start = 34.dp, end = Gap.s),
        Arrangement.spacedBy(Gap.s),
        Alignment.CenterVertically,
    ) {
        Rippling(app.speaks(caller.id), 3.dp) { AvatarView(caller.avatar, size = 20.dp) }
        Text(
            caller.name, Modifier.weight(1f), muted, overflow = TextOverflow.Ellipsis, maxLines = 1,
            style = MaterialTheme.typography.bodyMedium,
        )
        MarksView(caller.marks, size = 14.dp)
    }
}
