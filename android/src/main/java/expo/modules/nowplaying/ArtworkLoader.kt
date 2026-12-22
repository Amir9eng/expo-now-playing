package expo.modules.nowplaying

import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLDecoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Loads artwork bytes from a URI, like ArtworkLoader on iOS. */
object ArtworkLoader {
  /**
   * `suspend` = Swift's `async`. `withContext(Dispatchers.IO)` runs the block on a background thread meant for
   * files and network, like `Task.detached` on iOS, then comes back with the result.
   */
  suspend fun load(uri: String): ByteArray = withContext(Dispatchers.IO) {
    val bytes = try {
      when (Uri.parse(uri).scheme?.lowercase()) {
        "file" -> File(Uri.parse(uri).path ?: "").readBytes()
        "data" -> decodeDataUri(uri)
        "http", "https" -> download(uri)
        else -> null
      }
    } catch (e: Exception) {
      null
    }
    // Only accept real images, so a broken file fails here, with a clear error, and not in the notification.
    if (bytes == null || !isImage(bytes)) throw InvalidArtworkException(uri)
    bytes
  }

  private fun decodeDataUri(uri: String): ByteArray? {
    val comma = uri.indexOf(',').takeIf { it >= 0 } ?: return null
    val header = uri.substring(0, comma)
    val body = uri.substring(comma + 1)
    return if (header.endsWith(";base64")) {
      Base64.decode(body, Base64.DEFAULT)
    } else {
      URLDecoder.decode(body, "UTF-8").toByteArray()
    }
  }

  private fun download(uri: String): ByteArray? {
    val connection = URL(uri).openConnection() as HttpURLConnection
    connection.connectTimeout = 15_000
    connection.readTimeout = 15_000
    // `use` closes the stream afterwards, even on errors, like Swift's `defer { close() }`.
    return try {
      if (connection.responseCode !in 200..299) null else connection.inputStream.use { it.readBytes() }
    } finally {
      connection.disconnect()
    }
  }

  private fun isImage(bytes: ByteArray): Boolean {
    // inJustDecodeBounds reads only the size from the header: cheap, no full bitmap in memory.
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    return options.outWidth > 0 && options.outHeight > 0
  }
}
