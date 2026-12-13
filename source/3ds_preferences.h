#pragma once

#include <cstdint>

enum class ArtworkShadowMode : uint8_t { off = 0, black = 1, colour_match = 2 };
inline constexpr ArtworkShadowMode default_artwork_shadow_mode = ArtworkShadowMode::colour_match;
extern ArtworkShadowMode g_artwork_shadow_mode;

void load_artwork_shadow_mode();
bool save_artwork_shadow_mode();
