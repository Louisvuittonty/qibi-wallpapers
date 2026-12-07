package io.github.louisvuittonty.qibi.core

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File

internal class ImageExporter(private val context: Context, private val transport: HttpTransport = HttpTransport()) {
    suspend fun save(item: Wallpaper, destination: Uri?, accessCheck: () -> Unit) {
        val job = currentCoroutineContext()[Job]!!
        val check = { job.ensureActive(); accessCheck() }
        check()
        UrlPolicy.wallpaper(item)
        if (destination == null && Build.VERSION.SDK_INT < 29) throw failure(ErrorKind.INVALID_PARAMETERS)
        if (destination != null && (destination.scheme != "content" || destination.authority.isNullOrBlank()))
            throw failure(ErrorKind.INVALID_PARAMETERS)
        var pendingTemp: File? = null
        try {
            withContext(Dispatchers.IO) { pendingTemp = File.createTempFile("qibi-export-", ".part", context.cacheDir) }
            val temp = pendingTemp ?: throw failure(ErrorKind.STORAGE)
            val request = UrlPolicy.imageRequest(item.path) // Never use the API client or a credential header.
            val mime = transport.perform(request) { response ->
                check()
                if (response.request.url != request.url) throw failure(ErrorKind.INVALID_DATA)
                if (response.code == 429) throw failure(ErrorKind.RATE_LIMITED, retryAfter(response.header("Retry-After"), System.currentTimeMillis()))
                if (response.code !in 200..299) throw failure(ErrorKind.NETWORK)
                val body = response.body ?: throw failure(ErrorKind.INVALID_DATA)
                val type = body.contentType()?.let { "${it.type}/${it.subtype}" }
                if (type !in setOf("image/jpeg", "image/png", "image/webp")) throw failure(ErrorKind.INVALID_DATA)
                if (body.contentLength() > MAX_IMAGE_BYTES) throw failure(ErrorKind.TOO_LARGE)
                temp.outputStream().use { output -> copyBounded(body.byteStream(), output, MAX_IMAGE_BYTES, check) }
                val prefix = ByteArray(12)
                val count = temp.inputStream().use { it.read(prefix) }
                val actual = imageMime(prefix.copyOf(count.coerceAtLeast(0)))
                if (actual != type) throw failure(ErrorKind.INVALID_DATA)
                actual
            }
            withContext(Dispatchers.IO) {
                check()
                publish(temp, item.id, mime, destination, check)
            }
        } finally { pendingTemp?.delete() }
    }
    private fun publish(file: File, id: String, mime: String, destination: Uri?, check: () -> Unit) {
        val resolver = context.contentResolver
        var outputUri: Uri? = null
        var committed = false
        try {
            check()
            val extension = when (mime) { "image/png" -> "png"; "image/webp" -> "webp"; else -> "jpg" }
            outputUri = destination ?: if (Build.VERSION.SDK_INT >= 29) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, "wallhaven-$id.$extension")
                    put(MediaStore.Images.Media.MIME_TYPE, mime)
                    put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Qibi")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                    ?: throw failure(ErrorKind.STORAGE)
            } else throw failure(ErrorKind.INVALID_PARAMETERS)
            resolver.openOutputStream(outputUri, "wt")?.use { output ->
                file.inputStream().use { input -> copyBounded(input, output, MAX_IMAGE_BYTES, check) }
                output.flush()
            } ?: throw failure(ErrorKind.STORAGE)
            check() // Current ACL and cancellation are checked immediately before public visibility.
            if (destination == null && Build.VERSION.SDK_INT >= 29) {
                val values = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                if (resolver.update(outputUri, values, null, null) != 1) throw failure(ErrorKind.STORAGE)
            }
            committed = true
        } catch (e: CancellationException) { throw e }
        catch (e: QibiException) { throw e }
        catch (_: Exception) { throw failure(ErrorKind.STORAGE) }
        finally {
            if (!committed && outputUri != null) {
                // Non-suspending cleanup also runs after cancellation. Picker providers may refuse deletion.
                var deleted = false
                try { deleted = resolver.delete(outputUri, null, null) > 0 } catch (_: Exception) { }
                if (!deleted && destination != null) try { DocumentsContract.deleteDocument(resolver, outputUri) } catch (_: Exception) { }
            }
        }
    }
}
