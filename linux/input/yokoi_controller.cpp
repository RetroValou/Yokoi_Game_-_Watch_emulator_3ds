#include "input/yokoi_controller.h"

#include <cstdio>
#include "yokoi_input_mapping.h"

namespace yokoi
{
    void Controller::open()
    {
        if (device_)
            return;
        for (int i = 0; i < SDL_NumJoysticks(); ++i)
        {
            if (!SDL_IsGameController(i))
                continue;
            device_.reset(SDL_GameControllerOpen(i));
            if (device_)
                break;
            std::fprintf(stderr, "Controller open failed: %s\n", SDL_GetError());
        }
    }

    void Controller::handle_event(const SDL_Event &event)
    {
        if (event.type == SDL_CONTROLLERDEVICEADDED)
            open();
        if (event.type == SDL_CONTROLLERDEVICEREMOVED && device_ &&
            !SDL_GameControllerGetAttached(device_.get()))
        {
            device_.reset();
            open();
        }
    }

    ControllerState Controller::poll(ControllerLayout layout)
    {
        struct Binding
        {
            SDL_GameControllerButton button;
            SDL_Scancode key;
            uint32_t bit;
        };
        constexpr Binding bindings[] = {
            {SDL_CONTROLLER_BUTTON_DPAD_UP, SDL_SCANCODE_UP, CTL_DPAD_UP},
            {SDL_CONTROLLER_BUTTON_DPAD_DOWN, SDL_SCANCODE_DOWN, CTL_DPAD_DOWN},
            {SDL_CONTROLLER_BUTTON_DPAD_LEFT, SDL_SCANCODE_LEFT, CTL_DPAD_LEFT},
            {SDL_CONTROLLER_BUTTON_DPAD_RIGHT, SDL_SCANCODE_RIGHT, CTL_DPAD_RIGHT},
            {SDL_CONTROLLER_BUTTON_A, SDL_SCANCODE_Z, CTL_A},
            {SDL_CONTROLLER_BUTTON_B, SDL_SCANCODE_X, CTL_B},
            {SDL_CONTROLLER_BUTTON_X, SDL_SCANCODE_S, CTL_X},
            {SDL_CONTROLLER_BUTTON_Y, SDL_SCANCODE_A, CTL_Y},
            {SDL_CONTROLLER_BUTTON_START, SDL_SCANCODE_RETURN, CTL_START},
            {SDL_CONTROLLER_BUTTON_BACK, SDL_SCANCODE_TAB, CTL_SELECT},
            {SDL_CONTROLLER_BUTTON_LEFTSHOULDER, SDL_SCANCODE_Q, CTL_L1},
            {SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, SDL_SCANCODE_R, CTL_MENU},
            {SDL_CONTROLLER_BUTTON_GUIDE, SDL_SCANCODE_F1, CTL_MENU},
        };
#if defined(YOKOI_MIYOO)
        // Miyoo Mini buttons arrive as keyboard keys from its SDL video driver, so its
        // own table replaces the desktop keys (its L2 sends Tab, the desktop Select).
        // MENU sends Escape, which the runtime already treats as the settings key.
        struct KeyBinding
        {
            SDL_Scancode key;
            uint32_t bit;
        };
        constexpr KeyBinding miyoo_keys[] = {
            {SDL_SCANCODE_UP, CTL_DPAD_UP},
            {SDL_SCANCODE_DOWN, CTL_DPAD_DOWN},
            {SDL_SCANCODE_LEFT, CTL_DPAD_LEFT},
            {SDL_SCANCODE_RIGHT, CTL_DPAD_RIGHT},
            {SDL_SCANCODE_SPACE, CTL_A},
            {SDL_SCANCODE_LCTRL, CTL_B},
            {SDL_SCANCODE_LSHIFT, CTL_X},
            {SDL_SCANCODE_LALT, CTL_Y},
            {SDL_SCANCODE_RETURN, CTL_START},
            {SDL_SCANCODE_RCTRL, CTL_SELECT},
            {SDL_SCANCODE_E, CTL_L1},
            {SDL_SCANCODE_T, CTL_MENU},
        };
        constexpr bool desktop_keys = false;
#else
        constexpr bool desktop_keys = true;
#endif
        const auto *keys = SDL_GetKeyboardState(nullptr);
        const bool layout_changed = layout != layout_;
        layout_ = layout;
        uint32_t mask = 0;
#if defined(YOKOI_MIYOO)
        for (const auto &binding : miyoo_keys)
        {
            if (keys[binding.key])
                mask |= binding.bit;
        }
#endif
        for (const auto &binding : bindings)
        {
            if (desktop_keys && keys[binding.key])
                mask |= binding.bit;
            bool held = device_ && SDL_GameControllerGetButton(device_.get(), binding.button);
            uint32_t bit = binding.bit;
            if (binding.button == SDL_CONTROLLER_BUTTON_BACK || binding.button == SDL_CONTROLLER_BUTTON_GUIDE)
            {
                const bool back = binding.button == SDL_CONTROLLER_BUTTON_BACK;
                auto &suppressed = suppressed_remapped_buttons_[back ? 0 : 1];
                if (layout_changed)
                    suppressed = held;
                // A held button must be released before acquiring its new meaning.
                suppressed = suppressed && held;
                held = held && !suppressed;
                if (layout == ControllerLayout::rgds)
                    bit = back ? CTL_MENU : CTL_SELECT;
            }
            if (held)
                mask |= bit;
        }
        if (device_)
        {
            const auto x = SDL_GameControllerGetAxis(device_.get(), SDL_CONTROLLER_AXIS_LEFTX);
            const auto y = SDL_GameControllerGetAxis(device_.get(), SDL_CONTROLLER_AXIS_LEFTY);
            if (x < -16000)
                mask |= CTL_DPAD_LEFT;
            if (x > 16000)
                mask |= CTL_DPAD_RIGHT;
            if (y < -16000)
                mask |= CTL_DPAD_UP;
            if (y > 16000)
                mask |= CTL_DPAD_DOWN;
        }
        // Menu navigation is edge-triggered; emulation consumes the held mask.
        const ControllerState state{mask, mask & ~previous_};
        previous_ = mask;
        return state;
    }
}
