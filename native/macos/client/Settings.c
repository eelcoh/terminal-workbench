/* The bridge to the shared, toolkit-free settings code; see Settings.h. */
#include "Settings.h"
#include "../../../spikes/qt-input/core/portable_config.h"

static BandRgb rgb(ThemeRgb color) { return (BandRgb){color.r, color.g, color.b}; }
static void convert(const Theme *theme, BandTheme *result)
{
    result->background = rgb(theme->background); result->foreground = rgb(theme->foreground); result->cursor = rgb(theme->cursor);
    result->selection_background = rgb(theme->selection_background); result->selection_foreground = rgb(theme->selection_foreground);
    for (int i = 0; i < 256; ++i) result->palette[i] = rgb(theme->palette[i]);
    result->light = theme_light(theme);
}
static void fill(const PortableConfig *config, BandSettings *settings)
{
    Theme preset = theme_preset(false);
    convert(config->has_terminal ? &config->terminal : &preset, &settings->theme);
    settings->font_size = config->font.size;
    snprintf(settings->font_family, sizeof(settings->font_family), "%s", font_preferences_label(&config->font));
    settings->terminal_width = config->terminal_width;
}
void band_settings_defaults(BandSettings *settings)
{
    PortableConfig config; char error[256];
    portable_read(NULL, true, &config, error, sizeof(error));
    fill(&config, settings);
}
bool band_settings_load(const char *path, BandSettings *settings, char *error, size_t capacity)
{
    PortableConfig config;
    if (!portable_read(path, true, &config, error, capacity)) { band_settings_defaults(settings); return false; }
    fill(&config, settings);
    return true;
}
bool band_theme_parse(const char *text, BandTheme *theme)
{
    Theme base = theme_preset(false), parsed; int ignored = 0; char error[256];
    if (!theme_read_text(text, &base, &parsed, &ignored, error, sizeof(error))) return false;
    convert(&parsed, theme);
    return true;
}
