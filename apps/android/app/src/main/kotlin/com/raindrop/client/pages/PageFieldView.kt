package com.raindrop.client.pages

import android.net.Uri
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.KeyboardActionHandler
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SecureTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TextFieldLabelScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.core.fields
import com.raindrop.client.core.isToLookAt
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.FieldKind
import uniffi.raindrop_app.PageField
import uniffi.raindrop_app.PageIcon

/** Something to type into. What is typed stays here, and the core hears of every letter. */
@Composable
fun PageFieldView(field: PageField, screen: ScreenModel) {
    val state = rememberTextFieldState(field.value)
    LaunchedEffect(field.version) {
        if (state.text != field.value) state.setTextAndPlaceCursorAtEnd(field.value)
    }
    val fields = screen.page.fields
    val isToLookAt = screen.page.isToLookAt
    val focus = remember { FocusRequester() }
    // Whoever opens a page to type can begin at once.
    var isNew by rememberSaveable { mutableStateOf(true) }
    LaunchedEffect(Unit) {
        if (isNew && !isToLookAt && fields.first().id == field.id) focus.requestFocus()
        isNew = false
    }

    val interactions = remember { MutableInteractionSource() }
    val isFocused by interactions.collectIsFocusedAsState()
    val scheme = MaterialTheme.colorScheme
    val problem = field.problem
    val ring = when {
        problem != null -> scheme.error
        isFocused -> scheme.primary
        else -> Color.Transparent
    }
    val below = problem ?: field.detail
    val isLast = fields.last().id == field.id
    val modifier = Modifier.fillMaxWidth().focusRequester(focus)
    // At once, so that the keyboard's last key finds what was typed right before it.
    val tell = InputTransformation { screen.screen.write(field.id, asCharSequence().toString()) }
    val label: @Composable TextFieldLabelScope.() -> Unit = { Text(field.label) }
    val goOn = KeyboardActionHandler { usual -> if (isLast) screen.pressMain() else usual() }
    val keyboard = field.kind.keyboard(isLast)
    Column {
        val ringed = Modifier.border(if (isFocused) 2.dp else 1.dp, ring, Corner.control)
        if (field.kind == FieldKind.SEARCH) {
            // The head of what is below it, so without a ring of its own.
            TextField(
                state,
                modifier,
                placeholder = field.example?.let { { Text(it) } },
                leadingIcon = { Icon(painterResource(PageIcon.SEARCH.symbol), null) },
                inputTransformation = tell,
                keyboardOptions = keyboard,
                lineLimits = TextFieldLineLimits.SingleLine,
                interactionSource = interactions,
                colors = fieldColors(Color.Transparent),
            )
        } else if (field.kind == FieldKind.SECRET) {
            SecureTextField(
                state,
                modifier.then(ringed),
                enabled = !screen.page.busy,
                label = label,
                isError = problem != null,
                inputTransformation = tell,
                keyboardOptions = keyboard,
                onKeyboardAction = goOn,
                interactionSource = interactions,
                shape = Corner.control,
                colors = fieldColors(),
            )
        } else {
            val isLong = field.kind == FieldKind.LINES || field.kind == FieldKind.PARAGRAPH
            TextField(
                state,
                modifier.then(ringed),
                enabled = !screen.page.busy,
                label = label,
                placeholder = field.example?.let { { Text(it) } },
                isError = problem != null,
                inputTransformation = tell,
                keyboardOptions = keyboard,
                onKeyboardAction = goOn.takeUnless { isLong },
                lineLimits = if (isLong) TextFieldLineLimits.MultiLine(3, 8) else TextFieldLineLimits.SingleLine,
                interactionSource = interactions,
                shape = Corner.control,
                colors = fieldColors(),
            )
        }
        // Outside the field, so that its ring goes around what is typed and nothing else.
        if (below != null) {
            Text(
                below,
                Modifier.padding(start = Gap.l, top = Gap.xs, end = Gap.l),
                if (problem != null) scheme.error else scheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall,
            )
        }
    }
}

@Composable
private fun fieldColors(ground: Color = MaterialTheme.colorScheme.surfaceContainerHighest) = TextFieldDefaults.colors(
    focusedContainerColor = ground,
    unfocusedContainerColor = ground,
    focusedIndicatorColor = Color.Transparent,
    unfocusedIndicatorColor = Color.Transparent,
    disabledIndicatorColor = Color.Transparent,
    errorIndicatorColor = Color.Transparent,
)

private fun FieldKind.keyboard(isLast: Boolean): KeyboardOptions {
    val action = when {
        this == FieldKind.LINES || this == FieldKind.PARAGRAPH -> ImeAction.Default
        this == FieldKind.SEARCH -> ImeAction.Search
        isLast -> ImeAction.Go
        else -> ImeAction.Next
    }
    return KeyboardOptions(
        capitalization = when (this) {
            FieldKind.PLAIN, FieldKind.PARAGRAPH -> KeyboardCapitalization.Sentences
            FieldKind.CAPITALS -> KeyboardCapitalization.Characters
            else -> KeyboardCapitalization.None
        },
        autoCorrectEnabled = this == FieldKind.PLAIN || this == FieldKind.PARAGRAPH,
        keyboardType = when (this) {
            FieldKind.ADDRESS -> KeyboardType.Uri
            FieldKind.NUMBER -> KeyboardType.Number
            FieldKind.SECRET -> KeyboardType.Password
            else -> KeyboardType.Text
        },
        imeAction = action,
    )
}
