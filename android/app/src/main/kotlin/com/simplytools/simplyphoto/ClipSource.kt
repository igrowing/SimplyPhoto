package com.simplytools.simplyphoto

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener

/** Reads only [length] bytes from [offset] on of a file, as if they were a file: the clip inside a motion photo. */
@OptIn(UnstableApi::class)
class ClipSource(private val file: DataSource, private val offset: Long, private val length: Long) : DataSource {
    override fun open(spec: DataSpec): Long {
        val left = length - spec.position
        val wanted = if (spec.length == C.LENGTH_UNSET.toLong()) left else minOf(spec.length, left)
        return file.open(spec.buildUpon().setPosition(offset + spec.position).setLength(wanted).build())
    }

    override fun read(buffer: ByteArray, start: Int, count: Int) = file.read(buffer, start, count)

    override fun getUri(): Uri? = file.uri

    override fun close() = file.close()

    override fun addTransferListener(listener: TransferListener) = file.addTransferListener(listener)
}
