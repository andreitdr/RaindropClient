package com.raindrop.client.look

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.onClick
import com.raindrop.client.R
import uniffi.raindrop_app.MenuItem
import uniffi.raindrop_app.PageIcon

/** Its drawing in `assets/symbols`. */
val PageIcon.symbol: Int
    get() = when (this) {
        PageIcon.ACCOUNT -> R.drawable.symbol_account
        PageIcon.ADD -> R.drawable.symbol_add
        PageIcon.ADD_MEMBER -> R.drawable.symbol_add_member
        PageIcon.ARCHIVE -> R.drawable.symbol_archive
        PageIcon.ATTACH -> R.drawable.symbol_attach
        PageIcon.BACK -> R.drawable.symbol_back
        PageIcon.BLOCK -> R.drawable.symbol_block
        PageIcon.BLUR -> R.drawable.symbol_blur
        PageIcon.CALL -> R.drawable.symbol_call
        PageIcon.CAMERA -> R.drawable.symbol_camera
        PageIcon.CHANNEL -> R.drawable.symbol_channel
        PageIcon.CHECK -> R.drawable.symbol_check
        PageIcon.CLOSE -> R.drawable.symbol_close
        PageIcon.CLOUD -> R.drawable.symbol_cloud
        PageIcon.CODE -> R.drawable.symbol_code
        PageIcon.COMPUTER -> R.drawable.symbol_computer
        PageIcon.COPY -> R.drawable.symbol_copy
        PageIcon.DARK -> R.drawable.symbol_dark
        PageIcon.DATA_SAVER -> R.drawable.symbol_data_saver
        PageIcon.DELETE -> R.drawable.symbol_delete
        PageIcon.DEVICES -> R.drawable.symbol_devices
        PageIcon.DIRECT -> R.drawable.symbol_direct
        PageIcon.DOCUMENT -> R.drawable.symbol_document
        PageIcon.DONE -> R.drawable.symbol_done
        PageIcon.DOWN -> R.drawable.symbol_down
        PageIcon.EARPIECE -> R.drawable.symbol_earpiece
        PageIcon.EDIT -> R.drawable.symbol_edit
        PageIcon.ERROR -> R.drawable.symbol_error
        PageIcon.FILE -> R.drawable.symbol_file
        PageIcon.FLAG -> R.drawable.symbol_flag
        PageIcon.FOLD -> R.drawable.symbol_fold
        PageIcon.FOLDER -> R.drawable.symbol_folder
        PageIcon.FULL_VIEW -> R.drawable.symbol_full_view
        PageIcon.HANG_UP -> R.drawable.symbol_hang_up
        PageIcon.HEADSET -> R.drawable.symbol_headset
        PageIcon.HEADSET_OFF -> R.drawable.symbol_headset_off
        PageIcon.HIDDEN -> R.drawable.symbol_hidden
        PageIcon.IMAGE -> R.drawable.symbol_image
        PageIcon.INFO -> R.drawable.symbol_info
        PageIcon.KEY -> R.drawable.symbol_key
        PageIcon.KEY_OFF -> R.drawable.symbol_key_off
        PageIcon.LAYOUT -> R.drawable.symbol_layout
        PageIcon.LEAVE -> R.drawable.symbol_leave
        PageIcon.LIGHT -> R.drawable.symbol_light
        PageIcon.LOCK -> R.drawable.symbol_lock
        PageIcon.LOCK_WAITING -> R.drawable.symbol_lock_waiting
        PageIcon.LOST_DEVICE -> R.drawable.symbol_lost_device
        PageIcon.MARK_READ -> R.drawable.symbol_mark_read
        PageIcon.MEMBERS -> R.drawable.symbol_members
        PageIcon.MOVIE -> R.drawable.symbol_movie
        PageIcon.MUTE -> R.drawable.symbol_mute
        PageIcon.NEW_FOLDER -> R.drawable.symbol_new_folder
        PageIcon.NEWEST -> R.drawable.symbol_newest
        PageIcon.OWNER -> R.drawable.symbol_owner
        PageIcon.PAIR -> R.drawable.symbol_pair
        PageIcon.PALETTE -> R.drawable.symbol_palette
        PageIcon.PAUSE -> R.drawable.symbol_pause
        PageIcon.PDF -> R.drawable.symbol_pdf
        PageIcon.PHONE -> R.drawable.symbol_phone
        PageIcon.PIN -> R.drawable.symbol_pin
        PageIcon.PINNED -> R.drawable.symbol_pinned
        PageIcon.PLAY -> R.drawable.symbol_play
        PageIcon.QUALITY -> R.drawable.symbol_quality
        PageIcon.REACT -> R.drawable.symbol_react
        PageIcon.REMOVE -> R.drawable.symbol_remove
        PageIcon.RENEW -> R.drawable.symbol_renew
        PageIcon.REPLY -> R.drawable.symbol_reply
        PageIcon.SAVE -> R.drawable.symbol_save
        PageIcon.SCAN -> R.drawable.symbol_scan
        PageIcon.SEARCH -> R.drawable.symbol_search
        PageIcon.SEND -> R.drawable.symbol_send
        PageIcon.SERVER -> R.drawable.symbol_server
        PageIcon.SETTINGS -> R.drawable.symbol_settings
        PageIcon.SHARE_SCREEN -> R.drawable.symbol_share_screen
        PageIcon.SHIELD -> R.drawable.symbol_shield
        PageIcon.SHOWN -> R.drawable.symbol_shown
        PageIcon.SILENCED -> R.drawable.symbol_silenced
        PageIcon.SLIDES -> R.drawable.symbol_slides
        PageIcon.SOUND -> R.drawable.symbol_sound
        PageIcon.SOUND_OFF -> R.drawable.symbol_sound_off
        PageIcon.SPEAKER -> R.drawable.symbol_speaker
        PageIcon.SPEECH -> R.drawable.symbol_speech
        PageIcon.STOP_SHARING -> R.drawable.symbol_stop_sharing
        PageIcon.TABLE -> R.drawable.symbol_table
        PageIcon.TIMER -> R.drawable.symbol_timer
        PageIcon.TOPIC -> R.drawable.symbol_topic
        PageIcon.TUNE -> R.drawable.symbol_tune
        PageIcon.UNFOLD -> R.drawable.symbol_unfold
        PageIcon.UNKNOWN -> R.drawable.symbol_unknown
        PageIcon.UNLOCKED -> R.drawable.symbol_unlocked
        PageIcon.UNMUTE -> R.drawable.symbol_unmute
        PageIcon.UNTRUSTED -> R.drawable.symbol_untrusted
        PageIcon.UP -> R.drawable.symbol_up
        PageIcon.VIDEO -> R.drawable.symbol_video
        PageIcon.VIDEO_OFF -> R.drawable.symbol_video_off
        PageIcon.VOICE -> R.drawable.symbol_voice
        PageIcon.VOICE_OFF -> R.drawable.symbol_voice_off
        PageIcon.WARNING -> R.drawable.symbol_warning
        PageIcon.WINDOW -> R.drawable.symbol_window
    }

/** A menu of the core's, where it is placed in the layout. */
@Composable
fun ItemsMenu(items: List<MenuItem>, isOpen: Boolean, close: () -> Unit, pick: (String) -> Unit) {
    DropdownMenu(isOpen && items.isNotEmpty(), close) {
        for (item in items) {
            if (item.apart) HorizontalDivider()
            val color = if (item.danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
            DropdownMenuItem(
                text = {
                    Column {
                        Text(item.label)
                        item.detail?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                    }
                },
                onClick = {
                    close()
                    pick(item.id)
                },
                leadingIcon = { Icon(painterResource((if (item.chosen) PageIcon.DONE else item.icon).symbol), null) },
                enabled = item.enabled,
                colors = MenuDefaults.itemColors(textColor = color, leadingIconColor = color),
            )
        }
    }
}
