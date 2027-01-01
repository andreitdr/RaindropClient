package com.raindrop.client.calls

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log

/** Where a call comes out of the phone: what is plugged in or connected goes before its own two. */
class CallSound(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)

    /** `null` when there is no call. */
    private var isLoud: Boolean? = null

    /** Whatever plays stops for a call, and goes on after it. */
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(
        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build(),
    ).build()

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = route()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = route()
    }

    @Synchronized
    fun begin(isLoud: Boolean) {
        val isFirst = this.isLoud == null
        this.isLoud = isLoud
        if (isFirst) {
            audio.requestAudioFocus(focus)
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            audio.registerAudioDeviceCallback(devices, Handler(Looper.getMainLooper()))
        }
        route()
    }

    @Synchronized
    fun setLoud(isLoud: Boolean) {
        if (this.isLoud == null) return
        this.isLoud = isLoud
        route()
    }

    @Synchronized
    fun end() {
        if (isLoud == null) return
        isLoud = null
        audio.unregisterAudioDeviceCallback(devices)
        if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice() else useSpeaker(false)
        audio.mode = AudioManager.MODE_NORMAL
        audio.abandonAudioFocusRequest(focus)
    }

    @Synchronized
    private fun route() {
        val isLoud = isLoud ?: return
        if (Build.VERSION.SDK_INT >= 31) {
            val devices = audio.availableCommunicationDevices
            val own = if (isLoud) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
            val chosen = devices.firstOrNull { it.type !in OWN } ?: devices.firstOrNull { it.type == own }
            // A tablet has nothing to hold to an ear.
            if (chosen != null) audio.setCommunicationDevice(chosen)
        } else {
            val connected = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            useSpeaker(isLoud && connected.none { it.type in WORN })
        }
    }

    /**
     * All that Android 8 to 11 have for this. What took its place in 12 made the compiler call it outdated, so it is
     * called by its name.
     */
    private fun useSpeaker(isOn: Boolean) {
        try {
            AudioManager::class.java.getMethod("setSpeakerphoneOn", Boolean::class.java).invoke(audio, isOn)
        } catch (error: ReflectiveOperationException) {
            Log.w("Raindrop", "the speaker could not be chosen", error)
        }
    }

    private companion object {
        val OWN = setOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_EARPIECE)
        val WORN = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        )
    }
}
