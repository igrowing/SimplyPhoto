package com.simplytools.simplyphoto

import android.app.Activity
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger

/** What the library needs, with a screen or without one. [activity] is `null` in the background. */
class LibraryChannels(context: Context, messenger: BinaryMessenger, activity: Activity?) {
    val access = AccessChannel(context, messenger, activity)
    val background = BackgroundChannel(context, messenger)
    private val media = MediaChannel(context, messenger)
    private val recognition = RecognitionChannel(context, messenger)
    private val problems = ProblemsChannel(context, messenger)

    init {
        DeviceChannel(context, messenger)
    }

    fun dispose() {
        background.dispose()
        media.dispose()
        recognition.dispose()
        problems.dispose()
    }
}
