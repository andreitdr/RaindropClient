package com.raindrop.client.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.core.ChatModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import kotlin.math.max
import uniffi.raindrop_app.Composer
import uniffi.raindrop_app.ComposerKey
import uniffi.raindrop_app.DraftFile
import uniffi.raindrop_app.PageIcon

/** Where a message is written, with what goes along with it. */
@Composable
fun ComposerView(chat: ChatModel) {
    val composer = chat.composer.value
    val state = remember { TextFieldState(composer.before + composer.after, TextRange(composer.before.length)) }
    val interactions = remember { MutableInteractionSource() }
    val isFocused by interactions.collectIsFocusedAsState()
    val scheme = MaterialTheme.colorScheme
    val ring = if (isFocused) scheme.primary else scheme.outlineVariant
    // Of the text that the field took over last.
    var version by remember { mutableStateOf(composer.version) }
    fun tell() {
        val cursor = state.selection.max
        chat.chat.write(version, state.text.substring(0, cursor), state.text.substring(cursor))
    }
    val send = {
        // What was typed right before counts too.
        tell()
        chat.chat.send()
    }
    Column(
        Modifier.padding(start = Gap.m, end = Gap.m, bottom = Gap.m).clip(Corner.card)
            .background(scheme.surfaceContainerHigh)
            .border(if (isFocused) 1.5.dp else 1.dp, ring, Corner.card)
            .padding(horizontal = 6.dp, vertical = Gap.xs),
    ) {
        Offers(composer, chat)
        composer.about?.let { about ->
            Row(Modifier.padding(start = Gap.s), Arrangement.spacedBy(Gap.s), Alignment.CenterVertically) {
                Icon(painterResource(about.icon.symbol), null, Modifier.size(16.dp), scheme.primary)
                Text(
                    about.text, Modifier.weight(1f), scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 1,
                    style = MaterialTheme.typography.bodySmall,
                )
                val label = stringResource(R.string.cancel)
                SymbolButton(PageIcon.CLOSE.symbol, label, size = 18.dp, press = chat.chat::cancelAbout)
            }
        }
        if (composer.files.isNotEmpty()) {
            val gap = Arrangement.spacedBy(6.dp)
            FlowRow(Modifier.padding(top = Gap.s), horizontalArrangement = gap, verticalArrangement = gap) {
                for (file in composer.files) key(file.id.toLong()) { FileChip(file) { chat.chat.removeFile(file.id) } }
            }
        }
        Row(verticalAlignment = Alignment.Bottom) {
            if (composer.canAttach && !composer.isEditing) {
                SymbolButton(PageIcon.ATTACH.symbol, stringResource(R.string.add_files), press = chat.chat::attach)
            }
            WordsField(chat, state, interactions, send, Modifier.weight(1f))
            val isReady = composer.canSend && (state.text.isNotBlank() || composer.files.isNotEmpty())
            val label = stringResource(if (composer.isEditing) R.string.save else R.string.send)
            IconButton(
                send,
                Modifier.padding(Gap.xs).size(40.dp),
                composer.canSend,
                colors = IconButtonDefaults.iconButtonColors(
                    if (isReady) scheme.primary else Color.Transparent,
                    if (isReady) scheme.onPrimary else scheme.onSurfaceVariant,
                ),
            ) {
                val symbol = if (composer.isEditing) R.drawable.symbol_done else PageIcon.SEND.symbol
                Icon(painterResource(symbol), label, Modifier.size(20.dp))
            }
        }
    }

    LaunchedEffect(composer.version) {
        // What was typed a moment ago is not told of yet, and may change what is taken over.
        tell()
        val now = chat.chat.composer()
        version = now.version
        val words = now.before + now.after
        if (state.text.toString() != words || state.selection.max != now.before.length) {
            state.edit {
                replace(0, this.length, words)
                selection = TextRange(now.before.length)
            }
        }
    }
    LaunchedEffect(state) { snapshotFlow { state.text to state.selection }.collect { tell() } }
}

@Composable
private fun WordsField(
    chat: ChatModel,
    state: TextFieldState,
    interactions: MutableInteractionSource,
    send: () -> Unit,
    modifier: Modifier,
) {
    val composer = chat.composer.value
    val scheme = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodyMedium
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    // A keyboard that is connected has keys that mean something else than to write.
    val keys = Modifier.onPreviewKeyEvent { event ->
        val key = when (event.key) {
            Key.DirectionUp -> ComposerKey.UP
            Key.DirectionDown -> ComposerKey.DOWN
            Key.Tab -> ComposerKey.TAB
            Key.Escape -> ComposerKey.ESCAPE
            Key.Enter, Key.NumPadEnter -> if (event.isShiftPressed) null else ComposerKey.ENTER
            else -> null
        }
        when {
            key == null || event.type != KeyEventType.KeyDown -> false
            chat.chat.key(key) -> true
            key == ComposerKey.ENTER -> {
                send()
                true
            }
            else -> false
        }
    }
    BasicTextField(
        state,
        modifier.focusRequester(focus).then(keys).semantics { contentDescription = composer.example },
        enabled = composer.canWrite,
        textStyle = style.copy(scheme.onSurface),
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Send),
        onKeyboardAction = { send() },
        lineLimits = TextFieldLineLimits.MultiLine(1, 5),
        interactionSource = interactions,
        cursorBrush = SolidColor(scheme.primary),
        decorator = { words ->
            Box(Modifier.heightIn(min = 48.dp).padding(horizontal = Gap.s, vertical = 10.dp), Alignment.CenterStart) {
                if (state.text.isEmpty()) {
                    Text(
                        composer.example, color = scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 1,
                        style = style,
                    )
                }
                words()
            }
        },
    )
    var focused by remember { mutableStateOf(chat.focus.value) }
    LaunchedEffect(chat.focus.value) {
        if (focused != chat.focus.value) {
            focused = chat.focus.value
            focus.requestFocus()
            keyboard?.show()
        }
    }
}

/** Members whose name goes on from what is written. */
@Composable
private fun Offers(composer: Composer, chat: ChatModel) {
    val scheme = MaterialTheme.colorScheme
    composer.offers.forEachIndexed { place, offer ->
        val isChosen = place == composer.chosenOffer.toInt()
        Row(
            Modifier.fillMaxWidth().clip(Corner.control)
                .background(if (isChosen) scheme.primary.copy(alpha = 0.12f) else Color.Transparent)
                .clickable { chat.chat.pickOffer(offer.id) }
                .semantics { selected = isChosen }
                .heightIn(min = 44.dp).padding(horizontal = Gap.s),
            Arrangement.spacedBy(Gap.s),
            Alignment.CenterVertically,
        ) {
            Icon(painterResource(PageIcon.DIRECT.symbol), null, Modifier.size(16.dp), scheme.onSurfaceVariant)
            Text(offer.name, Modifier.weight(1f), maxLines = 1, style = MaterialTheme.typography.bodyMedium)
            if (offer.isOnline) {
                val online = stringResource(R.string.online)
                val dot = Modifier.size(8.dp).background(LocalColors.current.online, CircleShape)
                Box(dot.semantics { contentDescription = online })
            }
        }
    }
}

@Composable
private fun FileChip(file: DraftFile, remove: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Row(
        Modifier.widthIn(max = 320.dp).border(1.dp, scheme.outlineVariant, Corner.control).padding(start = Gap.s),
        Arrangement.spacedBy(6.dp),
        Alignment.CenterVertically,
    ) {
        val picture = file.picture
        if (picture != null) {
            DiskPicture(picture, 96, Modifier.size(24.dp).clip(Corner.small), fills = true)
        } else {
            Icon(painterResource(file.icon.symbol), null, Modifier.size(18.dp), scheme.onSurfaceVariant)
        }
        val words = Modifier.weight(1f, false)
        Text(file.label, words, overflow = TextOverflow.MiddleEllipsis, maxLines = 1, style = MaterialTheme.typography.bodySmall)
        val label = stringResource(R.string.remove)
        SymbolButton(PageIcon.CLOSE.symbol, label, Modifier.size(32.dp), size = 14.dp, press = remove)
    }
}
