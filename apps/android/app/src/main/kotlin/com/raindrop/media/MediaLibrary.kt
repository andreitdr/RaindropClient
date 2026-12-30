package com.raindrop.media

import android.content.Context

/**
 * The call engine, a library of its own: it and the core bring different cryptography libraries, which cannot
 * share one. The core finds it once it is loaded here, before the first call.
 */
object MediaLibrary {
    /** Whether WebRTC found the sound devices. Loads the library the first time. */
    fun load(context: Context): Boolean = loaded && initialize(context.applicationContext)

    private val loaded by lazy {
        System.loadLibrary("raindrop_media")
        true
    }

    @JvmStatic
    private external fun initialize(context: Context): Boolean
}
