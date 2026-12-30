package com.raindrop.client

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import com.raindrop.media.MediaLibrary
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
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
        setContent { MaterialTheme { Timeline(TrialTimeline(), intent.hasExtra("scroll")) } }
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
private fun Timeline(timeline: TrialTimeline, check: Boolean) {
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
    if (check) LaunchedEffect(list) { checkForJumps(list) { messages.size } }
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

/** Scrolls up in known steps and reports every message that did not move by exactly that much. */
private suspend fun checkForJumps(list: LazyListState, count: () -> Int) {
    fun places() = list.layoutInfo.visibleItemsInfo.associate { it.key to it.offset }
    delay(1000)
    Log.i("TRIAL", "start: ${places().size} rows on screen, newest ${places().keys.maxOf { it as Int }}")
    var (steps, jumps, worst) = Triple(0, 0, 0)
    val start = System.currentTimeMillis()
    while (list.canScrollForward && System.currentTimeMillis() - start < 45_000) {
        val before = places()
        val step = list.scrollBy(1200f).roundToInt()
        withFrameNanos {}
        val after = places()
        for ((id, offset) in before) {
            // Offsets count from the bottom, so a row that goes up the screen gets a larger one.
            val moved = (after[id] ?: continue) - offset + step
            if (abs(moved) > 1) {
                jumps++
                if (abs(moved) > abs(worst)) worst = moved
            }
        }
        steps++
    }
    val seconds = (System.currentTimeMillis() - start) / 1000
    Log.i("TRIAL", "steps $steps, jumps $jumps, worst $worst, loaded ${count()}, oldest ${places().keys.minOf { it as Int }}, $seconds s")
}
