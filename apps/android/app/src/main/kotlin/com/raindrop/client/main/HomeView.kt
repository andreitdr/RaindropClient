package com.raindrop.client.main

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalFocusManager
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
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.chat.ConversationView
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ServerModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.DropShape
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.settle
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageView
import kotlinx.coroutines.launch
import uniffi.raindrop_app.HomeContent
import uniffi.raindrop_app.MainPane
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.RailServer

/** The rail of servers, and the one that is open. */
@Composable
fun HomeView(app: AppModel) {
    when (val content = app.home.value.content) {
        HomeContent.Waiting -> BesideTheRail(app) {
            Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        }
        is HomeContent.Pane -> BesideTheRail(app) {
            val screen = app.model(content.screen)
            key(screen.id.toLong()) { PageView(screen) }
        }
        is HomeContent.Server -> {
            val server = app.model(content.view)
            BoxWithConstraints {
                // Under this width the lists are in a drawer over the conversation.
                if (maxWidth >= 680.dp) WideServer(app, server) else NarrowServer(app, server, maxWidth)
            }
        }
    }
}

/** The rail, and what is there instead of a server's channels. */
@Composable
private fun BesideTheRail(app: AppModel, content: @Composable () -> Unit) {
    Row(Modifier.fillMaxSize().background(LocalColors.current.rail).safeDrawingPadding()) {
        ServerRail(app)
        Sheet(content)
    }
}

/** The rounded sheet that the conversation is on. */
@Composable
private fun RowScope.Sheet(content: @Composable () -> Unit) {
    val place = Modifier.weight(1f).fillMaxHeight().padding(top = Gap.s, end = Gap.s, bottom = Gap.s)
    Surface(place, Corner.sheet, content = content)
}

@Composable
private fun WideServer(app: AppModel, server: ServerModel) {
    Row(Modifier.fillMaxSize().background(LocalColors.current.rail).safeDrawingPadding()) {
        ServerRail(app)
        SidebarView(app, server, Modifier.width(300.dp)) {}
        Sheet { MainPaneView(server, null) }
    }
}

@Composable
private fun NarrowServer(app: AppModel, server: ServerModel, width: Dp) {
    val drawer = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { drawer.close() } }
    BackHandler(drawer.isOpen, close)
    // The keyboard belongs to the conversation, and would cover half of the lists.
    val focus = LocalFocusManager.current
    val isOpening = drawer.targetValue == DrawerValue.Open
    LaunchedEffect(isOpening) { if (isOpening) focus.clearFocus() }
    val lists = @Composable {
        ModalDrawerSheet(
            Modifier.width(minOf(76.dp + 300.dp, width - 56.dp)),
            RectangleShape,
            LocalColors.current.sidebar,
            windowInsets = WindowInsets(0),
        ) {
            Row(Modifier.background(LocalColors.current.rail).safeDrawingPadding()) {
                ServerRail(app)
                SidebarView(app, server, Modifier.weight(1f), close)
            }
        }
    }
    ModalNavigationDrawer(lists, drawerState = drawer) {
        Surface(Modifier.fillMaxSize()) {
            Box(Modifier.safeDrawingPadding()) { MainPaneView(server) { scope.launch { drawer.open() } } }
        }
    }
}

/** The channel that is open, or why there is none. */
@Composable
private fun MainPaneView(server: ServerModel, openMenu: (() -> Unit)?) {
    val pane = server.main.value
    if (pane is MainPane.Chat) {
        val chat = server.model(pane.chat)
        key(chat.id.toLong()) { ConversationView(chat, openMenu) }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.height(52.dp), verticalAlignment = Alignment.CenterVertically) {
            openMenu?.let { MenuButton(it) }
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
private fun ServerRail(app: AppModel) {
    Column(
        Modifier.width(76.dp).fillMaxHeight().padding(vertical = Gap.m),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterHorizontally,
    ) {
        LazyColumn(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            items(app.home.value.rail, { it.id }) { ServerDrop(it, app) }
        }
        RailButton(PageIcon.ADD, R.string.add_server, app.client::addServer)
    }
}

@Composable
private fun RailButton(icon: PageIcon, @StringRes label: Int, press: () -> Unit) {
    val colors = IconButtonDefaults.iconButtonColors(LocalColors.current.raised, MaterialTheme.colorScheme.primary)
    IconButton(press, Modifier.size(48.dp), colors = colors, shape = CircleShape) {
        Icon(painterResource(icon.symbol), stringResource(label))
    }
}

/** A circle for a server, drawn up into the app's drop while it is the one that is open. */
@Composable
private fun ServerDrop(server: RailServer, app: AppModel) {
    var isMenuOpen by remember { mutableStateOf(false) }
    val amount by animateFloatAsState(if (server.selected) 1f else 0f, settle())
    val scheme = MaterialTheme.colorScheme
    val shape = DropShape(amount)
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
                    contentDescription = server.name
                    selected = server.selected
                },
            Alignment.Center,
        ) {
            Text(
                server.initial,
                // A drop is heavier at the bottom, so its letter sits lower than a circle's.
                Modifier.absoluteOffset(y = 5.dp * amount).clearAndSetSemantics {},
                color = lerp(scheme.onSurface, scheme.onPrimary, amount),
                style = MaterialTheme.typography.titleLarge.place,
            )
        }
        ItemsMenu(remember { app.client.serverMenu() }, isMenuOpen, { isMenuOpen = false }) {
            app.client.pickFromServerMenu(server.id, it)
        }
    }
}
