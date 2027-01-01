package com.raindrop.client.chat

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.raindrop.client.R
import com.raindrop.client.core.ChatModel
import com.raindrop.client.look.AvatarView
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.drawn
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.ChatRow
import uniffi.raindrop_app.MessageRow
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.ReplyLine
import uniffi.raindrop_app.RowMark
import uniffi.raindrop_app.allReactions
import uniffi.raindrop_app.quickReactions

/** One row of a conversation. What is in it is asked for as it is drawn. [hold] opens what can be done to it. */
@Composable
fun RowView(mark: RowMark, chat: ChatModel, hold: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    when (val row = remember(mark) { chat.chat.row(mark.id) }) {
        is ChatRow.Day -> Row(
            Modifier.padding(start = 64.dp, top = 18.dp, end = Gap.l, bottom = Gap.xs),
            Arrangement.spacedBy(Gap.m),
            Alignment.CenterVertically,
        ) {
            val style = MaterialTheme.typography.labelMedium
            Text(row.text, Modifier.semantics { heading() }, scheme.onSurfaceVariant, maxLines = 1, style = style)
            HorizontalDivider(Modifier.weight(1f))
        }
        is ChatRow.More -> Box(Modifier.fillMaxWidth().heightIn(min = 48.dp), Alignment.Center) {
            if (row.busy) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                TextButton({ chat.chat.act(mark.id, mark.id) }) { Text(row.label) }
            }
        }
        is ChatRow.Message -> MessageView(mark.id, row.message, chat, hold)
        null -> Unit
    }
}

@Composable
private fun MessageView(id: String, message: MessageRow, chat: ChatModel, hold: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val act: (String) -> Unit = { chat.chat.act(id, it) }
    val ground by animateColorAsState(
        when {
            message.isHighlighted -> scheme.primary.copy(alpha = 0.2f)
            message.mentionsYou -> LocalColors.current.lamp.copy(alpha = 0.13f)
            else -> scheme.primary.copy(alpha = 0f)
        },
        tween(if (message.isHighlighted) 150 else 900),
    )
    val holds = stringResource(R.string.message_actions)
    val canHold = !message.isSending && message.failure == null && (message.canReact || message.actions.isNotEmpty())
    val held = if (!canHold) Modifier else Modifier
        .pointerInput(id) { detectTapGestures(onLongPress = { hold() }) }
        .semantics { customActions = listOf(CustomAccessibilityAction(holds) { hold(); true }) }
    val avatar = message.avatar
    val said = if (avatar != null) Modifier else Modifier.semantics { contentDescription = "${message.author}, ${message.time}" }
    Row(
        Modifier.padding(horizontal = Gap.s).fillMaxWidth().background(ground, Corner.control).then(held)
            .padding(start = Gap.s, top = if (avatar == null) 3.dp else Gap.s, end = Gap.s, bottom = 3.dp)
            .alpha(if (message.isSending) 0.55f else 1f).then(said),
        Arrangement.spacedBy(Gap.m),
    ) {
        if (avatar == null) {
            Spacer(Modifier.width(36.dp))
        } else if (message.failure == null) {
            AvatarView(avatar)
        } else {
            AvatarView(avatar, tone = scheme.error)
        }
        Column(Modifier.weight(1f, false).widthIn(max = 760.dp)) {
            message.reply?.let { ReplyView(it) { chat.chat.goTo(it.id) } }
            if (avatar != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    val name = Modifier.weight(1f, false).padding(end = 2.dp)
                    Text(message.author, name, overflow = TextOverflow.Ellipsis, maxLines = 1, style = type.titleSmall)
                    Text(message.time, color = scheme.onSurfaceVariant, style = type.labelSmall)
                    Marks(message, act)
                }
            }
            MessageText(message, act)
            if (avatar == null && (message.isPinned || message.isEdited)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Marks(message, act)
                }
            }
            if (message.files.isNotEmpty()) FilesView(message.files, chat.files, Modifier.padding(top = 6.dp))
            if (message.reactions.isNotEmpty()) Reactions(message) { chat.chat.react(id, it) }
            message.failure?.let { failure ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(failure.text, color = scheme.error, style = type.labelSmall)
                    for (button in failure.buttons) PageButtonView(button, false) { act(button.id) }
                }
            }
        }
    }
}

@Composable
private fun Marks(message: MessageRow, act: (String) -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    if (message.isPinned) {
        Icon(painterResource(PageIcon.PINNED.symbol), stringResource(R.string.pinned), Modifier.size(13.dp), muted)
    }
    if (message.isEdited) {
        val opens = Modifier.clip(Corner.small).clickable(onClickLabel = stringResource(R.string.edited_hint)) { act("edits") }
        Text(stringResource(R.string.edited), opens, muted, style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun ReplyView(reply: ReplyLine, press: () -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val style = MaterialTheme.typography.bodySmall
    Row(
        Modifier.clip(Corner.small).clickable(onClick = press).padding(vertical = 2.dp),
        Arrangement.spacedBy(Gap.xs),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(PageIcon.REPLY.symbol), null, Modifier.size(14.dp), muted)
        reply.author?.let { Text(it, color = muted, maxLines = 1, style = style.copy(fontWeight = FontWeight.Bold)) }
        Text(reply.text, color = muted, overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
    }
}

@Composable
private fun MessageText(message: MessageRow, act: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodyMedium
    val note = message.note
    if (note != null) {
        Row(horizontalArrangement = Arrangement.spacedBy(Gap.xs), verticalAlignment = Alignment.CenterVertically) {
            note.icon?.let {
                val tint = if (note.isWrong) scheme.error else scheme.onSurfaceVariant
                Icon(painterResource(it.symbol), null, Modifier.size(14.dp), tint)
            }
            val said = style.copy(fontStyle = FontStyle.Italic)
            Text(note.text, Modifier.weight(1f, false), scheme.onSurfaceVariant, style = said)
            note.button?.let { button -> PageButtonView(button, false) { act(button.id) } }
        }
    } else if (message.text.isNotEmpty()) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(message.text.drawn(), Modifier.weight(1f, false), style = style)
            message.notEncrypted?.let {
                val size = Modifier.padding(top = 3.dp).size(14.dp)
                Icon(painterResource(PageIcon.UNLOCKED.symbol), it, size, scheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun Reactions(message: MessageRow, react: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val gap = Arrangement.spacedBy(Gap.xs)
    FlowRow(Modifier.padding(top = 5.dp, bottom = 2.dp), horizontalArrangement = gap, verticalArrangement = gap) {
        for (chip in message.reactions) {
            val said = "${chip.emoji}, ${chip.count}: ${chip.names}"
            Row(
                Modifier.clip(CircleShape)
                    .background(if (chip.isMine) scheme.primaryContainer else scheme.surfaceContainer)
                    .border(1.dp, if (chip.isMine) scheme.primary else scheme.outlineVariant, CircleShape)
                    .clickable(message.canReact) { react(chip.emoji) }
                    .padding(horizontal = Gap.s, vertical = Gap.xs)
                    .clearAndSetSemantics {
                        contentDescription = said
                        selected = chip.isMine
                    },
                gap,
                Alignment.CenterVertically,
            ) {
                Text(chip.emoji, fontSize = 15.sp)
                Text("${chip.count}", style = MaterialTheme.typography.labelMedium)
            }
        }
    }
}

/** What can be done to the message that is held. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActionsSheet(mark: RowMark, chat: ChatModel, close: () -> Unit) {
    val message = (remember(mark) { chat.chat.row(mark.id) } as? ChatRow.Message)?.message ?: return close()
    var isPicking by remember { mutableStateOf(false) }
    val scheme = MaterialTheme.colorScheme
    val react: (String) -> Unit = {
        close()
        chat.chat.react(mark.id, it)
    }
    val sheet = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    ModalBottomSheet(close, sheetState = sheet, containerColor = scheme.surfaceContainerHigh) {
        if (isPicking) {
            LazyVerticalGrid(GridCells.Adaptive(44.dp), Modifier.height(320.dp).padding(horizontal = Gap.s)) {
                items(allReactions()) { EmojiButton(it, react) }
            }
            return@ModalBottomSheet
        }
        val type = MaterialTheme.typography
        val time = Modifier.align(Alignment.CenterHorizontally).padding(bottom = Gap.s)
        Text(message.`when`, time, scheme.onSurfaceVariant, style = type.labelSmall)
        if (message.canReact) {
            Row(Modifier.fillMaxWidth().padding(bottom = Gap.s), Arrangement.SpaceEvenly, Alignment.CenterVertically) {
                for (emoji in quickReactions()) EmojiButton(emoji, react)
                SymbolButton(PageIcon.REACT.symbol, stringResource(R.string.more_reactions)) { isPicking = true }
            }
        }
        for (action in message.actions) {
            val color = if (action.danger) scheme.error else scheme.onSurface
            Row(
                Modifier.fillMaxWidth().clickable {
                    close()
                    chat.chat.act(mark.id, action.id)
                }.heightIn(min = 52.dp).padding(horizontal = Gap.xl),
                Arrangement.spacedBy(Gap.l),
                Alignment.CenterVertically,
            ) {
                Icon(painterResource(action.icon.symbol), null, tint = color)
                Text(action.label, color = color, style = type.bodyLarge)
            }
        }
    }
}

@Composable
private fun EmojiButton(emoji: String, pick: (String) -> Unit) {
    val said = stringResource(R.string.react_with, emoji)
    Box(
        Modifier.size(44.dp).clip(Corner.control).clickable { pick(emoji) }
            .clearAndSetSemantics { contentDescription = said },
        Alignment.Center,
    ) { Text(emoji, fontSize = 22.sp) }
}
