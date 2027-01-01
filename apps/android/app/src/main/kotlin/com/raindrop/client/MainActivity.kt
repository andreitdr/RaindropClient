package com.raindrop.client

import android.content.Intent
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.fragment.app.FragmentActivity
import com.raindrop.client.core.Notifications
import com.raindrop.client.main.WindowView

/** The window. A `FragmentActivity`, because that is what the system's own unlock prompt is shown from. */
class MainActivity : FragmentActivity() {
    private val app get() = (application as RaindropApplication).app

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { WindowView(app) }
        // One that is made again has opened what it was started with.
        if (savedInstanceState == null) Notifications.opened(intent, app.client::openNotification)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Notifications.opened(intent, app.client::openNotification)
    }

    override fun onStart() {
        super.onStart()
        app.client.setInBackground(false)
    }

    override fun onStop() {
        app.client.setInBackground(true)
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        app.platform.window.value = this
        app.client.setInFront(true)
    }

    override fun onPause() {
        app.client.setInFront(false)
        app.platform.window.compareAndSet(this, null)
        super.onPause()
    }
}
