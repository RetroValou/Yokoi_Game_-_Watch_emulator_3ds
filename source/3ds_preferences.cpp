#include "3ds_preferences.h"
#include "std/debug_log.h"
#include "std/platform_paths.h"

#include <cerrno>
#include <cstdio>

ArtworkShadowMode g_artwork_shadow_mode = default_artwork_shadow_mode;

void load_artwork_shadow_mode() {
    g_artwork_shadow_mode = default_artwork_shadow_mode;
    const auto path = storage_path("yokoi_3ds_shadow.dat");
    FILE* file = fopen(path.c_str(), "rb");
    if (!file) {
        if (errno != ENOENT) {
            YOKOI_LOG("settings: cannot read artwork shadow mode; using default (path='%s')", path.c_str());
        }
        return;
    }

    const int mode = fgetc(file);
    const bool extra = fgetc(file) != EOF;
    const bool read_failed = ferror(file) != 0;
    const bool closed = fclose(file) == 0;
    if (read_failed || !closed || extra ||
        mode < static_cast<int>(ArtworkShadowMode::off) ||
        mode > static_cast<int>(ArtworkShadowMode::colour_match)) {
        YOKOI_LOG("settings: invalid artwork shadow mode; using default (path='%s')", path.c_str());
        return;
    }
    g_artwork_shadow_mode = static_cast<ArtworkShadowMode>(mode);
}

bool save_artwork_shadow_mode() {
    const auto path = storage_path("yokoi_3ds_shadow.dat");
    FILE* file = fopen(path.c_str(), "wb");
    if (!file) {
        YOKOI_LOG("settings: cannot open artwork shadow mode for writing (path='%s')", path.c_str());
        return false;
    }
    const bool wrote = fputc(static_cast<int>(g_artwork_shadow_mode), file) != EOF;
    const bool closed = fclose(file) == 0;
    if (!wrote || !closed) {
        YOKOI_LOG("settings: cannot write artwork shadow mode (path='%s')", path.c_str());
    }
    return wrote && closed;
}
