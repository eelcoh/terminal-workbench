// Shared by the Mac client's sources: the terminal's cell and small helpers.
#import <AppKit/AppKit.h>
#include <ghostty/vt.h>
#include "Settings.h"
#include <string>

template <typename T> static T sized() { T value{}; value.size = sizeof(T); return value; }

struct Cell {
    GhosttyColorRgb fg, bg;
    bool bold = false, italic = false, underline = false, selected = false;
    int wide = 0;
    std::string text;
};

static inline NSColor *color(GhosttyColorRgb c, CGFloat alpha = 1) { return [NSColor colorWithSRGBRed:c.r / 255.0 green:c.g / 255.0 blue:c.b / 255.0 alpha:alpha]; }
static inline bool same(GhosttyColorRgb a, GhosttyColorRgb b) { return a.r == b.r && a.g == b.g && a.b == b.b; }
static inline GhosttyColorRgb vt(BandRgb c) { return GhosttyColorRgb{c.r, c.g, c.b}; }
// `amount` of the way from a to b: the chrome's tones come from the theme this way, as in the Qt client.
static inline NSColor *mix(BandRgb a, BandRgb b, CGFloat amount, CGFloat alpha = 1) {
    return [NSColor colorWithSRGBRed:(a.r + (b.r - a.r) * amount) / 255.0 green:(a.g + (b.g - a.g) * amount) / 255.0 blue:(a.b + (b.b - a.b) * amount) / 255.0 alpha:alpha];
}

// The owner's settings, loaded once in main.
extern BandSettings BandCurrentSettings;
// The window's terminal text zoom, in points over config.conf's size.
extern int BandFontZoom;
// The band-session binary, and the shell a disposable runtime runs (nil: the
// user's login shell). Set once in main.
extern NSString *BandRuntimePath;
extern NSString *BandDisposableShell;
