package app.velaria.velaria

import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.core.content.FileProvider

/** Only media published to the dedicated sharing cache can be read by recipients. */
class SharedMediaProvider : FileProvider() {
    companion object {
        val mimeTypes = mapOf(
            "png" to "image/png", "jpg" to "image/jpeg", "gif" to "image/gif",
            "webp" to "image/webp", "wav" to "audio/wav", "mp4" to "video/mp4",
            "ttf" to "font/ttf", "otf" to "font/otf",
        )
    }

    override fun getType(uri: Uri): String =
        mimeTypes[uri.lastPathSegment?.substringAfterLast('.')?.lowercase()] ?: "application/octet-stream"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        if (mode != "r") throw SecurityException("Shared media is read-only")
        return super.openFile(uri, mode)
    }
}
