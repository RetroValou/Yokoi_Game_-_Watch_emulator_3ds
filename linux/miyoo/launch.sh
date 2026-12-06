#!/bin/sh
# Yokoi for the Miyoo Mini family: the spruceOS app and the Onion port both run this.
# BusyBox ash compatible. Everything is logged to log.txt next to this script.
DIR=$(cd "$(dirname "$0")" && pwd) || exit 1
cd "$DIR" || exit 1
exec > "$DIR/log.txt" 2>&1
printf 'Yokoi game directory: %s\n' "$DIR"

PACK="$DIR/yokoi_pack_rgds.ykp"
if [ ! -f "$PACK" ]; then
    printf 'Yokoi needs your Android ROM pack. Copy yokoi_pack_rgds.ykp into %s.\n' "$DIR"
    exit 1
fi

# Our SDL2 first; the SigmaStar MI libraries it uses come from the firmware.
export LD_LIBRARY_PATH="$DIR/libs:/config/lib:/customer/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# While audioserver runs it owns the audio device, so play through it with an OSS
# shim (libpadsp) that needs a /dev/dsp device node: system volume keeps working.
# Use the shim that matches the running audioserver: Onion runs its own from the card,
# which an older firmware's shim cannot reach. Without audioserver, drive MI_AO directly.
if [ -c "${YOKOI_DSP_DEVICE:-/dev/dsp}" ]; then
    printf 'OSS device: present\n'
else
    printf 'OSS device: missing\n'
fi
card_padsp=${YOKOI_CARD_PADSP:-/mnt/SDCARD/miyoo/lib/libpadsp.so}
firmware_padsp=${YOKOI_FIRMWARE_PADSP:-/customer/lib/libpadsp.so}
audioserver=$(ps | grep '[a]udioserver')
case "$audioserver" in
    */mnt/SDCARD/miyoo/*) candidates="$card_padsp $firmware_padsp" ;;
    *) candidates="$firmware_padsp $card_padsp" ;;
esac
padsp=
for candidate in $candidates; do
    if [ -f "$candidate" ]; then
        padsp=$candidate
        break
    fi
done
if [ -z "$audioserver" ]; then
    export SDL_AUDIODRIVER="Miyoo Mini"
    unset LD_PRELOAD
    printf 'Audio: direct to the audio device (audioserver not running)\n'
elif [ -n "$padsp" ] && [ -c "${YOKOI_DSP_DEVICE:-/dev/dsp}" ]; then
    export SDL_AUDIODRIVER=dsp
    export LD_PRELOAD="$padsp"
    printf 'Audio: through audioserver (%s)\n' "$padsp"
else
    # audioserver holds the audio device and there is no way through it: no sound.
    export SDL_AUDIODRIVER="Miyoo Mini"
    unset LD_PRELOAD
    printf 'Audio: unavailable (audioserver is running but /dev/dsp or libpadsp is missing)\n'
fi

# Set YOKOI_FRAME_STATS=1 before launching to log where frame time goes, every 5 seconds.

mkdir -p "$DIR/conf" || exit 1
chmod +x "$DIR/yokoi.armhf" 2>/dev/null
"$DIR/yokoi.armhf" "$PACK" "$DIR/conf"
result=$?
printf 'Yokoi exited with status %s\n' "$result"
sync
exit "$result"
