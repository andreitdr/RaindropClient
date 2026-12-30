package com.raindrop.client.chat

import android.graphics.BitmapFactory
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import com.raindrop.client.R
import com.raindrop.client.look.BarsOverDialog
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.symbol
import java.io.File
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import uniffi.raindrop_app.FileLook
import uniffi.raindrop_app.FileRow
import uniffi.raindrop_app.FileShelf
import uniffi.raindrop_app.FileState
import uniffi.raindrop_app.PageIcon

/** The files of a message, or of a report. */
@Composable
fun FilesView(files: List<FileRow>, shelf: FileShelf, modifier: Modifier = Modifier) {
    val gap = Arrangement.spacedBy(Gap.s)
    FlowRow(modifier, horizontalArrangement = gap, verticalArrangement = gap) {
        for (file in files) key(file.id) {
            when (val look = file.look) {
                FileLook.Card, FileLook.Sending -> FileCard(file, shelf)
                is FileLook.Image -> PictureFile(file, shelf, Modifier.framed(look.width, look.height))
                is FileLook.Video -> VideoFile(file, shelf, Modifier.framed(look.width, look.height))
                FileLook.Sound -> SoundFile(file, shelf)
            }
        }
    }
}

/** As large as this, or in the same proportions as large as there is room for. */
@Composable
private fun Modifier.framed(width: Float, height: Float) = widthIn(max = width.dp).aspectRatio(width / height)
    .clip(Corner.control).background(MaterialTheme.colorScheme.surfaceContainerHighest)

/** As wide as a card may be, or as the message is. */
@Composable
private fun Modifier.carded() = widthIn(max = 380.dp).fillMaxWidth().clip(Corner.card)
    .background(MaterialTheme.colorScheme.surfaceContainerHigh)
    .border(1.dp, MaterialTheme.colorScheme.outlineVariant, Corner.card)

@Composable
private fun FileCard(file: FileRow, shelf: FileShelf) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val isSending = file.look == FileLook.Sending
    val state = file.state
    Row(
        Modifier.carded().heightIn(min = 56.dp).padding(start = Gap.m, top = Gap.s, end = Gap.xs, bottom = Gap.s),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(file.icon.symbol), null, tint = if (isSending) scheme.onSurfaceVariant else scheme.primary)
        Column(Modifier.weight(1f), if (isSending) Arrangement.spacedBy(6.dp) else Arrangement.Top) {
            Text(file.name, overflow = TextOverflow.MiddleEllipsis, maxLines = 1, style = type.bodyMedium)
            if (isSending && state is FileState.Loading) {
                val progress = state.progress
                val wide = Modifier.fillMaxWidth()
                if (progress == null) LinearProgressIndicator(wide) else LinearProgressIndicator({ progress }, wide)
            }
            Text(file.detail, color = scheme.onSurfaceVariant, style = type.labelSmall)
            file.warning?.let { Text(it, color = scheme.error, style = type.labelSmall) }
        }
        if (!isSending && state is FileState.Loading) {
            Loading(state.progress, Modifier.padding(Gap.m).size(20.dp))
        } else if (file.canSave) {
            SymbolButton(PageIcon.SAVE.symbol, stringResource(R.string.save)) { shelf.save(file.id) }
        }
    }
}

/** How much is here, or that it is on its way. */
@Composable
private fun Loading(progress: Float?, modifier: Modifier) {
    val label = stringResource(R.string.loading)
    val said = modifier.semantics { contentDescription = label }
    if (progress == null) {
        CircularProgressIndicator(said, strokeWidth = 2.5.dp)
    } else {
        CircularProgressIndicator({ progress }, said, strokeWidth = 2.5.dp)
    }
}

/** What a file's sender made of it, until the file itself is here. */
@Composable
private fun Thumbnail(file: FileRow, shelf: FileShelf) {
    val picture = remember(file.thumbnail) {
        file.thumbnail?.let(shelf::thumbnail)?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap()
    }
    if (picture != null) Image(picture, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
}

/** Over a file that is not here: how large it is, how far it is, or why it did not come. */
@Composable
private fun LoadOverlay(file: FileRow) {
    val scheme = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodySmall
    Column(
        Modifier.padding(Gap.s).background(scheme.surface.copy(alpha = 0.75f), Corner.card).padding(Gap.m),
        Arrangement.spacedBy(Gap.xs),
        Alignment.CenterHorizontally,
    ) {
        when (val state = file.state) {
            is FileState.Loading -> Loading(state.progress, Modifier.size(36.dp))
            is FileState.Failed -> {
                Icon(painterResource(PageIcon.ERROR.symbol), null, tint = scheme.error)
                Text(state.text, textAlign = TextAlign.Center, style = style)
            }
            FileState.Waiting, is FileState.Ready -> {
                Icon(painterResource(file.icon.symbol), null, Modifier.size(36.dp))
                Text(file.detail, style = style)
            }
        }
    }
}

@Composable
private fun PictureFile(file: FileRow, shelf: FileShelf, modifier: Modifier) {
    val opens = modifier.clickable(onClickLabel = file.name) { shelf.show(file.id) }
    Box(opens.semantics { contentDescription = file.name }, Alignment.Center) {
        val state = file.state
        if (state is FileState.Ready) {
            DiskPicture(state.path, 1080, Modifier.fillMaxSize(), fills = true)
        } else {
            Thumbnail(file, shelf)
            LoadOverlay(file)
        }
    }
}

@Composable
private fun VideoFile(file: FileRow, shelf: FileShelf, modifier: Modifier) {
    // The person has asked for it, which may be before it is here.
    var isWanted by remember { mutableStateOf(false) }
    val state = file.state
    if (isWanted && state is FileState.Ready) {
        val player = rememberPlayer(state.path)
        VideoPlayer(player, modifier)
        return
    }
    val said = "${stringResource(R.string.play)} ${file.name}"
    Box(
        modifier.clickable(state !is FileState.Loading) {
            isWanted = true
            shelf.load(file.id)
        }.semantics { contentDescription = said },
        Alignment.Center,
    ) {
        Thumbnail(file, shelf)
        if (state is FileState.Loading || state is FileState.Failed) {
            LoadOverlay(file)
        } else {
            Icon(painterResource(R.drawable.symbol_play_circle), null, Modifier.size(56.dp), Color.White)
        }
        val style = MaterialTheme.typography.bodySmall.copy(shadow = Shadow(blurRadius = 4f))
        val corner = Modifier.align(Alignment.BottomStart).padding(horizontal = Gap.s, vertical = 6.dp)
        Text(file.detail, corner, Color.White, style = style)
    }
}

/** Draws what [player] plays, where it is in the conversation or over the whole screen. */
@Composable
private fun VideoPlayer(player: ExoPlayer, modifier: Modifier) {
    var isWhole by remember { mutableStateOf(false) }
    if (!isWhole) return VideoSurface(player, false, modifier) { isWhole = true }
    Box(modifier.background(Color.Black))
    val whole = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    Dialog({ isWhole = false }, whole) {
        BarsOverDialog(isLight = false)
        VideoSurface(player, true, Modifier.fillMaxSize().background(Color.Black)) { isWhole = false }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun VideoSurface(player: ExoPlayer, isWhole: Boolean, modifier: Modifier, onTurn: () -> Unit) {
    val turn by rememberUpdatedState(onTurn)
    AndroidView(
        { context ->
            PlayerView(context).apply {
                setShowPreviousButton(false)
                setShowNextButton(false)
                setFullscreenButtonState(isWhole)
                setFullscreenButtonClickListener { turn() }
                this.player = player
            }
        },
        modifier,
        // Two views never draw one player at once.
        onRelease = { it.player = null },
    )
}

/** Plays what is at [path] at once, and lets go of it when nobody looks any more. */
@OptIn(UnstableApi::class)
@Composable
private fun rememberPlayer(path: String): ExoPlayer {
    val context = LocalContext.current
    val player = remember(path) {
        // A phone may have several decoders for a format, and the first is not always one that works.
        val decoders = DefaultRenderersFactory(context).setEnableDecoderFallback(true)
        ExoPlayer.Builder(context, decoders).build().apply {
            setMediaItem(MediaItem.fromUri(Uri.fromFile(File(path))))
            prepare()
            play()
        }
    }
    DisposableEffect(player) { onDispose(player::release) }
    return player
}

@Composable
private fun SoundFile(file: FileRow, shelf: FileShelf) {
    var isWanted by remember { mutableStateOf(false) }
    val state = file.state
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val player = if (isWanted && state is FileState.Ready) rememberPlayer(state.path) else null
    var isPlaying by remember { mutableStateOf(false) }
    var position by remember { mutableLongStateOf(0) }
    var length by remember { mutableLongStateOf(file.durationMs ?: 0) }
    LaunchedEffect(player) {
        while (player != null && isActive) {
            isPlaying = player.isPlaying
            position = player.currentPosition
            if (player.duration > 0) length = player.duration
            delay(200)
        }
    }
    Row(
        Modifier.carded().padding(start = Gap.xs, top = Gap.xs, end = Gap.m, bottom = Gap.xs),
        Arrangement.spacedBy(Gap.xs),
        Alignment.CenterVertically,
    ) {
        if (state is FileState.Loading) {
            Loading(state.progress, Modifier.padding(Gap.m).size(24.dp))
        } else {
            val (symbol, label) = if (isPlaying) PageIcon.PAUSE to R.string.pause else PageIcon.PLAY to R.string.play
            SymbolButton(symbol.symbol, stringResource(label), tint = scheme.primary, size = 26.dp) {
                when {
                    player == null -> {
                        isWanted = true
                        shelf.load(file.id)
                    }
                    player.isPlaying -> player.pause()
                    else -> {
                        // From the start again once it is over.
                        if (player.playbackState == Player.STATE_ENDED) player.seekTo(0)
                        player.play()
                    }
                }
            }
        }
        Column(Modifier.weight(1f)) {
            Text(file.name, overflow = TextOverflow.MiddleEllipsis, maxLines = 1, style = type.bodyMedium)
            if (state is FileState.Failed) {
                Text(state.text, color = scheme.error, style = type.bodySmall)
            } else {
                PositionBar(position, length, player != null && length > 0) {
                    position = it
                    player?.seekTo(it)
                }
            }
        }
        val time = if (length > 0) "${clock(position)} / ${clock(length)}" else file.detail
        Text(time, color = scheme.onSurfaceVariant, style = type.labelSmall)
    }
}

/** How far a sound is, and a handle to go elsewhere in it. */
@Composable
private fun PositionBar(position: Long, length: Long, enabled: Boolean, seek: (Long) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val label = stringResource(R.string.position)
    val part = if (length > 0) (position.toFloat() / length).coerceIn(0f, 1f) else 0f
    val go by rememberUpdatedState(seek)
    val moves = if (!enabled) Modifier else Modifier.pointerInput(length) {
        awaitEachGesture {
            var pressed = awaitPointerEvent().changes.first()
            while (pressed.pressed) {
                pressed.consume()
                go(((pressed.position.x / size.width).coerceIn(0f, 1f) * length).toLong())
                pressed = awaitPointerEvent().changes.first()
            }
        }
    }
    Canvas(
        Modifier.fillMaxWidth().height(20.dp).then(moves).semantics {
            contentDescription = label
            progressBarRangeInfo = ProgressBarRangeInfo(part, 0f..1f)
            if (enabled) setProgress { go((it * length).toLong()); true }
        },
    ) {
        val radius = 5.dp.toPx()
        val at = Offset(radius + (size.width - 2 * radius) * part, center.y)
        drawLine(scheme.outlineVariant, Offset(radius, center.y), Offset(size.width - radius, center.y), 4.dp.toPx(), StrokeCap.Round)
        drawLine(scheme.primary, Offset(radius, center.y), at, 4.dp.toPx(), StrokeCap.Round)
        drawCircle(if (enabled) scheme.primary else scheme.onSurfaceVariant, radius, at)
    }
}

private fun clock(ms: Long): String {
    val seconds = ms / 1000
    val (hours, minutes) = seconds / 3600 to seconds / 60 % 60
    val rest = "%02d".format(Locale.ROOT, seconds % 60)
    return if (hours > 0) "$hours:%02d:$rest".format(Locale.ROOT, minutes) else "$minutes:$rest"
}
