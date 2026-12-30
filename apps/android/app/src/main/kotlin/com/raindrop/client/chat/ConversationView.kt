package com.raindrop.client.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.core.ChatModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import com.raindrop.client.main.MenuButton
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.ChatBody
import uniffi.raindrop_app.ChatState
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.PageNotice
import uniffi.raindrop_app.RowMark

/**
 * A channel's conversation: its head, the messages, and the place to write. [openMenu] opens the lists, where they are
 * not beside this.
 */
@Composable
fun ConversationView(chat: ChatModel, openMenu: (() -> Unit)?) {
    val state = chat.state.value
    val press: (String) -> Unit = { chat.chat.press(it) }
    Column(Modifier.fillMaxSize()) {
        Head(state, openMenu, press)
        HorizontalDivider()
        for (notice in state.notices) NoticeRow(notice, press)
        Box(Modifier.weight(1f).fillMaxWidth()) {
            Messages(state.body, chat, press)
            state.toPresent?.let { button ->
                val place = Modifier.align(Alignment.BottomCenter).padding(Gap.m)
                Surface(place, Corner.control, MaterialTheme.colorScheme.surfaceContainerHigh) {
                    PageButtonView(button, false) { press(button.id) }
                }
            }
        }
        val muted = MaterialTheme.colorScheme.onSurfaceVariant
        Box(Modifier.height(20.dp).padding(horizontal = Gap.xl), Alignment.CenterStart) {
            state.typing?.let {
                val style = MaterialTheme.typography.labelSmall
                Text(it, color = muted, overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
            }
        }
        ComposerView(chat)
    }
    state.viewer?.let { PictureViewer(it, chat.chat::closeViewer) }
}

@Composable
private fun Head(state: ChatState, openMenu: (() -> Unit)?, press: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    Row(Modifier.fillMaxWidth().height(52.dp).padding(end = Gap.xs), verticalAlignment = Alignment.CenterVertically) {
        openMenu?.let { MenuButton(it) }
        Icon(painterResource(state.icon.symbol), null, Modifier.padding(start = Gap.s).size(20.dp), scheme.onSurfaceVariant)
        val title = @Composable { modifier: Modifier ->
            val named = modifier.padding(start = 6.dp).semantics { heading() }
            Text(state.title, named, overflow = TextOverflow.Ellipsis, maxLines = 1, style = type.titleLarge.place)
        }
        val topic = state.topic
        if (topic == null) {
            title(Modifier.weight(1f))
        } else {
            BoxWithConstraints(Modifier.weight(1f)) {
                val half = maxWidth * 0.5f
                Row(verticalAlignment = Alignment.CenterVertically) {
                    title(Modifier.widthIn(max = half))
                    val label = stringResource(R.string.topic, topic)
                    Row(
                        Modifier.clip(Corner.small).clickable { press("topic") }
                            .padding(horizontal = Gap.s, vertical = 6.dp).clearAndSetSemantics { contentDescription = label },
                        Arrangement.spacedBy(10.dp),
                        Alignment.CenterVertically,
                    ) {
                        Box(Modifier.size(1.dp, 18.dp).background(scheme.onSurfaceVariant.copy(alpha = 0.4f)))
                        Text(
                            topic, color = scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 1,
                            style = type.bodySmall,
                        )
                    }
                }
            }
        }
        state.timer?.let { timer ->
            Row(
                Modifier.clip(Corner.control).clickable(timer.canChange) { press("timer") }
                    .padding(horizontal = 6.dp, vertical = Gap.s).clearAndSetSemantics { contentDescription = timer.hint },
                Arrangement.spacedBy(Gap.xs),
                Alignment.CenterVertically,
            ) {
                Icon(painterResource(PageIcon.TIMER.symbol), null, Modifier.size(16.dp), scheme.primary)
                Text(timer.label, color = scheme.primary, style = type.labelMedium)
            }
        }
        for (button in state.buttons) SymbolButton(button) { press(button.id) }
    }
}

/** Somebody's key changed, on the colour of what is wrong. */
@Composable
private fun NoticeRow(notice: PageNotice, press: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Row(
        Modifier.fillMaxWidth().background(scheme.errorContainer).padding(start = Gap.l, top = Gap.xs, end = Gap.s, bottom = Gap.xs),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(notice.icon.symbol), null, Modifier.size(20.dp), scheme.error)
        Text(notice.text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        PageButtonView(notice.button, false) { press(notice.button.id) }
    }
}

@Composable
private fun Messages(body: ChatBody, chat: ChatModel, press: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    when (body) {
        ChatBody.Waiting -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        is ChatBody.Failed -> Column(
            Modifier.fillMaxSize().padding(32.dp),
            Arrangement.spacedBy(Gap.m, Alignment.CenterVertically),
            Alignment.CenterHorizontally,
        ) {
            Icon(painterResource(R.drawable.symbol_cloud_off), null, Modifier.size(40.dp), scheme.error)
            Text(body.text, color = scheme.onSurfaceVariant, textAlign = TextAlign.Center, style = type.bodyMedium)
            PageButtonView(body.button, false) { press(body.button.id) }
        }
        is ChatBody.Empty -> Column(
            Modifier.fillMaxSize().padding(Gap.xl),
            Arrangement.spacedBy(Gap.s, Alignment.Bottom),
        ) {
            Text(body.title, Modifier.semantics { heading() }, style = type.headlineSmall.place)
            Text(body.text, Modifier.widthIn(max = 480.dp), scheme.onSurfaceVariant, style = type.bodyLarge)
        }
        ChatBody.Rows -> MessageList(chat)
    }
}

/**
 * The messages, laid out from the newest up, so that older ones extend the far end and nothing on the screen moves.
 */
@Composable
private fun MessageList(chat: ChatModel) {
    val shown = chat.rows.value
    val rows = remember(shown) { shown.rows.asReversed() }
    val list = rememberLazyListState()
    val nearly = with(LocalDensity.current) { 120.dp.roundToPx() }
    fun isAtEnd() = list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset < nearly
    // Below it there is more to read, and not the present.
    val staysAtEnd = rows.firstOrNull()?.id != "newer"
    // A list keeps the row it is at, and so would leave what is new below the edge.
    remember(rows.firstOrNull()?.id) {
        if (staysAtEnd && Snapshot.withoutReadObservation(::isAtEnd)) list.requestScrollToItem(0)
    }
    var held by remember { mutableStateOf<RowMark?>(null) }

    LazyColumn(Modifier.fillMaxSize(), list, reverseLayout = true) {
        items(rows, { it.id }) { mark -> RowView(mark, chat) { held = mark } }
    }
    LaunchedEffect(list) { snapshotFlow(::isAtEnd).collect { chat.chat.scrolled(it) } }
    var turn by remember { mutableStateOf<ULong?>(null) }
    LaunchedEffect(shown.aim.turn) {
        val isFirst = turn == null
        turn = shown.aim.turn
        val aimed = shown.aim.row
        if (aimed != null) {
            val place = rows.indexOfFirst { it.id == aimed }
            // A little above the middle.
            if (place >= 0) list.scrollToItem(place, -(list.layoutInfo.viewportSize.height * 55 / 100))
        } else if (!isFirst) {
            list.animateScrollToItem(0)
        }
    }
    held?.let { ActionsSheet(it, chat) { held = null } }
}
