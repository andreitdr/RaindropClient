package com.raindrop.client

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import com.raindrop.media.MediaLibrary
import kotlinx.coroutines.launch
import uniffi.raindrop_ffi.TrialCall
import uniffi.raindrop_ffi.TrialMessage
import uniffi.raindrop_ffi.TrialTimeline
import uniffi.raindrop_ffi.trialCall
import uniffi.raindrop_ffi.trialStoreIsEncrypted

/** What step 1 of the rewrite tries out. */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val url = intent.getStringExtra("url")
        if (url != null) lifecycleScope.launch { call(url) }
        setContent { MaterialTheme { Timeline(TrialTimeline()) } }
    }

    private suspend fun call(url: String) {
        Log.i("TRIAL", "store encrypted: ${trialStoreIsEncrypted(filesDir.path)}")
        Log.i("TRIAL", "engine loaded: ${MediaLibrary.load(this)}")
        val key = intent.getStringExtra("key").orEmpty().toByteArray()
        repeat(2) {
            val call = TrialCall(url, intent.getStringExtra("token").orEmpty(), key, 5u, 12u, filesDir.path)
            for (line in trialCall(call)) Log.i("TRIAL", "call $it: $line")
        }
    }
}

@Composable
private fun Timeline(timeline: TrialTimeline) {
    val messages = remember { mutableStateListOf<TrialMessage>().apply { addAll(timeline.before(10_000u).reversed()) } }
    val list = rememberLazyListState()
    // Newest first and drawn from the bottom, so an older page goes at the far end and nothing moves.
    LaunchedEffect(list) {
        snapshotFlow { list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.collect { last ->
            if (last > messages.size - 20 && messages.last().id > 0u) {
                messages.addAll(timeline.before(messages.last().id).reversed())
            }
        }
    }
    LazyColumn(Modifier.fillMaxSize().safeDrawingPadding(), list, reverseLayout = true) {
        items(messages, key = { it.id.toInt() }) { message ->
            Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
                if (message.startsGroup) {
                    Text(message.author, Modifier.padding(top = 10.dp), style = MaterialTheme.typography.titleSmall)
                }
                Text(message.text, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}
