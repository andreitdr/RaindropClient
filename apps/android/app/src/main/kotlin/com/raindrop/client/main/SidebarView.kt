package com.raindrop.client.main

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.type
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.calls.CallBarView
import com.raindrop.client.calls.CallerRow
import com.raindrop.client.calls.ToolButton
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ServerModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.PresentAvatar
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.UnreadMark
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.PageButton
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.Person
import uniffi.raindrop_app.SidebarChannel
import uniffi.raindrop_app.SidebarList
import uniffi.raindrop_app.SidebarSection
import uniffi.raindrop_app.buttonRoom

/** A server's channels, under its name and above the person's own. [close] is called once something was opened. */
@Composable
fun SidebarView(app: AppModel, server: ServerModel, modifier: Modifier = Modifier, close: () -> Unit) {
    val sidebar = server.sidebar.value
    val settings = stringResource(R.string.server_settings)
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(modifier.fillMaxHeight().background(LocalColors.current.sidebar)) {
        Row(
            Modifier.padding(start = Gap.s, top = Gap.s, end = Gap.s).fillMaxWidth().clip(Corner.control)
                .clickable(onClickLabel = settings) { server.view.press("settings") }
                .padding(horizontal = Gap.s, vertical = 10.dp),
            Arrangement.spacedBy(Gap.s),
            Alignment.CenterVertically,
        ) {
            val style = MaterialTheme.typography.titleLarge.place
            Text(sidebar.title, Modifier.weight(1f), overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
            sidebar.reports?.let { reports ->
                Row(
                    Modifier.clearAndSetSemantics { contentDescription = reports.description },
                    Arrangement.spacedBy(Gap.xs),
                    Alignment.CenterVertically,
                ) {
                    Icon(painterResource(PageIcon.FLAG.symbol), null, Modifier.size(16.dp), muted)
                    Text(reports.label, color = muted, style = MaterialTheme.typography.labelMedium)
                }
            }
            Icon(painterResource(PageIcon.SETTINGS.symbol), null, Modifier.size(18.dp), muted)
        }
        Box(Modifier.weight(1f)) { ListView(sidebar.list, server, app, close) }
        app.bars.value.call?.let { CallBarView(it, app, Modifier.padding(start = Gap.s, top = Gap.s, end = Gap.s)) }
        PersonPanel(sidebar.person, app) { server.view.press("profile") }
    }
}

@Composable
private fun ListView(list: SidebarList, server: ServerModel, app: AppModel, close: () -> Unit) {
    val type = MaterialTheme.typography
    val scheme = MaterialTheme.colorScheme
    val press: (PageButton) -> Unit = { server.view.press(it.id) }
    when (list) {
        SidebarList.Waiting -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        is SidebarList.Failed -> Column(Modifier.fillMaxSize().padding(Gap.l), Arrangement.Center) {
            Text(list.text, color = scheme.error, style = type.bodySmall)
            PageButtonView(list.button, false) { press(list.button) }
        }
        is SidebarList.Empty -> Column(Modifier.padding(Gap.l), Arrangement.spacedBy(Gap.s)) {
            Text(list.text, color = scheme.onSurfaceVariant, style = type.bodySmall)
            for (button in list.buttons) PageButtonView(button, false) { press(button) }
        }
        is SidebarList.Channels -> LazyColumn(Modifier.fillMaxSize().padding(bottom = Gap.m)) {
            for (section in list.sections) {
                item("section ${section.id}") { SectionHead(section, server) }
                items(section.channels, { it.id }) { channel ->
                    Column {
                        ChannelRow(channel, server) {
                            server.view.openChannel(channel.id)
                            close()
                        }
                        for (caller in channel.callers) key(caller.id) { CallerRow(caller, server, app) }
                    }
                }
            }
            list.button?.let { button ->
                item("button") {
                    PageButtonView(button, false, Modifier.padding(start = Gap.s, top = Gap.s)) { press(button) }
                }
            }
        }
    }
}

@Composable
private fun SectionHead(section: SidebarSection, server: ServerModel) {
    var isOpen by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(start = Gap.l, end = Gap.xs),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            section.title,
            Modifier.weight(1f).semantics { heading() },
            MaterialTheme.colorScheme.onSurfaceVariant,
            overflow = TextOverflow.Ellipsis,
            maxLines = 1,
            style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold),
        )
        val button = section.button
        if (button != null) {
            SymbolButton(button, size = 18.dp) { server.view.press(button.id) }
        } else if (section.menu.isNotEmpty()) {
            Box {
                val label = stringResource(R.string.category_options)
                SymbolButton(R.drawable.symbol_more_across, label, size = 18.dp) { isOpen = true }
                ItemsMenu(section.menu, isOpen, { isOpen = false }) { server.view.pick(section.id, it) }
            }
        }
    }
}

@Composable
private fun ChannelRow(channel: SidebarChannel, server: ServerModel, open: () -> Unit) {
    var isMenuOpen by remember { mutableStateOf(false) }
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val isStrong = channel.selected || channel.unread
    val state = listOfNotNull(
        stringResource(R.string.unread).takeIf { channel.unread },
        stringResource(R.string.muted).takeIf { channel.muted },
    ).joinToString()
    Box(Modifier.padding(horizontal = Gap.s, vertical = 1.dp)) {
        Row(
            Modifier.fillMaxWidth().clip(Corner.control)
                .background(if (channel.selected) LocalColors.current.chat else Color.Transparent)
                .combinedClickable(
                    role = Role.Tab,
                    onLongClickLabel = stringResource(R.string.more),
                    onLongClick = { isMenuOpen = true }.takeIf { channel.menu.isNotEmpty() },
                    onClick = open,
                )
                .semantics {
                    selected = channel.selected
                    if (state.isNotEmpty()) stateDescription = state
                }
                .heightIn(min = 44.dp)
                .padding(horizontal = Gap.s),
            Arrangement.spacedBy(Gap.s),
            Alignment.CenterVertically,
        ) {
            val tint = if (channel.selected) scheme.primary else scheme.onSurfaceVariant
            Icon(painterResource(channel.icon.symbol), null, Modifier.size(18.dp), tint)
            Text(
                channel.title,
                Modifier.weight(1f).alpha(if (channel.muted && !channel.selected) 0.6f else 1f),
                if (isStrong) scheme.onSurface else scheme.onSurfaceVariant,
                overflow = TextOverflow.Ellipsis,
                maxLines = 1,
                style = if (isStrong) type.titleSmall else type.labelLarge,
            )
            if (channel.muted) {
                Icon(painterResource(PageIcon.MUTE.symbol), null, Modifier.size(14.dp), scheme.onSurfaceVariant)
            }
            if (channel.unread) UnreadMark(Modifier.padding(end = Gap.xs))
        }
        ItemsMenu(channel.menu, isMenuOpen, { isMenuOpen = false }) { server.view.pick(channel.id, it) }
    }
}

/** The person's name on the server with the way to the settings, and below it the buttons that they have there. */
@Composable
private fun PersonPanel(person: Person, app: AppModel, openProfile: () -> Unit) = Column(Modifier.padding(vertical = Gap.xs)) {
    Row(
        Modifier.padding(start = 10.dp, end = Gap.xs),
        Arrangement.spacedBy(2.dp),
        Alignment.CenterVertically,
    ) {
        val profile = stringResource(R.string.your_profile)
        val opens = Modifier.clip(Corner.control).clickable(role = Role.Button, onClick = openProfile)
        PresentAvatar(person.avatar, true, opens.semantics { contentDescription = profile }.padding(6.dp))
        val style = MaterialTheme.typography.titleSmall
        Text(person.name, Modifier.weight(1f), overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
        person.settings?.let { ToolButton(it, app) }
    }
    // In the middle of the pane, and closer together where there is not room for all.
    Row(Modifier.fillMaxWidth().padding(horizontal = Gap.s), Arrangement.Center) {
        for (tool in app.bars.value.person) key(tool.id) {
            Box(Modifier.weight(1f, fill = false).widthIn(max = buttonRoom().dp)) { ToolButton(tool, app) }
        }
    }
}
