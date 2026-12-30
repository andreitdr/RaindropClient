package com.raindrop.client.main

import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.core.AppModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.DropShape
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.place
import com.raindrop.client.look.settle
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageView
import uniffi.raindrop_app.HomeContent
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.RailServer

/** The rail of servers, and the one that is open. */
@Composable
fun HomeView(app: AppModel) {
    val home = app.home.value
    Row(Modifier.fillMaxSize().background(LocalColors.current.rail).safeDrawingPadding()) {
        ServerRail(home.rail, app)
        Surface(Modifier.weight(1f).fillMaxHeight().padding(top = Gap.s, end = Gap.s, bottom = Gap.s), Corner.sheet) {
            when (val content = home.content) {
                HomeContent.Waiting -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
                is HomeContent.Pane -> {
                    val screen = app.model(content.screen)
                    key(screen.id.toLong()) { PageView(screen) }
                }
                HomeContent.Server -> Unit
            }
        }
    }
}

@Composable
private fun ServerRail(servers: List<RailServer>, app: AppModel) {
    Column(
        Modifier.width(76.dp).fillMaxHeight().padding(vertical = Gap.m),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterHorizontally,
    ) {
        LazyColumn(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            items(servers, { it.id }) { ServerDrop(it, app) }
        }
        RailButton(PageIcon.SETTINGS, R.string.user_settings, app.client::openSettings)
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
