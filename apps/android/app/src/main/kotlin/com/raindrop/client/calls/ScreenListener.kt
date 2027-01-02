package com.raindrop.client.calls

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.os.Process
import android.util.Log
import androidx.annotation.RequiresApi
import java.nio.ByteBuffer
import kotlin.concurrent.thread
import uniffi.raindrop_app.CallFilm

/**
 * What the other apps play, until it is closed. This one is left out, and Android gives no app the sound of a call anyway,
 * so nobody in the call hears themselves. An app may forbid that it is heard.
 */
@RequiresApi(29)
class ScreenListener private constructor(private val record: AudioRecord, private val film: CallFilm) : AutoCloseable {
    @Volatile
    private var isOver = false
    private val listening = thread(name = "raindrop-sound", block = ::listen)

    private fun listen() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
        val piece = ByteBuffer.allocateDirect(PIECE)
        while (!isOver) {
            val read = record.read(piece, PIECE, AudioRecord.READ_BLOCKING)
            if (read < 0) {
                if (!isOver) Log.w("Raindrop", "the sound of the screen stopped: $read")
                return
            }
            film.hear(read / FRAME, CHANNELS, piece)
        }
    }

    override fun close() {
        isOver = true
        // Whatever waits for more goes on at once.
        record.stop()
        listening.join()
        record.release()
    }

    companion object {
        private const val RATE = 48_000
        private const val CHANNELS = 2

        /** Two channels of 16 bits. */
        private const val FRAME = CHANNELS * 2
        private const val PIECE = RATE / 100 * FRAME

        /** `null` when the system does not let it. */
        fun start(projection: MediaProjection, film: CallFilm): ScreenListener? {
            val whose = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .excludeUid(Process.myUid())
                .build()
            val format = AudioFormat.Builder().setSampleRate(RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_IN_STEREO).build()
            return try {
                val record = AudioRecord.Builder().setAudioFormat(format).setBufferSizeInBytes(PIECE * 10)
                    .setAudioPlaybackCaptureConfig(whose).build()
                record.startRecording()
                ScreenListener(record, film)
            } catch (error: SecurityException) {
                Log.w("Raindrop", "the sound of the screen is kept from the app", error)
                null
            } catch (error: UnsupportedOperationException) {
                Log.w("Raindrop", "this phone does not give out the sound of its screen", error)
                null
            } catch (error: IllegalStateException) {
                Log.w("Raindrop", "the sound of the screen does not begin", error)
                null
            }
        }
    }
}
