#!/usr/bin/env bash
# Miyoo Mini launcher (spruceOS app / Onion port): pack check, audio route, environment,
# arguments, logging and exit status, run with a POSIX sh as on the device's BusyBox.
set -euo pipefail

source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
temp_dir=$(mktemp -d)
trap 'rm -rf -- "$temp_dir"' EXIT
game="$temp_dir/App/Yokoi"
mkdir -p "$game" "$temp_dir/bin"
cp "$source_dir/miyoo/launch.sh" "$game/launch.sh"
cat > "$game/yokoi.armhf" <<'EOF'
#!/bin/sh
printf 'ARGS=%s|%s\n' "$1" "$2"
printf 'AUDIO=%s\n' "${SDL_AUDIODRIVER:-}"
printf 'PRELOAD=%s\n' "${LD_PRELOAD:-}"
printf 'LIBS=%s\n' "$LD_LIBRARY_PATH"
exit 3
EOF
chmod +x "$game/launch.sh" "$game/yokoi.armhf"
cat > "$temp_dir/bin/ps" <<'EOF'
#!/bin/sh
echo '  PID USER       TIME  COMMAND'
[ "${TEST_AUDIOSERVER:-0}" = 1 ] && echo '  875 root       0:00 audioserver'
[ "${TEST_AUDIOSERVER:-0}" = onion ] && echo '  875 root       0:00 /mnt/SDCARD/miyoo/app/audioserver -60'
exit 0
EOF
chmod +x "$temp_dir/bin/ps"
# Real host libraries stand in for the shim and an inherited preload, so the host
# loader stays quiet when the launcher's own commands run with them.
host_lib=$(readlink -f "$(${CC:-cc} -print-file-name=libm.so.6)")
cp "$host_lib" "$temp_dir/libpadsp.so"
cp "$host_lib" "$temp_dir/card-libpadsp.so"
inherited_preload=$host_lib
# /dev/null stands in for the OSS character device.
export PATH="$temp_dir/bin:$PATH" YOKOI_FIRMWARE_PADSP="$temp_dir/libpadsp.so" \
    YOKOI_CARD_PADSP="$temp_dir/card-libpadsp.so" YOKOI_DSP_DEVICE=/dev/null
log="$game/log.txt"

# No ROM pack: a clear message, exit 1, nothing launched.
if sh "$game/launch.sh"; then
    echo 'Expected failure without a ROM pack' >&2
    exit 1
fi
grep -Fq "Copy yokoi_pack_rgds.ykp into $game." "$log"
! grep -q '^ARGS=' "$log"

touch "$game/yokoi_pack_rgds.ykp"
# audioserver running: play through it via the OSS shim.
set +e
TEST_AUDIOSERVER=1 LD_PRELOAD="$inherited_preload" sh "$game/launch.sh"
status=$?
set -e
[[ "$status" == 3 ]]
grep -Fxq "ARGS=$game/yokoi_pack_rgds.ykp|$game/conf" "$log"
grep -Fxq 'OSS device: present' "$log"
grep -Fxq 'AUDIO=dsp' "$log"
grep -Fxq "PRELOAD=$temp_dir/libpadsp.so" "$log"
grep -q "^LIBS=$game/libs:/config/lib:/customer/lib" "$log"
grep -Fxq 'Yokoi exited with status 3' "$log"
[[ -d "$game/conf" ]]

# Onion's own audioserver from the card: use the card's matching shim.
set +e
TEST_AUDIOSERVER=onion LD_PRELOAD="$inherited_preload" sh "$game/launch.sh"
status=$?
set -e
[[ "$status" == 3 ]]
grep -Fxq 'AUDIO=dsp' "$log"
grep -Fxq "PRELOAD=$temp_dir/card-libpadsp.so" "$log"

# No audioserver: drive the audio device directly, without the shim.
set +e
TEST_AUDIOSERVER=0 LD_PRELOAD="$inherited_preload" sh "$game/launch.sh"
status=$?
set -e
[[ "$status" == 3 ]]
grep -Fxq 'AUDIO=Miyoo Mini' "$log"
grep -Fxq 'PRELOAD=' "$log"

# audioserver running but no /dev/dsp: still launches,
# without the shim, and says why there is no sound.
set +e
TEST_AUDIOSERVER=1 YOKOI_DSP_DEVICE="$temp_dir/no-dsp" LD_PRELOAD="$inherited_preload" sh "$game/launch.sh"
status=$?
set -e
[[ "$status" == 3 ]]
grep -Fxq 'OSS device: missing' "$log"
grep -q '^Audio: unavailable' "$log"
grep -Fxq 'PRELOAD=' "$log"

# Package metadata matches the payload folder layout.
python3 -I - "$source_dir/miyoo/spruce/config.json" <<'EOF'
import json, sys
config = json.load(open(sys.argv[1]))
assert config["launch"] == "launch.sh" and config["icon"] == "icon.png", config
assert config["devices"] == ["MIYOO_MINI_FAMILY"], config
EOF
[[ -f "$source_dir/miyoo/icon.png" ]]
grep -Fxq 'GameDir="Yokoi"' "$source_dir/miyoo/onion/Yokoi.port"
grep -Fxq 'GameExecutable="launch.sh"' "$source_dir/miyoo/onion/Yokoi.port"
grep -Fxq 'KillAudioserver="0"' "$source_dir/miyoo/onion/Yokoi.port"
echo 'Miyoo launcher pack check, audio routes, environment, logging, exit status and package metadata tests passed.'
