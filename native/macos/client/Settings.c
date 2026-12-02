/* The bridge to the shared, toolkit-free settings code; see Settings.h. */
#include "Settings.h"
#include "portable_config.h"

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
    memset(settings, 0, sizeof(*settings));
    Theme preset = theme_preset(false);
    convert(config->has_terminal ? &config->terminal : &preset, &settings->theme);
    settings->font_size = config->font.size;
    snprintf(settings->font_family, sizeof(settings->font_family), "%s", font_preferences_label(&config->font));
    settings->terminal_width = config->terminal_width;
    for (int i = 0; i < COMMAND_COUNT; ++i) settings->shortcuts[i] = (BandChord){config->shortcuts.bindings[i].key, config->shortcuts.bindings[i].mods};
}
_Static_assert(COMMAND_COUNT <= BAND_COMMAND_MAX, "BAND_COMMAND_MAX is too small for the command list");
int band_command_count(void) { return COMMAND_COUNT; }
const char *band_command_id(int index) { return index >= 0 && index < COMMAND_COUNT ? command_ids[index] : ""; }
const char *band_command_title(int index) { return index >= 0 && index < COMMAND_COUNT ? command_definitions[index].title : ""; }
const char *band_command_detail(int index) { return index >= 0 && index < COMMAND_COUNT ? command_definitions[index].detail : ""; }
int band_command_index(const char *id)
{
    for (int i = 0; i < COMMAND_COUNT; ++i) if (!strcmp(id, command_ids[i])) return i;
    return -1;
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
int band_built_in_theme_count(void) { return THEME_CATALOG_COUNT; }
const char *band_built_in_theme_name(int index)
{
    return index >= 0 && index < THEME_CATALOG_COUNT ? theme_catalog_name(index) : NULL;
}
bool band_built_in_theme(const char *name, BandTheme *theme)
{
    if (!name) return false;
    for (int i = 0; i < THEME_CATALOG_COUNT; ++i) {
        if (strcmp(name, theme_catalog_name(i))) continue;
        if (i >= 2) return band_theme_parse(theme_bundled_sources[i - 2], theme);
        const Theme preset = theme_preset(i == 1);
        convert(&preset, theme);
        return true;
    }
    return false;
}
void band_visit_configured_hosts(const char *path, BandHostVisitor visit, void *context)
{
    PortableConfig config;
    PortableHosts hosts;
    char error[256];
    if (!path || !portable_read_full(path, true, false, &config, NULL, &hosts, error, sizeof(error))) return;
    for (int i = 0; i < hosts.count; ++i) {
        const PortableHost *host = &hosts.hosts[i];
        visit(context, host->id, host->name, host->destination, host->directory);
    }
}
bool band_host_id_valid(const char *identity) { return identity && portable_host_id(identity); }
bool band_ssh_destination_valid(const char *destination) { return destination && portable_destination(destination); }
void band_visit_configured_apps(const char *path, bool apple, BandAppVisitor visit, void *context)
{
    if (!path) return;
    PortableConfig config;
    PortableApps *apps = calloc(1, sizeof(*apps));
    if (!apps) return;
    char error[256];
    if (portable_read_full(path, apple, false, &config, apps, NULL, error, sizeof(error))) {
        for (int i = 0; i < apps->count; ++i) {
            const PortableApp *app = &apps->apps[i];
            visit(context, app->id, app->name, app->command, app->directory);
        }
    }
    free(apps);
}
