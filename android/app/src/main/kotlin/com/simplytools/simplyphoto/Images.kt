package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Rect
import android.media.ExifInterface
import android.net.Uri
import android.util.Log
import java.io.IOException
import java.io.InputStream
import kotlin.math.max
import kotlin.math.min

/** Pixels of one part when a photo is put together. A multiple of every reduction in use. */
private const val PART_WIDTH = 2048
private const val PART_HEIGHT = 1024

/** Points looked at in each direction to see whether a picture is black. */
private const val LOOKS = 32

/**
 * Decodes the photo at [uri], turned as its metadata says (VIE-4) and scaled by what [scaleFor] returns for its width
 * and height. [crop] gives the part to keep, for the scaled size.
 */
fun decodeUpright(
    context: Context,
    uri: Uri,
    crop: ((width: Int, height: Int) -> Rect)? = null,
    scaleFor: (width: Int, height: Int) -> Double,
): Bitmap {
    val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
        val scale = scaleFor(info.size.width, info.size.height)
        val width = max(1, (info.size.width * scale).toInt())
        val height = max(1, (info.size.height * scale).toInt())
        decoder.setTargetSize(width, height)
        if (crop != null) decoder.crop = crop(width, height)
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    }
    if (crop != null || !bitmap.isBlack()) return bitmap
    // Some phones answer with a black picture when they reduce a panorama (VIE-3). Its parts are fine.
    return try {
        decodeFromParts(context, uri, bitmap.width, bitmap.height).also { bitmap.recycle() }
    } catch (e: IOException) {
        Log.w("Images", "A black photo cannot be read in parts", e)
        bitmap
    }
}

/** Whether nothing at all is to be seen. A photo of the night has some noise. */
fun Bitmap.isBlack(): Boolean {
    for (row in 0 until LOOKS) for (column in 0 until LOOKS) {
        val color = getPixel(column * (width - 1) / (LOOKS - 1), row * (height - 1) / (LOOKS - 1))
        if (max(Color.red(color), max(Color.green(color), Color.blue(color))) > 2) return false
    }
    return true
}

private fun decodeFromParts(context: Context, uri: Uri, width: Int, height: Int): Bitmap {
    val orientation = context.contentResolver.openInputStream(uri)?.use(::orientationOf)
        ?: throw IOException("The photo is gone")
    val stored = context.contentResolver.openFileDescriptor(uri, "r")?.use { file ->
        @Suppress("DEPRECATION") // The new form needs Android 12.
        val decoder = BitmapRegionDecoder.newInstance(file.fileDescriptor, false)
            ?: throw IOException("The photo cannot be read in parts")
        try {
            var reduction = 1
            while (max(decoder.width, decoder.height) / (reduction * 2) >= max(width, height)) reduction *= 2
            decoder.readInParts(Rect(0, 0, decoder.width, decoder.height), reduction)
        } finally {
            decoder.recycle()
        }
    } ?: throw IOException("The photo is gone")
    val upright = stored.turned(uprightTurn(orientation))
    val scaled = Bitmap.createScaledBitmap(upright, width, height, true)
    if (scaled !== upright) upright.recycle()
    return scaled
}

/** Reads [area] in parts of full resolution, which are then made smaller by [reduction], a power of 2. */
fun BitmapRegionDecoder.readInParts(area: Rect, reduction: Int): Bitmap {
    val whole = Bitmap.createBitmap(
        max(1, area.width() / reduction), max(1, area.height() / reduction), Bitmap.Config.ARGB_8888,
    )
    whole.setHasAlpha(false)
    val canvas = Canvas(whole)
    for (top in area.top until area.bottom step PART_HEIGHT) for (left in area.left until area.right step PART_WIDTH) {
        val place = Rect(left, top, min(left + PART_WIDTH, area.right), min(top + PART_HEIGHT, area.bottom))
        var part = decodeRegion(place, null) ?: throw IOException("A part of the photo cannot be read")
        var remaining = reduction
        while (remaining > 1) {
            // Halved each time, as a larger step would leave out pixels.
            val half = Bitmap.createScaledBitmap(part, max(1, part.width / 2), max(1, part.height / 2), true)
            if (half !== part) part.recycle()
            part = half
            remaining /= 2
        }
        canvas.drawBitmap(
            part, ((left - area.left) / reduction).toFloat(), ((top - area.top) / reduction).toFloat(), null,
        )
        part.recycle()
    }
    return whole
}

/** The orientation the photo in [input] notes. */
fun orientationOf(input: InputStream): Int =
    ExifInterface(input).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)

/** Turns the pixels as they are stored into the upright photo. */
fun uprightTurn(orientation: Int) = Matrix().apply {
    when (orientation) {
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
        ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
        ExifInterface.ORIENTATION_TRANSPOSE -> { setRotate(90f); postScale(-1f, 1f) }
        ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
        ExifInterface.ORIENTATION_TRANSVERSE -> { setRotate(-90f); postScale(-1f, 1f) }
        ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(-90f)
    }
}

/** This picture after [turn]. The original is given up. */
fun Bitmap.turned(turn: Matrix): Bitmap {
    if (turn.isIdentity) return this
    val turned = Bitmap.createBitmap(this, 0, 0, width, height, turn, false)
    if (turned !== this) recycle()
    return turned
}
