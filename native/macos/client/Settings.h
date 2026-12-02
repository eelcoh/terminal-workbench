// The owner's settings for the Mac client, read through the same C headers
// the Qt client uses (clients/shared): config.conf's terminal theme and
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
// A key with its modifiers, as the shared shortcut code numbers them: the
// key is 'A'..'Z', '0'..'9', 61 (=), 45 (-), 47 (/), 262-265 (Right, Left,
// Down, Up), 32 (Space) and the other named keys; 0 is unbound. Modifiers:
// 1 Control, 2 Shift, 4 Option, 8 Command.
typedef struct { int key; unsigned mods; } BandChord;
#define BAND_COMMAND_MAX 64
typedef struct {
    BandTheme theme;            // config.conf's terminal-theme, or Band's dark preset
    int font_size;              // [font] size
    char font_family[96];       // [font] family: a bundled name or an installed family
    double terminal_width;      // a new pane's share of the strip
    BandChord shortcuts[BAND_COMMAND_MAX];   // by command index; [shortcuts] over Band's defaults
} BandSettings;

// Band's defaults, as when there is no config.conf.
void band_settings_defaults(BandSettings *settings);
// config.conf at `path` (a missing file gives the defaults). False with a
// message when the file is malformed; `settings` then holds the defaults.
bool band_settings_load(const char *path, BandSettings *settings, char *error, size_t capacity);
// Band's commands, the list both clients share: their number, and by index
// the ID config.conf uses, the title and the one-line description.
int band_command_count(void);
const char *band_command_id(int index);
const char *band_command_title(int index);
const char *band_command_detail(int index);
// The index of a command ID, or -1.
int band_command_index(const char *id);

// A theme in Ghostty's color-file format, over Band's preset for what it leaves out.
bool band_theme_parse(const char *text, BandTheme *theme);
int band_built_in_theme_count(void);
const char *band_built_in_theme_name(int index);
bool band_built_in_theme(const char *name, BandTheme *theme);

typedef void (*BandHostVisitor)(void *context, const char *identity, const char *name, const char *destination, const char *directory);
void band_visit_configured_hosts(const char *path, BandHostVisitor visit, void *context);
bool band_host_id_valid(const char *identity);
bool band_ssh_destination_valid(const char *destination);

typedef void (*BandAppVisitor)(void *context, const char *identity, const char *name, const char *command, const char *directory);
void band_visit_configured_apps(const char *path, bool apple, BandAppVisitor visit, void *context);

#ifdef __cplusplus
}
#endif
