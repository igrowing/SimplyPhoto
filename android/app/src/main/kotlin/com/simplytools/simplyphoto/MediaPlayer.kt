package com.simplytools.simplyphoto

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MediaSource
import io.flutter.view.TextureRegistry.SurfaceProducer
import java.io.IOException

/** How often the position is told, in milliseconds. */
private const val REPORT_STEP = 100L

/**
 * Plays the video [uri] on [producer], with the decoders of the phone. [sources] says how the file is read. Lives on the
 * main thread. [onOpen] is called once,
 * with the player when it is ready or with the reason why it cannot be. [report] is called from then on.
 */
@OptIn(UnstableApi::class)
class MediaPlayer(
    context: Context,
    uri: Uri,
    sources: MediaSource.Factory,
    private val producer: SurfaceProducer,
    private val onOpen: (Result<MediaPlayer>) -> Unit,
    private val report: (PlayerState) -> Unit,
) : VideoPlayer, Player.Listener, SurfaceProducer.Callback {
    private val main = Handler(Looper.getMainLooper())
    private val player = ExoPlayer.Builder(context, sources).build()
    private var isOpen = false
    private var isClosed = false
    private val ticker = object : Runnable {
        override fun run() {
            tell()
            main.postDelayed(this, REPORT_STEP)
        }
    }

    /** Seconds. */
    val length get() = if (player.duration == C.TIME_UNSET) 0.0 else player.duration / 1000.0

    /** Width divided by height as it is meant to be seen. */
    var aspect = 1.0
        private set

    /** Quarter turns clockwise that Flutter has to make, as phones store upright videos lying on their side. */
    var turns = 0
        private set

    init {
        producer.setCallback(this)
        val attributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build()
        player.setAudioAttributes(attributes, /* handleAudioFocus = */ true)
        player.addListener(this)
        player.setVideoSurface(producer.surface)
        player.setMediaItem(MediaItem.fromUri(uri))
        player.prepare()
    }

    override fun onPlaybackStateChanged(state: Int) {
        if (isClosed) return
        if (state == Player.STATE_READY && !isOpen) {
            isOpen = true
            val format = player.videoFormat
            // Without a decoder for the picture only the sound would play.
            if (format == null || format.width <= 0 || format.height <= 0) {
                return onOpen(Result.failure(IOException("The video has no picture")))
            }
            aspect = format.width * format.pixelWidthHeightRatio.toDouble() / format.height
            if (format.rotationDegrees % 180 != 0) aspect = 1 / aspect
            if (!producer.handlesCropAndRotation()) turns = format.rotationDegrees / 90
            onOpen(Result.success(this))
        } else if (state == Player.STATE_ENDED && isOpen) {
            player.pause()
            tell()
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        if (isClosed) return
        Log.w("MediaPlayer", "The video broke off", error)
        main.removeCallbacks(ticker)
        if (isOpen) return tell(hasFailed = true)
        isOpen = true
        onOpen(Result.failure(error))
    }

    /** Also when the system takes the sound away, such as for a call. */
    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        main.removeCallbacks(ticker)
        if (isOpen && !isClosed) if (playWhenReady) ticker.run() else tell()
    }

    override fun play() {
        if (player.playbackState == Player.STATE_ENDED) player.seekTo(0)
        player.play()
    }

    override fun pause() = player.pause()

    override fun setSpeed(speed: Double) = player.setPlaybackSpeed(speed.toFloat())

    override fun seek(position: Double) = player.seekTo((position * 1000).toLong())

    private fun tell(hasFailed: Boolean = false) {
        val isEnded = player.playbackState == Player.STATE_ENDED
        val position = if (isEnded) length else player.currentPosition / 1000.0
        report(PlayerState(position, player.playWhenReady && !isEnded && !hasFailed, isEnded, hasFailed))
    }

    override fun onSurfaceAvailable() = player.setVideoSurface(producer.surface)

    override fun onSurfaceCleanup() = player.setVideoSurface(null)

    override fun close(onClosed: () -> Unit) {
        isClosed = true
        main.removeCallbacks(ticker)
        player.release()
        onClosed()
    }

    /** [close] is done when it returns. */
    override fun await() = Unit
}
