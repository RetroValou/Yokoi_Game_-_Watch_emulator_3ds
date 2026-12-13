package com.retrovalou.yokoi.prefs;

import android.content.Context;
import android.util.Log;

public final class AppPrefs {
    private static final String PREFS_NAME = "yokoi_prefs";
    private static final String KEY_SHOW_OVERLAY_CONTROLS = "show_overlay_controls";
    private static final String KEY_SWAP_SCREENS = "swap_screens";
    private static final String KEY_SHADOW_MODE = "shadow_mode";

    public static final int SHADOW_OFF = 0;
    public static final int SHADOW_BLACK = 1;
    public static final int SHADOW_COLOUR_MATCH = 2;

    private AppPrefs() {
    }

    public static boolean getShowOverlayControls(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_SHOW_OVERLAY_CONTROLS, false);
    }

    public static boolean getSwapScreens(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_SWAP_SCREENS, false);
    }

    public static void setSwapScreens(Context context, boolean swap) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_SWAP_SCREENS, swap)
                .apply();
    }

    public static int getShadowMode(Context context) {
        int mode = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getInt(KEY_SHADOW_MODE, SHADOW_COLOUR_MATCH);
        if (mode < SHADOW_OFF || mode > SHADOW_COLOUR_MATCH) {
            Log.w("Yokoi", "Invalid shadow mode: " + mode + ", using Colour Match");
            return SHADOW_COLOUR_MATCH;
        }
        return mode;
    }

    public static void setShadowMode(Context context, int mode) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_SHADOW_MODE, mode)
                .apply();
    }

    public static void setShowOverlayControls(Context context, boolean enabled) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_SHOW_OVERLAY_CONTROLS, enabled)
                .apply();
    }
}
