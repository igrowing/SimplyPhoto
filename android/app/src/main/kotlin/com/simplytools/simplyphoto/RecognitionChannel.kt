package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import org.tensorflow.lite.Interpreter

private const val SIDE = 224

/** Longer side of the photo from which faces are cut out. */
private const val FACE_PHOTO = 2000

/** Finds less sure than this are not worth the way to Dart, which decides. */
private const val LOWEST_SCORE = 0.5f

/** Runs the models on one photo after another, so quietly that the user does not notice it (AUT-14). */
class RecognitionChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("recognition", Process.THREAD_PRIORITY_BACKGROUND).apply { start() }
    private val worker = Handler(thread.looper)

    /** The open models by their asset. This and the rest below is only used on the worker. */
    private val models = HashMap<String, Interpreter>()

    /** The photo whose faces were found last, with its address. */
    private var facePhoto: Pair<String, Bitmap>? = null

    init {
        MethodChannel(messenger, "simplyphoto/recognition").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "look" -> worker.post { answer(call, result, { pixelsOf(call) }, { look(call, it) }) }
            "findFaces" -> worker.post { answer(call, result, { readFacePhoto(call) }, { findFaces(call, it) }) }
            "compareFaces" -> worker.post { answer(call, result, { cutFaces(call) }, { compareFaces(call, it) }) }
            "release" -> worker.post {
                close()
                main.post { result.success(null) }
            }
            else -> result.notImplemented()
        }
    }

    private fun uriOf(call: MethodCall) = Uri.parse(call.argument<String>("uri")!!)

    /** Reads the photo and runs the model on it. The answer tells which of both failed. */
    private fun <T> answer(call: MethodCall, result: MethodChannel.Result, read: () -> T, run: (T) -> Any) {
        // Also errors: a phone may lack the memory, or the library for its processor.
        val photo = runCatching(read).getOrElse {
            main.post { result.error("photo", it.javaClass.simpleName, null) }
            return
        }
        runCatching { run(photo) }.fold(
            { main.post { result.success(it) } },
            {
                close()
                main.post { result.error("model", it.javaClass.simpleName, null) }
            },
        )
    }

    private fun modelOf(call: MethodCall): Interpreter {
        val asset = call.argument<String>("model")!!
        return models.getOrPut(asset) { open(asset) }
    }

    private fun look(call: MethodCall, pixels: ByteBuffer): FloatArray {
        val interpreter = modelOf(call)
        val vector = Array(1) { FloatArray(interpreter.getOutputTensor(0).shape()[1]) }
        interpreter.run(pixels, vector)
        return vector[0]
    }

    private fun readFacePhoto(call: MethodCall): Bitmap {
        facePhoto?.second?.recycle()
        facePhoto = null
        val photo = decodeUpright(context, uriOf(call)) { width, height ->
            min(1.0, FACE_PHOTO.toDouble() / max(1, max(width, height)))
        }
        facePhoto = call.argument<String>("uri")!! to photo
        return photo
    }

    /** All finds with their numbers, in pixels of a photo of the given width and height. */
    private fun findFaces(call: MethodCall, photo: Bitmap): Map<String, Any> {
        val interpreter = modelOf(call)
        val (_, side) = interpreter.getInputTensor(0).shape()
        val scale = min(1f, side.toFloat() / max(photo.width, photo.height))
        val square = drawn(photo, Matrix().apply { setScale(scale, scale) }, side)
        val (rows, values) = interpreter.getOutputTensor(0).shape()
        val finds = ByteBuffer.allocateDirect(4 * rows * values).order(ByteOrder.nativeOrder())
        interpreter.run(colorsOf(square, 1f), finds)
        square.recycle()
        finds.rewind()
        val numbers = FloatArray(rows * values).also { finds.asFloatBuffer().get(it) }
        val chosen = (0 until rows).filter { numbers[it * values] >= LOWEST_SCORE }
        val faces = FloatArray(chosen.size * values) {
            val value = numbers[chosen[it / values] * values + it % values]
            if (it % values == 0) value else value / scale
        }
        return mapOf("width" to photo.width, "height" to photo.height, "faces" to faces)
    }

    /** The picture of each face, turned and scaled as the call says. */
    private fun cutFaces(call: MethodCall): List<ByteBuffer> {
        val (uri, photo) = facePhoto ?: throw IllegalStateException("No photo")
        check(uri == call.argument<String>("uri")) { "Another photo" }
        val side = call.argument<Int>("side")!!
        return call.argument<DoubleArray>("places")!!.toList().chunked(6).map { place ->
            val turn = Matrix().apply { setValues(FloatArray(9) { if (it < 6) place[it].toFloat() else (it / 8).toFloat() }) }
            val face = drawn(photo, turn, side)
            colorsOf(face, 1f).also { face.recycle() }
        }
    }

    private fun compareFaces(call: MethodCall, faces: List<ByteBuffer>): FloatArray {
        val interpreter = modelOf(call)
        val vectors = faces.map { face ->
            Array(1) { FloatArray(interpreter.getOutputTensor(0).shape()[1]) }.also { interpreter.run(face, it) }[0]
        }
        return FloatArray(vectors.sumOf { it.size }) { vectors[it / vectors[0].size][it % vectors[0].size] }
    }

    /** A black square of [side] pixels with the [photo] after [turn]. */
    private fun drawn(photo: Bitmap, turn: Matrix, side: Int): Bitmap {
        val square = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(square)
        canvas.drawColor(Color.BLACK)
        val values = FloatArray(9).also(turn::getValues)
        // Drawing takes four pixels into account. The part that is needed is halved before, until that is enough.
        var scale = hypot(values[Matrix.MSCALE_X], values[Matrix.MSKEW_Y])
        val back = Matrix().also(turn::invert)
        val area = RectF(0f, 0f, side.toFloat(), side.toFloat()).also(back::mapRect)
        val left = area.left.toInt().coerceIn(0, photo.width - 1)
        val top = area.top.toInt().coerceIn(0, photo.height - 1)
        val right = (area.right.toInt() + 1).coerceIn(left + 1, photo.width)
        val bottom = (area.bottom.toInt() + 1).coerceIn(top + 1, photo.height)
        var part = photo
        val place = Matrix(turn)
        if (scale < 0.5f) {
            part = Bitmap.createBitmap(photo, left, top, right - left, bottom - top)
            place.preTranslate(left.toFloat(), top.toFloat())
            while (scale < 0.5f && part.width > 1 && part.height > 1) {
                val half = Bitmap.createScaledBitmap(part, part.width / 2, part.height / 2, true)
                place.preScale(part.width.toFloat() / half.width, part.height.toFloat() / half.height)
                if (part !== photo) part.recycle()
                part = half
                scale *= 2
            }
        }
        canvas.drawBitmap(part, place, Paint(Paint.FILTER_BITMAP_FLAG))
        if (part !== photo) part.recycle()
        return square
    }

    /** Red, green and blue of each pixel, from 0 to 255 times [scale]. */
    private fun colorsOf(square: Bitmap, scale: Float): ByteBuffer {
        val colors = IntArray(square.width * square.height)
        square.getPixels(colors, 0, square.width, 0, 0, square.width, square.height)
        val numbers = FloatArray(3 * colors.size) { (colors[it / 3] shr (16 - 8 * (it % 3)) and 0xFF) * scale }
        val pixels = ByteBuffer.allocateDirect(4 * numbers.size).order(ByteOrder.nativeOrder())
        pixels.asFloatBuffer().put(numbers)
        return pixels
    }

    private fun open(asset: String): Interpreter {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val bytes = context.assets.open(key).use { it.readBytes() }
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes)
        return Interpreter(buffer, Interpreter.Options().setNumThreads(2))
    }

    /** The whole photo squeezed into a square, as red, green and blue from 0 to 1. */
    private fun pixelsOf(call: MethodCall): ByteBuffer {
        // Decoding takes longer than the models, so the photo is used that was read for the faces, once.
        val read = facePhoto?.takeIf { it.first == call.argument<String>("uri") }?.second
        facePhoto = null
        // The decoder only halves well. From about twice the size on, each step takes all pixels into account.
        var bitmap = read ?: decodeUpright(context, uriOf(call)) { width, height ->
            min(1.0, 2.0 * SIDE / max(1, min(width, height)))
        }
        while (bitmap.width > SIDE || bitmap.height > SIDE) {
            bitmap = Bitmap.createScaledBitmap(bitmap, stepFrom(bitmap.width), stepFrom(bitmap.height), true)
        }
        if (bitmap.width != SIDE || bitmap.height != SIDE) {
            bitmap = Bitmap.createScaledBitmap(bitmap, SIDE, SIDE, true)
        }
        return colorsOf(bitmap, 1 / 255f)
    }

    private fun stepFrom(length: Int) = if (length > SIDE) max(SIDE, (length + 1) / 2) else length

    private fun close() {
        models.values.forEach(Interpreter::close)
        models.clear()
        facePhoto?.second?.recycle()
        facePhoto = null
    }

    fun dispose() {
        worker.post {
            close()
            thread.quit()
        }
    }
}
