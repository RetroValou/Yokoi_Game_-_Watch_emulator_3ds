#include "yokoi_audio.h"

#include <aaudio/AAudio.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

#include "SM5XX/SM5XX.h"

namespace {
std::atomic<bool> g_audio_can_run{false};

// ---------------------------
// Audio (very minimal buzzer)
// ---------------------------
std::mutex g_audio_mutex;
std::vector<int16_t> g_audio_ring;
size_t g_audio_r = 0;
size_t g_audio_w = 0;
int g_audio_sample_rate = 0;
uint16_t g_audio_wait = 0;
bool g_audio_curr_value = false;

// ---------------------------
// AAudio output (minSdk=26)
// ---------------------------
std::mutex g_aaudio_mutex;
AAudioStream* g_aaudio_stream = nullptr;
std::atomic<bool> g_aaudio_running{false};
// True between yokoi_aaudio_start_stream() and yokoi_aaudio_stop_stream(), so a
// late disconnect does not reopen audio the app has already stopped.
std::atomic<bool> g_aaudio_wanted{false};
std::atomic<int> g_aaudio_output_rate{0};

// Low-latency buffer tuning: start at kInitialBursts bursts and grow by one
// burst whenever Android reports an underrun, up to the stream's capacity.
// Only touched from the data callback once the stream has started.
constexpr int32_t kInitialBursts = 2;
int32_t g_aaudio_last_xruns = 0;

struct AAudioResamplerState {
    int source_rate = 0;
    int output_rate = 0;
    float src_pos = 0.0f;
    std::vector<int16_t> src;
    int src_count = 0;
    int src_index = 0;
};

AAudioResamplerState g_aaudio_rs;

static void audio_reset_locked() {
    std::fill(g_audio_ring.begin(), g_audio_ring.end(), 0);
    g_audio_r = 0;
    g_audio_w = 0;
    g_audio_wait = 0;
    g_audio_curr_value = false;
}

static void audio_push_sample_locked(int16_t s) {
    if (g_audio_ring.empty()) {
        return;
    }

    g_audio_ring[g_audio_w] = s;
    size_t next_w = g_audio_w + 1;
    if (next_w >= g_audio_ring.size()) {
        next_w = 0;
    }

    // Overwrite oldest if full.
    if (next_w == g_audio_r) {
        size_t next_r = g_audio_r + 1;
        if (next_r >= g_audio_ring.size()) {
            next_r = 0;
        }
        g_audio_r = next_r;
    }
    g_audio_w = next_w;
}

static int get_source_audio_rate_locked() {
    if (g_audio_sample_rate > 0) {
        return g_audio_sample_rate;
    }
    return 32768;
}

static int audio_ring_read_locked(int16_t* out, int frames) {
    if (!out || frames <= 0 || g_audio_ring.empty()) {
        return 0;
    }
    int got = 0;
    for (; got < frames; got++) {
        if (g_audio_r == g_audio_w) {
            break;
        }
        out[got] = g_audio_ring[g_audio_r];
        g_audio_r = (g_audio_r + 1) % g_audio_ring.size();
    }
    return got;
}

// Keep the output from holding long runs of exact digital zero. Game & Watch
// audio is mostly silence between short beeps, and some speaker amps (seen on
// the Retroid Pocket Duo) pop when they mute or wake on exact silence.
//
// Android applies the media volume in its mixer before a 16-bit HAL output, so
// a fixed tiny dither is rounded back to zero at normal volumes. The dither is
// therefore scaled by the inverse of the current volume gain, aiming for about
// +/-3 LSB (around -80 dBFS) after Android's volume: inaudible at any setting.
// Tested on the Duo: +/-48 LSB at -24 dB (the same post-volume level) removed
// the pops; DC removal and lower source levels did not.
constexpr int kDitherHalfDefault = 24; // Matches the tested -24 dB case.
constexpr int kDitherHalfMax = 512;    // Keeps working down to about -50 dB.
std::atomic<int> g_dither_half{kDitherHalfDefault};

static void add_silence_dither(int16_t* out, int frames) {
    thread_local uint32_t state = 0x9E3779B9u;
    const uint32_t span = 2u * (uint32_t)g_dither_half.load(std::memory_order_relaxed) + 1u;
    const int offset = 2 * (int)(span / 2u);
    for (int i = 0; i < frames; i++) {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        // Triangular (TPDF) noise from two uniform values.
        const int d = (int)(state % span) + (int)((state >> 16) % span) - offset;
        const int v = (int)out[i] + d;
        out[i] = (int16_t)std::clamp(v, -32768, 32767);
    }
}

static void aaudio_fill(int16_t* out, int32_t numFrames);

static void aaudio_tune_buffer(AAudioStream* stream) {
    const int32_t xruns = AAudioStream_getXRunCount(stream);
    if (xruns <= g_aaudio_last_xruns) {
        return;
    }
    g_aaudio_last_xruns = xruns;
    const int32_t burst = AAudioStream_getFramesPerBurst(stream);
    const int32_t size = AAudioStream_getBufferSizeInFrames(stream);
    const int32_t capacity = AAudioStream_getBufferCapacityInFrames(stream);
    if (burst > 0 && size > 0 && size < capacity) {
        AAudioStream_setBufferSizeInFrames(stream, std::min(size + burst, capacity));
    }
}

static aaudio_data_callback_result_t aaudio_data_cb(AAudioStream* stream, void* /*userData*/, void* audioData, int32_t numFrames) {
    int16_t* out = reinterpret_cast<int16_t*>(audioData);
    if (!out || numFrames <= 0) {
        return AAUDIO_CALLBACK_RESULT_CONTINUE;
    }
    if (stream) {
        aaudio_tune_buffer(stream);
    }
    aaudio_fill(out, numFrames);
    add_silence_dither(out, (int)numFrames);
    return AAUDIO_CALLBACK_RESULT_CONTINUE;
}

static void aaudio_fill(int16_t* out, int32_t numFrames) {
    if (!g_aaudio_running.load() || !g_audio_can_run.load()) {
        std::fill(out, out + numFrames, 0);
        return;
    }

    const int out_rate = g_aaudio_output_rate.load();
    int source_rate = 0;
    {
        std::lock_guard<std::mutex> audio_lock(g_audio_mutex);
        source_rate = get_source_audio_rate_locked();
    }
    if (out_rate <= 0 || source_rate <= 0) {
        std::fill(out, out + numFrames, 0);
        return;
    }

    // Reset/resume resampler state if rates changed.
    if (g_aaudio_rs.source_rate != source_rate || g_aaudio_rs.output_rate != out_rate) {
        g_aaudio_rs.source_rate = source_rate;
        g_aaudio_rs.output_rate = out_rate;
        g_aaudio_rs.src_pos = 0.0f;
        g_aaudio_rs.src.clear();
        g_aaudio_rs.src_count = 0;
        g_aaudio_rs.src_index = 0;
    }

    if (source_rate == out_rate) {
        std::lock_guard<std::mutex> audio_lock(g_audio_mutex);
        const int got = audio_ring_read_locked(out, (int)numFrames);
        if (got < numFrames) {
            std::fill(out + got, out + numFrames, 0);
        }
        return;
    }

    // Linear resample from source_rate to out_rate.
    const float step = (float)source_rate / (float)out_rate;

    // Ensure we have a source buffer.
    if (g_aaudio_rs.src.empty()) {
        g_aaudio_rs.src.resize(1024);
        g_aaudio_rs.src_count = 0;
        g_aaudio_rs.src_index = 0;
        g_aaudio_rs.src_pos = 0.0f;
    }

    for (int i = 0; i < numFrames; i++) {
        int i0 = g_aaudio_rs.src_index + (int)g_aaudio_rs.src_pos;
        float frac = g_aaudio_rs.src_pos - (float)((int)g_aaudio_rs.src_pos);

        // Make sure we have i0 and i0+1 available.
        while (i0 + 1 >= g_aaudio_rs.src_count) {
            // Shift remaining samples down.
            int remain = std::max(0, g_aaudio_rs.src_count - g_aaudio_rs.src_index);
            if (remain > 0) {
                memmove(g_aaudio_rs.src.data(), g_aaudio_rs.src.data() + g_aaudio_rs.src_index, (size_t)remain * sizeof(int16_t));
            }
            g_aaudio_rs.src_index = 0;
            g_aaudio_rs.src_count = remain;
            g_aaudio_rs.src_pos = 0.0f;
            i0 = 0;
            frac = 0.0f;

            const int need = (int)g_aaudio_rs.src.size() - g_aaudio_rs.src_count;
            if (need <= 0) {
                break;
            }
            // Pull more source samples from the native ring.
            int got = 0;
            {
                std::lock_guard<std::mutex> audio_lock(g_audio_mutex);
                got = audio_ring_read_locked(g_aaudio_rs.src.data() + g_aaudio_rs.src_count, need);
            }
            if (got > 0) {
                g_aaudio_rs.src_count += got;
            }
            if (g_aaudio_rs.src_count <= 1) {
                break;
            }
        }

        int16_t s0 = (g_aaudio_rs.src_count > 0 && i0 < g_aaudio_rs.src_count) ? g_aaudio_rs.src[i0] : 0;
        int16_t s1 = (g_aaudio_rs.src_count > 1 && (i0 + 1) < g_aaudio_rs.src_count) ? g_aaudio_rs.src[i0 + 1] : s0;
        out[i] = (int16_t)((float)s0 + ((float)s1 - (float)s0) * frac);

        g_aaudio_rs.src_pos += step;
        int adv = (int)g_aaudio_rs.src_pos;
        if (adv > 0) {
            g_aaudio_rs.src_index += adv;
            g_aaudio_rs.src_pos -= (float)adv;
        }
    }
}

static void aaudio_start_stream_locked();
static void aaudio_stop_stream_locked();

// Android disconnects the stream when the output device changes (for example
// plugging in or removing headphones). AAudio does not reopen it, and a stream
// cannot be closed from its own callback, so reopen it on a helper thread.
static void aaudio_error_cb(AAudioStream* stream, void* /*userData*/, aaudio_result_t error) {
    if (error != AAUDIO_ERROR_DISCONNECTED) {
        return;
    }
    std::thread([stream] {
        std::lock_guard<std::mutex> lock(g_aaudio_mutex);
        if (!g_aaudio_wanted.load() || g_aaudio_stream != stream) {
            return; // Stopped or already replaced.
        }
        aaudio_stop_stream_locked();
        aaudio_start_stream_locked();
    }).detach();
}

static void aaudio_start_stream_locked() {
    if (g_aaudio_stream) {
        return;
    }

    AAudioStreamBuilder* builder = nullptr;
    if (AAudio_createStreamBuilder(&builder) != AAUDIO_OK || !builder) {
        return;
    }

    AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setChannelCount(builder, 1);
    AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
    // Let the system pick the native rate (we resample if needed).
    AAudioStreamBuilder_setSampleRate(builder, 0);
    AAudioStreamBuilder_setDataCallback(builder, aaudio_data_cb, nullptr);
    AAudioStreamBuilder_setErrorCallback(builder, aaudio_error_cb, nullptr);

    AAudioStream* stream = nullptr;
    aaudio_result_t openRes = AAudioStreamBuilder_openStream(builder, &stream);
    AAudioStreamBuilder_delete(builder);
    builder = nullptr;

    if (openRes != AAUDIO_OK || !stream) {
        return;
    }

    g_aaudio_stream = stream;
    const int sr = AAudioStream_getSampleRate(stream);
    g_aaudio_output_rate.store(sr > 0 ? sr : 0);

    // Android defaults to a larger buffer (about 24 ms on the Duo). Start at two
    // bursts for lower latency; the callback grows it if underruns occur.
    g_aaudio_last_xruns = 0;
    const int32_t burst = AAudioStream_getFramesPerBurst(stream);
    if (burst > 0) {
        AAudioStream_setBufferSizeInFrames(stream, burst * kInitialBursts);
    }

    // Start.
    if (AAudioStream_requestStart(stream) != AAUDIO_OK) {
        AAudioStream_close(stream);
        g_aaudio_stream = nullptr;
        g_aaudio_output_rate.store(0);
        return;
    }
    g_aaudio_running.store(true);
}

static void aaudio_stop_stream_locked() {
    g_aaudio_running.store(false);
    if (g_aaudio_stream) {
        AAudioStream_requestStop(g_aaudio_stream);
        AAudioStream_close(g_aaudio_stream);
        g_aaudio_stream = nullptr;
        g_aaudio_output_rate.store(0);
    }
    g_aaudio_rs = AAudioResamplerState{};
}
} // namespace

void yokoi_audio_set_output_gain_db(float gain_db) {
    if (std::isnan(gain_db)) {
        return;
    }
    int half = kDitherHalfMax;
    if (std::isfinite(gain_db)) {
        const float gain = std::pow(10.0f, std::min(gain_db, 0.0f) / 20.0f);
        half = (int)std::lround(1.5f / std::max(gain, 1e-6f));
    }
    g_dither_half.store(std::clamp(half, 1, kDitherHalfMax), std::memory_order_relaxed);
}

void yokoi_audio_set_can_run(bool can_run) {
    g_audio_can_run.store(can_run);
}

void yokoi_audio_reconfigure_from_cpu(SM5XX* cpu) {
    if (!cpu) {
        return;
    }

    uint16_t div = cpu->sound_divide_frequency ? (uint16_t)cpu->sound_divide_frequency : (uint16_t)1;
    int rate = (int)(cpu->frequency / (uint32_t)div);
    if (rate <= 0) {
        rate = 32768;
    }

    std::lock_guard<std::mutex> lock(g_audio_mutex);
    g_audio_sample_rate = rate;
    // Keep ring buffer relatively small to avoid building up noticeable latency.
    // We still overwrite on full (dropping oldest) to favor "latest" audio.
    const size_t target = (size_t)g_audio_sample_rate / 2u; // ~0.5s
    g_audio_ring.assign(std::max<size_t>(target, 2048u), 0);
    audio_reset_locked();
}

void yokoi_audio_update_step(SM5XX* cpu) {
    if (!cpu) {
        return;
    }

    uint16_t div = cpu->sound_divide_frequency ? (uint16_t)cpu->sound_divide_frequency : (uint16_t)1;
    g_audio_wait += 1;
    g_audio_curr_value = g_audio_curr_value || cpu->get_active_sound();
    if (g_audio_wait < div) {
        return;
    }
    g_audio_wait = 0;

    // Square wave amplitude (matches 3DS behavior: on/off sample stream).
    constexpr float kLimit = 0.8f;
    int16_t sample = g_audio_curr_value ? (int16_t)(32767.0f * kLimit) : (int16_t)0;
    g_audio_curr_value = false;

    std::lock_guard<std::mutex> lock(g_audio_mutex);
    audio_push_sample_locked(sample);
}

int yokoi_audio_get_source_rate() {
    std::lock_guard<std::mutex> lock(g_audio_mutex);
    return get_source_audio_rate_locked();
}

int yokoi_audio_read(int16_t* out, int frames) {
    if (!out || frames <= 0) {
        return 0;
    }

    std::lock_guard<std::mutex> lock(g_audio_mutex);
    const int got = audio_ring_read_locked(out, frames);
    if (got < frames) {
        std::fill(out + got, out + frames, 0);
    }
    add_silence_dither(out, frames);
    return frames;
}

void yokoi_aaudio_start_stream() {
    std::lock_guard<std::mutex> lock(g_aaudio_mutex);
    g_aaudio_wanted.store(true);
    aaudio_start_stream_locked();
}

void yokoi_aaudio_stop_stream() {
    std::lock_guard<std::mutex> lock(g_aaudio_mutex);
    g_aaudio_wanted.store(false);
    aaudio_stop_stream_locked();
}
