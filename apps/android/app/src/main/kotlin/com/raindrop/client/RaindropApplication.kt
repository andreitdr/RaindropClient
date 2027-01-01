package com.raindrop.client

import android.app.Application
import com.raindrop.client.core.AppModel

class RaindropApplication : Application() {
    /** There is one for as long as the process runs, whatever becomes of the activity. */
    val app by lazy { AppModel(this).also { running = it } }

    /** The same, unless something else has woken the process, such as a push. */
    @Volatile
    var running: AppModel? = null
        private set
}
