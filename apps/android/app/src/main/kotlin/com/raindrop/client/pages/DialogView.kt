package com.raindrop.client.pages

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.BarsOverDialog
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.SymbolButton
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.FieldKind
import uniffi.raindrop_app.Look
import uniffi.raindrop_app.PageIcon
import uniffi.raindrop_app.PageRow

/** A page over what is there. */
@Composable
fun DialogView(screen: ScreenModel, close: () -> Unit) {
    if (screen.page.look == Look.PANEL) PanelView(screen, close) else SmallDialog(screen, close)
}

/** What it is about, its rows, and its buttons at the foot. */
@Composable
private fun SmallDialog(screen: ScreenModel, close: () -> Unit) {
    val page = screen.page
    val canLeave = !page.stays && !page.busy
    AlertDialog(
        onDismissRequest = close,
        // Between the status bar and the keyboard, however long it is.
        modifier = Modifier.safeDrawingPadding().padding(vertical = Gap.l),
        confirmButton = {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(Gap.s, Alignment.End)) {
                // What most people came for is at the end.
                for (action in page.actions.reversed()) {
                    PageButtonView(action, page.busy) { screen.press(action.id) }
                }
            }
        },
        // One about a person begins with them.
        title = page.title.ifEmpty { null }?.let { { Text(it, style = MaterialTheme.typography.titleLarge) } },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(Gap.l)) {
                PageRows(screen)
                page.error?.let { ErrorText(it) }
            }
        },
        shape = Corner.sheet,
        textContentColor = MaterialTheme.colorScheme.onSurface,
        properties = DialogProperties(
            dismissOnBackPress = canLeave,
            dismissOnClickOutside = canLeave,
            decorFitsSystemWindows = false,
        ),
    )
}

/** A tall list. What there is to write or choose stays above it. The whole of a narrow window. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PanelView(screen: ScreenModel, close: () -> Unit) {
    val page = screen.page
    val rows = page.sections.flatMap { it.rows }
    val search = rows.filterIsInstance<PageRow.Field>().firstOrNull { it.field.kind == FieldKind.SEARCH }
    val choice = rows.filterIsInstance<PageRow.Choice>().firstOrNull()
    val properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    Dialog(close, properties) {
        BoxWithConstraints(Modifier.fillMaxSize(), Alignment.TopCenter) {
            val isWhole = maxWidth < 680.dp
            if (isWhole) BarsOverDialog()
            Surface(
                if (isWhole) Modifier.fillMaxSize() else Modifier.safeDrawingPadding().padding(Gap.xl).size(600.dp, 640.dp),
                if (isWhole) RectangleShape else Corner.sheet,
                MaterialTheme.colorScheme.surfaceContainerHigh,
            ) {
                Column(if (isWhole) Modifier.safeDrawingPadding() else Modifier) {
                    Row(Modifier.padding(start = Gap.xs, end = Gap.xs), verticalAlignment = Alignment.CenterVertically) {
                        if (search != null) {
                            Box(Modifier.weight(1f)) { PageFieldView(search.field, screen) }
                        } else {
                            val style = MaterialTheme.typography.titleLarge
                            Text(page.title, Modifier.weight(1f).padding(Gap.m).semantics { heading() }, maxLines = 1, style = style)
                        }
                        for (action in page.actions) {
                            SymbolButton(PageIcon.CLOSE.symbol, action.label) { screen.press(action.id) }
                        }
                    }
                    if (choice != null) {
                        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = Gap.l, vertical = Gap.s)) {
                            choice.options.forEachIndexed { place, option ->
                                SegmentedButton(
                                    option.id == choice.chosen,
                                    { screen.screen.choose(choice.id, option.id) },
                                    SegmentedButtonDefaults.itemShape(place, choice.options.size),
                                    icon = {},
                                ) { Text(option.label, overflow = TextOverflow.Ellipsis, maxLines = 1) }
                            }
                        }
                    }
                    HorizontalDivider()
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(Gap.l), Arrangement.spacedBy(Gap.l)) {
                        rows.filter { it != search && it != choice }.EachKeyed { _, row -> PageRowView(row, screen) }
                    }
                }
            }
        }
    }
}
