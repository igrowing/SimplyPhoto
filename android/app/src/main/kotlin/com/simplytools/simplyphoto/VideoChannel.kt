package com.simplytools.simplyphoto

import android.content.Context
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** Plays MPEG-1 and AVI videos for the viewer. Each has the number of its texture. */
class VideoChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) {
    private val main = Handler(Looper.getMainLooper())
    private val opener = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "simplyphoto/video")
    private val players = HashMap<Long, Pair<VideoPlayer, TextureRegistry.SurfaceProducer>>()
    private var isDisposed = false

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "open") return open(Uri.parse(call.arguments as String), result)
        val player = players[call.argument<Number>("id")!!.toLong()]?.first
        // It may have been closed a moment ago.
        when (call.method) {
            "play" -> player?.play()
            "pause" -> player?.pause()
            "speed" -> player?.setSpeed(call.argument<Double>("speed")!!)
            "seek" -> player?.seek(call.argument<Int>("position")!! / 1000.0)
            "close" -> close(call.argument<Number>("id")!!.toLong())
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    /** Answers null if the file is neither an MPEG-1 nor an AVI video. */
    private fun open(uri: Uri, result: MethodChannel.Result) = opener.execute {
        // The outer edge of the task: whatever goes wrong is reported to Dart.
        val opened = runCatching { MpegVideo.open(context, uri) to (AviVideo.open(context, uri) != null) }
        main.post {
            opened.mapCatching { (video, isAvi) ->
                when {
                    isDisposed -> result.success(null).also { video?.close() }
                    video != null -> result.success(start(video))
                    isAvi -> startAvi(uri, result)
                    else -> result.success(null)
                }
            }.onFailure { fail(it, result) }
        }
    }

    private fun fail(reason: Throwable, result: MethodChannel.Result) =
        result.error(reason.javaClass.simpleName, "The video cannot be opened", null)

    /** Answers when the first picture is there. */
    private fun startAvi(uri: Uri, result: MethodChannel.Result) {
        val producer = textures.createSurfaceProducer()
        val id = producer.id()
        val onOpen = { opened: Result<AviPlayer> ->
            opened.fold(
                { result.success(mapOf("id" to id, "length" to millis(it.length), "aspect" to it.aspect)) },
                {
                    close(id)
                    fail(it, result)
                },
            )
        }
        players[id] = AviPlayer(context, uri, producer, onOpen) { state -> tell(id, state) } to producer
    }

    private fun start(video: MpegVideo): Map<String, Any> {
        val producer = textures.createSurfaceProducer()
        producer.setSize(video.width, video.height)
        val id = producer.id()
        // Read before the player has the video for itself.
        val answer = mapOf("id" to id, "length" to millis(video.length), "aspect" to video.aspect)
        val audio = context.getSystemService(AudioManager::class.java)
        players[id] = MpegPlayer(video, producer, audio) { state -> main.post { tell(id, state) } } to producer
        return answer
    }

    private fun millis(seconds: Double) = (seconds * 1000).roundToInt()

    private fun tell(id: Long, state: PlayerState) {
        if (id !in players) return
        channel.invokeMethod(
            "state",
            mapOf(
                "id" to id, "position" to millis(state.position), "playing" to state.isPlaying,
                "ended" to state.isEnded, "failed" to state.hasFailed,
            ),
        )
    }

    private fun close(id: Long) {
        val (player, producer) = players.remove(id) ?: return
        player.close { main.post(producer::release) }
    }

    fun dispose() {
        isDisposed = true
        channel.setMethodCallHandler(null)
        opener.shutdown()
        // The textures go with the engine, so nobody may draw on them any more.
        for ((player, producer) in players.values) {
            player.close {}
            player.await()
            producer.release()
        }
        players.clear()
    }
}
