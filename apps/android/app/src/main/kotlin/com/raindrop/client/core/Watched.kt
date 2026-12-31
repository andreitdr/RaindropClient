package com.raindrop.client.core

import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.neverEqualPolicy
import androidx.compose.runtime.setValue
import uniffi.raindrop_app.Listener
import uniffi.raindrop_app.Subscription

private val drawing = Handler(Looper.getMainLooper())

/**
 * Something the core changes by itself. It is read again each time the core says that it is another one. To be made on
 * the thread that draws, where [changed] is called as well.
 */
class Watched<T>(read: () -> T, subscribe: (Listener) -> Subscription, changed: () -> Unit = {}) {
    // Before it is read for the first time, so that nothing is missed in between.
    private val subscription = subscribe(object : Listener {
        override fun changed() {
            val now = read()
            // This is often made while the window is being drawn. What another thread changes until that is done is lost.
            drawing.post {
                value = now
                changed()
            }
        }
    })

    var value by mutableStateOf(read(), neverEqualPolicy())
        private set

    fun end() = subscription.destroy()
}
