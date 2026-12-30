package com.raindrop.client.core

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import uniffi.raindrop_app.Client
import uniffi.raindrop_app.Page
import uniffi.raindrop_app.PageButtonStyle
import uniffi.raindrop_app.PageField
import uniffi.raindrop_app.PageRow
import uniffi.raindrop_app.Screen

/** What the window shows, as Compose follows it. Everything in it comes from the core. */
class AppModel(context: Context) {
    val platform = AndroidPlatform(context)
    val client = Client.start(platform, platform.host)
    private val window = Watched(client::window, client::subscribe)
    val home = Watched(client::home, client::subscribeHome)
    private val models = mutableMapOf<ULong, ScreenModel>()

    /** The person has put these away, and the core has not heard of it yet. */
    private var closing by mutableStateOf(emptySet<ULong>())

    val stage get() = window.value.stage
    val notice get() = window.value.notice
    val paint get() = window.value.paint
    val pages get() = open(window.value.pages)
    val dialogs get() = open(window.value.dialogs)

    /** The same model for as long as a screen is open, whatever it is read from. */
    fun model(screen: Screen): ScreenModel = screen.id().let { id -> models.getOrPut(id) { ScreenModel(screen, id) } }

    fun close(screen: ScreenModel) {
        if (screen.page.stays) return
        closing += screen.id
        screen.screen.putAway()
    }

    private fun open(screens: List<Screen>) = screens.map(::model).filter { it.id !in closing }
}

/** One open page or dialog. */
class ScreenModel(val screen: Screen, val id: ULong) {
    private val watched = Watched(screen::page, screen::subscribe)

    val page: Page get() = watched.value

    fun press(id: String) = screen.press(id)

    /** What the keyboard's last key does. */
    fun pressMain() {
        page.actions.firstOrNull { it.style == PageButtonStyle.MAIN }?.let { press(it.id) }
    }
}

val Page.fields: List<PageField>
    get() = sections.flatMap { it.rows }.filterIsInstance<PageRow.Field>().map { it.field }

/** Whether there is a code to look at first, which the keyboard would hide. */
val Page.showsCode: Boolean
    get() = sections.any { section -> section.rows.any { it is PageRow.Code } }

val Page.texts: List<String>
    get() = sections.flatMap { it.rows }.filterIsInstance<PageRow.Text>().map { it.text }
