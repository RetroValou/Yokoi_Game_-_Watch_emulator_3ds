#pragma once

#include <array>
#include <cstddef>
#include <vector>

namespace yokoi
{
    enum class AppMode { select, load_prompt, game };
    enum class ControllerLayout { standard, rgds };
    enum class ShadowMode { off, black, colour_match };
    enum class Setting { segments, background, shadow, controller_layout, swap, quit_game, top_only, exit_app, close };

    inline constexpr ShadowMode default_shadow_mode = ShadowMode::colour_match;

    struct UiState
    {
        AppMode mode = AppMode::select;
        bool settings_open = false;
        std::size_t settings_row = 0;
        bool load_save = false;
        bool has_save = false;
        bool swap_screens = false;
        ControllerLayout controller_layout = ControllerLayout::standard;
        bool top_only = false;
        ShadowMode shadow_mode = default_shadow_mode;
    };

    inline constexpr std::array<int, 3> segment_alphas{0, 5, 10};
    inline constexpr std::array<const char *, 3> segment_names{"None", "Light", "Dark"};
    inline constexpr std::array<const char *, 3> shadow_names{"Off", "Black", "Colour Match"};
    inline constexpr int settings_row_top = 78;
    inline constexpr int settings_row_step = 48;

    inline std::vector<Setting> settings_items(const UiState &ui, bool dual)
    {
        std::vector<Setting> items{Setting::segments, Setting::background, Setting::shadow, Setting::controller_layout};
        if (dual)
            items.push_back(Setting::swap);
        if (ui.mode == AppMode::game)
        {
            items.push_back(Setting::quit_game);
            if (!dual)
                items.push_back(Setting::top_only);
        }
        else
            items.push_back(Setting::exit_app);
        items.push_back(Setting::close);
        return items;
    }

    void load_display_preferences(UiState &ui);
    void save_display_preferences(const UiState &ui);
}
