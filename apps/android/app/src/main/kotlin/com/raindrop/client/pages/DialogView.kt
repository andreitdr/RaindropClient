package com.raindrop.client.pages

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.DialogProperties
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap

/** A page over what is there: what it is about, its rows, and its buttons at the foot. */
@Composable
fun DialogView(screen: ScreenModel, close: () -> Unit) {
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
        title = { Text(page.title, style = MaterialTheme.typography.titleLarge) },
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
