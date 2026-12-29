package com.simplytools.simplyphoto

/** What the app has to know of a [VideoPlayer]. [position] is in seconds. */
data class PlayerState(val position: Double, val isPlaying: Boolean, val isEnded: Boolean, val hasFailed: Boolean)

/** Plays a video that the player of Flutter cannot play. */
interface VideoPlayer {
    fun play()

    fun pause()

    /** Plays at [speed] times the usual speed. Voices keep their pitch. */
    fun setSpeed(speed: Double)

    /** Moves to [position] in seconds. */
    fun seek(position: Double)

    /** Ends playing, then calls [onClosed] when nothing is drawn any more. */
    fun close(onClosed: () -> Unit)

    /** Waits until [close] is done. */
    fun await()
}
