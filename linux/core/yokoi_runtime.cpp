#include "core/yokoi_runtime.h"

#include <SDL.h>
#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <memory>
#include <stdexcept>
#include <string>
#include "core/yokoi_app.h"
#include "core/yokoi_sdl.h"
#include "core/yokoi_version.h"
#include "input/yokoi_controller.h"
#include "render/yokoi_render.h"
#include "std/gw_pack.h"
#include "std/platform_paths.h"

namespace yokoi
{
    void run_application(const char *pack_path, const char *storage_root)
    {
        std::fprintf(stderr, "Yokoi Linux %s\n", app_version);
        std::string error;
        set_storage_root(storage_root);
        std::filesystem::create_directories(::storage_root());
        if (!gw_pack::load(pack_path, &error))
            throw std::runtime_error(error);
        if (!gw_pack::game_count() || gw_pack::game_count() > 255)
            throw std::runtime_error("Pack must contain 1..255 games");
        require_sdl(SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER) == 0, "SDL init");
        // Sound is optional: without a usable audio driver, play silently rather than quit.
        SDL_ClearError();
        if (SDL_InitSubSystem(SDL_INIT_AUDIO) != 0)
            std::fprintf(stderr, "Audio driver unavailable: %s\n",
                         *SDL_GetError() ? SDL_GetError() : "no usable audio device");
        SDL_SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "linear");
        SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0");
        SDL_SetHint(SDL_HINT_MOUSE_TOUCH_EVENTS, "0");
        const int display_count = SDL_GetNumVideoDisplays();
        require_sdl(display_count > 0, "SDL video displays");
        std::fprintf(stderr, "Video driver: %s; SDL displays: %d\n",
                     SDL_GetCurrentVideoDriver(), display_count);
        {
            // Destroy controllers, sessions and textures before the renderer/window and SDL.
            using Window = std::unique_ptr<SDL_Window, decltype(&SDL_DestroyWindow)>;
            using Renderer = std::unique_ptr<SDL_Renderer, decltype(&SDL_DestroyRenderer)>;
            Window window(SDL_CreateWindow("Yokoi", SDL_WINDOWPOS_CENTERED_DISPLAY(0), SDL_WINDOWPOS_CENTERED_DISPLAY(0),
                                           logical_width, logical_height, SDL_WINDOW_FULLSCREEN_DESKTOP),
                          SDL_DestroyWindow);
            require_sdl(window != nullptr, "Window");
            const auto create_renderer = [](SDL_Window *target)
            {
                Renderer result(SDL_CreateRenderer(target, -1, SDL_RENDERER_ACCELERATED), SDL_DestroyRenderer);
                if (!result)
                    result.reset(SDL_CreateRenderer(target, -1, SDL_RENDERER_SOFTWARE));
                return result;
            };
            Renderer renderer = create_renderer(window.get());
            require_sdl(renderer != nullptr, "Renderer");
            if (SDL_RendererInfo info{}; SDL_GetRendererInfo(renderer.get(), &info) == 0)
                std::fprintf(stderr, "Renderer: %s\n", info.name);
            require_sdl(SDL_RenderSetLogicalSize(renderer.get(), logical_width, logical_height) == 0, "Logical size");
            Window secondary_window(nullptr, SDL_DestroyWindow);
            Renderer secondary_renderer(nullptr, SDL_DestroyRenderer);
            if (display_count >= 2)
            {
                secondary_window.reset(SDL_CreateWindow("Yokoi - second screen",
                    SDL_WINDOWPOS_CENTERED_DISPLAY(1), SDL_WINDOWPOS_CENTERED_DISPLAY(1),
                    logical_width, logical_height, SDL_WINDOW_FULLSCREEN_DESKTOP));
                if (!secondary_window)
                    std::fprintf(stderr, "Second display window unavailable: %s; using one display.\n", SDL_GetError());
                else if (SDL_GetWindowDisplayIndex(secondary_window.get()) != 1)
                {
                    std::fprintf(stderr, "Second window was not placed on display 1; using one display.\n");
                    secondary_window.reset();
                }
                else
                {
                    secondary_renderer = create_renderer(secondary_window.get());
                    if (!secondary_renderer)
                        std::fprintf(stderr, "Second display renderer unavailable: %s; using one display.\n", SDL_GetError());
                    else if (SDL_RenderSetLogicalSize(secondary_renderer.get(), logical_width, logical_height) < 0)
                    {
                        std::fprintf(stderr, "Second display logical size failed: %s; using one display.\n", SDL_GetError());
                        secondary_renderer.reset();
                    }
                    if (!secondary_renderer)
                        secondary_window.reset();
                }
            }
            const auto log_output_size = [](int display, SDL_Renderer *target)
            {
                int width, height;
                if (SDL_GetRendererOutputSize(target, &width, &height) == 0)
                    std::fprintf(stderr, "SDL display %d renderer output: %dx%d\n", display, width, height);
                else
                    std::fprintf(stderr, "SDL display %d output size failed: %s\n", display, SDL_GetError());
            };
            log_output_size(0, renderer.get());
            if (secondary_renderer)
                log_output_size(1, secondary_renderer.get());
            // Stock Linux RGDS exposes the top panel first, unlike Android's primary display.
            App app(renderer.get(), secondary_renderer.get());
            app.initialize();
            if (secondary_renderer)
                std::fprintf(stderr, "Dual-screen mode: top display %d, bottom display %d.\n",
                    app.ui().swap_screens ? 1 : 0, app.ui().swap_screens ? 0 : 1);
            else
                std::fprintf(stderr, "Single-screen mode.\n");
            app.open_audio();
            Controller controller;
            controller.open();
            bool quit = false;
            auto deadline = SDL_GetPerformanceCounter();
            const auto frequency = SDL_GetPerformanceFrequency();
            // YOKOI_FRAME_STATS=1 logs where frame time goes, every 5 seconds.
            const char *stats_setting = SDL_getenv("YOKOI_FRAME_STATS");
            const bool frame_stats = stats_setting && *stats_setting && *stats_setting != '0';
            Uint64 stats_tick = 0, stats_draw = 0, stats_worst = 0;
            int stats_frames = 0, stats_late = 0;
            const auto ms = [&](Uint64 ticks) { return double(ticks) * 1000 / double(frequency); };
#if defined(YOKOI_MIYOO)
            // The Mini's sleeps often wake a few milliseconds late; make that up so games keep
            // full speed, but still drop longer stalls such as loading.
            const Uint64 catch_up = 2 * frequency / 60;
#else
            const Uint64 catch_up = 0;
#endif
            while (!quit)
            {
                SDL_Event event;
                while (SDL_PollEvent(&event))
                {
                    if (event.type == SDL_QUIT)
                        quit = true;
                    controller.handle_event(event);
                    if (event.type == SDL_KEYDOWN && !event.key.repeat &&
                        (event.key.keysym.sym == SDLK_ESCAPE || event.key.keysym.sym == SDLK_AC_BACK))
                        app.toggle_settings();
                    if (event.type == SDL_WINDOWEVENT && event.window.event == SDL_WINDOWEVENT_CLOSE)
                        quit = true;
                    if (event.type == SDL_MOUSEBUTTONDOWN || event.type == SDL_MOUSEBUTTONUP ||
                        (event.type == SDL_MOUSEMOTION && (event.motion.state & SDL_BUTTON_LMASK)))
                    {
                        if ((event.type == SDL_MOUSEMOTION ? event.motion.which : event.button.which) == SDL_TOUCH_MOUSEID)
                            continue;
                        const Uint32 id = event.type == SDL_MOUSEMOTION ? event.motion.windowID : event.button.windowID;
                        const bool bottom = secondary_window && id == SDL_GetWindowID(secondary_window.get());
                        if (id != SDL_GetWindowID(window.get()) && !bottom)
                            continue;
                        if (event.type != SDL_MOUSEMOTION && event.button.button != SDL_BUTTON_LEFT)
                            continue;
                        app.handle_pointer({SDL_MOUSE_TOUCHID, 0},
                            event.type == SDL_MOUSEMOTION ? event.motion.x : event.button.x,
                            event.type == SDL_MOUSEMOTION ? event.motion.y : event.button.y,
                            event.type == SDL_MOUSEMOTION ? PointerPhase::move :
                                event.type == SDL_MOUSEBUTTONDOWN ? PointerPhase::press : PointerPhase::release, bottom);
                    }
                    if (event.type == SDL_FINGERDOWN || event.type == SDL_FINGERUP || event.type == SDL_FINGERMOTION)
                    {
                        if (event.tfinger.touchId == SDL_MOUSE_TOUCHID)
                            continue;
                        const bool bottom = secondary_window && event.tfinger.windowID == SDL_GetWindowID(secondary_window.get());
                        if (event.tfinger.windowID != SDL_GetWindowID(window.get()) && !bottom)
                            continue;
                        app.handle_pointer({event.tfinger.touchId, event.tfinger.fingerId},
                            event.tfinger.x * logical_width, event.tfinger.y * logical_height,
                            event.type == SDL_FINGERMOTION ? PointerPhase::move :
                                event.type == SDL_FINGERDOWN ? PointerPhase::press : PointerPhase::release, bottom);
                    }
                }
                const auto state = controller.poll(app.ui().controller_layout);
                if (app.handle_input(state))
                    quit = true;
                const auto tick_start = SDL_GetPerformanceCounter();
                app.tick(state.held);
                const auto draw_start = SDL_GetPerformanceCounter();
                app.draw();
                // Keep the original 60 Hz pacing; discard lateness rather than catching up.
                deadline += frequency / 60;
                const auto now = SDL_GetPerformanceCounter();
                if (frame_stats)
                {
                    stats_tick += draw_start - tick_start;
                    stats_draw += now - draw_start;
                    stats_worst = std::max(stats_worst, now - tick_start);
                    stats_late += deadline <= now;
                    if (++stats_frames == 300)
                    {
                        std::fprintf(stderr, "Frame stats (300 frames, ms): emulate %.2f, draw %.2f "
                                     "(render and present %.2f), worst %.2f, late %d, unchanged %d\n",
                                     ms(stats_tick) / 300, ms(stats_draw) / 300, ms(present_ticks) / 300,
                                     ms(stats_worst), stats_late, unchanged_frames);
                        stats_tick = stats_draw = stats_worst = present_ticks = 0;
                        stats_frames = stats_late = unchanged_frames = 0;
                    }
                }
                if (deadline > now)
                    SDL_Delay(Uint32((deadline - now) * 1000 / frequency));
                else if (now - deadline > catch_up)
                    deadline = now;
            }
            app.save();
        }
        SDL_Quit();
        gw_pack::unload();
    }
}
