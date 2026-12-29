package app.velaria.velaria

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.view.ViewTreeObserver
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.plugin.common.MethodChannel

/** Hides bars without opting out of Android 16 edge-to-edge layout. */
class StageFullscreen(private val activity: Activity, private val channel: MethodChannel) {
    private val handler = Handler(Looper.getMainLooper())
    private val decor get() = activity.window.decorView
    private val insets get() = WindowCompat.getInsetsController(activity.window, decor)
    private var owner: Int? = null
    private var statusBarHidden = false
    private var foreground = false
    private var keyboardVisible = false
    private val restore = Runnable {
        if (foreground && decor.hasWindowFocus() && !keyboardVisible) {
            if (owner != null) hideBars() else if (statusBarHidden) hideStatusBar()
        }
    }
    private val layout = ViewTreeObserver.OnGlobalLayoutListener {
        val visible = ViewCompat.getRootWindowInsets(decor)
            ?.isVisible(WindowInsetsCompat.Type.ime()) ?: false
        if (keyboardVisible && !visible && (owner != null || statusBarHidden)) {
            // Android may retain system bars briefly after text entry.
            handler.removeCallbacks(restore)
            handler.postDelayed(restore, 1100)
        }
        keyboardVisible = visible
    }

    init {
        decor.viewTreeObserver.addOnGlobalLayoutListener(layout)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "set" -> {
                    val requestedOwner = call.argument<Int>("owner")
                    val enabled = call.argument<Boolean>("enabled")
                    if (requestedOwner == null || enabled == null) {
                        result.error("stage.fullscreen", "Invalid fullscreen request", null)
                    } else if (enabled && !foreground) {
                        result.success(false)
                    } else {
                        if (enabled) {
                            if (owner != requestedOwner) exit()
                            owner = requestedOwner
                            hideBars()
                        } else if (owner == requestedOwner) exit(notify = false)
                        result.success(true)
                    }
                }
                "release" -> {
                    if (owner == call.arguments as? Int) exit(notify = false)
                    result.success(null)
                }
                "setStatusBarHidden" -> {
                    val hidden = call.argument<Boolean>("hidden")
                    if (hidden == null) {
                        result.error("stage.fullscreen", "Invalid status bar request", null)
                    } else {
                        statusBarHidden = hidden
                        if (hidden) {
                            if (owner == null) hideStatusBar()
                        } else if (owner == null) {
                            insets.show(WindowInsetsCompat.Type.statusBars())
                            insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
                        }
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hideBars() {
        insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        insets.hide(WindowInsetsCompat.Type.systemBars())
    }

    private fun hideStatusBar() {
        insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        insets.hide(WindowInsetsCompat.Type.statusBars())
    }

    fun resume() {
        foreground = true
        if (statusBarHidden && owner == null) {
            hideStatusBar()
        }
    }

    fun pause() {
        foreground = false
        exit()
    }

    fun exit(notify: Boolean = true) {
        handler.removeCallbacks(restore)
        val previous = owner ?: return
        owner = null
        insets.show(WindowInsetsCompat.Type.systemBars())
        if (statusBarHidden && foreground) {
            hideStatusBar()
        } else {
            insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
        }
        if (notify) channel.invokeMethod("exited", previous)
    }

    fun close() {
        foreground = false
        handler.removeCallbacks(restore)
        val hadStatusBarHidden = statusBarHidden
        statusBarHidden = false
        exit(notify = false)
        if (hadStatusBarHidden) {
            insets.show(WindowInsetsCompat.Type.statusBars())
            insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
        }
        decor.viewTreeObserver.removeOnGlobalLayoutListener(layout)
        channel.setMethodCallHandler(null)
    }
}
