package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.MediaExtractorCompat
import androidx.media3.extractor.ExtractorsFactory
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Room for the headers of all streams. */
private const val HEAD_BYTES = 64 * 1024

/** Longest time to look for a picture, in milliseconds. */
private const val PREVIEW_TIME = 5000L

/** How long to wait for the decoder at once, in microseconds. */
private const val DECODER_WAIT = 10_000L

/**
 * An AVI file. Android lists it, but reads neither pictures nor values of it. The decoders of the phone do the work,
 * only the reading of the file comes with the app.
 */
class AviVideo private constructor(
    private val context: Context,
    private val uri: Uri,
    /** Seconds, null if the file does not say it. */
    val length: Double?,
    val frameRate: Double?,
) {
    /** MIME types of the first picture and sound track, and samples per second. */
    data class Tracks(val video: String?, val audio: String?, val sampleRate: Int?)

    fun tracks(): Tracks = read { extractor ->
        val formats = (0 until extractor.trackCount).map(extractor::getTrackFormat)
        fun first(kind: String) = formats.firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith(kind) == true }
        val audio = first("audio/")
        Tracks(
            first("video/")?.getString(MediaFormat.KEY_MIME),
            audio?.getString(MediaFormat.KEY_MIME),
            audio?.takeIf { it.containsKey(MediaFormat.KEY_SAMPLE_RATE) }?.getInteger(MediaFormat.KEY_SAMPLE_RATE),
        )
    }

    /** A picture that says something about the video, its shorter side not above [size]. */
    fun preview(size: Int): Bitmap = read { extractor ->
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
        } ?: throw IOException("The video has no picture")
        extractor.selectTrack(track)
        val format = extractor.getTrackFormat(track)
        format.setInteger(
            MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
        )
        val until = SystemClock.uptimeMillis() + PREVIEW_TIME
        var black: Bitmap? = null
        for (place in if (length == null) doubleArrayOf(0.0) else PREVIEW_PLACES + 0.0) {
            extractor.seekTo(((length ?: 0.0) * place * 1e6).toLong(), MediaExtractorCompat.SEEK_TO_PREVIOUS_SYNC)
            val picture = decodeNext(extractor, format, size, until) ?: continue
            if (!picture.isBlack()) return@read picture
            black = picture
        }
        // A video that is black everywhere has a black picture.
        black ?: throw IOException("The video has no picture")
    }

    /** The picture at the place of [extractor], null if there is none in time. */
    private fun decodeNext(extractor: Reader, format: MediaFormat, size: Int, until: Long): Bitmap? {
        val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        try {
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var isFed = false
            while (SystemClock.uptimeMillis() < until) {
                val input = if (isFed) -1 else codec.dequeueInputBuffer(DECODER_WAIT)
                if (input >= 0) {
                    val count = extractor.readSampleData(codec.getInputBuffer(input)!!, 0)
                    isFed = count < 0
                    val flags = if (isFed) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                    codec.queueInputBuffer(input, 0, max(0, count), max(0, extractor.sampleTime), flags)
                    if (!isFed) extractor.advance()
                }
                val output = codec.dequeueOutputBuffer(info, DECODER_WAIT)
                if (output < 0) continue
                if (info.size > 0) {
                    val image = codec.getOutputImage(output) ?: throw IOException("The decoder gives no picture")
                    return image.use { it.toBitmap(codec.getOutputFormat(output), size) }
                }
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return null
                codec.releaseOutputBuffer(output, false)
            }
            return null
        } finally {
            codec.release()
        }
    }

    @OptIn(UnstableApi::class)
    private fun <T> read(work: (Reader) -> T): T {
        val extractor = MediaExtractorCompat(aviExtractors, DefaultDataSource.Factory(context))
        try {
            extractor.setDataSource(uri, 0)
            return work(extractor)
        } finally {
            extractor.release()
        }
    }

    companion object {
        /** Null if the file is no AVI. The first bytes decide, not the name, which is often wrong. */
        fun open(context: Context, uri: Uri): AviVideo? {
            val head = context.contentResolver.openInputStream(uri)?.use { input ->
                val bytes = ByteArray(HEAD_BYTES)
                var count = 0
                while (count < bytes.size) {
                    val read = input.read(bytes, count, bytes.size - count)
                    if (read < 0) break
                    count += read
                    if (count >= 12 && !bytes.isAvi()) return null
                }
                bytes.copyOf(count)
            } ?: throw IOException("The video is gone")
            if (head.size < 12 || !head.isAvi()) return null
            val (length, frameRate) = timesOf(head)
            return AviVideo(context, uri, length, frameRate)
        }

        private fun ByteArray.isAvi() = hasName(0, "RIFF") && hasName(8, "AVI ")

        private fun ByteArray.hasName(at: Int, name: String) =
            at + name.length <= size && name.indices.all { this[at + it].toInt() == name[it].code }

        /** Length in seconds and pictures per second, from the header of the picture stream. */
        private fun timesOf(head: ByteArray): Pair<Double?, Double?> {
            val start = (12 until head.size - 44).firstOrNull { head.hasName(it, "strh") && head.hasName(it + 8, "vids") }
                ?: return null to null
            val values = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN)
            fun number(place: Int) = values.getInt(start + 8 + place).toLong() and 0xFFFFFFFFL
            val (scale, rate, count) = Triple(number(20), number(24), number(32))
            if (scale == 0L || rate == 0L) return null to null
            val frameRate = rate.toDouble() / scale
            return (if (count > 0) count / frameRate else null) to frameRate
        }
    }
}

@OptIn(UnstableApi::class)
private typealias Reader = MediaExtractorCompat

/** Reads AVI files only. */
@OptIn(UnstableApi::class)
val aviExtractors = ExtractorsFactory { arrayOf(AviExtractor()) }

/** This picture of a decoder in colours, its shorter side not above [size]. */
private fun Image.toBitmap(format: MediaFormat, size: Int): Bitmap {
    val area = cropRect
    val scale = min(1.0, size.toDouble() / min(area.width(), area.height()))
    val width = max(1, (area.width() * scale).roundToInt())
    val height = max(1, (area.height() * scale).roundToInt())
    fun value(key: String) = if (format.containsKey(key)) format.getInteger(key) else 0
    // Without a note, large pictures have the colours of HD television.
    val isHd = when (value(MediaFormat.KEY_COLOR_STANDARD)) {
        MediaFormat.COLOR_STANDARD_BT709 -> true
        0 -> area.height() >= 720
        else -> false
    }
    val isFull = value(MediaFormat.KEY_COLOR_RANGE) == MediaFormat.COLOR_RANGE_FULL
    val (low, stretch, chroma) = if (isFull) Triple(0, 1.0, 1.0) else Triple(16, 255.0 / 219, 255.0 / 224)
    val red = chroma * if (isHd) 1.5748 else 1.402
    val greenU = chroma * if (isHd) 0.1873 else 0.3441
    val greenV = chroma * if (isHd) 0.4681 else 0.7141
    val blue = chroma * if (isHd) 1.8556 else 1.772
    val (ys, us, vs) = planes
    fun Image.Plane.at(x: Int, y: Int) = buffer.get(y * rowStride + x * pixelStride).toInt() and 0xFF
    val pixels = IntArray(width * height)
    for (row in 0 until height) {
        val y = area.top + row * area.height() / height
        for (column in 0 until width) {
            val x = area.left + column * area.width() / width
            val light = (ys.at(x, y) - low) * stretch
            val (u, v) = us.at(x / 2, y / 2) - 128 to vs.at(x / 2, y / 2) - 128
            pixels[row * width + column] = Color.rgb(
                (light + red * v).roundToInt().coerceIn(0, 255),
                (light - greenU * u - greenV * v).roundToInt().coerceIn(0, 255),
                (light + blue * u).roundToInt().coerceIn(0, 255),
            )
        }
    }
    return Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888).apply { setHasAlpha(false) }
}
