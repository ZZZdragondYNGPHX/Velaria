package app.velaria.velaria

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal class CrashLogHandler(
    private val log: File,
    private val previous: Thread.UncaughtExceptionHandler,
) : Thread.UncaughtExceptionHandler {
    override fun uncaughtException(thread: Thread, error: Throwable) {
        runCatching {
            // Never persist exception messages, paths or thread names.
            log.writeText(buildString {
                appendLine(error.javaClass.name)
                error.stackTrace.take(48).forEach {
                    appendLine("at " + it.className + "." + it.methodName + ":" + it.lineNumber)
                }
            })
        }
        previous.uncaughtException(thread, error)
    }
}

class MainActivity : FlutterActivity() {
    private val mediaShare = MediaShare(this)
    private val documentExport = DocumentExport(this)
    private var links: MethodChannel? = null
    private var linksReady = false
    private var pendingLink: String? = null
    private var stageFullscreen: StageFullscreen? = null
    private var audioFocus: PreviewAudioFocus? = null
    companion object {
        private var crashHandlerInstalled = false
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        if (!crashHandlerInstalled) {
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            val log = File(filesDir, "last-crash.log")
            if (previous != null) {
                crashHandlerInstalled = true
                Thread.setDefaultUncaughtExceptionHandler(CrashLogHandler(log, previous))
            }
        }
        NativeVault.initialize(applicationContext)
        pendingLink = savedInstanceState?.getString("velaria.pendingLink")
        if (savedInstanceState == null) acceptLink(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        pendingLink?.let { outState.putString("velaria.pendingLink", it) }
        super.onSaveInstanceState(outState)
    }

    private fun acceptLink(value: Intent?) {
        if (value?.action != Intent.ACTION_VIEW || value.data?.scheme != "velaria") return
        val uri = value.dataString ?: return
        if (linksReady) links?.invokeMethod("open", uri) else pendingLink = uri
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        acceptLink(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val context = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.velaria/keep_alive")
            .setMethodCallHandler { call, result ->
                if (call.method != "setActive") {
                    result.notImplemented()
                } else {
                    try {
                        WakeLockArbiter.setActive(context, call.arguments == true)
                        result.success(null)
                    } catch (error: RuntimeException) {
                        result.error("keep_alive", error.javaClass.simpleName, null)
                    }
                }
            }
        stageFullscreen?.close()
        stageFullscreen = StageFullscreen(this, MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.velaria/stage_fullscreen"
        ))
        audioFocus?.close()
        audioFocus = PreviewAudioFocus(context, MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.velaria/audio_focus"
        ))
        links = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.velaria/links").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "listen") {
                    linksReady = true
                    result.success(pendingLink)
                    pendingLink = null
                } else result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.velaria/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "shareAsset" -> mediaShare.open(call.argument<String>("path"), call.argument<String>("name"), call.argument<String>("mime"), result)
                "saveDeviceFile" -> documentExport.save(call.argument<String>("path"), call.argument<String>("name"), result, call.argument<String>("mime") ?: "application/octet-stream")
                "saveResource" -> documentExport.save(call.argument<String>("path"), call.argument<String>("name"), result)
                "saveArchive" -> documentExport.save(call.argument<String>("path"), call.argument<String>("name"), result, "application/zip")
                "pickDocument" -> documentExport.pickDocument(call.argument<Number>("maxBytes")?.toLong(), result)
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!mediaShare.onActivityResult(requestCode) &&
            !documentExport.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onResume() {
        super.onResume()
        stageFullscreen?.resume()
        audioFocus?.resume()
    }

    override fun onPause() {
        stageFullscreen?.pause()
        audioFocus?.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stageFullscreen?.close()
        stageFullscreen = null
        audioFocus?.close()
        audioFocus = null
        WakeLockArbiter.setActive(applicationContext, false)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        stageFullscreen?.close()
        stageFullscreen = null
        audioFocus?.close()
        audioFocus = null
        linksReady = false
        links?.setMethodCallHandler(null)
        links = null
        documentExport.close()
        super.onDestroy()
    }
}
