// Reads an MPEG-1 file with pl_mpeg. Free of Android, so that it can be tried with damaged files on its own.

#ifndef MPEG_FILE_H
#define MPEG_FILE_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define PLM_NO_STDIO
#define PL_MPEG_IMPLEMENTATION
#include "pl_mpeg.h"

#define PROBE_BYTES (1024 * 1024)

/** How often to go on after damaged data, before giving up. */
#define MAX_DAMAGED 256

typedef struct {
    int fd;
    off_t position;
} source_t;

/** Picture and sound read the file apart from each other, so that neither has to keep what the other one skips. */
typedef struct {
    int fd;
    source_t sources[2];
    plm_t *video;
    plm_t *audio;
    plm_frame_t *frame;
    double duration;
    double start;
    int empty_frames;
} mpeg_t;

static void source_load(plm_buffer_t *buffer, void *user) {
    source_t *source = user;
    plm_buffer_discard_read_bytes(buffer);
    size_t room = buffer->capacity - buffer->length;
    if (room == 0) return;
    ssize_t count = pread(source->fd, buffer->bytes + buffer->length, room, source->position);
    if (count <= 0) {
        buffer->has_ended = TRUE;
        return;
    }
    source->position += count;
    buffer->length += count;
}

static void source_seek(plm_buffer_t *buffer, size_t offset, void *user) {
    PLM_UNUSED(buffer);
    ((source_t *) user)->position = (off_t) offset;
}

static size_t source_tell(plm_buffer_t *buffer, void *user) {
    PLM_UNUSED(buffer);
    return ((source_t *) user)->position;
}

static plm_t *open_stream(mpeg_t *self, int index, size_t size) {
    self->sources[index].fd = self->fd;
    plm_t *stream = plm_create_with_buffer(
        plm_buffer_create_with_callbacks(source_load, source_seek, source_tell, size, &self->sources[index]), TRUE);
    // The header may promise streams that are not there.
    plm_probe(stream, PROBE_BYTES);
    plm_rewind(stream);
    return stream;
}

/** MPEG-2 has an extension right after the header of the picture stream. */
static int is_mpeg2(plm_buffer_t *buffer) {
    size_t before = buffer->bit_index;
    int discards = buffer->discard_read_bytes;
    buffer->discard_read_bytes = FALSE;
    plm_buffer_find_start_code(buffer, PLM_START_SEQUENCE);
    int code = plm_buffer_next_start_code(buffer);
    buffer->bit_index = before;
    buffer->discard_read_bytes = discards;
    return code == PLM_START_EXTENSION;
}

static void mpeg_close(mpeg_t *self) {
    if (self->video) plm_destroy(self->video);
    if (self->audio) plm_destroy(self->audio);
    close(self->fd);
    free(self);
}

/** Moves the sound to the last packet before [time], 0 for the first one. */
static void seek_audio(mpeg_t *self, double time) {
    plm_t *audio = self->audio;
    if (!audio) return;
    int type = audio->audio_packet_type;
    plm_packet_t *packet = NULL;
    if (time > 0) packet = plm_demux_seek(audio->demux, time, type, FALSE);
    if (!packet) {
        plm_demux_rewind(audio->demux);
        for (int damaged = 0; damaged < MAX_DAMAGED;) {
            packet = plm_demux_decode(audio->demux);
            if (packet && packet->type == type && packet->pts != PLM_PACKET_INVALID_TS) break;
            if (!packet && plm_demux_has_ended(audio->demux)) break;
            if (!packet) damaged++;
            packet = NULL;
        }
    }
    plm_audio_rewind(audio->audio_decoder);
    if (!packet) return;
    plm_audio_set_time(audio->audio_decoder, packet->pts - self->start);
    plm_buffer_write(audio->audio_buffer, packet->data, packet->length);
}

/** Takes [fd] over. NULL if it is no MPEG-1 file with a picture. */
static mpeg_t *mpeg_open(int fd) {
    uint8_t head[5];
    off_t size = lseek(fd, 0, SEEK_END);
    // The start of a pack, and the mark of MPEG-1.
    int is_mpeg1 = size > 0 && pread(fd, head, 5, 0) == 5 && head[0] == 0 && head[1] == 0 && head[2] == 1 &&
        head[3] == 0xBA && (head[4] & 0xF0) == 0x20;
    mpeg_t *self = is_mpeg1 ? calloc(1, sizeof(mpeg_t)) : NULL;
    if (!self) {
        close(fd);
        return NULL;
    }
    self->fd = fd;
    self->video = open_stream(self, 0, (size_t) size);
    plm_set_audio_enabled(self->video, FALSE);
    if (plm_get_width(self->video) < 2 || plm_get_height(self->video) < 2 || plm_get_framerate(self->video) <= 0 ||
        is_mpeg2(self->video->video_buffer)) {
        mpeg_close(self);
        return NULL;
    }
    self->duration = plm_get_duration(self->video);
    double frame = 1 / plm_get_framerate(self->video);
    if (self->duration < frame) self->duration = frame;
    self->start = plm_demux_get_start_time(self->video->demux, PLM_DEMUX_PACKET_VIDEO_1);

    self->audio = open_stream(self, 1, (size_t) size);
    plm_set_video_enabled(self->audio, FALSE);
    if (!self->audio->audio_packet_type || plm_get_samplerate(self->audio) <= 0) {
        plm_destroy(self->audio);
        self->audio = NULL;
    } else {
        // The times of the picture count for the sound too.
        plm_demux_get_duration(self->audio->demux, PLM_DEMUX_PACKET_VIDEO_1);
        plm_demux_get_start_time(self->audio->demux, PLM_DEMUX_PACKET_VIDEO_1);
        seek_audio(self, 0);
    }
    return self;
}

/** Decodes the next picture. Returns its time in seconds, or -1 at the end. */
static double next_frame(mpeg_t *self) {
    self->frame = NULL;
    for (int damaged = 0; damaged < MAX_DAMAGED; damaged++) {
        self->frame = plm_decode_video(self->video);
        if (self->frame || plm_has_ended(self->video)) break;
    }
    if (!self->frame) return -1;
    // Behind the end of a damaged file the decoder repeats its last picture for ever.
    int is_empty = plm_demux_has_ended(self->video->demux) && plm_buffer_get_remaining(self->video->video_buffer) == 0;
    self->empty_frames = is_empty ? self->empty_frames + 1 : 0;
    if (self->empty_frames > 2) {
        self->frame = NULL;
        return -1;
    }
    return self->frame->time;
}

/** Decodes the next sound. NULL at the end. */
static plm_samples_t *next_samples(mpeg_t *self) {
    if (!self->audio) return NULL;
    for (int damaged = 0; damaged < MAX_DAMAGED; damaged++) {
        plm_samples_t *samples = plm_decode_audio(self->audio);
        if (samples) return samples;
        if (plm_has_ended(self->audio)) break;
    }
    return NULL;
}

/** Moves to [time]. Returns the time of the picture found, or -1. */
static double mpeg_seek(mpeg_t *self, double time) {
    self->empty_frames = 0;
    self->frame = plm_seek_frame(self->video, time, TRUE);
    double found;
    if (self->frame) {
        found = self->frame->time;
    } else {
        // There may be no whole picture to start from. The beginning always works.
        plm_rewind(self->video);
        found = next_frame(self);
    }
    if (self->audio) self->audio->has_ended = FALSE;
    seek_audio(self, found);
    return found;
}

#endif
