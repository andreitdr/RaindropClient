package com.raindrop.client.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.neverEqualPolicy
import androidx.compose.runtime.setValue
import uniffi.raindrop_app.Listener
import uniffi.raindrop_app.Subscription

/** Something the core changes by itself. It is read again each time the core says that it is another one. */
class Watched<T>(read: () -> T, subscribe: (Listener) -> Subscription) {
    // Before it is read for the first time, so that nothing is missed in between.
    private val subscription = subscribe(object : Listener {
        override fun changed() {
            value = read()
        }
    })

    var value by mutableStateOf(read(), neverEqualPolicy())
        private set

    fun end() = subscription.destroy()
}
