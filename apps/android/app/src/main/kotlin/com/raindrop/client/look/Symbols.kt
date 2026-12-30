package com.raindrop.client.look

import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.painterResource
import com.raindrop.client.R
import uniffi.raindrop_app.MenuItem
import uniffi.raindrop_app.PageIcon

/** Its drawing in `assets/symbols`. */
val PageIcon.symbol: Int
    get() = when (this) {
        PageIcon.ACCOUNT -> R.drawable.symbol_account
        PageIcon.ADD -> R.drawable.symbol_add
        PageIcon.BACK -> R.drawable.symbol_back
        PageIcon.CAMERA -> R.drawable.symbol_camera
        PageIcon.CHECK -> R.drawable.symbol_check
        PageIcon.CODE -> R.drawable.symbol_code
        PageIcon.COMPUTER -> R.drawable.symbol_computer
        PageIcon.COPY -> R.drawable.symbol_copy
        PageIcon.DEVICES -> R.drawable.symbol_devices
        PageIcon.ERROR -> R.drawable.symbol_error
        PageIcon.KEY -> R.drawable.symbol_key
        PageIcon.KEY_OFF -> R.drawable.symbol_key_off
        PageIcon.LAYOUT -> R.drawable.symbol_layout
        PageIcon.LEAVE -> R.drawable.symbol_leave
        PageIcon.LOCK -> R.drawable.symbol_lock
        PageIcon.MARK_READ -> R.drawable.symbol_mark_read
        PageIcon.MUTE -> R.drawable.symbol_mute
        PageIcon.PAIR -> R.drawable.symbol_pair
        PageIcon.PALETTE -> R.drawable.symbol_palette
        PageIcon.PHONE -> R.drawable.symbol_phone
        PageIcon.REMOVE -> R.drawable.symbol_remove
        PageIcon.SAVE -> R.drawable.symbol_save
        PageIcon.SCAN -> R.drawable.symbol_scan
        PageIcon.SERVER -> R.drawable.symbol_server
        PageIcon.SETTINGS -> R.drawable.symbol_settings
        PageIcon.SHIELD -> R.drawable.symbol_shield
        PageIcon.SPEECH -> R.drawable.symbol_speech
        PageIcon.UNLOCKED -> R.drawable.symbol_unlocked
        PageIcon.UNMUTE -> R.drawable.symbol_unmute
        PageIcon.VOICE -> R.drawable.symbol_voice
        PageIcon.WARNING -> R.drawable.symbol_warning
    }

/** A menu of the core's, where it is placed in the layout. */
@Composable
fun ItemsMenu(items: List<MenuItem>, isOpen: Boolean, close: () -> Unit, pick: (String) -> Unit) {
    DropdownMenu(isOpen && items.isNotEmpty(), close) {
        for (item in items) {
            if (item.apart) HorizontalDivider()
            val color = if (item.danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
            DropdownMenuItem(
                text = { Text(item.label) },
                onClick = {
                    close()
                    pick(item.id)
                },
                leadingIcon = { Icon(painterResource(item.icon.symbol), null) },
                enabled = item.enabled,
                colors = MenuDefaults.itemColors(textColor = color, leadingIconColor = color),
            )
        }
    }
}
