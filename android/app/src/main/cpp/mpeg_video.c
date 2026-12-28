// The bridge from MpegVideo.kt to pl_mpeg.

#include <android/bitmap.h>
#include <jni.h>

#include "mpeg_file.h"

#define JNI(type, name) JNIEXPORT type JNICALL Java_com_simplytools_simplyphoto_MpegVideo_##name

static mpeg_t *of(jlong handle) {
    return (mpeg_t *) (intptr_t) handle;
}

JNI(jlong, open)(JNIEnv *env, jobject self, jint fd) {
    return (jlong) (intptr_t) mpeg_open(fd);
}

/** Width, height, height of a pixel by its width, pictures per second, length in seconds, samples per second or 0. */
JNI(jdoubleArray, values)(JNIEnv *env, jobject self, jlong handle) {
    mpeg_t *mpeg = of(handle);
    jdouble values[] = {
        plm_get_width(mpeg->video) & ~1, plm_get_height(mpeg->video) & ~1, plm_get_pixel_aspect_ratio(mpeg->video),
        plm_get_framerate(mpeg->video), mpeg->duration, mpeg->audio ? plm_get_samplerate(mpeg->audio) : 0,
    };
    jdoubleArray result = (*env)->NewDoubleArray(env, 6);
    if (result) (*env)->SetDoubleArrayRegion(env, result, 0, 6, values);
    return result;
}

JNI(jdouble, nextFrame)(JNIEnv *env, jobject self, jlong handle) {
    return next_frame(of(handle));
}

/** Writes the picture into [bitmap], which has the size of [values]. */
JNI(jboolean, copyFrame)(JNIEnv *env, jobject self, jlong handle, jobject bitmap) {
    plm_frame_t *frame = of(handle)->frame;
    AndroidBitmapInfo info;
    void *pixels;
    if (!frame || AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || info.width != (frame->width & ~1u) ||
        info.height != (frame->height & ~1u) ||
        AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) {
        return JNI_FALSE;
    }
    // The decoder leaves the alpha values as they are. Without them each picture would be added to the last one.
    memset(pixels, 0xFF, (size_t) info.stride * info.height);
    plm_frame_to_rgba(frame, pixels, (int) info.stride);
    AndroidBitmap_unlockPixels(env, bitmap);
    return JNI_TRUE;
}

/** Writes the next samples, left and right in turn, into [out]. Returns their time in seconds, or -1 at the end. */
JNI(jdouble, nextSamples)(JNIEnv *env, jobject self, jlong handle, jshortArray out) {
    plm_samples_t *samples = next_samples(of(handle));
    if (!samples) return -1;
    jshort values[PLM_AUDIO_SAMPLES_PER_FRAME * 2];
    if ((*env)->GetArrayLength(env, out) != PLM_AUDIO_SAMPLES_PER_FRAME * 2) return -1;
    for (int i = 0; i < PLM_AUDIO_SAMPLES_PER_FRAME * 2; i++) {
        float value = samples->interleaved[i] * 32767.0f;
        values[i] = (jshort) (value > 32767.0f ? 32767.0f : value < -32768.0f ? -32768.0f : value);
    }
    (*env)->SetShortArrayRegion(env, out, 0, PLM_AUDIO_SAMPLES_PER_FRAME * 2, values);
    return samples->time;
}

JNI(jdouble, seek)(JNIEnv *env, jobject self, jlong handle, jdouble time) {
    return mpeg_seek(of(handle), time);
}

JNI(void, close)(JNIEnv *env, jobject self, jlong handle) {
    mpeg_close(of(handle));
}
