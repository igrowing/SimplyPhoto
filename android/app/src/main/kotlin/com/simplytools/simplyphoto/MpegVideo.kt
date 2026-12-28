package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Samples of both sides that [MpegVideo.nextSamples] gives at once. */
const val MPEG_SAMPLES = 1152 * 2

/** Where in a video the picture for the gallery is looked for, as parts of its length. The start is often black. */
private val PREVIEW_PLACES = doubleArrayOf(0.1, 0.3, 0.6)

/**
 * An MPEG-1 video, which Android itself cannot read. The decoder comes with the app (`src/main/cpp`). Not to be used by
 * two threads at once.
 */
class MpegVideo private constructor(private var handle: Long) : AutoCloseable {
    val width: Int
    val height: Int

    /** Width divided by height as it is meant to be seen. */
    val aspect: Double
    val frameRate: Double

    /** Seconds. */
    val length: Double

    /** Samples per second of each side, 0 without sound. */
    val sampleRate: Int

    init {
        val values = values(handle)
        width = values[0].toInt()
        height = values[1].toInt()
        aspect = values[0] / (values[1] * values[2])
        frameRate = values[3]
        length = values[4]
        sampleRate = values[5].toInt()
    }

    /** Decodes the next picture. Returns its time in seconds, below 0 at the end. */
    fun nextFrame(): Double = nextFrame(handle)

    /** A bitmap for [copyFrame]. */
    fun createBitmap(): Bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { setHasAlpha(false) }

    /** Copies the picture decoded last. Returns false if there is none. */
    fun copyFrame(bitmap: Bitmap): Boolean = copyFrame(handle, bitmap)

    /** Decodes the next [MPEG_SAMPLES] into [out]. Returns their time in seconds, below 0 at the end. */
    fun nextSamples(out: ShortArray): Double = nextSamples(handle, out)

    /** Moves to [time] in seconds and decodes the picture there. Returns its time, below 0 if there is none. */
    fun seek(time: Double): Double = seek(handle, time)

    /** A picture that says something about the video, its shorter side not above [size]. */
    fun preview(size: Int): Bitmap {
        val bitmap = createBitmap()
        val isFound = PREVIEW_PLACES.any { seek(length * it) >= 0 && copyFrame(bitmap) && !bitmap.isBlack() }
        // A video that is black everywhere has a black picture.
        if (!isFound && (seek(0.0) < 0 || !copyFrame(bitmap))) throw IOException("The video has no picture")
        val scale = min(1.0, size / min(height * aspect, height.toDouble()))
        val (scaledWidth, scaledHeight) = (height * aspect * scale).roundToInt() to (height * scale).roundToInt()
        return Bitmap.createScaledBitmap(bitmap, max(1, scaledWidth), max(1, scaledHeight), true)
    }

    override fun close() {
        if (handle != 0L) close(handle)
        handle = 0
    }

    private external fun values(handle: Long): DoubleArray
    private external fun nextFrame(handle: Long): Double
    private external fun copyFrame(handle: Long, bitmap: Bitmap): Boolean
    private external fun nextSamples(handle: Long, out: ShortArray): Double
    private external fun seek(handle: Long, time: Double): Double
    private external fun close(handle: Long)

    companion object {
        init {
            System.loadLibrary("simplyphoto_mpeg")
        }

        /** Null if the file is no MPEG-1 video. That takes a few bytes to see. */
        fun open(context: Context, uri: Uri): MpegVideo? {
            val file = context.contentResolver.openFileDescriptor(uri, "r") ?: throw IOException("The video is gone")
            val handle = open(file.detachFd())
            return if (handle == 0L) null else MpegVideo(handle)
        }

        /** Takes the file over. */
        @JvmStatic
        private external fun open(fd: Int): Long
    }
}
