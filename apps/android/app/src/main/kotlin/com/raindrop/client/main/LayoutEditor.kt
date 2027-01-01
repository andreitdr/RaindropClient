package com.raindrop.client.main

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.round
import com.raindrop.client.R
import com.raindrop.client.core.AppModel
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.DraftButton
import uniffi.raindrop_app.DraftPane
import uniffi.raindrop_app.DraftSlot
import uniffi.raindrop_app.HomeContent
import uniffi.raindrop_app.LayoutDraft
import uniffi.raindrop_app.LayoutDrop
import uniffi.raindrop_app.LayoutGrip
import uniffi.raindrop_app.LayoutRules
import uniffi.raindrop_app.PageButtonStyle
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.PageRow
import uniffi.raindrop_app.PaneKind
import uniffi.raindrop_app.buttonRoom

/** What is under the finger: its name to the core, and how it looks meanwhile. */
private class Carried(val drag: String, val icon: Int, val label: String)

/** Somewhere to put something down, and what that is where the finger is within it. */
private class Place(private val here: LayoutCoordinates, val onto: (Offset, Rect) -> LayoutDrop) {
    val bounds get() = if (here.isAttached) here.boundsInRoot() else Rect.Zero
}

/** What is dragged over the editor. The core knows what may go where. */
private class Dragging {
    var rules by mutableStateOf<LayoutRules?>(null)
    var carried by mutableStateOf<Carried?>(null)
    var at by mutableStateOf(Offset.Zero)
    val places = mutableStateMapOf<Any, Place>()

    /** What there is where the finger is, the smallest first. */
    private fun under() = places.values.map { it to it.bounds }.filter { (_, bounds) -> at in bounds }
        .sortedBy { (_, bounds) -> bounds.width * bounds.height }.map { (place, bounds) -> place.onto(at, bounds) }

    /** Where it would go now: the smallest place that takes it. */
    val over: LayoutDrop?
        get() = carried?.let { carried ->
            under().firstOrNull { rules?.takes(carried.drag, it) == true }
        }

    /** The same if it is there, to say why not where it may not go. */
    val overTray get() = carried?.drag?.takeIf { LayoutDrop.Tray in under() }
}

/** Over the main view as it would be: handles on its panes, and under it every button there is. */
@Composable
fun LayoutEditor(screen: ScreenModel, app: AppModel, close: () -> Unit) {
    val row = screen.page.sections.firstOrNull()?.rows?.firstOrNull() as? PageRow.Layout ?: return
    val dragging = remember { Dragging() }
    dragging.rules = row.rules
    var origin by remember { mutableStateOf(Offset.Zero) }
    val drop: (String, LayoutDrop) -> Unit = screen.screen::dropOnto
    Box(Modifier.fillMaxSize().background(LocalColors.current.rail).onGloballyPositioned { origin = it.positionInRoot() }) {
        Column(Modifier.safeDrawingPadding()) {
            Head(screen, close)
            HorizontalDivider()
            Panes(screen, app, row.draft, dragging, drop, Modifier.weight(1f))
            Tray(screen, row.draft, row.rules, dragging, drop)
        }
        dragging.carried?.let { carried ->
            // Above the finger, where it is seen.
            val lift = Modifier.offset { (dragging.at - origin).round() - IntOffset(24.dp.roundToPx(), 48.dp.roundToPx()) }
            Pill(carried.icon, carried.label, lift.shadow(6.dp, CircleShape))
        }
    }
}

@Composable
private fun Head(screen: ScreenModel, close: () -> Unit) = Row(
    Modifier.fillMaxWidth().height(52.dp).padding(horizontal = Gap.s),
    Arrangement.spacedBy(Gap.s),
    Alignment.CenterVertically,
) {
    SymbolButton(PageIcon.CLOSE.symbol, stringResource(R.string.cancel), press = close)
    val style = MaterialTheme.typography.titleLarge.place
    val title = Modifier.weight(1f).semantics { heading() }
    Text(screen.page.title, title, overflow = TextOverflow.Ellipsis, maxLines = 1, style = style)
    // What most people came for is at the end.
    for (button in screen.page.actions.sortedBy { it.style == PageButtonStyle.MAIN }) {
        PageButtonView(button, false) { screen.press(button.id) }
    }
}

@Composable
private fun Panes(
    screen: ScreenModel,
    app: AppModel,
    draft: LayoutDraft,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
    modifier: Modifier,
) = BoxWithConstraints(modifier.fillMaxWidth().clipToBounds()) {
    // Smaller than they will be where that is needed for all of them to be in sight.
    val others = draft.panes.sumOf { it.width?.toDouble() ?: 0.0 }.toFloat()
    val scale = ((maxWidth.value - 240f) / maxOf(1f, others)).coerceIn(0f, 1f)
    Row(Modifier.fillMaxSize()) {
        for (pane in draft.panes) key(pane.id) {
            val wide = pane.width?.let { Modifier.width((it * scale).dp) } ?: Modifier.weight(1f)
            PaneCover(screen, pane, dragging, drop, scale, wide.fillMaxHeight()) {
                when (val content = app.home.value.content) {
                    is HomeContent.Server -> PaneContent(pane.kind, app, app.model(content.view))
                    else -> if (pane.kind == PaneKind.SERVERS) ServerRail(app, Modifier.fillMaxWidth())
                }
            }
        }
    }
}

@Composable
private fun Tray(
    screen: ScreenModel,
    draft: LayoutDraft,
    rules: LayoutRules,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val over = dragging.overTray
    val hint = rules.hint(over)
    val ground = if (over != null && !hint.isRefusal) scheme.primaryContainer else LocalColors.current.raised
    Column(
        Modifier.fillMaxWidth().background(ground).takes(dragging, "tray") { LayoutDrop.Tray }
            .padding(horizontal = Gap.l, vertical = Gap.m),
        Arrangement.spacedBy(10.dp),
    ) {
        val ink = if (hint.isRefusal) scheme.error else scheme.onSurfaceVariant
        Text(hint.text, color = ink, style = MaterialTheme.typography.bodySmall)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(Gap.s), verticalArrangement = Arrangement.spacedBy(Gap.s)) {
            for (button in draft.hidden) PageButtonView(button, false) { screen.press(button.id) }
            for (button in draft.buttons) key(button.drag) {
                Pill(button.icon.symbol, button.label, Modifier.carries(dragging, button.carried, drop))
            }
        }
    }
}

private val DraftButton.carried get() = Carried(drag, icon.symbol, label)

/** A pane that nothing in can be used, and all of can be moved. */
@Composable
private fun PaneCover(
    screen: ScreenModel,
    pane: DraftPane,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
    scale: Float,
    modifier: Modifier,
    content: @Composable () -> Unit,
) {
    val accent = MaterialTheme.colorScheme.primary
    var width by remember { mutableFloatStateOf(0f) }
    val over = dragging.over?.takeIf { it == LayoutDrop.Before(pane.id) || it == LayoutDrop.After(pane.id) }
    val isPane = dragging.carried?.drag?.startsWith("pane ") == true
    Box(modifier) {
        Box(Modifier.clearAndSetSemantics {}) { content() }
        // Over all of it, so that nothing under it hears of a finger.
        Box(
            Modifier.fillMaxSize()
                .background(accent.copy(alpha = if (over == null) 0.04f else 0.18f))
                .border(1.5.dp, accent.copy(alpha = 0.45f))
                .onGloballyPositioned { width = it.boundsInRoot().width }
                .pointerInput(Unit) {
                    awaitPointerEventScope { while (true) awaitPointerEvent().changes.forEach { it.consume() } }
                }
                .takes(dragging, pane.id) { at, bounds ->
                    if (at.x > bounds.center.x) LayoutDrop.After(pane.id) else LayoutDrop.Before(pane.id)
                },
        )
        if (over != null && isPane) {
            val edge = if (over is LayoutDrop.After) Alignment.CenterEnd else Alignment.CenterStart
            Box(Modifier.align(edge).fillMaxHeight().width(4.dp).background(accent))
        }
        Column(Modifier.align(Alignment.Center), Arrangement.spacedBy(Gap.s), Alignment.CenterHorizontally) {
            Handle(screen, pane, dragging, drop, pane.width?.let { it * scale >= 150 } ?: true)
            // A pane goes beside this one, and a button into its toolbar.
            if (over != null && !isPane) {
                val ground = Modifier.background(accent, CircleShape).padding(horizontal = 10.dp, vertical = 6.dp)
                val ink = MaterialTheme.colorScheme.onPrimary
                Text(stringResource(R.string.add_to_toolbar), ground, ink, style = MaterialTheme.typography.labelMedium)
            }
        }
        pane.grip?.let { Grip(screen, pane, it, scale, Modifier.align(it.side)) }
        pane.slot?.let { slot ->
            val place = Modifier.align(pane.kind.toolbar)
            if (pane.kind == PaneKind.CHANNELS) PersonToolbar(slot, pane.crowded, scale, dragging, drop, place)
            else Toolbar(slot, pane.kind, dragging, drop, place)
        }
    }
}

private val LayoutGrip.side get() = if (this == LayoutGrip.RIGHT) Alignment.CenterEnd else Alignment.CenterStart

private val PaneKind.toolbar
    get() = when (this) {
        PaneKind.SERVERS -> Alignment.BottomCenter
        PaneKind.CONTENT -> Alignment.TopEnd
        PaneKind.CHANNELS, PaneKind.MEMBERS -> Alignment.BottomEnd
    }

@Composable
private fun Handle(
    screen: ScreenModel,
    pane: DraftPane,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
    hasLabel: Boolean,
) {
    val scheme = MaterialTheme.colorScheme
    val said = stringResource(R.string.drag_to_move, pane.label)
    val carried = Carried(pane.drag, R.drawable.symbol_drag, pane.label)
    Row(
        Modifier.background(scheme.primaryContainer, CircleShape).carries(dragging, carried, drop)
            .semantics { contentDescription = said }.height(40.dp).padding(horizontal = 10.dp),
        Arrangement.spacedBy(Gap.xs),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(R.drawable.symbol_drag), null, Modifier.size(18.dp), scheme.onPrimaryContainer)
        if (hasLabel) {
            val style = MaterialTheme.typography.titleSmall
            Text(pane.label, color = scheme.onPrimaryContainer, maxLines = 1, style = style)
        }
        pane.hide?.let { hide ->
            val symbol = hide.icon?.symbol ?: R.drawable.symbol_unknown
            SymbolButton(symbol, hide.label, Modifier.size(36.dp), tint = scheme.onPrimaryContainer, size = 18.dp) {
                screen.press(hide.id)
            }
        }
    }
}

@Composable
private fun Grip(screen: ScreenModel, pane: DraftPane, grip: LayoutGrip, scale: Float, modifier: Modifier) {
    val wide by rememberUpdatedState(pane.width ?: 0f)
    val small by rememberUpdatedState(scale)
    val way = if (grip == LayoutGrip.RIGHT) 1 else -1
    val drags = Modifier.pointerInput(pane.resize) {
        // From where it began, so that going past the end and back ends where the finger is.
        var from = 0f
        var moved = 0f
        detectHorizontalDragGestures(onDragStart = {
            from = wide
            moved = 0f
        }) { change, amount ->
            change.consume()
            moved += amount.toDp().value
            screen.screen.slide(pane.resize, (from + moved * way / small).toDouble())
        }
    }
    Box(modifier.fillMaxHeight().width(24.dp).then(drags), Alignment.Center) {
        val scheme = MaterialTheme.colorScheme
        val ink = if (pane.crowded == null) scheme.primary else scheme.error
        Box(Modifier.size(4.dp, 48.dp).background(ink, CircleShape))
    }
}

/**
 * The person's: across the whole pane, with its buttons in the middle as they will be. They come closer together where there
 * is not room for all, and why that cannot be saved is above the person's name, which stays in sight.
 */
@Composable
private fun PersonToolbar(
    slot: DraftSlot,
    crowded: String?,
    scale: Float,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
    modifier: Modifier,
) = Column(modifier.fillMaxWidth().padding(Gap.xs), Arrangement.spacedBy(48.dp)) {
    val scheme = MaterialTheme.colorScheme
    val raised = LocalColors.current.raised
    crowded?.let {
        val ground = Modifier.background(raised, Corner.control).background(scheme.errorContainer, Corner.control)
        Text(it, ground.fillMaxWidth().padding(Gap.s), style = MaterialTheme.typography.bodySmall)
    }
    val edge = if (crowded == null) Modifier.border(1.dp, scheme.primary.copy(alpha = 0.5f), Corner.control)
    else Modifier.border(2.dp, scheme.error, Corner.control)
    Box(Modifier.fillMaxWidth().background(raised, Corner.control).then(edge).padding(3.dp)) {
        // All of it is the end, except where a button is.
        SlotPlace(dragging, slot.id, slot.buttons.size, false, Modifier.matchParentSize(), isEnd = true) {}
        Row(Modifier.fillMaxWidth().height(42.dp), Arrangement.Center, Alignment.CenterVertically) {
            if (slot.buttons.isEmpty()) {
                Icon(painterResource(PageIcon.ADD.symbol), null, Modifier.size(18.dp), scheme.primary)
            }
            slot.buttons.forEachIndexed { index, button ->
                key(button.drag) {
                    val room = Modifier.weight(1f, fill = false).widthIn(max = (buttonRoom() * scale).dp)
                    SlotPlace(dragging, slot.id, index, false, room) { Chip(button, dragging, drop) }
                }
            }
        }
    }
}

/** A button in a toolbar. It is never smaller, so that it can be picked up. */
@Composable
private fun Chip(button: DraftButton, dragging: Dragging, drop: (String, LayoutDrop) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Box(
        Modifier.padding(vertical = 3.dp).requiredSize(36.dp).background(scheme.primaryContainer, CircleShape)
            .carries(dragging, button.carried, drop),
        Alignment.Center,
    ) {
        Icon(painterResource(button.icon.symbol), button.label, Modifier.size(18.dp), scheme.onPrimaryContainer)
    }
}

/** Over the toolbar that it will be. */
@Composable
private fun Toolbar(
    slot: DraftSlot,
    kind: PaneKind,
    dragging: Dragging,
    drop: (String, LayoutDrop) -> Unit,
    modifier: Modifier,
) {
    val isColumn = kind == PaneKind.SERVERS
    val accent = MaterialTheme.colorScheme.primary
    val inside: @Composable () -> Unit = {
        slot.buttons.forEachIndexed { index, button ->
            key(button.drag) {
                SlotPlace(dragging, slot.id, index, isColumn) {
                    Box(Modifier.padding(horizontal = 3.dp)) { Chip(button, dragging, drop) }
                }
            }
        }
        // The end of it, and all of an empty one, which would not be seen otherwise.
        SlotPlace(dragging, slot.id, slot.buttons.size, isColumn) {
            if (slot.buttons.isEmpty()) {
                Box(Modifier.size(42.dp), Alignment.Center) {
                    Icon(painterResource(PageIcon.ADD.symbol), null, Modifier.size(18.dp), accent)
                }
            } else {
                Box(if (isColumn) Modifier.size(42.dp, 20.dp) else Modifier.size(20.dp, 42.dp))
            }
        }
    }
    val around = modifier.padding(if (kind == PaneKind.CONTENT) Gap.m else Gap.s)
        .background(LocalColors.current.raised, Corner.control)
        .border(1.dp, accent.copy(alpha = 0.5f), Corner.control)
        .padding(3.dp)
    if (isColumn) Column(around) { inside() } else Row(around) { inside() }
}

/** Takes a button at this place in a toolbar. */
@Composable
private fun SlotPlace(
    dragging: Dragging,
    slot: String,
    index: Int,
    isColumn: Boolean,
    modifier: Modifier = Modifier,
    /** Whether what is dropped goes behind all the others, and the line is there. */
    isEnd: Boolean = false,
    content: @Composable () -> Unit,
) {
    val place = LayoutDrop.At(slot, index.toUInt())
    val isOver = dragging.over == place
    Box(modifier.takes(dragging, "$slot $index") { place }, Alignment.Center) {
        content()
        if (isOver) {
            val line = if (isColumn) Modifier.align(Alignment.TopCenter).size(42.dp, 3.dp)
            else Modifier.align(if (isEnd) Alignment.CenterEnd else Alignment.CenterStart).size(3.dp, 42.dp)
            Box(line.background(MaterialTheme.colorScheme.primary))
        }
    }
}

/** A button or a pane as something to drag. */
@Composable
private fun Pill(icon: Int, label: String, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    Row(
        modifier.background(scheme.primaryContainer, CircleShape).height(36.dp).padding(horizontal = Gap.m),
        Arrangement.spacedBy(6.dp),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(icon), null, Modifier.size(18.dp), scheme.onPrimaryContainer)
        Text(label, color = scheme.onPrimaryContainer, maxLines = 1, style = MaterialTheme.typography.labelLarge)
    }
}

/** Something to pick up, and to put down where the core takes it. */
@Composable
private fun Modifier.carries(dragging: Dragging, carried: Carried, drop: (String, LayoutDrop) -> Unit): Modifier {
    var here by remember { mutableStateOf<LayoutCoordinates?>(null) }
    val now by rememberUpdatedState(carried)
    val put by rememberUpdatedState(drop)
    return onGloballyPositioned { here = it }.pointerInput(carried.drag) {
        detectDragGestures(
            onDragStart = { at ->
                dragging.at = here?.localToRoot(at) ?: at
                dragging.carried = now
            },
            onDragEnd = {
                dragging.over?.let { put(now.drag, it) }
                dragging.carried = null
            },
            onDragCancel = { dragging.carried = null },
        ) { change, _ ->
            change.consume()
            // Not the sum of its steps, as the first of them is already in where it began.
            here?.let { dragging.at = it.localToRoot(change.position) }
        }
    }
}

@Composable
private fun Modifier.takes(dragging: Dragging, name: String, onto: () -> LayoutDrop) = takes(dragging, name) { _, _ -> onto() }

/** Takes what the core lets it, for as long as it is there. */
@Composable
private fun Modifier.takes(dragging: Dragging, name: String, onto: (Offset, Rect) -> LayoutDrop): Modifier {
    DisposableEffect(name) { onDispose { dragging.places.remove(name) } }
    return onGloballyPositioned { dragging.places[name] = Place(it, onto) }
}
