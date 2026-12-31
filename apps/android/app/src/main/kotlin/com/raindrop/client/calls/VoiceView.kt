package com.raindrop.client.calls

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.raindrop.client.R
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.VoiceModel
import com.raindrop.client.look.AvatarView
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SteppedSlider
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import com.raindrop.client.main.MenuButton
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.FullShare
import uniffi.raindrop_app.OwnShare
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.ShareCard
import uniffi.raindrop_app.SmallShare
import uniffi.raindrop_app.StageShare
import uniffi.raindrop_app.TileLook
import uniffi.raindrop_app.VoiceBanner
import uniffi.raindrop_app.VoiceCounter
import uniffi.raindrop_app.VoiceFoot
import uniffi.raindrop_app.VoiceState
import uniffi.raindrop_app.VoiceTile

/** Anything with a picture in it has sides like 16 to 9. */
private val picture = Modifier.size(240.dp, 135.dp)

/** What takes the place of the conversation for a voice channel. */
@Composable
fun VoicePane(voice: VoiceModel, app: AppModel, openMenu: (() -> Unit)?) {
    val state = voice.state.value
    Column(Modifier.fillMaxSize()) {
        Head(state, voice, openMenu)
        HorizontalDivider()
        state.ownShare?.let { OwnShareView(it, app, voice::press) }
        Box(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) { Content(state, voice, app) }
        Column(Modifier.padding(horizontal = Gap.m), Arrangement.spacedBy(Gap.xs)) {
            for (banner in state.banners) BannerView(banner, voice::press)
        }
        FootView(state.foot, app, voice::press)
    }
}

@Composable
private fun Head(state: VoiceState, voice: VoiceModel, openMenu: (() -> Unit)?) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.heightIn(min = 52.dp).padding(start = if (openMenu == null) Gap.l else 0.dp, end = Gap.xs),
        Arrangement.spacedBy(Gap.s),
        Alignment.CenterVertically,
    ) {
        openMenu?.let { MenuButton(it) }
        Icon(painterResource(PageIcon.SPEAKER.symbol), null, Modifier.size(20.dp), muted)
        // Beside each other where there is room.
        FlowRow(Modifier.weight(1f), Arrangement.spacedBy(Gap.m), itemVerticalAlignment = Alignment.CenterVertically) {
            val style = MaterialTheme.typography.titleMedium.place
            Text(state.title, Modifier.semantics { heading() }, overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { for (counter in state.counters) Counter(counter) }
        }
        for (button in state.buttons) SymbolButton(button) { voice.press(button.id) }
    }
}

@Composable
private fun Counter(counter: VoiceCounter) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.clearAndSetSemantics { contentDescription = "${counter.label}: ${counter.text}" },
        Arrangement.spacedBy(Gap.xs),
        Alignment.CenterVertically,
    ) {
        counter.icon?.let { Icon(painterResource(it.symbol), null, Modifier.size(14.dp), muted) }
        Text(counter.text, color = muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun BoxScope.Content(state: VoiceState, voice: VoiceModel, app: AppModel) {
    val nobody = state.nobody
    val stage = state.stage
    if (nobody != null) {
        Text(nobody, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
    } else if (stage != null) {
        Column(Modifier.matchParentSize()) {
            StageView(stage, voice, app, Modifier.weight(1f).padding(Gap.l, Gap.l, Gap.l, Gap.s))
            Row(
                Modifier.height(176.dp).fillMaxWidth().horizontalScroll(rememberScrollState())
                    .padding(start = Gap.l, top = Gap.s, end = Gap.l, bottom = Gap.m),
                Arrangement.spacedBy(Gap.m),
                Alignment.CenterVertically,
            ) {
                for (share in state.others) key(share.member) { SmallShareView(share, app, voice::press) }
                People(state, voice, app)
            }
        }
    } else {
        FlowRow(
            Modifier.fillMaxWidth().align(Alignment.TopCenter).verticalScroll(rememberScrollState()).padding(Gap.xl),
            Arrangement.spacedBy(Gap.l, Alignment.CenterHorizontally),
            Arrangement.spacedBy(Gap.l),
            Alignment.CenterVertically,
        ) { People(state, voice, app) }
    }
}

@Composable
private fun People(state: VoiceState, voice: VoiceModel, app: AppModel) {
    for (card in state.cards) key("card ${card.member}") { CardView(card, voice::press) }
    for (tile in state.tiles) key("tile ${tile.person.id}") { TileView(tile, voice, app) }
}

// ── People ─────────────────────────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun TileView(tile: VoiceTile, voice: VoiceModel, app: AppModel) {
    val person = tile.person
    val isSpeaking = app.speaks(person.id)
    val speaking = stringResource(R.string.speaking)
    val type = MaterialTheme.typography
    // Everybody but the person themselves has a menu.
    val opens = Modifier.clip(Corner.card)
        .clickable(!person.isYou, role = Role.Button) { voice.view.openCaller(person.id) }
        .semantics { if (isSpeaking) stateDescription = speaking }
    when (val look = tile.look) {
        TileLook.Avatar -> Column(
            opens.background(LocalColors.current.raised).graphicsLayer { alpha = if (person.isConnected) 1f else 0.55f }
                .width(156.dp).padding(Gap.m, 20.dp, Gap.m, Gap.m),
            Arrangement.spacedBy(Gap.xs),
            Alignment.CenterHorizontally,
        ) {
            Rippling(isSpeaking, 12.dp) { AvatarView(person.avatar, size = 64.dp) }
            Text(
                tile.name, Modifier.padding(top = 10.dp), overflow = TextOverflow.Ellipsis, maxLines = 1,
                style = type.titleSmall,
            )
            MarksView(person.marks, Modifier.height(18.dp))
        }
        is TileLook.Camera -> Rippling(isSpeaking, 6.dp, 14.dp) {
            Box(opens.background(LocalColors.current.raised)) {
                FeedView(app, look.feed, picture, look.isMirrored)
                Row(
                    Modifier.align(Alignment.BottomCenter).width(240.dp)
                        .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                        .padding(Gap.s, 14.dp, Gap.s, 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        tile.name, Modifier.weight(1f), Color.White, overflow = TextOverflow.Ellipsis, maxLines = 1,
                        style = type.labelLarge,
                    )
                    MarksView(person.marks, size = 14.dp, ink = Color.White)
                }
            }
        }
        is TileLook.Hidden -> Placeholder(look.icon, tile.name, look.text, look.isWrong) {
            look.button?.let { button -> PageButtonView(button, false) { voice.press(button.id) } }
        }
    }
}

/** Something that is not shown, and why. */
@Composable
private fun Placeholder(icon: PageIcon, title: String, text: String?, isWrong: Boolean, foot: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val ink = if (isWrong) scheme.error else scheme.onSurfaceVariant
    Column(
        picture.background(LocalColors.current.raised, Corner.card).padding(Gap.s),
        Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
        Alignment.CenterHorizontally,
    ) {
        Icon(painterResource(icon.symbol), null, Modifier.size(24.dp), ink)
        Text(title, overflow = TextOverflow.Ellipsis, maxLines = 2, textAlign = TextAlign.Center, style = type.bodySmall)
        text?.let {
            Text(
                it, color = ink, overflow = TextOverflow.Ellipsis, maxLines = 2, textAlign = TextAlign.Center,
                style = type.labelSmall,
            )
        }
        foot()
    }
}

// ── Shares ─────────────────────────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun CardView(card: ShareCard, press: (String) -> Unit) {
    Placeholder(card.icon, card.text, card.problem, card.problem != null) {
        val button = card.button
        if (card.isStarting) {
            Row(horizontalArrangement = Arrangement.spacedBy(Gap.s), verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                Text(stringResource(R.string.starting), style = MaterialTheme.typography.labelSmall)
                if (button != null) SymbolButton(button, size = 18.dp) { press(button.id) }
            }
        } else if (button != null) {
            PageButtonView(button, false) { press(button.id) }
        }
    }
}

/** The share that is looked at, large and whole, with what can be done about it. */
@Composable
private fun StageView(stage: StageShare, voice: VoiceModel, app: AppModel, modifier: Modifier) {
    var isMenuOpen by remember { mutableStateOf(false) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(modifier, Arrangement.spacedBy(Gap.xs)) {
        Box(
            Modifier.weight(1f).fillMaxWidth().clip(Corner.control).background(Color.Black)
                .semantics { contentDescription = stage.text },
        ) {
            // It is drawn as large as the window meanwhile.
            if (app.fullShare == null) FeedView(app, stage.feed, Modifier.fillMaxSize(), fills = false)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stage.text, Modifier.weight(1f), overflow = TextOverflow.Ellipsis, maxLines = 1,
                style = MaterialTheme.typography.bodyMedium,
            )
            stage.volume?.let { volume ->
                Icon(painterResource(volume.icon.symbol), null, Modifier.size(20.dp), muted)
                SteppedSlider(volume.value, volume.most, 0.05, volume.label, volume.shown, Modifier.width(110.dp)) {
                    voice.view.setShareVolume(stage.member, it)
                }
            }
            Box {
                SymbolButton(stage.qualityIcon.symbol, stage.qualityLabel) { isMenuOpen = true }
                ItemsMenu(stage.quality, isMenuOpen, { isMenuOpen = false }) { voice.view.pick(stage.member, it) }
            }
            for (button in stage.buttons) SymbolButton(button) { voice.press(button.id) }
        }
    }
}

@Composable
private fun SmallShareView(share: SmallShare, app: AppModel, press: (String) -> Unit) {
    Column(
        Modifier.clip(Corner.control).clickable(role = Role.Button) { press("front ${share.member}") },
        Arrangement.spacedBy(2.dp),
        Alignment.CenterHorizontally,
    ) {
        FeedView(app, share.feed, picture.clip(Corner.control).background(Color.Black), fills = false)
        Text(share.name, maxLines = 1, style = MaterialTheme.typography.bodySmall)
    }
}

/** What the person shares themselves, and what really goes out of it. */
@Composable
private fun OwnShareView(share: OwnShare, app: AppModel, press: (String) -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val type = MaterialTheme.typography
    Column(
        Modifier.fillMaxWidth().background(LocalColors.current.raised).padding(Gap.l, Gap.xs, Gap.s, Gap.xs),
        Arrangement.spacedBy(Gap.s),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(PageIcon.SHARE_SCREEN.symbol), null, tint = LocalColors.current.online)
            Column(Modifier.weight(1f).padding(horizontal = Gap.s)) {
                Text(share.text, overflow = TextOverflow.Ellipsis, maxLines = 1, style = type.bodyMedium)
                Text(share.detail, color = muted, overflow = TextOverflow.Ellipsis, maxLines = 2, style = type.bodySmall)
            }
            for (button in listOf(share.quality, share.fold)) SymbolButton(button) { press(button.id) }
            PageButtonView(share.stop, false) { press(share.stop.id) }
        }
        share.feed?.let {
            val seen = picture.clip(Corner.control).background(Color.Black).clearAndSetSemantics {}
            FeedView(app, it, seen, fills = false)
        }
    }
}

/** Somebody's screen over the whole window. */
@Composable
fun FullShareView(share: FullShare, app: AppModel) {
    val close = app.client::closeFullShare
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val view = LocalView.current
        SideEffect {
            val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
            WindowCompat.getInsetsController(window, view).hide(WindowInsetsCompat.Type.systemBars())
        }
        Box(Modifier.fillMaxSize().background(Color.Black).semantics { contentDescription = share.text }, Alignment.Center) {
            val feed = share.feed
            if (feed != null) {
                FeedView(app, feed, Modifier.fillMaxSize(), fills = false)
            } else {
                Text(share.text, color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodyMedium)
            }
            val corner = Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(Gap.s)
                .background(Color.Black.copy(alpha = 0.4f), CircleShape)
            SymbolButton(PageIcon.CLOSE.symbol, stringResource(R.string.close), corner, tint = Color.White, press = close)
        }
    }
}

// ── Below ──────────────────────────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun BannerView(banner: VoiceBanner, press: (String) -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.errorContainer, Corner.control)
            .heightIn(min = 48.dp).padding(start = Gap.l, end = Gap.xs),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(banner.text, Modifier.weight(1f).padding(vertical = Gap.s), style = MaterialTheme.typography.bodyMedium)
        banner.button?.let { button -> SymbolButton(button, size = 18.dp) { press(button.id) } }
    }
}

/** The way in, or what to do in the call. */
@Composable
private fun FootView(foot: VoiceFoot, app: AppModel, press: (String) -> Unit) = BoxWithConstraints(
    Modifier.fillMaxWidth().padding(Gap.s, Gap.s, Gap.s, Gap.l),
    Alignment.Center,
) {
    // The symbol says enough where there is little room.
    val hasRoom = maxWidth >= 460.dp
    when (foot) {
        is VoiceFoot.Join -> Column(
            Modifier.widthIn(max = 420.dp), Arrangement.spacedBy(Gap.s), Alignment.CenterHorizontally,
        ) {
            val small = MaterialTheme.typography.bodySmall
            foot.text?.let { Text(it, textAlign = TextAlign.Center, style = small) }
            PageButtonView(foot.button, foot.isBusy) { press(foot.button.id) }
            foot.problem?.let {
                Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center, style = small)
            }
        }
        is VoiceFoot.InCall -> Row(
            Modifier.background(LocalColors.current.raised, Corner.card).padding(6.dp),
            Arrangement.spacedBy(Gap.xs),
            Alignment.CenterVertically,
        ) {
            if (foot.isWaiting) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            for (tool in foot.tools) ToolButton(tool, app, size = 24.dp)
            val scheme = MaterialTheme.colorScheme
            Button(
                { app.client.pressTool(foot.leave.id) },
                Modifier.padding(start = Gap.xs),
                shape = Corner.control,
                colors = ButtonDefaults.buttonColors(scheme.error, scheme.onError),
            ) {
                val label = if (hasRoom) null else foot.leave.label
                Icon(painterResource(foot.leave.icon.symbol), label, Modifier.size(20.dp))
                if (hasRoom) Text(foot.leave.label, Modifier.padding(start = Gap.s), fontWeight = FontWeight.Medium)
            }
        }
    }
}
