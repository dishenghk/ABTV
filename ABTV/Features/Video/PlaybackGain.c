#include "PlaybackGain.h"
#include <math.h>
#include <stdlib.h>

typedef struct {
    float gain;
    AudioStreamBasicDescription format;
} PlaybackGain;

static void initialize(MTAudioProcessingTapRef tap, void *info, void **storage) {
    *storage = info;
}

static void finalize(MTAudioProcessingTapRef tap) {
    free(MTAudioProcessingTapGetStorage(tap));
}

static void prepare(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *format) {
    PlaybackGain *state = MTAudioProcessingTapGetStorage(tap);
    state->format = *format;
}

static void process(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags inputFlags,
                    AudioBufferList *buffers, CMItemCount *received, MTAudioProcessingTapFlags *flags) {
    *received = 0;
    *flags = 0;
    if (MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flags, NULL, received) != noErr || *received <= 0) return;
    PlaybackGain *state = MTAudioProcessingTapGetStorage(tap);
    const AudioStreamBasicDescription *format = &state->format;
    if (format->mFormatID != kAudioFormatLinearPCM || (format->mFormatFlags & kAudioFormatFlagIsBigEndian)) return;
    for (UInt32 i = 0; i < buffers->mNumberBuffers; i++) {
        AudioBuffer *buffer = &buffers->mBuffers[i];
        if (!buffer->mData) continue;
        if (!buffer->mNumberChannels || format->mBitsPerChannel == 0) continue;
        size_t bytesPerSample = format->mBitsPerChannel / 8;
        if (!bytesPerSample) continue;
        size_t frameSamples = (size_t)*received * buffer->mNumberChannels;
        size_t bufferSamples = buffer->mDataByteSize / bytesPerSample;
        size_t count = frameSamples < bufferSamples ? frameSamples : bufferSamples;
        if (format->mBitsPerChannel == 32 && (format->mFormatFlags & kAudioFormatFlagIsFloat)) {
            float *samples = buffer->mData;
            for (size_t j = 0; j < count; j++) samples[j] = fmaxf(-1, fminf(1, samples[j] * state->gain));
        } else if (format->mBitsPerChannel == 16 && (format->mFormatFlags & kAudioFormatFlagIsSignedInteger)) {
            int16_t *samples = buffer->mData;
            for (size_t j = 0; j < count; j++)
                samples[j] = (int16_t)lrintf(fmaxf(INT16_MIN, fminf(INT16_MAX, samples[j] * state->gain)));
        }
    }
}

MTAudioProcessingTapRef BiliCreatePlaybackGain(float gain) {
    PlaybackGain *state = calloc(1, sizeof(*state));
    if (!state) return NULL;
    state->gain = gain;
    MTAudioProcessingTapCallbacks callbacks = { .version = kMTAudioProcessingTapCallbacksVersion_0, .clientInfo = state,
        .init = initialize, .finalize = finalize, .prepare = prepare, .process = process };
    MTAudioProcessingTapRef tap = NULL;
    if (MTAudioProcessingTapCreate(NULL, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) != noErr)
        free(state);
    return tap;
}
