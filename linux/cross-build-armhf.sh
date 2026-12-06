#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: cross-build-armhf.sh [--sysroot DIR] [--output FILE]

Build Yokoi for the Miyoo Mini family (32-bit ARM, Onion and spruceOS), without
touching the ARM64 PortMaster build or linux/build/yokoi.
Defaults:
  --sysroot       Automatically cached armhf Linux + Miyoo SDL2 SDK.
  --output        linux/build/yokoi.armhf (relative to the repository).

Successful builds also assemble, under linux/build/:
  miyoo/onion/    Roms/PORTS/... for Onion (needs the Ports Collection package)
  miyoo/spruce/   App/Yokoi/ for spruceOS
  Yokoi_Game_Watch_emulator_Miyoo_Onion.zip and ..._Miyoo_spruce.zip of the same.

On x86-64 Linux, get_gnu_toolchain.sh downloads and caches Ubuntu Focal GNU armhf
cross-compilers and sysroot, then builds steward-fu's Miyoo Mini SDL2 with
linux/miyoo/sdl2-miyoo.patch. Host requirements: apt-get, dpkg-deb, make,
pkg-config, curl, tar, gzip, sha256sum, flock, git, patch, autoconf, zip.

Use --sysroot for a complete armhf root containing the Miyoo SDL2 headers,
libSDL2.so, sdl2.pc and the SigmaStar libmi_*.so it links against.
Environment overrides: CXX (skip automatic setup), PKG_CONFIG, READELF,
YOKOI_TOOLCHAIN_CACHE, YOKOI_BUILD_JOBS (default 2).
No system packages are installed and no ROM pack is needed.
EOF
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

# The Miyoo Mini firmware ships glibc 2.28; nothing may need a newer symbol version.
max_glibc=2.28

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
sysroot=${YOKOI_SYSROOT:-}
output="$script_dir/build/yokoi.armhf"
while (($#)); do
    case "$1" in
        --sysroot|--output)
            (($# >= 2)) && [[ -n "$2" ]] || fail "$1 requires a value."
            case "$1" in
                --sysroot) sysroot=$2 ;;
                --output) output=$2 ;;
            esac
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown argument: $1 (use --help)." ;;
    esac
done

[[ -z "$sysroot" || -d "$sysroot" ]] || fail "Sysroot directory does not exist: $sysroot"
export YOKOI_SYSROOT="$sysroot"
export YOKOI_TOOLCHAIN_ARCH=armhf
source "$script_dir/get_gnu_toolchain.sh"
sysroot=${YOKOI_SYSROOT:-/}
sysroot=$(cd -- "$sysroot" && pwd)
compiler=${CXX:-arm-linux-gnueabihf-g++}
pkg_config=${PKG_CONFIG:-pkg-config}
readelf=${READELF:-readelf}
for tool in "$compiler" "$pkg_config" "$readelf" make zip; do
    command -v "$tool" >/dev/null || fail "Missing tool: $tool. See linux/README.md for prerequisites."
done
machine=$("$compiler" -dumpmachine)
case "$machine" in
    arm*-linux-gnueabihf) ;;
    *) fail "Compiler targets $machine, not 32-bit hard-float ARM Linux: $compiler" ;;
esac

# Do not let a host sdl2.pc or PKG_CONFIG_PATH supply x86 libraries.
root=${sysroot%/}
libdir="$root/usr/lib/arm-linux-gnueabihf"
export PKG_CONFIG_PATH=
export PKG_CONFIG_LIBDIR="$libdir/pkgconfig:$root/usr/lib/pkgconfig:$root/usr/local/lib/pkgconfig"
export PKG_CONFIG_SYSROOT_DIR="$sysroot"
if ! "$pkg_config" --print-errors --atleast-version=2.0.10 sdl2; then
    fail "armhf SDL2 development files (>= 2.0.10) are missing under $sysroot."
fi
sdl_cflags=$("$pkg_config" --cflags sdl2)
sdl_libs=$("$pkg_config" --libs sdl2)
sdl_library=$(readlink -f -- "$libdir/libSDL2.so") || fail "Missing $libdir/libSDL2.so"

# Highest GLIBC_x.y symbol version a binary needs.
needed_glibc() {
    LC_ALL=C "$readelf" -V "$1" | grep -oE 'GLIBC_[0-9]+\.[0-9]+(\.[0-9]+)?' |
        sed 's/^GLIBC_//' | sort -uV | tail -n 1
}
check_glibc() {
    local needed
    needed=$(needed_glibc "$1")
    [[ -n "$needed" ]] || fail "Could not read the glibc versions needed by $1"
    [[ "$(printf '%s\n%s\n' "$needed" "$max_glibc" | sort -V | tail -n 1)" == "$max_glibc" ]] ||
        fail "$1 needs GLIBC_$needed; the Miyoo Mini has $max_glibc. Output was not installed."
    printf '%s needs at most GLIBC_%s\n' "${1##*/}" "$needed"
}

mkdir -p -- "$script_dir/build"
temp_dir=$(mktemp -d "$script_dir/build/.armhf.XXXXXX")
trap 'rm -rf -- "$temp_dir"' EXIT
# Cortex-A7 with NEON; libstdc++/libgcc linked statically as for ARM64.
arch_flags="-march=armv7-a -mtune=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard"
CPPFLAGS="${CPPFLAGS:+$CPPFLAGS }-DYOKOI_MIYOO=1" \
LDFLAGS="${LDFLAGS:+$LDFLAGS }-static-libstdc++ -static-libgcc -Wl,-rpath-link=$libdir" \
make --no-print-directory -C "$script_dir" -B \
    TARGET="$temp_dir/yokoi" CXX="$compiler" SYSROOT="$sysroot" \
    CXXFLAGS="-O2 -std=c++20 -Wall -Wextra $arch_flags -include $script_dir/miyoo/glibc_compat_armhf.h" \
    SDL_CFLAGS="$sdl_cflags" SDL_LIBS="$sdl_libs"

header=$(LC_ALL=C "$readelf" -h "$temp_dir/yokoi")
[[ "$header" =~ Class:[[:space:]]+ELF32 ]] &&
    [[ "$header" =~ Machine:[[:space:]]+ARM ]] &&
    [[ "$header" =~ hard-float ]] ||
    fail "Build did not produce a 32-bit hard-float ARM executable; output was not installed."
check_glibc "$temp_dir/yokoi"
check_glibc "$sdl_library"

mkdir -p -- "$(dirname -- "$output")"
install -m 755 -T -- "$temp_dir/yokoi" "$output"

# Package: one payload folder, placed where each firmware expects it.
miyoo="$script_dir/miyoo"
payload="$temp_dir/payload"
mkdir -p "$payload/libs" "$payload/licenses"
install -m 755 -T -- "$temp_dir/yokoi" "$payload/yokoi.armhf"
"${compiler%g++}strip" -o "$payload/libs/libSDL2-2.0.so.0" "$sdl_library" 2>/dev/null ||
    install -m 755 -T -- "$sdl_library" "$payload/libs/libSDL2-2.0.so.0"
install -m 755 -T -- "$miyoo/launch.sh" "$payload/launch.sh"
install -m 644 -- "$miyoo/INSTALL.txt" "$payload/"
install -m 644 -- "$script_dir"/portmaster/yokoi/licenses/* "$miyoo"/licenses/* \
    "$miyoo/sdl2-miyoo.patch" "$payload/licenses/"

packages="$script_dir/build/miyoo"
rm -rf -- "$packages"
onion_game="$packages/onion/Roms/PORTS/Games/Yokoi"
onion_shortcuts="$packages/onion/Roms/PORTS/Shortcuts/Emulators"
spruce_app="$packages/spruce/App/Yokoi"
mkdir -p "$onion_game" "$onion_shortcuts" "$spruce_app"
cp -a "$payload/." "$onion_game/"
install -m 755 -- "$miyoo/onion/Yokoi.port" "$onion_shortcuts/"
cp -a "$payload/." "$spruce_app/"
install -m 644 -- "$miyoo/spruce/config.json" "$miyoo/icon.png" "$spruce_app/"

for firmware in onion:Onion spruce:spruce; do
    zip_file="$script_dir/build/Yokoi_Game_Watch_emulator_Miyoo_${firmware#*:}.zip"
    firmware=${firmware%%:*}
    rm -f -- "$zip_file"
    (cd "$packages/$firmware" && zip -qrX "$zip_file" .)
    printf 'Packaged %s\n' "$zip_file"
done
printf '\nBuilt armhf executable: %s\n' "$output"
LC_ALL=C "$readelf" -d "$output" | awk '/NEEDED/ { print }'
