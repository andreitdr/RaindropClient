package com.raindrop.client

import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.fragment.app.FragmentActivity
import com.raindrop.client.main.WindowView

/** The window. A `FragmentActivity`, because that is what the system's own unlock prompt is shown from. */
class MainActivity : FragmentActivity() {
    private val app get() = (application as RaindropApplication).app

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { WindowView(app) }
    }

    override fun onResume() {
        super.onResume()
        app.platform.window.value = this
        app.client.cameToFront()
    }

    override fun onPause() {
        app.platform.window.compareAndSet(this, null)
        super.onPause()
    }
}
