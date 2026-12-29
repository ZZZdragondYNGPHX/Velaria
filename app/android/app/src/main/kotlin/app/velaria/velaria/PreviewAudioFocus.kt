package app.velaria.velaria

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/** One focus authority for WAV previews; other media players compete normally. */
class PreviewAudioFocus(context: Context, private val channel: MethodChannel) {
    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var owner: Int? = null
    private var listener: AudioManager.OnAudioFocusChangeListener? = null
    private var request: AudioFocusRequest? = null
    private var foreground = true

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.arguments as? Int
            when (call.method) {
                "request" -> result.success(id != null && acquire(id))
                "release" -> { if (owner == id) release(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun changed(id: Int, value: String) {
        channel.invokeMethod("changed", mapOf("owner" to id, "change" to value))
    }

    private fun acquire(id: Int): Boolean {
        val previous = owner
        release()
        if (previous != null) changed(previous, "lost")
        if (!foreground) return false
        owner = id
        val callback = AudioManager.OnAudioFocusChangeListener { change ->
            if (owner == id) {
                when (change) {
                    AudioManager.AUDIOFOCUS_GAIN -> changed(id, "gain")
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> changed(id, "transient")
                    AudioManager.AUDIOFOCUS_LOSS -> { release(); changed(id, "lost") }
                }
            }
        }
        listener = callback
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
            request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes).setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(callback, main).build()
            manager.requestAudioFocus(request!!)
        } else {
            @Suppress("DEPRECATION")
            manager.requestAudioFocus(callback, AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        }
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) release()
        return granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun release() {
        owner = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            request?.let { manager.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            listener?.let { manager.abandonAudioFocus(it) }
        }
        request = null
        listener = null
    }

    fun resume() { foreground = true }
    fun pause() {
        foreground = false
        val previous = owner
        release()
        if (previous != null) changed(previous, "lost")
    }
    fun close() { pause(); channel.setMethodCallHandler(null) }
}
