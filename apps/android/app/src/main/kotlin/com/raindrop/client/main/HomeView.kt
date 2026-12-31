package com.raindrop.client.main

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DrawerState
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.calls.CallBarView
import com.raindrop.client.calls.HeadTools
import com.raindrop.client.calls.ToolButton
import com.raindrop.client.calls.VoicePane
import com.raindrop.client.chat.ConversationView
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ServerModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.DropShape
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.UnreadMark
import com.raindrop.client.look.place
import com.raindrop.client.look.settle
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageView
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import uniffi.raindrop_app.HomeContent
import uniffi.raindrop_app.HomeLayout
import uniffi.raindrop_app.HomePane
import uniffi.raindrop_app.MainPane
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.PaneKind
import uniffi.raindrop_app.RailServer

/** The rail of servers, and the one that is open. */
@Composable
fun HomeView(app: AppModel) {
    val home = app.home.value
    when (val content = home.content) {
        HomeContent.Waiting -> Panes(app, null, home.layout.panes) {
            Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        }
        is HomeContent.Pane -> Panes(app, null, home.layout.panes) {
            val screen = app.model(content.screen)
            key(screen.id.toLong()) { PageView(screen) }
        }
        is HomeContent.Server -> {
            val server = app.model(content.view)
            if (home.layout.isNarrow) {
                NarrowServer(app, server, home.layout)
            } else {
                Panes(app, server, home.layout.panes) { MainPaneView(app, server, null) }
            }
        }
    }
}

/** What there is beside each other. Without a server there are neither channels nor members. */
@Composable
private fun Panes(app: AppModel, server: ServerModel?, panes: List<HomePane>, content: @Composable () -> Unit) {
    Row(Modifier.fillMaxSize().background(LocalColors.current.rail).safeDrawingPadding()) {
        // The rail stays where there is no room for anything else beside the content.
        if (server == null && panes.none { it.kind == PaneKind.SERVERS }) ServerRail(app, Modifier.width(76.dp))
        for (pane in panes) key(pane.kind) {
            val wide = pane.width?.let { Modifier.width(it.dp) } ?: Modifier
            when (pane.kind) {
                PaneKind.SERVERS -> ServerRail(app, wide)
                PaneKind.CHANNELS -> server?.let { SidebarView(app, it, wide) {} }
                PaneKind.MEMBERS -> server?.let { MembersView(it, wide) }
                PaneKind.CONTENT -> Sheet(Modifier.weight(1f), content)
            }
        }
    }
}

/** The rounded sheet that the conversation is on. */
@Composable
private fun Sheet(modifier: Modifier = Modifier, content: @Composable () -> Unit) =
    Surface(modifier.fillMaxHeight().padding(top = Gap.s, end = Gap.s, bottom = Gap.s), Corner.sheet, content = content)

/** One of a server's panes by itself. */
@Composable
fun PaneContent(kind: PaneKind, app: AppModel, server: ServerModel) = when (kind) {
    PaneKind.SERVERS -> ServerRail(app, Modifier.fillMaxWidth())
    PaneKind.CHANNELS -> SidebarView(app, server, Modifier.fillMaxWidth()) {}
    PaneKind.MEMBERS -> MembersView(server, Modifier.fillMaxWidth())
    PaneKind.CONTENT -> Sheet { MainPaneView(app, server, null) }
}

/** Only the conversation. The lists are pulled out from the left, and the members from the right. */
@Composable
private fun NarrowServer(app: AppModel, server: ServerModel, layout: HomeLayout) {
    val drawer = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { drawer.close() } }
    BackHandler(drawer.isOpen, close)
    HideKeyboard(drawer)
    val lists = @Composable {
        SideSheet(76.dp + 300.dp, 1f) {
            Row(Modifier.background(LocalColors.current.rail).safeDrawingPadding()) {
                ServerRail(app, Modifier.width(76.dp))
                SidebarView(app, server, Modifier.weight(1f), close)
            }
        }
    }
    ModalNavigationDrawer(lists, drawerState = drawer) {
        WithMembers(app, server, layout) {
            Surface(Modifier.fillMaxSize()) {
                Column(Modifier.safeDrawingPadding()) {
                    val bars = app.bars.value
                    // There is no other place for it here.
                    bars.call?.let { CallBarView(it, app, tools = bars.narrow) }
                    MainPaneView(app, server) { scope.launch { drawer.open() } }
                }
            }
        }
    }
}

/** The core knows whether they are out, as one of its buttons shows them. */
@Composable
private fun WithMembers(app: AppModel, server: ServerModel, layout: HomeLayout, content: @Composable () -> Unit) {
    val drawer = rememberDrawerState(if (layout.hasMembersOut) DrawerValue.Open else DrawerValue.Closed)
    val away: () -> Unit = { app.client.showMembers(false) }
    BackHandler(layout.hasMembersOut, away)
    HideKeyboard(drawer)
    LaunchedEffect(layout.hasMembersOut) { if (layout.hasMembersOut) drawer.open() else drawer.close() }
    // The person has pushed them back.
    LaunchedEffect(drawer) { snapshotFlow { drawer.currentValue }.drop(1).collect { app.client.showMembers(drawer.isOpen) } }
    val members = @Composable {
        SideSheet(320.dp, 0.85f) {
            Box(Modifier.background(LocalColors.current.sidebar).safeDrawingPadding()) { MembersView(server) }
        }
    }
    // A drawer comes from where lines begin, so that is turned around for this one and back within it.
    val direction = LocalLayoutDirection.current
    val turned = if (direction == LayoutDirection.Ltr) LayoutDirection.Rtl else LayoutDirection.Ltr
    fun back(inner: @Composable () -> Unit) = @Composable {
        CompositionLocalProvider(LocalLayoutDirection provides direction, inner)
    }
    CompositionLocalProvider(LocalLayoutDirection provides turned) {
        // Closed, it leaves every push to the lists on the other side.
        ModalNavigationDrawer(back(members), drawerState = drawer, gesturesEnabled = drawer.isOpen, content = back(content))
    }
}

/** What is pulled out: this wide, or as much of the window, less what is left to press beside it. */
@Composable
private fun SideSheet(width: Dp, most: Float, content: @Composable ColumnScope.() -> Unit) {
    val window = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }
    val wide = Modifier.width(minOf(width, if (most < 1f) window * most else window - 56.dp))
    ModalDrawerSheet(wide, RectangleShape, LocalColors.current.sidebar, windowInsets = WindowInsets(0), content = content)
}

/** The keyboard belongs to the conversation, and would cover half of what comes out. */
@Composable
private fun HideKeyboard(drawer: DrawerState) {
    val focus = LocalFocusManager.current
    val isOpening = drawer.targetValue == DrawerValue.Open
    LaunchedEffect(isOpening) { if (isOpening) focus.clearFocus() }
}

/** The channel that is open, or why there is none. */
@Composable
private fun MainPaneView(app: AppModel, server: ServerModel, openMenu: (() -> Unit)?) {
    val pane = server.main.value
    if (pane is MainPane.Chat) {
        val chat = server.model(pane.chat)
        key(chat.id.toLong()) { ConversationView(chat, openMenu) }
        return
    }
    if (pane is MainPane.Voice) {
        val voice = server.model(pane.voice)
        key(voice.id.toLong()) { VoicePane(voice, app, openMenu) }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.height(52.dp), verticalAlignment = Alignment.CenterVertically) {
            openMenu?.let { MenuButton(it) }
            Spacer(Modifier.weight(1f))
            HeadTools(app)
        }
        HorizontalDivider()
        Box(Modifier.fillMaxSize().padding(32.dp), Alignment.Center) {
            if (pane is MainPane.Nothing) {
                val muted = MaterialTheme.colorScheme.onSurfaceVariant
                Text(pane.text, color = muted, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
            } else {
                CircularProgressIndicator()
            }
        }
    }
}

/** Opens the lists where there is no room for them. */
@Composable
fun MenuButton(press: () -> Unit) =
    SymbolButton(R.drawable.symbol_menu, stringResource(R.string.open_lists), press = press)

@Composable
fun ServerRail(app: AppModel, modifier: Modifier) {
    Column(
        modifier.fillMaxHeight().padding(vertical = Gap.m),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterHorizontally,
    ) {
        LazyColumn(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            items(app.home.value.rail, { it.id }) { ServerDrop(it, app) }
        }
        val around = Modifier.size(48.dp).background(LocalColors.current.raised, CircleShape)
        for (tool in app.bars.value.rail) key(tool.id) {
            Box(around, Alignment.Center) { ToolButton(tool, app, size = 24.dp, ink = MaterialTheme.colorScheme.primary) }
        }
    }
}

/** A circle for a server, drawn up into the app's drop while it is the one that is open. */
@Composable
private fun ServerDrop(server: RailServer, app: AppModel) {
    var isMenuOpen by remember { mutableStateOf(false) }
    val amount by animateFloatAsState(if (server.selected) 1f else 0f, settle())
    val scheme = MaterialTheme.colorScheme
    val shape = DropShape(amount)
    val said = listOfNotNull(
        server.name,
        stringResource(R.string.unread).takeIf { server.unread },
        stringResource(R.string.muted).takeIf { server.muted },
    ).joinToString()
    Box(Modifier.padding(vertical = 2.dp)) {
        Box(
            Modifier.size(48.dp / DropShape.CIRCLE)
                .clip(shape)
                .background(lerp(LocalColors.current.raised, scheme.primary, amount))
                .combinedClickable(
                    role = Role.Tab,
                    onLongClickLabel = stringResource(R.string.more),
                    onLongClick = { isMenuOpen = true },
                    onClick = { app.client.selectServer(server.id) },
                )
                .semantics {
                    contentDescription = said
                    selected = server.selected
                },
            Alignment.Center,
        ) {
            Text(
                server.initial,
                // A drop is heavier at the bottom, so its letter sits lower than a circle's.
                Modifier.graphicsLayer { translationY = 5.dp.toPx() * amount }.clearAndSetSemantics {},
                color = lerp(scheme.onSurface, scheme.onPrimary, amount),
                style = MaterialTheme.typography.titleLarge.place,
            )
        }
        val corner = Modifier.align(Alignment.BottomEnd).padding(6.dp)
        if (server.unread) {
            // Apart from the circle that it is on the edge of.
            UnreadMark(corner.background(LocalColors.current.rail, CircleShape).padding(2.dp).size(10.dp))
        } else if (server.muted) {
            val around = corner.background(LocalColors.current.rail, CircleShape).padding(2.dp)
            Icon(painterResource(PageIcon.MUTE.symbol), null, around.size(12.dp), scheme.onSurfaceVariant)
        }
        ItemsMenu(server.menu, isMenuOpen, { isMenuOpen = false }) { app.client.pickFromServerMenu(server.id, it) }
    }
}
