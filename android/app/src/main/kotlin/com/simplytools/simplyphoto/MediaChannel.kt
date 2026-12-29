package com.simplytools.simplyphoto

import android.annotation.TargetApi
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.ContentObserver
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.ImageDecoder
import android.graphics.Rect
import android.media.ExifInterface
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.util.Size
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min

private const val VOLUME = "external"
private const val FILE = "file"
private const val MAX_VALUES = 500
private const val MAX_ANIMATION_BYTES = 64L * 1024 * 1024

/** Only from Android 11 on. */
private val BIN_COLUMNS = arrayOf("date_expires", "is_trashed")

/** Reads the system media index and its previews. Decides nothing: rules are in Dart. */
class MediaChannel(private val context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val indexThread = Executors.newSingleThreadExecutor()
    private val scanThread = Executors.newSingleThreadExecutor()
    private val previewThreads = Executors.newFixedThreadPool(4)

    /** Whole photos. Apart from the previews, so that neither waits for the other. */
    private val photoThreads = Executors.newFixedThreadPool(2)
    private val files: Uri = MediaStore.Files.getContentUri(VOLUME)
    private var cursor: Cursor? = null
    private var observer: ContentObserver? = null

    init {
        MethodChannel(messenger, "simplyphoto/media").setMethodCallHandler(::onCall)
        EventChannel(messenger, "simplyphoto/media_changes").setStreamHandler(this)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "volumes" -> run(indexThread, result) { volumes() }
            "version" -> run(indexThread, result) { version() }
            "fingerprint" -> run(indexThread, result) { fingerprint() }
            "open" -> run(indexThread, result) { open(volumes()) }
            "next" -> run(indexThread, result) { next(call.argument<Int>("count")!!) }
            "close" -> run(indexThread, result) { closeCursor() }
            "preview" -> run(previewThreads, result) {
                preview(uriOf(call), call.argument<Boolean>("video")!!, call.argument<Int>("size")!!)
            }
            "screenImage" -> run(photoThreads, result) {
                screenImage(uriOf(call), call.argument<Int>("maxWidth")!!, call.argument<Int>("maxHeight")!!)
            }
            "imagePart" -> run(photoThreads, result) {
                imagePart(uriOf(call), call.argument<List<Double>>("part")!!, call.argument<Int>("maxPixels")!!)
            }
            "animation" -> run(photoThreads, result) { animation(uriOf(call)) }
            "videoData" -> run(photoThreads, result) { videoData(uriOf(call)) }
            "scan" -> run(scanThread, result) {
                call.argument<List<String>>("goneFiles")!!.chunked(MAX_VALUES).forEach(::forgetFiles)
                scan(call.argument<List<String>>("changed")!!, call.argument<List<String>>("gone")!!)
            }
            "hasRecycleBin" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
            "trash" -> run(scanThread, result) { trash(uriOf(call)) }
            "files" -> run(scanThread, result) { filesNamed(call.argument<String>("extension")!!) }
            "libraryFolder" -> result.success(context.noBackupFilesDir.path)
            "accent" -> result.success(
                if (Build.VERSION.SDK_INT >= 31) context.getColor(android.R.color.system_accent1_500) else null,
            )
            else -> result.notImplemented()
        }
    }

    private fun run(executor: ExecutorService, result: MethodChannel.Result, work: () -> Any?) {
        executor.execute {
            // The outer edge of the task: whatever goes wrong is reported to Dart, which logs or shows it.
            val answer = runCatching(work)
            main.post {
                answer.fold(
                    { result.success(if (it is Unit) null else it) },
                    { result.error(it.javaClass.simpleName, "The media index failed", null) },
                )
            }
        }
    }

    private fun volumes() = storageRoots(context)

    private fun version(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val generations = MediaStore.getExternalVolumeNames(context).sorted()
            .joinToString { "$it:${MediaStore.getGeneration(context, it)}" }
        return "${MediaStore.getVersion(context)} $generations"
    }

    /** A hash of all that the app takes from the index. Much faster than handing the rows over and comparing them. */
    private fun fingerprint(): String {
        val hash = MessageDigest.getInstance("SHA-256")
        query(MediaStore.Files.FileColumns._ID).use { rows ->
            while (rows.moveToNext()) {
                // No path holds a zero, so that no two rows look the same.
                for (column in 0 until rows.columnCount) hash.update("${rows.getString(column)}\u0000".toByteArray())
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it) }
    }

    private var roots: Map<String, String> = emptyMap()

    private fun open(volumes: Map<String, String>) {
        closeCursor()
        roots = volumes
        cursor = query("${MediaStore.Files.FileColumns.DATE_MODIFIED} DESC")
    }

    /** All photos and videos of the index. */
    private fun query(order: String): Cursor {
        @Suppress("DEPRECATION") // DATA is the only column that gives the path on every version.
        val columns = arrayOf(
            MediaStore.Files.FileColumns._ID, MediaStore.Files.FileColumns.DATA,
            MediaStore.Files.FileColumns.MEDIA_TYPE, MediaStore.Files.FileColumns.MIME_TYPE,
            MediaStore.Files.FileColumns.SIZE, MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT,
            MediaStore.Files.FileColumns.DATE_MODIFIED, "datetaken", "duration",
        )
        val photos = "media_type IN (1, 3)"
        val found = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val query = Bundle().apply {
                putString(ContentResolver.QUERY_ARG_SQL_SELECTION, photos)
                putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, order)
                putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE)
            }
            context.contentResolver.query(files, columns + BIN_COLUMNS, query, null)
        } else {
            context.contentResolver.query(files, columns, photos, null, order)
        }
        return found ?: throw IOException("The media index gave no answer")
    }

    /** The next rows, each a list, or an empty list at the end. Rows without a usable path are left out (LIB-10). */
    private fun next(count: Int): List<List<Any?>> {
        val from = cursor ?: throw IllegalStateException("The media index is not open")
        val rows = ArrayList<List<Any?>>(count)
        while (rows.size < count && from.moveToNext()) {
            val path = from.getString(1) ?: continue
            val (volume, root) = roots.entries.firstOrNull { path.startsWith(it.value + "/") } ?: continue
            fun number(column: Int): Long? = if (from.isNull(column)) null else from.getLong(column)
            rows += listOf(
                from.getLong(0), volume, path.substring(root.length + 1), from.getInt(2) == 3, from.getString(3),
                number(4), number(5), number(6), number(7), number(8), number(9),
                // Files that another app is still writing expire too, but are not in the bin.
                if (from.columnCount > 11 && from.getInt(11) == 1) number(10) else null,
            )
        }
        return rows
    }

    private fun closeCursor() {
        cursor?.close()
        cursor = null
    }

    private fun uriOf(call: MethodCall) = Uri.parse(call.argument<String>("uri")!!)

    private fun preview(uri: Uri, video: Boolean, size: Int): ByteArray {
        val bitmap = systemPreview(uri, size) ?: when {
            video -> ownVideoPreview(uri, size) ?: videoPreview(uri, size)
            else -> decodeUpright(context, uri) { width, height -> min(1.0, size.toDouble() / min(width, height)) }
        }
        return encode(bitmap, 88)
    }

    /** Null if it is no video that only the app can read. */
    private fun ownVideoPreview(uri: Uri, size: Int): Bitmap? =
        MpegVideo.open(context, uri)?.use { it.preview(size) } ?: AviVideo.open(context, uri)?.preview(size)

    /** The system's thumbnail, null if it has none. Its cache can hold damaged files, which it never repairs. */
    private fun systemPreview(uri: Uri, size: Int): Bitmap? {
        if (uri.scheme == FILE) return null
        return try {
            // The system fits the longer side into the size, the grid needs the shorter one.
            context.contentResolver.loadThumbnail(uri, Size(size * 4 / 3, size * 4 / 3), null)
        } catch (e: IOException) {
            Log.w("MediaChannel", "The system has no preview, the file is read instead", e)
            null
        }
    }

    private fun encode(bitmap: Bitmap, quality: Int): ByteArray {
        val out = ByteArrayOutputStream(256 * 1024)
        val format = if (bitmap.hasAlpha()) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
        bitmap.compress(format, quality, out)
        bitmap.recycle()
        return out.toByteArray()
    }

    /** The upright photo, made smaller while it is decoded, so that a huge one needs no huge memory (VIE-3). */
    private fun screenImage(uri: Uri, maxWidth: Int, maxHeight: Int): ByteArray {
        if (context.contentResolver.getType(uri)?.startsWith("image/") != true) {
            // Android takes the first bytes of an MPEG-1 video for a WBMP picture, one pixel wide.
            ownVideoPreview(uri, min(maxWidth, maxHeight))?.let { return encode(it, 95) }
        }
        return encode(decodeUpright(context, uri) { width, height ->
            min(1.0, min(maxWidth.toDouble() / width, maxHeight.toDouble() / height))
        }, 95)
    }

    /** A part of the upright photo in full resolution, or null if the format cannot be read in parts. */
    private fun imagePart(uri: Uri, part: List<Double>, maxPixels: Int): ByteArray? {
        val type = context.contentResolver.getType(uri)
        if (type !in setOf("image/jpeg", "image/png", "image/webp")) return null
        val orientation = context.contentResolver.openInputStream(uri)?.use(::orientationOf)
            ?: throw IOException("The photo is gone")
        if (type != "image/jpeg" && orientation > ExifInterface.ORIENTATION_NORMAL) return null
        val (left, top, right, bottom) = part
        // From the upright photo to the pixels as they are stored.
        fun stored(x: Double, y: Double) = when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> 1 - x to y
            ExifInterface.ORIENTATION_ROTATE_180 -> 1 - x to 1 - y
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> x to 1 - y
            ExifInterface.ORIENTATION_TRANSPOSE -> y to x
            ExifInterface.ORIENTATION_ROTATE_90 -> y to 1 - x
            ExifInterface.ORIENTATION_TRANSVERSE -> 1 - y to 1 - x
            ExifInterface.ORIENTATION_ROTATE_270 -> 1 - y to x
            else -> x to y
        }
        val (x1, y1) = stored(left, top)
        val (x2, y2) = stored(right, bottom)
        val bitmap = context.contentResolver.openFileDescriptor(uri, "r")?.use { file ->
            @Suppress("DEPRECATION") // The new form needs Android 12.
            val decoder = BitmapRegionDecoder.newInstance(file.fileDescriptor, false)
                ?: throw IOException("The photo cannot be read in parts")
            try {
                val area = Rect(
                    (min(x1, x2) * decoder.width).toInt(), (min(y1, y2) * decoder.height).toInt(),
                    (max(x1, x2) * decoder.width).toInt(), (max(y1, y2) * decoder.height).toInt(),
                )
                if (area.isEmpty) return null
                val options = BitmapFactory.Options().apply { inSampleSize = 1 }
                while (max(area.width(), area.height()) / (options.inSampleSize * 2) >= maxPixels) options.inSampleSize *= 2
                val reduced = decoder.decodeRegion(area, options)
                if (options.inSampleSize == 1 || !reduced.isBlack()) {
                    reduced
                } else {
                    // As in `decodeUpright`.
                    reduced.recycle()
                    decoder.readInParts(area, options.inSampleSize)
                }
            } finally {
                decoder.recycle()
            }
        } ?: throw IOException("The photo is gone")
        return encode(bitmap.turned(uprightTurn(orientation)), 92)
    }

    /** The file if it is an animation of bearable size, otherwise null. */
    private fun animation(uri: Uri): ByteArray? {
        val size = context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize }
            ?: throw IOException("The photo is gone")
        if (size > MAX_ANIMATION_BYTES) return null
        return context.contentResolver.openInputStream(uri)?.use { input ->
            val head = ByteArray(21)
            var count = 0
            while (count < head.size) {
                val read = input.read(head, count, head.size - count)
                if (read < 0) return null
                count += read
            }
            val name = String(head, Charsets.ISO_8859_1)
            val isAnimatedWebP = name.startsWith("RIFF") && name.startsWith("WEBPVP8X", 8) && head[20].toInt() and 2 != 0
            if (name.startsWith("GIF8") || isAnimatedWebP) head + input.readBytes() else null
        }
    }

    private fun videoData(uri: Uri): Map<String, Any?> {
        MpegVideo.open(context, uri)?.use { return mpegData(uri, it) }
        AviVideo.open(context, uri)?.let { return aviData(uri, it) }
        val found = HashMap<String, Any?>()
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, uri)
            fun number(key: Int) = retriever.extractMetadata(key)?.toLongOrNull()
            found["duration"] = number(MediaMetadataRetriever.METADATA_KEY_DURATION)
            found["bitrate"] = number(MediaMetadataRetriever.METADATA_KEY_BITRATE)
            found["container"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE)
            found["frames"] = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
        } finally {
            retriever.release()
        }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(context, uri, null)
            for (track in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(track)
                val type = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (type.startsWith("video/") && "video" !in found) {
                    found["video"] = type
                    if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                        found["frameRate"] = format.getInteger(MediaFormat.KEY_FRAME_RATE)
                    }
                } else if (type.startsWith("audio/") && "audio" !in found) {
                    found["audio"] = type
                    if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        found["sampleRate"] = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    }
                }
            }
        } finally {
            extractor.release()
        }
        return found
    }

    private fun mpegData(uri: Uri, video: MpegVideo): Map<String, Any?> {
        val hasSound = video.sampleRate > 0
        return mapOf(
            "duration" to (video.length * 1000).toLong(),
            "bitrate" to bitrate(uri, video.length),
            "frameRate" to video.frameRate,
            "container" to "video/mpeg",
            "video" to "video/mpeg1",
            "audio" to if (hasSound) "audio/mpeg-l2" else null,
            "sampleRate" to if (hasSound) video.sampleRate else null,
        )
    }

    private fun aviData(uri: Uri, video: AviVideo): Map<String, Any?> {
        val tracks = video.tracks()
        return mapOf(
            "duration" to video.length?.let { (it * 1000).toLong() },
            "bitrate" to video.length?.let { bitrate(uri, it) },
            "frameRate" to video.frameRate,
            "container" to "video/avi",
            "video" to tracks.video,
            "audio" to tracks.audio,
            "sampleRate" to tracks.sampleRate,
        )
    }

    private fun bitrate(uri: Uri, seconds: Double): Long {
        val size = context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: 0
        return (size * 8 / seconds).toLong()
    }

    /**
     * Makes the index follow folders that were renamed, hidden or shown again. Rows below [gone] whose file is not
     * there any more are removed. Returns when the system has read the folders, or after 20 seconds.
     */
    private fun scan(changed: List<String>, gone: List<String>) {
        gone.forEach(::forget)
        if (changed.isEmpty()) return
        val open = CountDownLatch(changed.size)
        MediaScannerConnection.scanFile(context, changed.toTypedArray(), null) { _, _ -> open.countDown() }
        open.await(20, TimeUnit.SECONDS)
    }

    /** Volume, path and modification time of all files whose name ends with [extension]. */
    private fun filesNamed(extension: String): List<List<Any>> {
        val roots = volumes()
        @Suppress("DEPRECATION") // The only column that gives the path on every version.
        val data = MediaStore.Files.FileColumns.DATA
        val found = ArrayList<List<Any>>()
        context.contentResolver.query(
            files, arrayOf(data, MediaStore.Files.FileColumns.DATE_MODIFIED), "$data LIKE ?", arrayOf("%$extension"), null,
        )?.use {
            while (it.moveToNext()) {
                val path = it.getString(0)
                val (volume, root) = roots.entries.firstOrNull { path.startsWith(it.value + "/") } ?: continue
                // The index may still know a file that is gone.
                if (File(path).isFile) found += listOf(volume, path.substring(root.length + 1), it.getLong(1))
            }
        } ?: throw IOException("The media index gave no answer")
        return found
    }

    /** Puts a photo into the system's recycle bin and returns the path of its file there. */
    @TargetApi(Build.VERSION_CODES.R)
    private fun trash(uri: Uri): String {
        val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_TRASHED, 1) }
        if (context.contentResolver.update(uri, values, null, null) != 1) throw IOException("The photo is gone")
        val query = Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE) }
        @Suppress("DEPRECATION") // The only column that gives the path.
        val data = arrayOf(MediaStore.MediaColumns.DATA)
        return context.contentResolver.query(uri, data, query, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: throw IOException("The photo is gone")
    }

    /** Removes the rows of [paths] whose file is not there any more. */
    private fun forgetFiles(paths: List<String>) {
        @Suppress("DEPRECATION") // The only column that gives the path on every version.
        val data = MediaStore.Files.FileColumns.DATA
        forgetRows("$data IN (${paths.joinToString { "?" }})", paths.toTypedArray())
    }

    private fun forget(path: String) {
        @Suppress("DEPRECATION") // The only column that gives the path on every version.
        val data = MediaStore.Files.FileColumns.DATA
        val pattern = path.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
        forgetRows("$data = ? OR $data LIKE ? ESCAPE '\\'", arrayOf(path, pattern))
    }

    private fun forgetRows(where: String, values: Array<String>) {
        @Suppress("DEPRECATION") // The only column that gives the path on every version.
        val columns = arrayOf(MediaStore.Files.FileColumns._ID, MediaStore.Files.FileColumns.DATA)
        val lost = ArrayList<Long>()
        context.contentResolver.query(files, columns, where, values, null)?.use {
            // The system deletes the file of a removed row, so only rows without a file are removed.
            while (it.moveToNext()) if (!File(it.getString(1)).exists()) lost += it.getLong(0)
        }
        for (id in lost) context.contentResolver.delete(ContentUris.withAppendedId(files, id), null, null)
    }

    /** Reads the video itself, for files outside the index and those of which the system has no thumbnail. */
    private fun videoPreview(uri: Uri, size: Int): Bitmap {
        @Suppress("DEPRECATION") // The only column that gives the path on every version.
        val path = if (uri.scheme == FILE) uri.path!! else context.contentResolver.query(uri, arrayOf(MediaStore.Video.Media.DATA), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: throw IOException("The video is gone")
        return ThumbnailUtils.createVideoThumbnail(File(path), Size(size * 4 / 3, size * 4 / 3), null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        observer = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) = events.success(null)
        }.also {
            // The whole index: files, images and video.
            context.contentResolver.registerContentObserver(Uri.parse("content://media/external"), true, it)
        }
    }

    override fun onCancel(arguments: Any?) {
        observer?.let(context.contentResolver::unregisterContentObserver)
        observer = null
    }

    fun dispose() {
        onCancel(null)
        indexThread.execute(::closeCursor)
        indexThread.shutdown()
        scanThread.shutdown()
        previewThreads.shutdown()
        photoThreads.shutdown()
    }
}
