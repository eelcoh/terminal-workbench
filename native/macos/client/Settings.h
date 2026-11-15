// The owner's settings for the Mac client, read through the same C headers
// the Qt client uses (spikes/qt-input/core): config.conf's terminal theme and
// font, and Ghostty-format theme text. Plain C so both sides can include it.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct { uint8_t r, g, b; } BandRgb;
typedef struct {
    BandRgb background, foreground, cursor, selection_background, selection_foreground;
    BandRgb palette[256];
    bool light;
} BandTheme;
typedef struct {
    BandTheme theme;            // config.conf's terminal-theme, or Band's dark preset
    int font_size;              // [font] size
    char font_family[96];       // [font] family: a bundled name or an installed family
    double terminal_width;      // a new pane's share of the strip
} BandSettings;

// Band's defaults, as when there is no config.conf.
void band_settings_defaults(BandSettings *settings);
// config.conf at `path` (a missing file gives the defaults). False with a
// message when the file is malformed; `settings` then holds the defaults.
bool band_settings_load(const char *path, BandSettings *settings, char *error, size_t capacity);
// A theme in Ghostty's color-file format, over Band's preset for what it leaves out.
bool band_theme_parse(const char *text, BandTheme *theme);

#ifdef __cplusplus
}
#endif
