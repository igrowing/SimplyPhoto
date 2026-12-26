package com.simplytools.simplyphoto

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.service.dreams.DreamService
import android.util.Log
import android.widget.ImageView
import kotlin.concurrent.thread
import kotlin.math.min

/** The screen saver: one photo, the last one chosen in the viewer (VIE-28). */
class PhotoDream : DreamService() {
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isFullscreen = true
        isInteractive = false
        val view = ImageView(this).apply {
            setBackgroundColor(Color.BLACK)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        setContentView(view)
        val uri = chosen(this)?.let(Uri::parse) ?: return
        val screen = resources.displayMetrics
        thread {
            // A photo that is gone leaves the screen black (VIE-29).
            val photo = runCatching {
                decodeUpright(this, uri) { width, height ->
                    min(1.0, min(screen.widthPixels.toDouble() / width, screen.heightPixels.toDouble() / height))
                }
            }.onFailure { Log.w("PhotoDream", "No photo to show: ${it.javaClass.simpleName}") }.getOrNull()
            view.post { view.setImageBitmap(photo) }
        }
    }

    companion object {
        private const val KEY = "photo"

        private fun preferences(context: Context) = context.getSharedPreferences("screen_saver", Context.MODE_PRIVATE)

        /** Remembers the photo to show, null for none. */
        fun choose(context: Context, uri: Uri?) = preferences(context).edit().putString(KEY, uri?.toString()).apply()

        /** Address of the photo to show. */
        fun chosen(context: Context): String? = preferences(context).getString(KEY, null)
    }
}
