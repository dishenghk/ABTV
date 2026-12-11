#ifndef BILI_PLAYBACK_GAIN_H
#define BILI_PLAYBACK_GAIN_H
#include <MediaToolbox/MediaToolbox.h>

MTAudioProcessingTapRef _Nullable BiliCreatePlaybackGain(float gain) CF_RETURNS_RETAINED;

#endif
