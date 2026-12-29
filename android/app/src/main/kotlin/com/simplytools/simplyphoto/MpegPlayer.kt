package com.simplytools.simplyphoto

import android.graphics.Rect
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.PlaybackParams
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import io.flutter.view.TextureRegistry.SurfaceProducer
import kotlin.math.min

/** Sound the system may hold in advance, in seconds as they are heard. */
private const val SOUND_AHEAD = 0.4

/** The highest speed. Then the system uses up the sound so many times faster. */
private const val MOST_SPEED = 3.0

/** Sound that is this many seconds away from its place is left out, or silence is put before it. */
private const val SOUND_TOLERANCE = 0.03

/** How often the position is told, in seconds. */
private const val REPORT_STEP = 0.1

/** A late picture is left out, but one is shown at least this often, in seconds. */
private const val LONGEST_STILL = 0.25

/**
 * Plays an [MpegVideo] on [producer]. All work is done on a thread of its own. The sound sets the pace, as a gap in it
 * is noticed most. [report] is called on that thread.
 */
class MpegPlayer(
    private val video: MpegVideo,
    private val producer: SurfaceProducer,
    private val audio: AudioManager,
    private val report: (PlayerState) -> Unit,
) : VideoPlayer {
    private val thread = HandlerThread("mpeg").apply { start() }
    private val handler = Handler(thread.looper)

    /** Two, as the system may still read one while the next picture is written. */
    private val bitmaps = Array(2) { video.createBitmap() }
    private var bitmap = 0

    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(attributes)
        .setOnAudioFocusChangeListener({ change -> if (change < 0 && isPlaying) pauseNow() }, handler)
        .build()
    private var track: AudioTrack? = null

    private var isPlaying = false
    private var isEnded = false
    private var speed = 1.0

    /** Time of the decoded picture that waits to be shown, below 0 if there is no more. */
    private var next = 0.0

    /** Position when the clock was set, and the clock's time then. */
    private var base = 0.0
    private var baseClock = 0.0
    private var lastDrawn = 0.0
    private var lastReport = 0.0

    /** Samples of each side given to the track since the clock was set. */
    private var written = 0L
    private val samples = ShortArray(MPEG_SAMPLES)
    private var samplesLeft = 0

    /** Samples to be left silent before those in [samples]. */
    private var silence = 0
    private val quiet = ShortArray(MPEG_SAMPLES)
    private val ticker = Runnable { guard(::tick) }

    init {
        handler.post {
            guard {
                track = if (video.sampleRate > 0) createTrack() else null
                moveTo(0.0)
            }
        }
    }

    override fun play() = post { if (!isPlaying) playNow() }

    override fun pause() = post { if (isPlaying) pauseNow() }

    override fun setSpeed(speed: Double) = post {
        // Without sound the clock goes on from here at the new speed.
        if (track == null) {
            base = position()
            baseClock = clock()
        }
        track?.playbackParams = PlaybackParams().setSpeed(speed.toFloat()).setPitch(1f)
        this.speed = speed
        handler.removeCallbacks(ticker)
        tick()
    }

    /** Moves to [position]. Only the last one asked for counts, as a finger on the bar asks many times. */
    override fun seek(position: Double) {
        handler.removeCallbacksAndMessages(SEEK)
        handler.postAtTime({ guard { moveTo(position) } }, SEEK, SystemClock.uptimeMillis())
    }

    /** Ends the thread, then calls [onClosed] on it. */
    override fun close(onClosed: () -> Unit) {
        handler.post {
            isPlaying = false
            handler.removeCallbacksAndMessages(null)
            audio.abandonAudioFocusRequest(focus)
            track?.release()
            video.close()
            onClosed()
            thread.quit()
        }
    }

    /** Waits until [close] is done. */
    override fun await() = thread.join(1000)

    private fun post(work: () -> Unit) {
        handler.post { guard(work) }
    }

    /** The outer edge of the work on the thread. */
    private fun guard(work: () -> Unit) {
        try {
            work()
        } catch (e: RuntimeException) {
            Log.w("MpegPlayer", "The video broke off", e)
            isPlaying = false
            handler.removeCallbacks(ticker)
            tell(hasFailed = true)
        }
    }

    private fun createTrack(): AudioTrack? = try {
        AudioTrack.Builder()
            .setAudioAttributes(attributes)
            .setAudioFormat(
                AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(video.sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build(),
            )
            .setBufferSizeInBytes((video.sampleRate * SOUND_AHEAD * MOST_SPEED).toInt() * 4)
            .build()
    } catch (e: UnsupportedOperationException) {
        Log.w("MpegPlayer", "The video is played without sound", e)
        null
    }

    private fun clock() = SystemClock.elapsedRealtimeNanos() / 1e9

    /** The sound that was heard since the clock was set tells the position, also while it is paused. */
    private fun position(): Double {
        val sound = track ?: return if (isPlaying) base + (clock() - baseClock) * speed else base
        return base + (sound.playbackHeadPosition.toLong() and 0xFFFFFFFFL).toDouble() / video.sampleRate
    }

    private fun playNow() {
        if (isEnded) moveTo(0.0)
        // In a call, for instance, no video is played.
        if (track != null && audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return tell()
        isPlaying = true
        baseClock = clock()
        lastDrawn = baseClock
        track?.play()
        tick()
    }

    private fun pauseNow() {
        val position = position()
        isPlaying = false
        handler.removeCallbacks(ticker)
        audio.abandonAudioFocusRequest(focus)
        // What the track still holds goes on with it.
        track?.pause() ?: run { base = position }
        tell()
    }

    private fun moveTo(position: Double) {
        val wasPlaying = isPlaying
        isPlaying = false
        handler.removeCallbacks(ticker)
        track?.run {
            pause()
            flush()
        }
        written = 0
        samplesLeft = 0
        silence = 0
        isEnded = false
        val found = video.seek(position.coerceIn(0.0, video.length))
        check(found >= 0) { "The video has no picture there" }
        base = found
        draw()
        next = video.nextFrame()
        isPlaying = wasPlaying
        baseClock = clock()
        if (isPlaying) {
            track?.play()
            tick()
        } else {
            tell()
        }
    }

    private fun tick() {
        if (!isPlaying) return
        fillTrack()
        val now = position()
        val frame = 1 / video.frameRate
        while (next in 0.0..now) {
            // After a long delay the pictures in between are only decoded.
            if (now < next + 2 * frame * speed || clock() - lastDrawn > LONGEST_STILL) draw()
            next = video.nextFrame()
        }
        if (next < 0 && now >= video.length) {
            pauseNow()
            isEnded = true
            return tell()
        }
        if (clock() - lastReport >= REPORT_STEP) tell()
        val wait = (if (next < 0) frame else next - now) / speed
        handler.postDelayed(ticker, (min(wait, SOUND_AHEAD / 8) * 1000).toLong().coerceAtLeast(1))
    }

    /** Fills the track. After the last sound silence follows, as the track is the clock. */
    private fun fillTrack() {
        val sound = track ?: return
        while (true) {
            if (samplesLeft == 0) nextSound()
            val (from, count) = if (silence > 0) quiet to min(silence, quiet.size) else samples to samplesLeft
            val offset = if (silence > 0) 0 else samples.size - samplesLeft
            val taken = sound.write(from, offset, count, AudioTrack.WRITE_NON_BLOCKING)
            check(taken >= 0) { "The sound stopped with $taken" }
            if (silence > 0) silence -= taken else samplesLeft -= taken
            written += taken / 2
            if (taken < count) return
        }
    }

    /** Decodes sound into [samples], and sees to it that it is heard at its time. */
    private fun nextSound() {
        val place = base + written.toDouble() / video.sampleRate
        var time = video.nextSamples(samples)
        while (time >= 0 && time < place - SOUND_TOLERANCE) time = video.nextSamples(samples)
        if (time < 0) {
            samples.fill(0)
        } else if (time > place + SOUND_TOLERANCE) {
            // At most to the end. A wrong time must not silence the rest of the video.
            silence = min((min(time - place, video.length) * video.sampleRate).toLong() * 2, Int.MAX_VALUE - 1L).toInt()
        }
        samplesLeft = samples.size
    }

    /** Shows the picture decoded last. */
    private fun draw() {
        val picture = bitmaps[bitmap]
        val surface = producer.surface
        // Without a surface the app is not visible.
        if (!surface.isValid || !video.copyFrame(picture)) return
        bitmap = 1 - bitmap
        val canvas = surface.lockHardwareCanvas()
        try {
            canvas.drawBitmap(picture, null, Rect(0, 0, canvas.width, canvas.height), null)
        } finally {
            surface.unlockCanvasAndPost(canvas)
        }
        lastDrawn = clock()
    }

    private fun tell(hasFailed: Boolean = false) {
        lastReport = clock()
        val position = if (isEnded) video.length else position().coerceIn(0.0, video.length)
        report(PlayerState(position, isPlaying, isEnded, hasFailed))
    }

    private companion object {
        val SEEK = Any()
    }
}
