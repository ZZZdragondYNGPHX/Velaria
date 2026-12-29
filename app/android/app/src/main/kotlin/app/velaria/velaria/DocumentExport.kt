package app.velaria.velaria

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Publishes and imports app-owned documents through Android SAF with bounded streaming I/O. */
class DocumentExport(private val activity: Activity) {
    companion object {
        const val REQUEST_CODE = 49261
        const val PICK_REQUEST_CODE = 49263
        const val DEFAULT_MAX_PICK_BYTES = 300L * 1024L * 1024L
        private const val STREAM_BUFFER_BYTES = 64 * 1024
        private val worker = Executors.newSingleThreadExecutor()
    }

    private sealed class Pending(val result: MethodChannel.Result) {
        class Save(val file: File, result: MethodChannel.Result) : Pending(result)
        class Pick(val maxBytes: Long, result: MethodChannel.Result) : Pending(result) {
            @Volatile
            var cancelled: Boolean = false
        }
    }

    private var pending: Pending? = null
    private val main = Handler(Looper.getMainLooper())

    fun save(path: String?, name: String?, result: MethodChannel.Result, mime: String = "application/json") {
        if (pending != null) {
            result.error("file.busy", "请先完成当前文件操作。", null)
            return
        }
        try {
            val file = File(requireNotNull(path)).canonicalFile
            val owned = listOf(activity.cacheDir, activity.filesDir).any {
                file.path.startsWith(it.canonicalPath + File.separator)
            }
            require(owned && file.isFile)
            require(!name.isNullOrBlank() && !name.contains('/') && !name.contains('\\'))
            pending = Pending.Save(file, result)
            activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }, REQUEST_CODE)
        } catch (_: Exception) {
            pending = null
            result.error("file.save", "文件暂时无法保存，请重试。", null)
        }
    }

    fun pickDocument(maxBytes: Long?, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("file.busy", "请先完成当前文件操作。", null)
            return
        }
        try {
            val limit = maxBytes ?: DEFAULT_MAX_PICK_BYTES
            require(limit > 0L)
            pending = Pending.Pick(limit, result)
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }, PICK_REQUEST_CODE)
        } catch (_: Exception) {
            pending = null
            result.error("file.pick", "暂时无法打开文件选择器，请重试。", null)
        }
    }

    private fun queryDisplayName(uri: Uri): String {
        try {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val name = cursor.getString(idx)
                        if (!name.isNullOrBlank()) return name
                    }
                }
            }
        } catch (_: Exception) {
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: ""
    }

    private fun formatLimitMiB(maxBytes: Long): String {
        val mib = maxBytes / (1024.0 * 1024.0)
        return if (maxBytes % (1024L * 1024L) == 0L) {
            "${maxBytes / (1024L * 1024L)} MiB"
        } else {
            String.format("%.1f MiB", mib)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_CODE) {
            val current = pending as? Pending.Save ?: return true
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending = null
                current.result.success(false)
                return true
            }
            worker.execute {
                var failure = false
                try {
                    current.file.inputStream().use { input ->
                        requireNotNull(activity.contentResolver.openOutputStream(uri, "wt")).use { output ->
                            input.copyTo(output)
                            output.flush()
                        }
                    }
                } catch (_: Exception) {
                    failure = true
                    // CREATE_DOCUMENT owns a new destination, so a failed copy
                    // can remove its partial output without touching old files.
                    try { activity.contentResolver.delete(uri, null, null) } catch (_: Exception) { }
                }
                main.post {
                    if (pending === current) {
                        pending = null
                        if (failure) current.result.error("file.save", "文件未能保存，请重新选择位置。", null)
                        else current.result.success(true)
                    }
                }
            }
            return true
        }
        if (requestCode == PICK_REQUEST_CODE) {
            val current = pending as? Pending.Pick ?: return true
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending = null
                current.result.success(null)
                return true
            }
            worker.execute {
                if (current.cancelled) return@execute
                var tempFile: File? = null
                var tooLarge = false
                var cancelled = false
                var failed = false
                var displayName = ""
                try {
                    displayName = queryDisplayName(uri)
                    if (current.cancelled) {
                        cancelled = true
                    } else {
                        val target = File.createTempFile("velaria-pick-", ".tmp", activity.cacheDir)
                        tempFile = target
                        val buffer = ByteArray(STREAM_BUFFER_BYTES)
                        var total = 0L
                        requireNotNull(activity.contentResolver.openInputStream(uri)).use { input ->
                            target.outputStream().use { output ->
                                while (true) {
                                    if (current.cancelled) {
                                        cancelled = true
                                        break
                                    }
                                    val read = input.read(buffer)
                                    if (read < 0) break
                                    if (current.cancelled) {
                                        cancelled = true
                                        break
                                    }
                                    total += read.toLong()
                                    if (total > current.maxBytes) {
                                        tooLarge = true
                                        break
                                    }
                                    output.write(buffer, 0, read)
                                }
                                if (!tooLarge && !cancelled) output.flush()
                            }
                        }
                        if (tooLarge || cancelled) {
                            runCatching { target.delete() }
                            tempFile = null
                        }
                    }
                } catch (_: Exception) {
                    failed = true
                    tempFile?.let { runCatching { it.delete() } }
                    tempFile = null
                }
                val finalFile = tempFile
                if (cancelled) {
                    finalFile?.let { runCatching { it.delete() } }
                    return@execute
                }
                main.post {
                    if (pending === current && !current.cancelled) {
                        pending = null
                        when {
                            tooLarge -> current.result.error(
                                "file.too_large",
                                "文件超过上限（${formatLimitMiB(current.maxBytes)}）。",
                                null,
                            )
                            failed || finalFile == null -> current.result.error(
                                "file.pick",
                                "无法读取所选文件，请重试。",
                                null,
                            )
                            else -> current.result.success(
                                mapOf("path" to finalFile.path, "name" to displayName),
                            )
                        }
                    } else {
                        finalFile?.let { runCatching { it.delete() } }
                    }
                }
            }
            return true
        }
        return false
    }

    fun close() {
        (pending as? Pending.Pick)?.cancelled = true
        pending?.result?.error("file.closed", "文件操作已结束，可重新操作。", null)
        pending = null
    }
}
