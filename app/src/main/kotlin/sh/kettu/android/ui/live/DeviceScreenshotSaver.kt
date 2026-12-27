package cn.sparkon.tutti.ui.live

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import cn.sparkon.tutti.ui.common.resolveExportFileInDir
import cn.sparkon.tutti.ui.common.sanitizeExportFileName
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal sealed interface ScreenshotSaveResult {
    data object Saved : ScreenshotSaveResult
    data object NeedsLegacyStoragePermission : ScreenshotSaveResult
    data class Failed(val message: String, val cause: Throwable? = null) : ScreenshotSaveResult
}

internal data class ScreenshotMediaStoreEntry(
    val displayName: String,
    val mimeType: String,
    val relativePath: String,
    val isPending: Boolean,
)

internal interface ScreenshotPlatform {
    val sdkInt: Int
    val cacheDir: File
    val publicPicturesDir: File?
    fun hasLegacyWritePermission(): Boolean
    fun insertMediaStoreImage(entry: ScreenshotMediaStoreEntry): String?
    fun openMediaStoreOutputStream(uri: String): OutputStream?
    fun markMediaStoreReady(uri: String): Boolean
    fun deleteMediaStoreImage(uri: String)
    fun scanPublicImageFile(file: File, mimeType: String)
}

internal fun buildDeviceScreenshotFilename(deviceName: String, stamp: String): String {
    val raw = if (deviceName.isBlank()) "kettu-$stamp" else "kettu-$deviceName-$stamp"
    return sanitizeExportFileName(
        rawName = raw,
        extension = "png",
        defaultStem = "kettu-$stamp",
        lastSegmentOnly = true,
    )
}

/**
 * Saves a captured device screenshot into the public Pictures/Kettu gallery folder.
 *
 * - Android 10+ (API 29+): inserts with `IS_PENDING = 1`, writes all bytes, then clears
 *   `IS_PENDING` to `0`. Any insert, stream, write, or finalize error deletes the pending entry
 *   and reports [ScreenshotSaveResult.Failed] instead of falling back to app cache.
 * - Android 8-9 (API 26-28): requires `WRITE_EXTERNAL_STORAGE` (`maxSdkVersion = 28`), writes
 *   into public `Pictures/Kettu`, cleans up partial files on write failure, and notifies
 *   [MediaScannerConnection] so Photos indexes the image immediately.
 */
internal fun saveDeviceScreenshotWithPlatform(
    platform: ScreenshotPlatform,
    deviceName: String,
    pngBytes: ByteArray,
    stamp: String,
): ScreenshotSaveResult {
    val filename = buildDeviceScreenshotFilename(deviceName, stamp)
    return if (platform.sdkInt >= Build.VERSION_CODES.Q) {
        saveViaMediaStore(platform, filename, pngBytes)
    } else {
        saveViaPublicPictures(platform, filename, pngBytes)
    }
}

private fun saveViaMediaStore(
    platform: ScreenshotPlatform,
    filename: String,
    pngBytes: ByteArray,
): ScreenshotSaveResult {
    val picturesFolder = Environment.DIRECTORY_PICTURES ?: "Pictures"
    val uri = runCatching {
        platform.insertMediaStoreImage(
            ScreenshotMediaStoreEntry(
                displayName = filename,
                mimeType = "image/png",
                relativePath = "$picturesFolder/Kettu",
                isPending = true,
            ),
        )
    }.getOrElse { err ->
        return ScreenshotSaveResult.Failed(err.message ?: "Couldn't create gallery entry", err)
    } ?: return ScreenshotSaveResult.Failed("Couldn't create gallery entry")

    return try {
        val stream = platform.openMediaStoreOutputStream(uri)
            ?: throw IOException("Couldn't open gallery output stream")
        stream.use { out ->
            out.write(pngBytes)
            out.flush()
        }
        if (!platform.markMediaStoreReady(uri)) {
            throw IOException("Couldn't finalize gallery entry")
        }
        ScreenshotSaveResult.Saved
    } catch (err: Throwable) {
        runCatching { platform.deleteMediaStoreImage(uri) }
        ScreenshotSaveResult.Failed(err.message ?: "Couldn't save screenshot", err)
    }
}

private fun saveViaPublicPictures(
    platform: ScreenshotPlatform,
    filename: String,
    pngBytes: ByteArray,
): ScreenshotSaveResult {
    if (!platform.hasLegacyWritePermission()) {
        return ScreenshotSaveResult.NeedsLegacyStoragePermission
    }
    val picturesRoot = platform.publicPicturesDir
        ?: return ScreenshotSaveResult.Failed("Public Pictures directory unavailable")
    val kettuDir = File(picturesRoot, "Kettu")
    var target: File? = null
    return try {
        val outFile = resolveExportFileInDir(kettuDir, filename)
        target = outFile
        outFile.outputStream().use { out ->
            out.write(pngBytes)
            out.flush()
        }
        platform.scanPublicImageFile(outFile, "image/png")
        ScreenshotSaveResult.Saved
    } catch (err: Throwable) {
        target?.let { runCatching { if (it.exists()) it.delete() } }
        ScreenshotSaveResult.Failed(err.message ?: "Couldn't save screenshot", err)
    }
}

internal fun saveDeviceScreenshotToGallery(
    context: Context,
    deviceName: String,
    pngBytes: ByteArray,
): ScreenshotSaveResult {
    val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
    return saveDeviceScreenshotWithPlatform(
        platform = AndroidScreenshotPlatform(context.applicationContext),
        deviceName = deviceName,
        pngBytes = pngBytes,
        stamp = stamp,
    )
}

private class AndroidScreenshotPlatform(
    private val context: Context,
) : ScreenshotPlatform {
    override val sdkInt: Int
        get() = Build.VERSION.SDK_INT

    override val cacheDir: File
        get() = context.cacheDir

    @Suppress("DEPRECATION")
    override val publicPicturesDir: File?
        get() = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)

    override fun hasLegacyWritePermission(): Boolean =
        ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED

    override fun insertMediaStoreImage(entry: ScreenshotMediaStoreEntry): String? {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, entry.displayName)
            put(MediaStore.Images.Media.MIME_TYPE, entry.mimeType)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, entry.relativePath)
                if (entry.isPending) {
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
            }
        }
        return context.contentResolver
            .insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?.toString()
    }

    override fun openMediaStoreOutputStream(uri: String): OutputStream? =
        context.contentResolver.openOutputStream(Uri.parse(uri))

    override fun markMediaStoreReady(uri: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        val ready = ContentValues().apply {
            put(MediaStore.Images.Media.IS_PENDING, 0)
        }
        return context.contentResolver.update(Uri.parse(uri), ready, null, null) > 0
    }

    override fun deleteMediaStoreImage(uri: String) {
        context.contentResolver.delete(Uri.parse(uri), null, null)
    }

    override fun scanPublicImageFile(file: File, mimeType: String) {
        MediaScannerConnection.scanFile(
            context,
            arrayOf(file.absolutePath),
            arrayOf(mimeType),
            null,
        )
    }
}
