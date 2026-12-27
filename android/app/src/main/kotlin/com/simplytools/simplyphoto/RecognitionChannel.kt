package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Bitmap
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
import kotlin.math.max
import kotlin.math.min
import org.tensorflow.lite.Interpreter

private const val SIDE = 224

/** Runs the image model on one photo after another, so quietly that the user does not notice it (AUT-14). */
class RecognitionChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("recognition", Process.THREAD_PRIORITY_BACKGROUND).apply { start() }
    private val worker = Handler(thread.looper)

    /** Only used on the worker. */
    private var model: Interpreter? = null

    init {
        MethodChannel(messenger, "simplyphoto/recognition").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "look" -> worker.post { look(call, result) }
            "release" -> worker.post {
                close()
                main.post { result.success(null) }
            }
            else -> result.notImplemented()
        }
    }

    private fun look(call: MethodCall, result: MethodChannel.Result) {
        // Also errors: a phone may lack the memory, or the library for its processor.
        val pixels = runCatching { pixelsOf(Uri.parse(call.argument<String>("uri")!!)) }.getOrElse {
            main.post { result.error("photo", it.javaClass.simpleName, null) }
            return
        }
        runCatching {
            val interpreter = model ?: open(call.argument<String>("model")!!).also { model = it }
            val vector = Array(1) { FloatArray(interpreter.getOutputTensor(0).shape()[1]) }
            interpreter.run(pixels, vector)
            vector[0]
        }.fold(
            { main.post { result.success(it) } },
            {
                close()
                main.post { result.error("model", it.javaClass.simpleName, null) }
            },
        )
    }

    private fun open(asset: String): Interpreter {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val bytes = context.assets.open(key).use { it.readBytes() }
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes)
        return Interpreter(buffer, Interpreter.Options().setNumThreads(2))
    }

    /** The whole photo squeezed into a square, as red, green and blue from 0 to 1. */
    private fun pixelsOf(uri: Uri): ByteBuffer {
        // The decoder only halves well. From about twice the size on, each step takes all pixels into account.
        var bitmap = decodeUpright(context, uri) { width, height ->
            min(1.0, 2.0 * SIDE / max(1, min(width, height)))
        }
        while (bitmap.width > SIDE || bitmap.height > SIDE) {
            bitmap = Bitmap.createScaledBitmap(bitmap, stepFrom(bitmap.width), stepFrom(bitmap.height), true)
        }
        if (bitmap.width != SIDE || bitmap.height != SIDE) {
            bitmap = Bitmap.createScaledBitmap(bitmap, SIDE, SIDE, true)
        }
        val colors = IntArray(SIDE * SIDE)
        bitmap.getPixels(colors, 0, SIDE, 0, 0, SIDE, SIDE)
        val pixels = ByteBuffer.allocateDirect(4 * 3 * colors.size).order(ByteOrder.nativeOrder())
        for (color in colors) {
            for (shift in intArrayOf(16, 8, 0)) pixels.putFloat((color shr shift and 0xFF) / 255f)
        }
        pixels.rewind()
        return pixels
    }

    private fun stepFrom(length: Int) = if (length > SIDE) max(SIDE, (length + 1) / 2) else length

    private fun close() {
        model?.close()
        model = null
    }

    fun dispose() {
        worker.post {
            close()
            thread.quit()
        }
    }
}
