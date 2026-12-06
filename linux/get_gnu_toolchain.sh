#!/usr/bin/env bash
# Source to provision the Ubuntu Focal cross-build environment documented at:
# https://portmaster.games/build-environments.html
# Cache/download workflow inspired by aminch/bma800xl's get_gnu_toolchain.sh.
#
# YOKOI_TOOLCHAIN_ARCH selects the target:
#   aarch64 (default): PortMaster handhelds, with PortMaster's SDL2 2.26.2.
#   armhf: Miyoo Mini family (Onion, spruceOS), with steward-fu's Miyoo SDL2 port
#          plus miyoo/sdl2-miyoo.patch, linked to the device's SigmaStar libraries.

yokoi_toolchain_script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# steward-fu/sdl2: SDL 2.0.20 with the Miyoo Mini video/audio drivers (LGPL-2.1 / zlib).
YOKOI_MIYOO_SDL_REPO=https://github.com/steward-fu/sdl2.git
YOKOI_MIYOO_SDL_COMMIT=0631abc8e8916db6f9bc7e2afd0c22913d092a29

# Sets YOKOI_TC_TRIPLE, YOKOI_TC_DEB_ARCH and YOKOI_TC_ID for YOKOI_TOOLCHAIN_ARCH.
yokoi_toolchain_select() {
    case "${YOKOI_TOOLCHAIN_ARCH:-aarch64}" in
        aarch64)
            YOKOI_TC_TRIPLE=aarch64-linux-gnu
            YOKOI_TC_DEB_ARCH=arm64
            YOKOI_TC_ID=ubuntu-focal-aarch64-gcc10-sdl2-2.26.2-v1
            ;;
        armhf)
            YOKOI_TC_TRIPLE=arm-linux-gnueabihf
            YOKOI_TC_DEB_ARCH=armhf
            # Patch or compatibility-header edits produce a new cache entry.
            local inputs input
            for input in sdl2-miyoo.patch glibc_compat_armhf.h; do
                [[ -f "$yokoi_toolchain_script_dir/miyoo/$input" ]] || {
                    printf 'Error: missing %s\n' "$yokoi_toolchain_script_dir/miyoo/$input" >&2
                    return 1
                }
            done
            inputs=$(cat "$yokoi_toolchain_script_dir/miyoo/sdl2-miyoo.patch" \
                "$yokoi_toolchain_script_dir/miyoo/glibc_compat_armhf.h" | sha256sum) || return 1
            YOKOI_TC_ID=ubuntu-focal-armhf-gcc10-miyoo-sdl2-${YOKOI_MIYOO_SDL_COMMIT:0:8}-${inputs:0:8}-v1
            ;;
        *)
            printf 'Error: unsupported YOKOI_TOOLCHAIN_ARCH: %s (use aarch64 or armhf)\n' \
                "$YOKOI_TOOLCHAIN_ARCH" >&2
            return 1
            ;;
    esac
}

yokoi_download() {
    local url=$1 archive=$2 checksum=$3
    if [[ -f "$archive" ]]; then
        if printf '%s  %s\n' "$checksum" "$archive" | sha256sum --check --status; then
            return 0
        fi
        printf 'Cached archive failed SHA256 verification; downloading again: %s\n' "$archive" >&2
    fi
    printf 'Downloading %s\n' "$url" >&2
    if ! curl --fail --location --retry 3 --output "$archive.part" "$url"; then
        rm -f -- "$archive.part"
        return 1
    fi
    if ! printf '%s  %s\n' "$checksum" "$archive.part" | sha256sum --check --status; then
        printf 'Error: SHA256 verification failed: %s\n' "$url" >&2
        rm -f -- "$archive.part"
        return 1
    fi
    mv -- "$archive.part" "$archive"
}

yokoi_toolchain_valid() {
    local home=$1 triple=$YOKOI_TC_TRIPLE
    [[ -f "$home/.yokoi-toolchain" &&
       "$(cat "$home/.yokoi-toolchain")" == "$YOKOI_TC_ID" &&
       -x "$home/bin/$triple-g++" &&
       -x "$home/bin/$triple-readelf" &&
       -f "$home/sysroot/usr/include/SDL2/SDL.h" &&
       -f "$home/sysroot/usr/lib/$triple/pkgconfig/sdl2.pc" &&
       -f "$home/sysroot/usr/lib/$triple/libSDL2.so" ]] &&
        [[ "$("$home/bin/$triple-g++" -dumpfullversion)" == 10.* ]] &&
        [[ "$("$home/bin/$triple-g++" -dumpmachine)" == "$triple" ]]
}

yokoi_ubuntu_packages() (
    set -euo pipefail
    local cache=$1 arch=$2 destination=$3 keyring=$4
    shift 4
    local apt_dir="$cache/apt-$arch" mirror=archive.ubuntu.com/ubuntu
    # Ubuntu serves every architecture except amd64 (and i386) from its ports mirror.
    [[ "$arch" == amd64 ]] || mirror=ports.ubuntu.com/ubuntu-ports
    mkdir -p "$apt_dir/etc/apt" "$apt_dir/var/lib/apt/lists/partial" \
        "$apt_dir/var/cache/apt/archives/partial" "$apt_dir/plan/partial" || exit 1
    touch "$apt_dir/status" || exit 1
    cat > "$apt_dir/etc/apt/sources.list" <<EOF
deb [arch=$arch signed-by=$keyring] https://$mirror focal main universe
deb [arch=$arch signed-by=$keyring] https://$mirror focal-updates main universe
deb [arch=$arch signed-by=$keyring] https://$mirror focal-security main universe
EOF
    local -a options=(
        -o "Dir=$apt_dir"
        -o "Dir::State::status=$apt_dir/status"
        -o "Dir::Etc::sourcelist=$apt_dir/etc/apt/sources.list"
        -o "Dir::Etc::sourceparts=-"
        -o "Dir::Etc::main=-" -o "Dir::Etc::parts=-"
        -o "Dir::Etc::trusted=-" -o "Dir::Etc::trustedparts=-"
        -o "APT::Architecture=$arch" -o "APT::Architectures::=$arch"
        -o "APT::Sandbox::User=$(id -un)"
        -o "APT::Get::AllowUnauthenticated=false"
        -o "Acquire::AllowInsecureRepositories=false"
        -o "Acquire::Languages=none"
    )
    printf 'Downloading signed Ubuntu Focal %s packages...\n' "$arch" >&2
    apt-get "${options[@]}" update > "$apt_dir/update.log" 2>&1 || {
        cat "$apt_dir/update.log" >&2
        exit 1
    }
    apt-get "${options[@]}" -o "Dir::Cache::archives=$apt_dir/plan" \
        --print-uris --no-install-recommends -y install "$@" \
        > "$apt_dir/plan.log" 2>&1 || {
        cat "$apt_dir/plan.log" >&2
        exit 1
    }
    awk '/^\047https:\/\// { print $2 }' "$apt_dir/plan.log" > "$apt_dir/packages" || exit 1
    [[ -s "$apt_dir/packages" ]] || {
        printf 'Error: Ubuntu package resolution produced no downloadable packages.\n' >&2
        exit 1
    }
    apt-get "${options[@]}" --download-only --no-install-recommends -y install "$@" \
        > "$apt_dir/download.log" 2>&1 || {
        cat "$apt_dir/download.log" >&2
        exit 1
    }
    local package
    while IFS= read -r package; do
        dpkg-deb -x "$apt_dir/var/cache/apt/archives/$package" "$destination" || exit 1
    done < "$apt_dir/packages"
)

# Fetches only the sdl2/ and mini/ folders of steward-fu/sdl2 at the pinned commit;
# git verifies every object against the commit id.
yokoi_fetch_miyoo_sdl() (
    set -euo pipefail
    local cache=$1 source="$1/steward-fu-sdl2-$YOKOI_MIYOO_SDL_COMMIT" fetch
    if [[ -f "$source/.yokoi-fetched" &&
          "$(git -C "$source" rev-parse HEAD 2>/dev/null)" == "$YOKOI_MIYOO_SDL_COMMIT" ]]; then
        exit 0
    fi
    fetch=$(mktemp -d "$cache/.fetch.XXXXXX") || exit 1
    trap 'rm -rf -- "$fetch"' EXIT
    printf 'Fetching Miyoo SDL2 source %s...\n' "$YOKOI_MIYOO_SDL_COMMIT" >&2
    # Callers use "|| exit 1", which disables set -e here, so check each step.
    git -C "$fetch" init -q || exit 1
    git -C "$fetch" remote add origin "$YOKOI_MIYOO_SDL_REPO" || exit 1
    git -C "$fetch" sparse-checkout set sdl2 mini || exit 1
    git -C "$fetch" fetch -q --depth 1 --filter=blob:none origin "$YOKOI_MIYOO_SDL_COMMIT" || exit 1
    git -C "$fetch" -c advice.detachedHead=false checkout -q FETCH_HEAD || exit 1
    [[ "$(git -C "$fetch" rev-parse HEAD)" == "$YOKOI_MIYOO_SDL_COMMIT" ]] || {
        printf 'Error: fetched Miyoo SDL2 source is not commit %s.\n' "$YOKOI_MIYOO_SDL_COMMIT" >&2
        exit 1
    }
    touch "$fetch/.yokoi-fetched" || exit 1
    rm -rf -- "$source" || exit 1
    mv -- "$fetch" "$source" || exit 1
    trap - EXIT
)

# Builds PortMaster's SDL2 2.26.2 into the staged aarch64 sysroot.
yokoi_build_portmaster_sdl() (
    set -euo pipefail
    local cache=$1 stage=$2 sysroot="$2/toolchain/sysroot"
    yokoi_download \
        https://github.com/libsdl-org/SDL/releases/download/release-2.26.2/SDL2-2.26.2.tar.gz \
        "$cache/SDL2-2.26.2.tar.gz" \
        95d39bc3de037fbdfa722623737340648de4f180a601b0afad27645d150b99e0 || exit 1
    tar -xzf "$cache/SDL2-2.26.2.tar.gz" -C "$stage" || exit 1
    printf 'Building PortMaster SDL2 2.26.2 for the cached ARM64 sysroot...\n' >&2
    cd "$stage/sdl-build" || exit 1
    CC=aarch64-linux-gnu-gcc CXX=aarch64-linux-gnu-g++ LD=aarch64-linux-gnu-ld \
    CFLAGS="-O2 --sysroot=$sysroot" CXXFLAGS="-O2 --sysroot=$sysroot" \
    CPPFLAGS= LDFLAGS="--sysroot=$sysroot" LIBS= \
    PKG_CONFIG_PATH= \
    PKG_CONFIG_LIBDIR="$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig" \
    PKG_CONFIG_SYSROOT_DIR="$sysroot" \
        "$stage/SDL2-2.26.2/configure" --host=aarch64-linux-gnu \
        --prefix=/usr --libdir=/usr/lib/aarch64-linux-gnu \
        --enable-shared --disable-static > "$stage/configure.log" 2>&1 || {
            cat "$stage/configure.log" >&2
            if [[ -f config.log ]]; then
                cat config.log >&2
            fi
            exit 1
        }
    make -j"${YOKOI_BUILD_JOBS:-2}" WAYLAND_SCANNER="$stage/toolchain/bin/wayland-scanner" \
        > "$stage/build.log" 2>&1 || {
        cat "$stage/build.log" >&2
        exit 1
    }
    make DESTDIR="$sysroot" WAYLAND_SCANNER="$stage/toolchain/bin/wayland-scanner" install \
        > "$stage/install.log" 2>&1 || {
        cat "$stage/build.log" >&2
        cat "$stage/install.log" >&2
        exit 1
    }
)

# Builds the patched Miyoo Mini SDL2 into the staged armhf sysroot. The SigmaStar
# libraries it links against are installed there for linking only: the device's own
# copies in /config/lib are used at run time.
yokoi_build_miyoo_sdl() (
    set -euo pipefail
    local cache=$1 stage=$2 sysroot="$2/toolchain/sysroot"
    local libdir="$sysroot/usr/lib/arm-linux-gnueabihf" src="$stage/miyoo-sdl"
    yokoi_fetch_miyoo_sdl "$cache" || exit 1
    mkdir "$src" || exit 1
    cp -a "$cache/steward-fu-sdl2-$YOKOI_MIYOO_SDL_COMMIT/sdl2" \
        "$cache/steward-fu-sdl2-$YOKOI_MIYOO_SDL_COMMIT/mini" "$src/" || exit 1
    patch -p1 --batch --forward -d "$src" \
        < "$yokoi_toolchain_script_dir/miyoo/sdl2-miyoo.patch" > "$stage/patch.log" 2>&1 || {
        cat "$stage/patch.log" >&2
        exit 1
    }
    printf 'Building Miyoo Mini SDL2 for the cached armhf sysroot...\n' >&2
    cd "$src/sdl2" || exit 1
    sh ./autogen.sh > "$stage/autogen.log" 2>&1 || {
        cat "$stage/autogen.log" >&2
        exit 1
    }
    # Built in-tree: the Miyoo drivers include ../mini/inc relative to sdl2/.
    local flags="-O2 -march=armv7-a -mtune=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard"
    flags+=" -include $yokoi_toolchain_script_dir/miyoo/glibc_compat_armhf.h"
    CC=arm-linux-gnueabihf-gcc CXX=arm-linux-gnueabihf-g++ LD=arm-linux-gnueabihf-ld \
    AR=arm-linux-gnueabihf-ar RANLIB=arm-linux-gnueabihf-ranlib \
    STRIP=arm-linux-gnueabihf-strip CFLAGS="$flags" CPPFLAGS= LDFLAGS= LIBS= \
    PKG_CONFIG_PATH= PKG_CONFIG_LIBDIR="$libdir/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$sysroot" \
        ./configure --host=arm-linux-gnueabihf --prefix=/usr --libdir=/usr/lib/arm-linux-gnueabihf \
        --enable-shared --disable-static --enable-video-mini --enable-audio-mini --enable-oss \
        --disable-alsa --disable-pulseaudio --disable-pipewire --disable-jack --disable-sndio \
        --disable-diskaudio --disable-dummyaudio --disable-libsamplerate \
        --disable-video-x11 --disable-video-wayland --disable-video-kmsdrm \
        --disable-video-vulkan --disable-video-opengl --disable-video-opengles \
        --disable-video-opengles2 --disable-video-dummy --disable-video-offscreen \
        --disable-video-vivante --disable-video-rpi --disable-video-directfb \
        --disable-dbus --disable-ime --disable-fcitx --disable-hidapi --disable-libudev \
        --disable-power --disable-joystick-virtual > "$stage/configure.log" 2>&1 || {
            cat "$stage/configure.log" >&2
            if [[ -f config.log ]]; then
                cat config.log >&2
            fi
            exit 1
        }
    # SDL derives this from git, which the copied source lacks.
    printf '#define SDL_REVISION "steward-fu/sdl2@%s + Yokoi patch"\n#define SDL_REVISION_NUMBER 0\n' \
        "$YOKOI_MIYOO_SDL_COMMIT" > include/SDL_revision.h || exit 1
    grep -q '^#define SDL_VIDEO_DRIVER_MINI 1' include/SDL_config.h || {
        printf 'Error: Miyoo Mini video driver was not enabled.\n' >&2
        exit 1
    }
    make -j"${YOKOI_BUILD_JOBS:-2}" > "$stage/build.log" 2>&1 || {
        cat "$stage/build.log" >&2
        exit 1
    }
    make DESTDIR="$sysroot" install > "$stage/install.log" 2>&1 || {
        cat "$stage/build.log" >&2
        cat "$stage/install.log" >&2
        exit 1
    }
    cp -- ../mini/lib/libmi_ao.so ../mini/lib/libmi_common.so ../mini/lib/libmi_sys.so \
        ../mini/lib/libmi_gfx.so "$libdir/" || exit 1
)

yokoi_install_toolchain() (
    set -euo pipefail
    local cache=$1 home=$2 stage triple=$YOKOI_TC_TRIPLE
    flock 9 || exit 1
    yokoi_toolchain_valid "$home" && exit 0
    stage=$(mktemp -d "$cache/.install.XXXXXX") || exit 1
    trap 'rm -rf -- "$stage"' EXIT
    yokoi_download \
        https://archive.ubuntu.com/ubuntu/pool/main/u/ubuntu-keyring/ubuntu-keyring_2021.03.26_all.deb \
        "$cache/ubuntu-keyring_2021.03.26_all.deb" \
        0d0e7ed6b112f5d03eabf3c7eb01ebdacf9c57714b279e90495cfc58c8c4520f || exit 1
    dpkg-deb -x "$cache/ubuntu-keyring_2021.03.26_all.deb" "$stage/keys" || exit 1
    local keyring="$stage/keys/usr/share/keyrings/ubuntu-archive-keyring.gpg"
    mkdir "$stage/toolchain" "$stage/toolchain/sysroot" "$stage/toolchain/bin" \
        "$stage/sdl-build" || exit 1
    if [[ "$triple" == aarch64-linux-gnu ]]; then
        yokoi_ubuntu_packages "$cache" amd64 "$stage/toolchain" "$keyring" \
            g++-10-aarch64-linux-gnu libwayland-bin || exit 1
        yokoi_ubuntu_packages "$cache" arm64 "$stage/toolchain/sysroot" "$keyring" \
            libc6-dev libstdc++-10-dev libsdl2-dev libdrm-dev libgbm-dev \
            libegl1-mesa-dev libgles2-mesa-dev || exit 1
    else
        yokoi_ubuntu_packages "$cache" amd64 "$stage/toolchain" "$keyring" \
            "g++-10-$triple" || exit 1
        yokoi_ubuntu_packages "$cache" "$YOKOI_TC_DEB_ARCH" "$stage/toolchain/sysroot" "$keyring" \
            libc6-dev libstdc++-10-dev || exit 1
    fi

    # Only compiler processes use the cached host libraries, never host make/APT.
    cat > "$stage/toolchain/bin/tool" <<EOF
#!/usr/bin/env bash
set -euo pipefail
home=\$(cd -- "\$(dirname -- "\${BASH_SOURCE[0]}")/.." && pwd)
tool=\${0##*/}
extra=()
case "\$tool" in
    $triple-gcc|$triple-g++)
        sysroot="\$home/sysroot"
        next_sysroot=0
        for arg in "\$@"; do
            if ((next_sysroot)); then
                sysroot=\$arg
                next_sysroot=0
            fi
            case "\$arg" in
                --sysroot=*) sysroot=\${arg#--sysroot=} ;;
                --sysroot) next_sysroot=1 ;;
            esac
        done
        # Prefer the sysroot's libc over Ubuntu's absolute-path cross-libc scripts.
        extra=("--sysroot=\$sysroot" "-L\$sysroot/usr/lib/$triple" "-L\$sysroot/lib/$triple")
        tool+=-10
        ;;
esac
exec env LD_LIBRARY_PATH="\$home/usr/lib/x86_64-linux-gnu\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" \\
    "\$home/usr/bin/\$tool" "\${extra[@]}" "\$@"
EOF
    chmod +x "$stage/toolchain/bin/tool" || exit 1
    local tool
    for tool in gcc g++ ar as ld nm objcopy objdump ranlib readelf strip; do
        ln -s tool "$stage/toolchain/bin/$triple-$tool" || exit 1
    done
    if [[ "$triple" == aarch64-linux-gnu ]]; then
        ln -s tool "$stage/toolchain/bin/wayland-scanner" || exit 1
    fi
    export PATH="$stage/toolchain/bin:$stage/toolchain/usr/bin:$PATH"
    local sysroot="$stage/toolchain/sysroot"
    # Focal's dev symlinks are absolute; left alone they dangle and the linker picks libc's .a files.
    local link
    while IFS= read -r -d '' link; do
        ln -sfr -- "$sysroot$(readlink "$link")" "$link" || exit 1
    done < <(find "$sysroot" -lname '/*' -print0)
    if [[ "$triple" == aarch64-linux-gnu ]]; then
        yokoi_build_portmaster_sdl "$cache" "$stage" || exit 1
    else
        yokoi_build_miyoo_sdl "$cache" "$stage" || exit 1
    fi
    printf '%s\n' "$YOKOI_TC_ID" > "$stage/toolchain/.yokoi-toolchain" || exit 1
    yokoi_toolchain_valid "$stage/toolchain" || {
        printf 'Error: cached Ubuntu %s toolchain/SDL2 validation failed.\n' "$YOKOI_TC_DEB_ARCH" >&2
        exit 1
    }
    if [[ -e "$home" ]]; then
        mv -- "$home" "$stage/previous-toolchain" || exit 1
    fi
    mv -- "$stage/toolchain" "$home" || exit 1
) 9>"$1/.lock"

yokoi_get_gnu_toolchain() {
    # Explicit compiler overrides retain the existing manual/multiarch workflow.
    [[ -z "${CXX:-}" ]] || return 0
    yokoi_toolchain_select || return 1
    if [[ "$(uname -s)" != Linux || "$(uname -m)" != x86_64 ]]; then
        printf 'Error: automatic setup requires x86-64 Linux; supply CXX and --sysroot on other hosts.\n' >&2
        return 1
    fi
    local cache=${YOKOI_TOOLCHAIN_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/yokoi/toolchains}
    local tool
    local -a tools=(apt-get dpkg-deb curl sha256sum tar gzip make pkg-config flock)
    [[ "$YOKOI_TC_DEB_ARCH" == arm64 ]] || tools+=(git patch autoconf)
    for tool in "${tools[@]}"; do
        if ! command -v "$tool" >/dev/null; then
            printf 'Error: missing bootstrap prerequisite: %s\n' "$tool" >&2
            return 1
        fi
    done
    if [[ "$cache" == *[!a-zA-Z0-9_./-]* ]]; then
        printf 'Error: toolchain cache path must not contain spaces or shell metacharacters: %s\n' "$cache" >&2
        return 1
    fi
    mkdir -p -- "$cache" || return 1
    cache=$(cd -- "$cache" && pwd) || return 1
    local home="$cache/$YOKOI_TC_ID"
    if ! yokoi_toolchain_valid "$home"; then
        yokoi_install_toolchain "$cache" "$home" || return 1
    fi
    export PATH="$home/bin:$home/usr/bin:$PATH"
    export CXX="$home/bin/$YOKOI_TC_TRIPLE-g++"
    export READELF=${READELF:-$home/bin/$YOKOI_TC_TRIPLE-readelf}
    export YOKOI_SYSROOT=${YOKOI_SYSROOT:-$home/sysroot}
    printf 'Using cached Ubuntu Focal %s toolchain: %s\n' "$YOKOI_TC_DEB_ARCH" "$home" >&2
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
yokoi_get_gnu_toolchain
