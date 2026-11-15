// Shared by the Mac client's sources: the terminal's cell, the trial palette
// (themes come with config.conf support) and small helpers.
#import <AppKit/AppKit.h>
#include <ghostty/vt.h>
#include <string>

template <typename T> static T sized() { T value{}; value.size = sizeof(T); return value; }

struct Cell {
    GhosttyColorRgb fg, bg;
    bool bold = false, italic = false, underline = false, selected = false;
    int wide = 0;
    std::string text;
};

static const GhosttyColorRgb kSelection{0x3a, 0x4c, 0x6b};
static const GhosttyColorRgb kBackground{0x1e, 0x21, 0x26}, kForeground{0xd8, 0xdb, 0xe2}, kCursor{0xa8, 0xc7, 0xfa};
static inline NSColor *color(GhosttyColorRgb c, CGFloat alpha = 1) { return [NSColor colorWithSRGBRed:c.r / 255.0 green:c.g / 255.0 blue:c.b / 255.0 alpha:alpha]; }
static inline bool same(GhosttyColorRgb a, GhosttyColorRgb b) { return a.r == b.r && a.g == b.g && a.b == b.b; }

// The band-session binary, and the shell a disposable runtime runs (nil: the
// user's login shell). Set once in main.
extern NSString *BandRuntimePath;
extern NSString *BandDisposableShell;
