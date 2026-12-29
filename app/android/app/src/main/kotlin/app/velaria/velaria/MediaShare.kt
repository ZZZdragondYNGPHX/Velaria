package app.velaria.velaria

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Retains shared files after the chooser closes so recipients can read later. */
class MediaShare(private val activity: Activity) {
    companion object {
        const val REQUEST_CODE = 49262
        private const val RETAIN_MS = 7L * 24 * 60 * 60 * 1000
        private val cleanup = Executors.newSingleThreadExecutor()
    }
    private var choosing = false

    fun open(path: String?, name: String?, mime: String?, result: MethodChannel.Result) {
        if (choosing) {
            result.error("file.share_busy", "请先关闭当前分享面板。", null)
            return
        }
        var published: File? = null
        try {
            val cache = activity.cacheDir.canonicalFile
            val source = File(requireNotNull(path)).canonicalFile
            require(source.isFile && source.parentFile?.parentFile == cache &&
                source.parentFile?.name?.startsWith("asset-share-") == true)
            require(!name.isNullOrBlank() && name != "." && name != ".." &&
                !name.contains('/') && !name.contains('\\') && !name.any { it.code < 32 })
            require(SharedMediaProvider.mimeTypes[name.substringAfterLast('.').lowercase()] == mime)
            val root = File(cache, "shared-media")
            check(root.mkdirs() || root.isDirectory)
            val directory = File(root, UUID.randomUUID().toString())
            check(directory.mkdir())
            published = directory
            val file = File(directory, name)
            check(source.renameTo(file))
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.shared-media", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newUri(activity.contentResolver, name, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            choosing = true
            activity.startActivityForResult(Intent.createChooser(send, "分享素材"), REQUEST_CODE)
            // Opening the chooser says nothing about the receiving app's outcome.
            result.success(null)
            cleanup.execute {
                val cutoff = System.currentTimeMillis() - RETAIN_MS
                root.listFiles()?.filter { it.isDirectory && it.lastModified() < cutoff }?.forEach {
                    it.deleteRecursively()
                }
            }
        } catch (_: Exception) {
            choosing = false
            published?.deleteRecursively()
            result.error("file.share", "分享暂时无法打开，请重试。", null)
        }
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (!choosing || requestCode != REQUEST_CODE) return false
        choosing = false
        return true
    }
}
