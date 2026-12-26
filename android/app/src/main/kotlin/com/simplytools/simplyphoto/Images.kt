package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.graphics.Rect
import android.net.Uri
import kotlin.math.max

/**
 * Decodes the photo at [uri], turned as its metadata says (VIE-4) and scaled by what [scaleFor] returns for its width
 * and height. [crop] gives the part to keep, for the scaled size.
 */
fun decodeUpright(
    context: Context,
    uri: Uri,
    crop: ((width: Int, height: Int) -> Rect)? = null,
    scaleFor: (width: Int, height: Int) -> Double,
): Bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
    val scale = scaleFor(info.size.width, info.size.height)
    val width = max(1, (info.size.width * scale).toInt())
    val height = max(1, (info.size.height * scale).toInt())
    decoder.setTargetSize(width, height)
    if (crop != null) decoder.crop = crop(width, height)
    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
}
