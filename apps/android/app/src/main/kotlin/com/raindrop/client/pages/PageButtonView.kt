package com.raindrop.client.pages

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.PageButton
import uniffi.raindrop_app.PageButtonStyle

/** [isBusy] is whether what the page's main button does is under way. */
@Composable
fun PageButtonView(button: PageButton, isBusy: Boolean, modifier: Modifier = Modifier, press: () -> Unit) {
    val content: @Composable RowScope.() -> Unit = {
        val isWorking = isBusy && button.style == PageButtonStyle.MAIN
        if (isWorking) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
        } else {
            button.icon?.let { Icon(painterResource(it.symbol), null, Modifier.size(18.dp)) }
        }
        if (isWorking || button.icon != null) Spacer(Modifier.width(Gap.s))
        Text(button.label)
    }
    val isEnabled = button.enabled && !isBusy
    val scheme = MaterialTheme.colorScheme
    when (button.style) {
        PageButtonStyle.MAIN -> Button(press, modifier, isEnabled, Corner.control, content = content)
        PageButtonStyle.DANGER -> {
            val colors = ButtonDefaults.buttonColors(scheme.error, scheme.onError)
            Button(press, modifier, isEnabled, Corner.control, colors, content = content)
        }
        PageButtonStyle.OUTLINED -> {
            val colors = ButtonDefaults.outlinedButtonColors(contentColor = scheme.onSurface)
            OutlinedButton(press, modifier, isEnabled, Corner.control, colors, content = content)
        }
        PageButtonStyle.QUIET -> TextButton(press, modifier, isEnabled, Corner.control, content = content)
        PageButtonStyle.QUIET_DANGER -> {
            val colors = ButtonDefaults.textButtonColors(contentColor = scheme.error)
            TextButton(press, modifier, isEnabled, Corner.control, colors, content = content)
        }
    }
}
