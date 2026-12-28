package com.simplytools.simplyphoto

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.ForwardingExtractorOutput
import androidx.media3.extractor.MpegAudioUtil
import androidx.media3.extractor.TrackOutput
import androidx.media3.extractor.text.SubtitleParser
import androidx.media3.extractor.avi.AviExtractor as Media3AviExtractor

private const val HEADER_BYTES = 4

/** Sound this far away from the time of its chunk is put right, in microseconds. */
private const val TIME_TOLERANCE = 100_000L

/**
 * Reads AVI files as Media3 does, but gives the decoder whole MP3 frames. Many programs cut the sound into pieces of
 * equal size, whatever the frames are. The decoders of Android stop at the first piece that does not begin with one.
 */
@OptIn(UnstableApi::class)
class AviExtractor private constructor(private val reader: Extractor) : Extractor by reader {
    private val sounds = ArrayList<Mp3Frames>()

    constructor() : this(
        Media3AviExtractor(Media3AviExtractor.FLAG_EMIT_RAW_SUBTITLE_DATA, SubtitleParser.Factory.UNSUPPORTED),
    )

    override fun init(output: ExtractorOutput) = reader.init(
        object : ForwardingExtractorOutput(output) {
            override fun track(id: Int, type: Int): TrackOutput {
                val track = super.track(id, type)
                return if (type == C.TRACK_TYPE_AUDIO) Mp3Frames(track).also(sounds::add) else track
            }
        },
    )

    override fun seek(position: Long, timeUs: Long) {
        sounds.forEach(Mp3Frames::reset)
        reader.seek(position, timeUs)
    }
}

/** Passes sound on to [track], MP3 cut into its frames, anything else as it is. */
@OptIn(UnstableApi::class)
private class Mp3Frames(private val track: TrackOutput) : TrackOutput {
    private var isMp3 = false
    private val header = MpegAudioUtil.Header()
    private val next = MpegAudioUtil.Header()

    /** What was read and not passed on yet: the first [size] bytes. */
    private var bytes = ByteArray(2 * MpegAudioUtil.MAX_FRAME_SIZE_BYTES)
    private var size = 0

    /** Whether the bytes begin with a frame. */
    private var isInStep = false

    /** Time of the next frame, not set at the beginning and after a jump. */
    private var time = C.TIME_UNSET

    fun reset() {
        size = 0
        isInStep = false
        time = C.TIME_UNSET
    }

    override fun durationUs(durationUs: Long) = track.durationUs(durationUs)

    override fun format(format: Format) {
        isMp3 = format.sampleMimeType == MimeTypes.AUDIO_MPEG
        track.format(
            // The size in the file is that of its pieces.
            if (isMp3) format.buildUpon().setMaxInputSize(MpegAudioUtil.MAX_FRAME_SIZE_BYTES).build() else format,
        )
    }

    override fun sampleData(input: DataReader, length: Int, allowEndOfInput: Boolean, part: Int): Int {
        if (!isMp3) return track.sampleData(input, length, allowEndOfInput, part)
        // A damaged file can claim any length, so the room grows with what is really there.
        reserve(minOf(length, READ_BYTES))
        val count = input.read(bytes, size, minOf(length, READ_BYTES))
        if (count == C.RESULT_END_OF_INPUT) {
            if (allowEndOfInput) return count
            throw java.io.EOFException()
        }
        size += count
        return count
    }

    override fun sampleData(data: ParsableByteArray, length: Int, part: Int) {
        if (!isMp3) return track.sampleData(data, length, part)
        reserve(length)
        data.readBytes(bytes, size, length)
        size += length
    }

    private fun reserve(count: Int) {
        if (size + count > bytes.size) bytes = bytes.copyOf(maxOf(2 * bytes.size, size + count))
    }

    /** The end of a piece that begins at [timeUs]. */
    override fun sampleMetadata(timeUs: Long, flags: Int, size: Int, offset: Int, crypto: TrackOutput.CryptoData?) {
        if (!isMp3) return track.sampleMetadata(timeUs, flags, size, offset, crypto)
        val isFar = time != C.TIME_UNSET && kotlin.math.abs(timeUs - time) > TIME_TOLERANCE
        if (time == C.TIME_UNSET || isFar) time = timeUs
        var start = 0
        while (start + HEADER_BYTES <= this.size) {
            if (!header.setForHeaderData(intAt(start))) {
                isInStep = false
                start++
                continue
            }
            val end = start + header.frameSize
            if (!isInStep) {
                // Other bytes can look like a frame. Then no second one follows.
                if (end + HEADER_BYTES > this.size) break
                if (!next.setForHeaderData(intAt(end)) || next.sampleRate != header.sampleRate) {
                    start++
                    continue
                }
                isInStep = true
            }
            if (end > this.size) break
            track.sampleData(ParsableByteArray(bytes.copyOfRange(start, end)), header.frameSize)
            track.sampleMetadata(time, C.BUFFER_FLAG_KEY_FRAME, header.frameSize, 0, null)
            time += header.samplesPerFrame * C.MICROS_PER_SECOND / header.sampleRate
            start = end
        }
        bytes.copyInto(bytes, 0, start, this.size)
        this.size -= start
    }

    private fun intAt(place: Int): Int =
        (0 until HEADER_BYTES).fold(0) { value, i -> value shl 8 or (bytes[place + i].toInt() and 0xFF) }

    private companion object {
        const val READ_BYTES = 16 * 1024
    }
}
