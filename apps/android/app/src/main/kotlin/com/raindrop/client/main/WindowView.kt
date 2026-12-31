package com.raindrop.client.main

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Snackbar
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.ui.NavDisplay
import com.raindrop.client.R
import com.raindrop.client.calls.FullShareView
import com.raindrop.client.chat.PictureViewer
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.RaindropTheme
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.DialogView
import com.raindrop.client.pages.PageView
import com.raindrop.client.pages.SettingsView
import kotlinx.coroutines.delay
import uniffi.raindrop_app.Look
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.Stage

/** What is under every page. */
private data object TheStage

/** Everything there is: the stage, the pages over it, and the dialogs over those. */
@Composable
fun WindowView(app: AppModel) = RaindropTheme(app) {
    val density = LocalDensity.current
    val measured = Modifier.fillMaxSize().onSizeChanged {
        app.client.setWidth(with(density) { it.width.toDp().value })
    }
    Surface(measured, color = MaterialTheme.colorScheme.background) {
        // The system's own way back puts pages away.
        NavDisplay(
            backStack = listOf<Any>(TheStage) + app.pages,
            onBack = { app.pages.lastOrNull()?.let(app::close) },
        ) { place ->
            NavEntry(place, if (place is ScreenModel) place.id.toLong() else 0) {
                if (place is ScreenModel) OpenPage(place, app) { app.close(place) } else StageView(app)
            }
        }
        for (dialog in app.dialogs) key(dialog.id.toLong()) { DialogView(dialog) { app.close(dialog) } }
        app.fullShare?.let { FullShareView(it, app) }
        app.viewer?.let { PictureViewer(it, app.client::closeViewer) }
        NoticeView(app)
    }
}

@Composable
private fun StageView(app: AppModel) = when (val stage = app.stage) {
    Stage.Starting -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
    is Stage.Cover -> {
        val screen = app.model(stage.screen)
        key(screen.id.toLong()) { PageView(screen, Modifier.safeDrawingPadding()) }
    }
    Stage.Home -> HomeView(app)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OpenPage(screen: ScreenModel, app: AppModel, close: () -> Unit) {
    // It has all of the window, and a head of its own.
    if (screen.page.look == Look.LAYOUT) return LayoutEditor(screen, app, close)
    val ground = MaterialTheme.colorScheme.background
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(screen.page.title, style = MaterialTheme.typography.titleLarge.place) },
                navigationIcon = {
                    IconButton(close) {
                        Icon(painterResource(PageIcon.BACK.symbol), stringResource(R.string.back))
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(ground, ground),
            )
        },
        containerColor = ground,
    ) {
        val inside = Modifier.padding(it)
        if (screen.page.look == Look.SETTINGS) SettingsView(screen, inside) else PageView(screen, inside)
    }
}

/** A few words at the foot of the window that go by themselves. */
@Composable
private fun NoticeView(app: AppModel) {
    val notice = app.notice ?: return
    LaunchedEffect(notice.id) {
        delay(4_000)
        app.client.noticeSeen(notice.id)
    }
    Box(Modifier.fillMaxSize().safeDrawingPadding().padding(Gap.l), Alignment.BottomCenter) {
        Snackbar(Modifier.widthIn(max = 480.dp), shape = Corner.control) { Text(notice.text) }
    }
}
