package com.retrovalou.yokoi.audio;

import android.content.Context;
import android.database.ContentObserver;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;

import com.retrovalou.yokoi.nativebridge.YokoiNative;

import java.util.List;

public final class AudioDriver {
    private AudioTrack audioTrack;
    private Thread audioThread;
    private volatile boolean audioRunning;

    private final Context context;
    private ContentObserver volumeObserver;
    private AudioDeviceCallback deviceCallback;

    private static final AudioAttributes GAME_ATTRIBUTES = new AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_GAME)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build();

    /** The context is only used once audio starts, after the activity is created. */
    public AudioDriver(Context context) {
        this.context = context;
    }

    /**
     * Tells native audio the current media volume and whether game audio plays
     * through the built-in speaker. Native code only adds its anti-silence offset
     * on the speaker, scaled so it survives Android's mixer volume.
     * See add_silence_keepalive in yokoi_audio.cpp.
     */
    private void updateOutput() {
        try {
            AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
            if (am == null) {
                return;
            }
            boolean speaker = isBuiltinSpeakerRoute(am);
            float db = Float.NaN; // Unknown: native keeps its default level.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                int index = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                db = am.getStreamVolumeDb(
                        AudioManager.STREAM_MUSIC, index, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER);
            }
            YokoiNative.nativeSetAudioOutput(db, speaker);
        } catch (Throwable ignored) {
        }
    }

    private static boolean isBuiltinSpeakerRoute(AudioManager am) {
        if (Build.VERSION.SDK_INT >= 33) {
            List<AudioDeviceInfo> route = am.getAudioDevicesForAttributes(GAME_ATTRIBUTES);
            if (route != null && !route.isEmpty()) {
                for (AudioDeviceInfo d : route) {
                    if (d.getType() == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) {
                        return true;
                    }
                }
                return false;
            }
        }
        // Older Android: assume the speaker unless an external output is connected.
        for (AudioDeviceInfo d : am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            switch (d.getType()) {
                case AudioDeviceInfo.TYPE_WIRED_HEADSET:
                case AudioDeviceInfo.TYPE_WIRED_HEADPHONES:
                case AudioDeviceInfo.TYPE_USB_HEADSET:
                case AudioDeviceInfo.TYPE_USB_DEVICE:
                case AudioDeviceInfo.TYPE_BLUETOOTH_A2DP:
                case AudioDeviceInfo.TYPE_LINE_ANALOG:
                case AudioDeviceInfo.TYPE_LINE_DIGITAL:
                case AudioDeviceInfo.TYPE_AUX_LINE:
                    return false;
                default:
                    break;
            }
        }
        return true;
    }

    private void startVolumeTracking() {
        updateOutput();
        if (volumeObserver != null) {
            return;
        }
        final Handler handler = new Handler(Looper.getMainLooper());
        volumeObserver = new ContentObserver(handler) {
            @Override
            public void onChange(boolean selfChange) {
                updateOutput();
            }
        };
        // Routing can settle slightly after a device appears, so check again shortly after.
        deviceCallback = new AudioDeviceCallback() {
            @Override
            public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
                updateOutput();
                handler.postDelayed(AudioDriver.this::updateOutput, 500);
            }

            @Override
            public void onAudioDevicesRemoved(AudioDeviceInfo[] removed) {
                updateOutput();
                handler.postDelayed(AudioDriver.this::updateOutput, 500);
            }
        };
        try {
            context.getContentResolver().registerContentObserver(
                    Settings.System.CONTENT_URI, true, volumeObserver);
            AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
            if (am != null) {
                am.registerAudioDeviceCallback(deviceCallback, handler);
            }
        } catch (Throwable ignored) {
        }
    }

    private void stopVolumeTracking() {
        if (volumeObserver != null) {
            try {
                context.getContentResolver().unregisterContentObserver(volumeObserver);
            } catch (Throwable ignored) {
            }
            volumeObserver = null;
        }
        if (deviceCallback != null) {
            try {
                AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
                if (am != null) {
                    am.unregisterAudioDeviceCallback(deviceCallback);
                }
            } catch (Throwable ignored) {
            }
            deviceCallback = null;
        }
    }

    public void stop() {
        stopVolumeTracking();
        try {
            YokoiNative.nativeStopAaudio();
        } catch (Throwable ignored) {
        }

        audioRunning = false;
        if (audioThread != null) {
            try {
                audioThread.join(500);
            } catch (InterruptedException ignored) {
            }
            audioThread = null;
        }
        if (audioTrack != null) {
            try {
                audioTrack.pause();
                audioTrack.flush();
                audioTrack.stop();
            } catch (IllegalStateException ignored) {
            }
            audioTrack.release();
            audioTrack = null;
        }
    }

    public void startIfNeeded() {
        startVolumeTracking();
        try {
            YokoiNative.nativeStartAaudio();
            return;
        } catch (Throwable ignored) {
        }

        if (audioTrack != null || audioThread != null) {
            return;
        }

        final int sourceRate = Math.max(1, YokoiNative.nativeGetAudioSampleRate());
        final int framesPerWrite = 256;

        int sampleRate = sourceRate;
        int minBytes = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT);
        if (minBytes <= 0) {
            sampleRate = 48000;
            minBytes = AudioTrack.getMinBufferSize(
                    sampleRate,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT);
            if (minBytes <= 0) {
                sampleRate = 44100;
                minBytes = AudioTrack.getMinBufferSize(
                        sampleRate,
                        AudioFormat.CHANNEL_OUT_MONO,
                        AudioFormat.ENCODING_PCM_16BIT);
            }
            if (minBytes <= 0) {
                return;
            }
        }

        int bytesPerFrame = 2;
        int minForWrites = framesPerWrite * bytesPerFrame * 4;
        int bufferBytes = Math.max(minBytes * 2, minForWrites);

        audioTrack = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder()
                        .setLegacyStreamType(AudioManager.STREAM_MUSIC)
                        .setUsage(AudioAttributes.USAGE_GAME)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build())
                .setAudioFormat(new AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build())
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(bufferBytes)
                .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                .build();

        if (audioTrack.getState() != AudioTrack.STATE_INITIALIZED) {
            audioTrack.release();
            audioTrack = null;
            return;
        }

        audioTrack.play();
        audioRunning = true;

        final int outputRate = sampleRate;
        audioThread = new Thread(() -> {
            short[] pcm = new short[framesPerWrite];

            final boolean needResample = outputRate != sourceRate;
            final float step = needResample ? (sourceRate / (float) outputRate) : 1.0f;
            float srcPos = 0.0f;
            final short[] src = needResample ? new short[512] : null;
            int srcCount = 0;
            int srcIndex = 0;

            if (needResample) {
                srcCount = YokoiNative.nativeAudioRead(src, src.length);
                srcIndex = 0;
                srcPos = 0.0f;
            }

            while (audioRunning) {
                if (!needResample) {
                    YokoiNative.nativeAudioRead(pcm, framesPerWrite);
                } else {
                    for (int i = 0; i < framesPerWrite; i++) {
                        int i0 = srcIndex + (int) srcPos;
                        float frac = srcPos - (int) srcPos;
                        while (i0 + 1 >= srcCount) {
                            int remain = Math.max(0, srcCount - srcIndex);
                            if (remain > 0) {
                                System.arraycopy(src, srcIndex, src, 0, remain);
                            }
                            int got = YokoiNative.nativeAudioRead(src, src.length - remain);
                            srcCount = remain + Math.max(0, got);
                            srcIndex = 0;
                            srcPos = 0.0f;
                            i0 = 0;
                            frac = 0.0f;
                            if (srcCount <= 1) {
                                break;
                            }
                        }
                        short s0 = (srcCount > 0) ? src[i0] : 0;
                        short s1 = (srcCount > 1) ? src[i0 + 1] : s0;
                        pcm[i] = (short) (s0 + (s1 - s0) * frac);
                        srcPos += step;
                        int adv = (int) srcPos;
                        if (adv > 0) {
                            srcIndex += adv;
                            srcPos -= adv;
                        }
                    }
                }

                int wrote = audioTrack.write(pcm, 0, framesPerWrite);
                if (wrote <= 0) {
                    try {
                        Thread.sleep(5);
                    } catch (InterruptedException ignored) {
                    }
                }
            }
        }, "yokoi-audio");

        audioThread.setDaemon(true);
        audioThread.start();
    }
}
