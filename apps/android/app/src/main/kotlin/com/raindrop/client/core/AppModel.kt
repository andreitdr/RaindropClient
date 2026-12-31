package com.raindrop.client.core

import android.content.Context
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.raindrop.client.calls.AndroidCalls
import com.raindrop.client.calls.CallService
import uniffi.raindrop_app.ChatView
import uniffi.raindrop_app.Client
import uniffi.raindrop_app.Page
import uniffi.raindrop_app.PageButtonStyle
import uniffi.raindrop_app.PageField
import uniffi.raindrop_app.PageRow
import uniffi.raindrop_app.Screen
import uniffi.raindrop_app.ServerView
import uniffi.raindrop_app.VoiceView

/** What the window shows, as Compose follows it. Everything in it comes from the core. */
class AppModel(context: Context) {
    val platform = AndroidPlatform(context)
    val client = Client.start(platform, AndroidCalls(context, platform), platform.host)
    private val window = Watched(client::window, client::subscribe)
    val home = Watched(client::home, client::subscribeHome)
    val bars = Watched(client::bars, client::subscribeBars)

    /** What there is to know of the app while it is not on the screen. */
    val outside = Watched(client::outside, client::subscribeOutside, CallService::refresh)
    private val speaking = Watched(client::speaking, client::subscribeSpeaking)
    private val models = mutableMapOf<ULong, ScreenModel>()

    /** The person has put these away, and the core has not heard of it yet. */
    private var closing by mutableStateOf(emptySet<ULong>())

    val stage get() = window.value.stage
    val notice get() = window.value.notice
    val paint get() = window.value.paint
    val viewer get() = window.value.viewer
    val fullShare get() = window.value.fullShare
    val pages get() = open(window.value.pages)
    val dialogs get() = open(window.value.dialogs)

    /** The same model for as long as a screen is open, whatever it is read from. */
    fun model(screen: Screen): ScreenModel = screen.id().let { id -> models.getOrPut(id) { ScreenModel(screen, id) } }

    /** Whether they are heard in the call right now. */
    fun speaks(member: String) = member in speaking.value.members

    private val pictures = LruCache<String, ImageBitmap>(200)

    /** A member's picture. Another one has another name. */
    fun picture(id: String): ImageBitmap? = pictures.get(id)
        ?: client.picture(id)?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap()
            ?.also { pictures.put(id, it) }

    private var server: ServerModel? = null

    /** The same model for as long as the server is open. */
    fun model(view: ServerView): ServerModel {
        val id = view.id()
        server?.let { if (it.id == id) return it }
        server?.end()
        return ServerModel(view, id).also { server = it }
    }

    fun close(screen: ScreenModel) {
        // One that stays may still ask whether to go.
        if (!screen.page.stays) closing += screen.id
        screen.screen.putAway()
    }

    private fun open(screens: List<Screen>) = screens.map(::model).filter { it.id !in closing }
}

/** The server that is open. */
class ServerModel(val view: ServerView, val id: ULong) {
    val sidebar = Watched(view::sidebar, view::subscribeSidebar)
    val main = Watched(view::main, view::subscribeMain)
    val members = Watched(view::members, view::subscribeMembers)
    private var chat: ChatModel? = null

    /** The same model for as long as the conversation is open. */
    fun model(view: ChatView): ChatModel {
        val id = view.id()
        chat?.let { if (it.id == id) return it }
        chat?.end()
        return ChatModel(view, id).also { chat = it }
    }

    private var voice: VoiceModel? = null

    /** The same model for as long as the voice channel is open. */
    fun model(view: VoiceView): VoiceModel {
        val id = view.id()
        voice?.let { if (it.id == id) return it }
        voice?.state?.end()
        return VoiceModel(view, id).also { voice = it }
    }

    fun end() {
        sidebar.end()
        main.end()
        members.end()
        chat?.end()
        voice?.state?.end()
    }
}

/** The voice channel that is open. */
class VoiceModel(val view: VoiceView, val id: ULong) {
    val state = Watched(view::state, view::subscribe)

    fun press(id: String) = view.press(id)
}

/** The conversation that is open. */
class ChatModel(val chat: ChatView, val id: ULong) {
    val files = chat.files()
    val state = Watched(chat::state, chat::subscribeState)
    val rows = Watched(chat::rows, chat::subscribeRows)
    val composer = Watched(chat::composer, chat::subscribeComposer)
    val focus = Watched(chat::focus, chat::subscribeFocus)

    fun end() {
        state.end()
        rows.end()
        composer.end()
        focus.end()
    }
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
    get() = sections.flatMap { it.rows }.mapNotNull {
        when (it) {
            is PageRow.Field -> it.field
            is PageRow.Color -> it.field
            else -> null
        }
    }

/** Whether there is something to look at first, which the keyboard would hide. */
val Page.isToLookAt: Boolean
    get() = sections.any { section -> section.rows.any { it is PageRow.Code || it is PageRow.Theme } }

val Page.texts: List<String>
    get() = sections.flatMap { it.rows }.filterIsInstance<PageRow.Text>().map { it.text }
