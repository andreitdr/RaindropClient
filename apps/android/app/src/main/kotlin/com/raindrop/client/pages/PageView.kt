package com.raindrop.client.pages

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.raindrop.client.R
import com.raindrop.client.calls.FeedView
import com.raindrop.client.chat.FilesView
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.AvatarView
import com.raindrop.client.look.Corner
import com.raindrop.client.look.DropMark
import com.raindrop.client.look.FallingDrop
import com.raindrop.client.look.Gap
import com.raindrop.client.look.ItemsMenu
import com.raindrop.client.look.LocalApp
import com.raindrop.client.look.SteppedSlider
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.drawn
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.Found
import uniffi.raindrop_app.Look
import uniffi.raindrop_app.Mark
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.PageLink
import uniffi.raindrop_app.PagePreview
import uniffi.raindrop_app.PageRow
import uniffi.raindrop_app.Qr
import uniffi.raindrop_app.Tone

/** Draws a page the core describes. Every screen without a drawing of its own goes through here. */
@Composable
fun PageView(screen: ScreenModel, modifier: Modifier = Modifier) {
    val page = screen.page
    val isCover = page.look == Look.COVER
    BoxWithConstraints(modifier.fillMaxSize().imePadding()) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).fillMaxWidth().heightIn(min = maxHeight).padding(Gap.xl),
            Arrangement.Center,
            Alignment.CenterHorizontally,
        ) {
            Column(
                Modifier.widthIn(max = 420.dp).fillMaxWidth(),
                Arrangement.spacedBy(Gap.l),
                if (isCover) Alignment.CenterHorizontally else Alignment.Start,
            ) {
                PageRows(screen, if (isCover) TextAlign.Center else TextAlign.Start)
                page.error?.let { ErrorText(it) }
                Column(Modifier.padding(top = Gap.s), Arrangement.spacedBy(Gap.s)) {
                    for (action in page.actions) {
                        PageButtonView(action, page.busy, Modifier.fillMaxWidth()) { screen.press(action.id) }
                    }
                }
            }
        }
    }
}

/** The sections of a page, without its buttons. */
@Composable
fun PageRows(screen: ScreenModel, align: TextAlign = TextAlign.Start) {
    for (section in screen.page.sections) {
        section.heading?.let {
            Text(it, Modifier.padding(top = Gap.s).semantics { heading() }, style = MaterialTheme.typography.titleSmall)
        }
        section.rows.EachKeyed { _, row -> PageRowView(row, screen, align = align) }
    }
}

/** Fields keep what is typed in them while the rows around them come and go. */
@Composable
internal fun List<PageRow>.EachKeyed(draw: @Composable (Int, PageRow) -> Unit) {
    val counts = mutableMapOf<String, Int>()
    forEachIndexed { index, row ->
        val kind = row.kind()
        val place = counts.merge(kind, 1, Int::plus)
        key(kind, place) { draw(index, row) }
    }
}

/** Rows with something in them go by their own name, and the others by their place among their kind. */
private fun PageRow.kind(): String = when (this) {
    is PageRow.Field -> "field ${field.id}"
    is PageRow.Switch -> "switch $id"
    is PageRow.Choice -> "choice $id"
    is PageRow.Segments -> "segments $id"
    is PageRow.Slider -> "slider ${slider.id}"
    is PageRow.Color -> "field ${field.id}"
    is PageRow.Link -> "link ${link.id}"
    is PageRow.Found -> "found ${found.id}"
    else -> javaClass.name
}

/** What can be pressed reaches over all of the row, and what is in it stays [inside]. */
@Composable
internal fun PageRowView(
    row: PageRow,
    screen: ScreenModel,
    modifier: Modifier = Modifier,
    inside: Modifier = Modifier,
    align: TextAlign = TextAlign.Start,
) {
    val isBusy = screen.page.busy
    val type = MaterialTheme.typography
    val scheme = MaterialTheme.colorScheme
    val whole = modifier.then(inside)
    when (row) {
        is PageRow.Mark -> when (row.mark) {
            Mark.FALLING_DROP -> FallingDrop()
            Mark.DROP -> DropMark()
        }
        is PageRow.Heading ->
            Text(row.text, whole.semantics { heading() }, textAlign = align, style = type.headlineSmall.place)
        is PageRow.Text -> Text(
            row.text,
            whole,
            color = when (row.tone) {
                Tone.NORMAL -> scheme.onSurface
                Tone.MUTED -> scheme.onSurfaceVariant
                Tone.ERROR -> scheme.error
            },
            textAlign = align,
            style = type.bodyMedium,
        )
        is PageRow.Field -> PageFieldView(row.field, screen)
        is PageRow.Switch -> Row(
            modifier.fillMaxWidth().toggleable(row.on, enabled = row.enabled && !isBusy, role = Role.Switch) {
                screen.screen.switch(row.id, it)
            }.then(inside),
            Arrangement.spacedBy(Gap.l),
            Alignment.CenterVertically,
        ) {
            Labelled(row.label, row.detail, Modifier.weight(1f))
            Switch(row.on, null, enabled = row.enabled && !isBusy)
        }
        is PageRow.Choice -> ChoiceView(row, screen, modifier, inside)
        is PageRow.Segments -> SingleChoiceSegmentedButtonRow(whole.fillMaxWidth()) {
            row.options.forEachIndexed { place, option ->
                SegmentedButton(
                    option.id == row.chosen,
                    { screen.screen.choose(row.id, option.id) },
                    SegmentedButtonDefaults.itemShape(place, row.options.size),
                    enabled = row.enabled && !isBusy,
                    icon = { Icon(painterResource(option.icon.symbol), null, Modifier.size(18.dp)) },
                ) { Text(option.label, overflow = TextOverflow.Ellipsis, maxLines = 1) }
            }
        }
        is PageRow.Slider -> Column(whole.fillMaxWidth()) {
            val slider = row.slider
            Row(horizontalArrangement = Arrangement.spacedBy(Gap.s), verticalAlignment = Alignment.CenterVertically) {
                slider.icon?.let { Icon(painterResource(it.symbol), null, Modifier.size(20.dp), scheme.onSurfaceVariant) }
                Text(slider.label, Modifier.weight(1f), style = type.bodyLarge)
                Text(slider.shown, color = scheme.onSurfaceVariant, style = type.bodyMedium)
            }
            SteppedSlider(slider.value, slider.most, slider.step, slider.label, slider.shown, Modifier.fillMaxWidth()) {
                screen.screen.slide(slider.id, it)
            }
        }
        is PageRow.Preview -> PreviewView(row.view, LocalApp.current, whole)
        // Only computers have several.
        is PageRow.Sources -> Unit
        is PageRow.Link -> LinkView(row.link, screen, modifier, inside)
        is PageRow.Person -> Row(whole, Arrangement.spacedBy(Gap.m), Alignment.CenterVertically) {
            AvatarView(row.avatar, size = 56.dp)
            Column(Modifier.weight(1f)) {
                Text(row.name, Modifier.semantics { heading() }, style = type.titleLarge)
                row.about?.let { Text(it, color = scheme.onSurfaceVariant, style = type.bodyMedium) }
            }
        }
        is PageRow.Picture -> Box(whole.fillMaxWidth(), Alignment.Center) { AvatarView(row.avatar, size = 96.dp) }
        is PageRow.Files -> FilesView(row.files, row.shelf, whole)
        is PageRow.Buttons -> FlowRow(whole, horizontalArrangement = Arrangement.spacedBy(Gap.s)) {
            for (button in row.buttons) PageButtonView(button, false) { screen.press(button.id) }
        }
        is PageRow.Notice -> Row(
            whole.fillMaxWidth(),
            Arrangement.spacedBy(Gap.l),
            Alignment.CenterVertically,
        ) {
            Icon(painterResource(row.notice.icon.symbol), null, tint = scheme.tertiary)
            Text(row.notice.text, Modifier.weight(1f), style = type.bodyMedium)
            PageButtonView(row.notice.button, false) { screen.press(row.notice.button.id) }
        }
        is PageRow.Scanner -> ScannerView(row.without, whole) { screen.screen.write(row.id, it) }
        is PageRow.Theme -> {
            val around = whole.fillMaxWidth().height(200.dp).border(edge(false), Corner.control).clip(Corner.control)
            ThemeMiniature(row.paint, around)
        }
        is PageRow.Color -> Row(whole, Arrangement.spacedBy(Gap.m), Alignment.CenterVertically) {
            Box(Modifier.size(32.dp).background(Color(row.color.toInt()), CircleShape).border(edge(false), CircleShape))
            PageFieldView(row.field, screen)
        }
        // Settings draw the first without a card around them, and the second has a page to itself.
        is PageRow.Themes, is PageRow.Layout -> Unit
        is PageRow.Words -> WordsView(row.words)
        is PageRow.Code -> CodeView(row.text, row.qr)
        is PageRow.Number -> NumberView(row, whole)
        is PageRow.Found -> FoundView(row.found, whole, screen::press)
        is PageRow.Progress -> {
            val bar = whole.fillMaxWidth().semantics { contentDescription = row.label }
            when (val part = row.part) {
                null -> LinearProgressIndicator(bar)
                else -> LinearProgressIndicator({ part.toFloat() }, bar)
            }
        }
        is PageRow.Waiting -> Row(
            whole.fillMaxWidth(),
            Arrangement.spacedBy(Gap.m, if (row.label == null) Alignment.CenterHorizontally else Alignment.Start),
            Alignment.CenterVertically,
        ) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            row.label?.let { Text(it, color = scheme.onSurfaceVariant, style = type.bodyMedium) }
        }
    }
}

@Composable
fun ErrorText(text: String) {
    // Read out as soon as it appears.
    val announced = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
    SelectionContainer {
        Text(text, announced, MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun Labelled(
    label: String,
    detail: String?,
    modifier: Modifier = Modifier,
    color: Color = MaterialTheme.colorScheme.onSurface,
) {
    Column(modifier) {
        Text(label, color = color, style = MaterialTheme.typography.bodyLarge)
        detail?.let {
            Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
    }
}

/** What the person's own camera sees. */
@Composable
private fun PreviewView(view: PagePreview, app: AppModel, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    val seen = modifier.fillMaxWidth().aspectRatio(16f / 9).clip(Corner.card).background(scheme.surfaceContainerHighest)
    Box(seen, Alignment.Center) {
        when (view) {
            PagePreview.Waiting -> CircularProgressIndicator()
            is PagePreview.Live -> {
                val camera = stringResource(R.string.your_camera)
                val whole = Modifier.fillMaxSize().semantics { contentDescription = camera }
                FeedView(app, view.feed, whole, view.isMirrored)
            }
            is PagePreview.Failed -> Column(
                Modifier.padding(Gap.l), Arrangement.spacedBy(Gap.xs), Alignment.CenterHorizontally,
            ) {
                Icon(painterResource(PageIcon.VIDEO_OFF.symbol), null, tint = scheme.error)
                Text(view.text, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
                Text(
                    view.detail, color = scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 3,
                    textAlign = TextAlign.Center, style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

/** One of a few, from a menu. */
@Composable
private fun ChoiceView(row: PageRow.Choice, screen: ScreenModel, modifier: Modifier, inside: Modifier) {
    var isOpen by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier.fillMaxWidth()
                .clickable(!screen.page.busy, role = Role.DropdownList) { isOpen = true }
                .then(inside),
            Arrangement.spacedBy(Gap.l),
            Alignment.CenterVertically,
        ) {
            Labelled(row.label, row.detail, Modifier.weight(1f))
            val chosen = row.options.firstOrNull { it.id == row.chosen }?.label.orEmpty()
            Text(chosen, color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge)
        }
        DropdownMenu(isOpen, { isOpen = false }) {
            for (option in row.options) {
                DropdownMenuItem({ Text(option.label) }, enabled = option.enabled, onClick = {
                    isOpen = false
                    screen.screen.choose(row.id, option.id)
                })
            }
        }
    }
}

/** Leads somewhere, or has a menu. */
@Composable
private fun LinkView(link: PageLink, screen: ScreenModel, modifier: Modifier, inside: Modifier) {
    var isOpen by remember { mutableStateOf(false) }
    val scheme = MaterialTheme.colorScheme
    val muted = scheme.onSurfaceVariant
    val isEnabled = link.enabled && !screen.page.busy
    val pressed = if (link.opens) Modifier.clickable(isEnabled) { screen.press(link.id) } else Modifier
    Row(
        modifier.fillMaxWidth().then(pressed).then(inside),
        Arrangement.spacedBy(Gap.l),
        Alignment.CenterVertically,
    ) {
        link.icon?.let { Icon(painterResource(it.symbol), null, tint = if (link.danger) scheme.error else muted) }
        Labelled(link.label, link.detail, Modifier.weight(1f), if (link.danger) scheme.error else scheme.onSurface)
        val button = link.button
        if (button != null) {
            PageButtonView(button, false) { screen.press(button.id) }
        } else if (link.menu.isNotEmpty()) {
            Box {
                IconButton({ isOpen = true }) {
                    Icon(painterResource(R.drawable.symbol_more), stringResource(R.string.more), tint = muted)
                }
                ItemsMenu(link.menu, isOpen, { isOpen = false }, screen::press)
            }
        } else if (link.opens) {
            Icon(painterResource(R.drawable.symbol_forward), null, tint = muted)
        }
    }
}

/** Numbered, in columns that have room for the longest word, and made to be selected. */
@Composable
private fun WordsView(words: List<String>) = BoxWithConstraints(
    Modifier.fillMaxWidth()
        .background(MaterialTheme.colorScheme.surfaceContainerHighest, Corner.card)
        .padding(Gap.m),
) {
    val type = MaterialTheme.typography
    // Letters grow with the size that the person has chosen for them.
    val column = with(LocalDensity.current) { 96.sp.toDp() }
    SelectionContainer {
        FlowRow(
            Modifier.fillMaxWidth(),
            Arrangement.SpaceBetween,
            Arrangement.spacedBy(Gap.s),
            maxItemsInEachRow = (maxWidth / column).toInt().coerceIn(1, 3),
        ) {
            words.forEachIndexed { index, word ->
                Row(Modifier.weight(1f), Arrangement.spacedBy(Gap.xs), Alignment.CenterVertically) {
                    Text(
                        "${index + 1}",
                        Modifier.width(20.dp),
                        MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.End,
                        style = type.bodySmall,
                    )
                    Text(word, style = type.labelLarge)
                }
            }
        }
    }
}

/** Digits to compare with somebody else's, four groups of five to a line. */
@Composable
private fun NumberView(row: PageRow.Number, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val lines = row.digits.chunked(5).chunked(4).joinToString("\n") { it.joinToString(" ") }
    Column(modifier, Arrangement.spacedBy(Gap.xs)) {
        if (row.label.isNotEmpty()) Text(row.label, color = scheme.onSurfaceVariant, style = type.labelMedium)
        SelectionContainer {
            val weight = if (row.strong) FontWeight.Bold else FontWeight.Normal
            Text(lines, style = type.bodyLarge.copy(fontFamily = FontFamily.Monospace, fontWeight = weight))
        }
        val small = type.bodySmall.copy(fontFamily = FontFamily.Monospace)
        if (row.detail.isNotEmpty()) Text(row.detail, color = scheme.onSurfaceVariant, style = small)
    }
}

/** A message found somewhere else. */
@Composable
private fun FoundView(found: Found, modifier: Modifier, press: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    Row(modifier.fillMaxWidth(), Arrangement.spacedBy(Gap.s), Alignment.CenterVertically) {
        val opens = if (found.id.isEmpty()) Modifier else Modifier.clickable { press(found.id) }
        Column(Modifier.weight(1f).then(opens)) {
            if (found.author.isNotEmpty()) {
                Row(horizontalArrangement = Arrangement.spacedBy(Gap.s), verticalAlignment = Alignment.CenterVertically) {
                    Text(found.author, maxLines = 1, style = type.titleSmall)
                    Text(
                        found.place, color = scheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis, maxLines = 1,
                        style = type.bodySmall,
                    )
                }
                Text(found.text.drawn(), overflow = TextOverflow.Ellipsis, maxLines = 3, style = type.bodyMedium)
            } else {
                Text(found.text.drawn(), style = type.bodyMedium)
                Text(found.place, color = scheme.onSurfaceVariant, style = type.bodySmall)
            }
        }
        found.button?.let { button -> SymbolButton(button) { press(button.id) } }
    }
}

/** To be scanned or typed by another device. */
@Composable
private fun CodeView(text: String, qr: Qr?) {
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(Gap.l), Alignment.CenterHorizontally) {
        if (qr != null) {
            val description = stringResource(R.string.qr_code)
            Canvas(
                Modifier.background(Color.White, Corner.card).padding(Gap.l).size(200.dp)
                    .clearAndSetSemantics { contentDescription = description },
            ) {
                val count = qr.size.toInt()
                val square = size.width / count
                qr.dark.forEachIndexed { index, dark ->
                    if (dark) {
                        val corner = Offset((index % count) * square, (index / count) * square)
                        // A hair larger, so that no light shows between two of them.
                        drawRect(Color.Black, corner, Size(square + 0.5f, square + 0.5f))
                    }
                }
            }
        }
        SelectionContainer {
            val style = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace)
            Text(text, textAlign = TextAlign.Center, style = style)
        }
    }
}
