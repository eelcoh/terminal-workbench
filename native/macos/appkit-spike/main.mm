// A time-boxed trial of a native AppKit client (2026-11-15). Not a product:
// it asks what the Mac's own controls and text give Band beside the Qt client.
//
// What it is: a native window (unified toolbar, a sidebar with the system's
// source-list material, a horizontally scrolling strip of pane cards) whose
// terminals are real: each starts its own disposable band-session runtime,
// attaches over the session socket, parses with libghostty-vt and draws the
// grid with Core Text.
//
// What it leaves out, and so proves nothing about: IME, selection, clipboard,
// mouse reporting, scrollback, search, themes, config, the session service and
// saved workspaces, accessibility of terminal content, and Linux.
//
//   band-appkit-spike RUNTIME [--snapshot FILE]
//
// RUNTIME is the band-session binary. --snapshot writes the window's content
// to a PNG after a few seconds and quits (the sidebar's material is not in it).
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#include <ghostty/vt.h>
#include <string>
#include <vector>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

template <typename T> static T sized() { T value{}; value.size = sizeof(T); return value; }

struct Cell {
    GhosttyColorRgb fg, bg;
    bool bold = false, italic = false, underline = false;
    int wide = 0;
    std::string text;
};

static const GhosttyColorRgb kBackground{0x1e, 0x21, 0x26}, kForeground{0xd8, 0xdb, 0xe2}, kCursor{0xa8, 0xc7, 0xfa};
static NSColor *color(GhosttyColorRgb c, CGFloat alpha = 1) { return [NSColor colorWithSRGBRed:c.r / 255.0 green:c.g / 255.0 blue:c.b / 255.0 alpha:alpha]; }
static bool same(GhosttyColorRgb a, GhosttyColorRgb b) { return a.r == b.r && a.g == b.g && a.b == b.b; }

static NSString *gRuntime;

@class TerminalView;
@protocol TerminalOwner
- (void)terminalTookFocus:(TerminalView *)terminal;
@end

// One terminal: a runtime of its own, the socket, the VT state and the drawing.
@interface TerminalView : NSView
@property(weak) id<TerminalOwner> owner;
@property(readonly) NSString *socketPath;
- (void)stop;
@end

@implementation TerminalView {
    GhosttyTerminal _terminal;
    GhosttyRenderState _render;
    GhosttyRenderStateRowIterator _rows;
    GhosttyRenderStateRowCells _cells;
    GhosttyKeyEncoder _encoder;
    GhosttyKeyEvent _event;
    std::vector<std::vector<Cell>> _grid;
    std::vector<uint8_t> _inbox;
    NSTask *_task;
    dispatch_source_t _source;
    int _fd;
    BOOL _live, _cursorVisible;
    int _columns, _lines, _cursorX, _cursorY;
    CTFontRef _font, _bold;
    CGFloat _cellWidth, _cellHeight, _ascent;
}

static void reply(GhosttyTerminal, void *userdata, const uint8_t *bytes, size_t size) {
    TerminalView *view = (__bridge TerminalView *)userdata;
    // Replies to queries in replayed history must not reach the current shell.
    if (view->_live) [view send:16 bytes:bytes length:size];
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    _fd = -1; _columns = 80; _lines = 24;
    NSFont *font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    _font = (__bridge_retained CTFontRef)font;
    _bold = (__bridge_retained CTFontRef)[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightSemibold];
    UniChar m = 'M'; CGGlyph glyph = 0; CGSize advance = CGSizeZero;
    CTFontGetGlyphsForCharacters(_font, &m, &glyph, 1);
    CTFontGetAdvancesForGlyphs(_font, kCTFontOrientationHorizontal, &glyph, &advance, 1);
    _cellWidth = advance.width; _ascent = ceil(CTFontGetAscent(_font));
    _cellHeight = _ascent + ceil(CTFontGetDescent(_font)) + ceil(CTFontGetLeading(_font)) + 2;
    ghostty_terminal_new(nullptr, &_terminal, _columns, _lines);
    ghostty_render_state_new(nullptr, &_render);
    ghostty_render_state_row_iterator_new(nullptr, &_rows);
    ghostty_render_state_row_cells_new(nullptr, &_cells);
    ghostty_key_encoder_new(nullptr, &_encoder);
    ghostty_key_event_new(nullptr, &_event);
    GhosttyColorRgb fg = kForeground, bg = kBackground, cursor = kCursor;
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_USERDATA, (__bridge void *)self);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, reinterpret_cast<const void *>(reply));
    [self startRuntime];
    return self;
}

// The runtime owns the PTY and outlives the view until -stop; the client only attaches.
- (void)startRuntime {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-spike-%d", getpid()]];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
    static int next = 0;
    _socketPath = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"t%d.sock", next++]];
    _task = [NSTask new];
    _task.executableURL = [NSURL fileURLWithPath:gRuntime];
    _task.arguments = @[_socketPath, @"--login-shell"];
    _task.currentDirectoryURL = [NSURL fileURLWithPath:NSHomeDirectory()];
    if (![_task launchAndReturnError:nil]) return;
    [self connectAfter:0];
}

- (void)connectAfter:(int)tries {
    if (tries > 100) return;
    if (![NSFileManager.defaultManager fileExistsAtPath:_socketPath]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self connectAfter:tries + 1]; });
        return;
    }
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, _socketPath.fileSystemRepresentation, sizeof(address.sun_path));
    _fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(_fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(_fd); _fd = -1; return; }
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _fd, 0, dispatch_get_main_queue());
    __weak TerminalView *weak = self;
    dispatch_source_set_event_handler(_source, ^{ [weak readSocket]; });
    dispatch_resume(_source);
    [self fitGrid];
}

- (void)readSocket {
    uint8_t buffer[65536];
    const ssize_t count = read(_fd, buffer, sizeof(buffer));
    if (count <= 0) { dispatch_source_cancel(_source); _source = nil; close(_fd); _fd = -1; return; }
    _inbox.insert(_inbox.end(), buffer, buffer + count);
    size_t at = 0;
    // Frames: a kind byte, a big-endian length, the payload (docs/spike-protocol.md).
    while (_inbox.size() - at >= 5) {
        const uint8_t kind = _inbox[at];
        const size_t length = (size_t(_inbox[at + 1]) << 24) | (size_t(_inbox[at + 2]) << 16) | (size_t(_inbox[at + 3]) << 8) | _inbox[at + 4];
        if (_inbox.size() - at - 5 < length) break;
        const uint8_t *payload = _inbox.data() + at + 5;
        if (kind == 1) ghostty_terminal_vt_write(_terminal, payload, length);
        else if (kind == 2 && length == 4) {
            _columns = (payload[0] << 8) | payload[1]; _lines = (payload[2] << 8) | payload[3];
            ghostty_terminal_resize(_terminal, _columns, _lines, 0, 0);
        } else if (kind == 3) { _live = YES; [self fitGrid]; }
        at += 5 + length;
    }
    _inbox.erase(_inbox.begin(), _inbox.begin() + at);
    [self refresh];
}

- (void)send:(uint8_t)kind bytes:(const uint8_t *)bytes length:(size_t)length {
    if (_fd < 0) return;
    std::vector<uint8_t> frame{kind, uint8_t(length >> 24), uint8_t(length >> 16), uint8_t(length >> 8), uint8_t(length)};
    frame.insert(frame.end(), bytes, bytes + length);
    size_t done = 0;
    while (done < frame.size()) { const ssize_t n = write(_fd, frame.data() + done, frame.size() - done); if (n <= 0) return; done += n; }
}

// The view's size decides the grid; the runtime resizes the PTY and answers.
- (void)fitGrid {
    if (!_live) return;
    const int columns = MAX(2, int((self.bounds.size.width - 16) / _cellWidth)), lines = MAX(1, int((self.bounds.size.height - 12) / _cellHeight));
    if (columns == _columns && lines == _lines) return;
    const uint8_t size[4] = {uint8_t(columns >> 8), uint8_t(columns), uint8_t(lines >> 8), uint8_t(lines)};
    [self send:17 bytes:size length:4];
}
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; [self fitGrid]; }

- (void)refresh {
    if (ghostty_render_state_update(_render, _terminal) != GHOSTTY_SUCCESS) return;
    auto colors = sized<GhosttyRenderStateColors>();
    ghostty_render_state_colors_get(_render, &colors);
    _grid.clear();
    ghostty_render_state_get(_render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &_rows);
    while (ghostty_render_state_row_iterator_next(_rows)) {
        std::vector<Cell> row;
        ghostty_render_state_row_get(_rows, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &_cells);
        while (ghostty_render_state_row_cells_next(_cells)) {
            Cell cell; cell.fg = colors.foreground; cell.bg = colors.background;
            ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &cell.fg);
            ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &cell.bg);
            auto style = sized<GhosttyStyle>();
            ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
            if (style.inverse) std::swap(cell.fg, cell.bg);
            cell.bold = style.bold; cell.italic = style.italic; cell.underline = style.underline != 0;
            GhosttyCell raw = 0;
            ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw);
            ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &cell.wide);
            GhosttyBuffer buffer{};
            if (ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buffer) == GHOSTTY_OUT_OF_SPACE && buffer.len <= 65536) {
                cell.text.resize(buffer.len);
                buffer.ptr = reinterpret_cast<uint8_t *>(cell.text.data()); buffer.cap = cell.text.size();
                if (ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buffer) != GHOSTTY_SUCCESS) cell.text.clear();
            }
            row.push_back(std::move(cell));
        }
        _grid.push_back(std::move(row));
    }
    bool visible = false, inViewport = false; uint16_t x = 0, y = 0;
    ghostty_render_state_get(_render, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISIBLE, &visible);
    ghostty_render_state_get(_render, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_HAS_VALUE, &inViewport);
    ghostty_render_state_get(_render, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_X, &x);
    ghostty_render_state_get(_render, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_Y, &y);
    _cursorVisible = visible && inViewport; _cursorX = x; _cursorY = y;
    self.needsDisplay = YES;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }

- (void)drawRun:(NSString *)text column:(int)column row:(int)row cell:(const Cell &)cell context:(CGContextRef)context {
    NSMutableDictionary *attributes = [@{(id)kCTFontAttributeName: (__bridge id)(cell.bold ? _bold : _font),
        (id)kCTForegroundColorAttributeName: (id)color(cell.fg).CGColor} mutableCopy];
    if (cell.underline) attributes[(id)kCTUnderlineStyleAttributeName] = @(kCTUnderlineStyleSingle);
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:text attributes:attributes]);
    CGContextSetTextPosition(context, 8 + column * _cellWidth, 6 + row * _cellHeight + _ascent);
    CTLineDraw(line, context);
    CFRelease(line);
}

- (void)drawRect:(NSRect)dirty {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    [color(kBackground) setFill]; NSRectFill(self.bounds);
    CGContextSetTextMatrix(context, CGAffineTransformMakeScale(1, -1));
    const BOOL focused = self.window.firstResponder == self && self.window.isKeyWindow;
    for (int r = 0; r < int(_grid.size()); ++r) {
        const auto &row = _grid[r];
        for (int c = 0; c < int(row.size()); ++c) {
            if (same(row[c].bg, kBackground)) continue;
            [color(row[c].bg) setFill];
            NSRectFill(NSMakeRect(8 + c * _cellWidth, 6 + r * _cellHeight, _cellWidth * (row[c].wide == GHOSTTY_CELL_WIDE_WIDE ? 2 : 1), _cellHeight));
        }
        // Plain ASCII in one style is one line of text; anything else is placed per cell.
        for (int c = 0; c < int(row.size());) {
            const Cell &cell = row[c];
            if (cell.text.empty() || cell.wide == GHOSTTY_CELL_WIDE_SPACER_HEAD || cell.wide == GHOSTTY_CELL_WIDE_SPACER_TAIL) { ++c; continue; }
            const auto plain = [](const Cell &k) { return k.text.empty() || (k.text.size() == 1 && uint8_t(k.text[0]) < 0x80 && k.wide == GHOSTTY_CELL_WIDE_NARROW); };
            if (!plain(cell)) {
                if (NSString *text = [[NSString alloc] initWithBytes:cell.text.data() length:cell.text.size() encoding:NSUTF8StringEncoding])
                    [self drawRun:text column:c row:r cell:cell context:context];
                ++c; continue;
            }
            std::string run; int end = c;
            for (; end < int(row.size()) && plain(row[end]) && same(row[end].fg, cell.fg) && row[end].bold == cell.bold && row[end].underline == cell.underline; ++end)
                run += row[end].text.empty() ? " " : row[end].text;
            [self drawRun:[[NSString alloc] initWithBytes:run.data() length:run.size() encoding:NSASCIIStringEncoding] column:c row:r cell:cell context:context];
            c = end;
        }
    }
    if (_cursorVisible) {
        const NSRect caret = NSMakeRect(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight, _cellWidth, _cellHeight);
        if (focused) { [color(kCursor, 0.85) setFill]; NSRectFillUsingOperation(caret, NSCompositingOperationSourceOver); }
        else { [color(kCursor, 0.7) setStroke]; [NSBezierPath strokeRect:NSInsetRect(caret, 0.5, 0.5)]; }
    }
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [self.owner terminalTookFocus:self]; self.needsDisplay = YES; return YES; }
- (BOOL)resignFirstResponder { self.needsDisplay = YES; return YES; }
- (void)mouseDown:(NSEvent *)event { [self.window makeFirstResponder:self]; }

static GhosttyKey keyFor(NSEvent *event) {
    switch (event.keyCode) {
    case 36: case 76: return GHOSTTY_KEY_ENTER;
    case 51: return GHOSTTY_KEY_BACKSPACE;
    case 48: return GHOSTTY_KEY_TAB;
    case 53: return GHOSTTY_KEY_ESCAPE;
    case 49: return GHOSTTY_KEY_SPACE;
    case 123: return GHOSTTY_KEY_ARROW_LEFT;
    case 124: return GHOSTTY_KEY_ARROW_RIGHT;
    case 125: return GHOSTTY_KEY_ARROW_DOWN;
    case 126: return GHOSTTY_KEY_ARROW_UP;
    case 115: return GHOSTTY_KEY_HOME;
    case 119: return GHOSTTY_KEY_END;
    case 116: return GHOSTTY_KEY_PAGE_UP;
    case 121: return GHOSTTY_KEY_PAGE_DOWN;
    case 117: return GHOSTTY_KEY_DELETE;
    }
    NSString *plain = event.charactersIgnoringModifiers.lowercaseString;
    if (plain.length == 1) {
        const unichar c = [plain characterAtIndex:0];
        if (c >= 'a' && c <= 'z') return GhosttyKey(GHOSTTY_KEY_A + c - 'a');
        if (c >= '0' && c <= '9') return GhosttyKey(GHOSTTY_KEY_DIGIT_0 + c - '0');
    }
    return GHOSTTY_KEY_UNIDENTIFIED;
}

// Keys go straight to the encoder. No input method: composition (dead keys,
// CJK) needs NSTextInputClient and is outside this trial.
- (void)keyDown:(NSEvent *)event {
    const NSEventModifierFlags flags = event.modifierFlags;
    if (flags & NSEventModifierFlagCommand) { [super keyDown:event]; return; }
    GhosttyMods mods = 0;
    if (flags & NSEventModifierFlagShift) mods |= GHOSTTY_MODS_SHIFT;
    if (flags & NSEventModifierFlagControl) mods |= GHOSTTY_MODS_CTRL;
    if (flags & NSEventModifierFlagOption) mods |= GHOSTTY_MODS_ALT;
    const GhosttyKey key = keyFor(event);
    NSString *characters = (mods & GHOSTTY_MODS_CTRL) ? event.charactersIgnoringModifiers.lowercaseString : event.characters;
    std::string text = characters.UTF8String ?: "";
    // Function and arrow keys arrive as private-use characters, control keys
    // as control bytes: the encoder works those out from the key itself.
    if (characters.length) {
        const unichar first = [characters characterAtIndex:0];
        if ((first >= 0xF700 && first <= 0xF8FF) || first < 0x20 || first == 0x7f) text.clear();
    }
    if (text.empty() && key == GHOSTTY_KEY_UNIDENTIFIED) return;
    ghostty_key_encoder_setopt_from_terminal(_encoder, _terminal);
    ghostty_key_event_set_key(_event, key);
    ghostty_key_event_set_action(_event, event.isARepeat ? GHOSTTY_KEY_ACTION_REPEAT : GHOSTTY_KEY_ACTION_PRESS);
    ghostty_key_event_set_mods(_event, mods);
    ghostty_key_event_set_consumed_mods(_event, !text.empty() && (mods & GHOSTTY_MODS_SHIFT) ? GHOSTTY_MODS_SHIFT : 0);
    ghostty_key_event_set_unshifted_codepoint(_event, key >= GHOSTTY_KEY_A && key < GHOSTTY_KEY_A + 26 ? uint32_t('a' + key - GHOSTTY_KEY_A) : 0);
    ghostty_key_event_set_utf8(_event, text.empty() ? nullptr : text.data(), text.size());
    char output[4096]; size_t written = 0;
    if (ghostty_key_encoder_encode(_encoder, _event, output, sizeof(output), &written) == GHOSTTY_SUCCESS && written)
        [self send:16 bytes:reinterpret_cast<const uint8_t *>(output) length:written];
}

- (void)stop {
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    NSTask *stop = [NSTask new];
    stop.executableURL = [NSURL fileURLWithPath:gRuntime];
    stop.arguments = @[@"stop", _socketPath];
    stop.standardOutput = NSFileHandle.fileHandleWithNullDevice; stop.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([stop launchAndReturnError:nil]) [stop waitUntilExit];
}

- (void)dealloc {
    ghostty_key_event_free(_event); ghostty_key_encoder_free(_encoder);
    ghostty_render_state_row_cells_free(_cells); ghostty_render_state_row_iterator_free(_rows);
    ghostty_render_state_free(_render); ghostty_terminal_free(_terminal);
    CFRelease(_font); CFRelease(_bold);
}
@end

// A pane: a rounded card with a one-line header over its terminal.
@interface PaneCard : NSView
@property(readonly) TerminalView *terminal;
@property(nonatomic) BOOL focused;
@end

@implementation PaneCard {
    NSImageView *_icon;
    NSTextField *_name, *_place;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8; self.layer.cornerCurve = kCACornerCurveContinuous; self.layer.masksToBounds = YES;
    self.layer.backgroundColor = color(kBackground).CGColor; self.layer.borderWidth = 1;
    _icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    _icon.contentTintColor = NSColor.secondaryLabelColor;
    _name = [NSTextField labelWithString:@"zsh"]; _name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _place = [NSTextField labelWithString:@"~"]; _place.font = [NSFont systemFontOfSize:12]; _place.textColor = NSColor.tertiaryLabelColor;
    _terminal = [[TerminalView alloc] initWithFrame:NSZeroRect];
    for (NSView *view in @[_icon, _name, _place, _terminal]) [self addSubview:view];
    self.focused = NO;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)layout {
    [super layout];
    _icon.frame = NSMakeRect(14, 8, 16, 16);
    [_name sizeToFit]; _name.frameOrigin = NSMakePoint(36, 8);
    [_place sizeToFit]; _place.frameOrigin = NSMakePoint(NSMaxX(_name.frame) + 6, 8);
    _terminal.frame = NSMakeRect(1, 32, self.bounds.size.width - 2, self.bounds.size.height - 33);
}
- (void)setFocused:(BOOL)focused {
    _focused = focused;
    self.layer.borderColor = (focused ? [NSColor.controlAccentColor colorWithAlphaComponent:0.55] : [NSColor colorWithWhite:1 alpha:0.09]).CGColor;
    _name.textColor = focused ? NSColor.labelColor : NSColor.secondaryLabelColor;
}
@end

@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

// The strip: cards side by side, half the visible width each, scrolling sideways.
@interface StripController : NSViewController <TerminalOwner>
@property(readonly) NSMutableArray<PaneCard *> *cards;
@property(copy) void (^changed)(void);
- (void)addPane;
- (void)focusPane:(NSInteger)index;
@end

@implementation StripController {
    NSScrollView *_scroll;
    NSView *_document;
}
- (void)loadView {
    _cards = [NSMutableArray new];
    _scroll = [NSScrollView new];
    _scroll.hasHorizontalScroller = YES; _scroll.autohidesScrollers = YES; _scroll.drawsBackground = YES;
    _scroll.backgroundColor = [NSColor colorWithSRGBRed:0.075 green:0.082 blue:0.098 alpha:1];
    _scroll.horizontalScrollElasticity = NSScrollElasticityAllowed; _scroll.verticalScrollElasticity = NSScrollElasticityNone;
    // The cards start under the toolbar's height, which the window's safe area reports.
    _scroll.automaticallyAdjustsContentInsets = NO;
    _document = [FlippedView new];
    _scroll.documentView = _document;
    _scroll.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(arrange) name:NSViewFrameDidChangeNotification object:_scroll];
    self.view = _scroll;
}
- (void)arrange {
    const NSSize visible = _scroll.contentSize;
    const CGFloat gap = 12, top = _scroll.safeAreaInsets.top;
    const CGFloat width = MAX(280, floor((visible.width - gap * 3) / 2)), height = MAX(120, visible.height - top - gap);
    CGFloat x = gap;
    for (PaneCard *card in _cards) { card.frame = NSMakeRect(x, top, width, height); x += width + gap; }
    _document.frame = NSMakeRect(0, 0, MAX(visible.width, x), visible.height);
}
- (void)viewDidLayout { [super viewDidLayout]; [self arrange]; }
- (void)addPane {
    PaneCard *card = [[PaneCard alloc] initWithFrame:NSZeroRect];
    card.terminal.owner = self;
    [_cards addObject:card]; [_document addSubview:card];
    [self arrange];
    [self focusPane:_cards.count - 1];
}
- (void)focusPane:(NSInteger)index {
    if (index < 0 || index >= NSInteger(_cards.count)) return;
    [self.view.window makeFirstResponder:_cards[index].terminal];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.22; context.allowsImplicitAnimation = YES;
        [_cards[index] scrollRectToVisible:NSInsetRect(_cards[index].bounds, -12, 0)];
    }];
}
- (void)terminalTookFocus:(TerminalView *)terminal {
    for (PaneCard *card in _cards) card.focused = card.terminal == terminal;
    if (self.changed) self.changed();
}
- (NSInteger)focusedIndex { for (NSUInteger i = 0; i < _cards.count; ++i) if (_cards[i].focused) return i; return -1; }
@end

// The sidebar: a source list (the system's own material, selection and row
// metrics) with the workspace as a group over its panes.
@interface SidebarController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property(weak) StripController *strip;
- (void)reload;
@end

@implementation SidebarController { NSTableView *_table; }
- (void)loadView {
    _table = [NSTableView new];
    _table.style = NSTableViewStyleSourceList; _table.headerView = nil; _table.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    _table.floatsGroupRows = NO; _table.allowsEmptySelection = YES;
    [_table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"pane"]];
    _table.dataSource = self; _table.delegate = self;
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = _table; scroll.drawsBackground = NO; scroll.hasVerticalScroller = YES; scroll.autohidesScrollers = YES;
    self.view = scroll;
}
- (void)reload {
    [_table reloadData];
    const NSInteger focused = self.strip.focusedIndex;
    if (focused >= 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:focused + 1] byExtendingSelection:NO];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return self.strip.cards.count + 1; }
- (BOOL)tableView:(NSTableView *)table isGroupRow:(NSInteger)row { return row == 0; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return row > 0; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *label = [NSTextField labelWithString:row == 0 ? @"Tools" : @"zsh"];
    label.translatesAutoresizingMaskIntoConstraints = NO; label.lineBreakMode = NSLineBreakByTruncatingTail;
    [cell addSubview:label]; cell.textField = label;
    if (row == 0) {
        [NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
        return cell;
    }
    NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:icon]; cell.imageView = icon;
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2], [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor], [icon.widthAnchor constraintEqualToConstant:18],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4]]];
    return cell;
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    const NSInteger row = _table.selectedRow;
    if (row > 0 && row - 1 != self.strip.focusedIndex) [self.strip focusPane:row - 1];
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSToolbarDelegate>
@property NSString *snapshot;
@end

@implementation AppDelegate {
    NSWindow *_window;
    StripController *_strip;
    SidebarController *_sidebar;
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSMenu *bar = [NSMenu new], *app = [NSMenu new], *file = [[NSMenu alloc] initWithTitle:@"File"];
    [app addItemWithTitle:@"Quit Band AppKit Trial" action:@selector(terminate:) keyEquivalent:@"q"];
    [file addItemWithTitle:@"New Pane" action:@selector(newPane:) keyEquivalent:@"t"];
    NSMenuItem *appItem = [NSMenuItem new], *fileItem = [NSMenuItem new];
    appItem.submenu = app; fileItem.submenu = file;
    [bar addItem:appItem]; [bar addItem:fileItem];
    NSApp.mainMenu = bar;

    _strip = [StripController new];
    _sidebar = [SidebarController new];
    _sidebar.strip = _strip;
    __weak SidebarController *sidebar = _sidebar;
    _strip.changed = ^{ [sidebar reload]; };
    NSSplitViewController *split = [NSSplitViewController new];
    NSSplitViewItem *side = [NSSplitViewItem sidebarWithViewController:_sidebar];
    side.minimumThickness = 200; side.maximumThickness = 320;
    [split addSplitViewItem:side];
    [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:_strip]];

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1280, 800)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _window.contentViewController = split;
    _window.title = @"Tools"; _window.subtitle = @"Band · AppKit trial";
    _window.toolbarStyle = NSWindowToolbarStyleUnified; _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"band"];
    toolbar.delegate = self; toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    _window.toolbar = toolbar;
    [_window setContentSize:NSMakeSize(1280, 800)];
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [_strip addPane]; [_strip addPane]; [_strip addPane];
    [_strip focusPane:0];
    if (self.snapshot) {
        // The snapshot run also types a command through the key path, so the
        // picture shows input reaching the shell and its output coming back.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self typeSample:@"echo typed-through-appkit && printf '\\033[1;32mgreen\\033[0m caf\\303\\251 \\342\\234\\223\\n'\r"]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self writeSnapshot]; });
    }
}
- (void)newPane:(id)sender { [_strip addPane]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[NSToolbarToggleSidebarItemIdentifier, NSToolbarSidebarTrackingSeparatorItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier, @"new"];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    if (![identifier isEqualToString:@"new"]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.image = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New pane"];
    item.label = @"New Pane"; item.toolTip = @"New pane"; item.bordered = YES;
    item.target = self; item.action = @selector(newPane:);
    return item;
}
- (void)typeSample:(NSString *)text {
    TerminalView *terminal = _strip.cards.firstObject.terminal;
    for (NSUInteger i = 0; i < text.length; ++i) {
        NSString *character = [text substringWithRange:NSMakeRange(i, 1)];
        const unichar c = [character characterAtIndex:0];
        [terminal keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:_window.windowNumber context:nil
            characters:character charactersIgnoringModifiers:character isARepeat:NO keyCode:c == '\r' ? 36 : c == ' ' ? 49 : 0xFFFF]];
    }
}
- (void)writeSnapshot {
    NSView *view = _window.contentView;
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:self.snapshot atomically:YES];
    [NSApp terminate:nil];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
// A trial's shells are disposable: quitting stops every runtime it started.
- (void)applicationWillTerminate:(NSNotification *)notification {
    for (PaneCard *card in _strip.cards) [card.terminal stop];
    [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-spike-%d", getpid()]] error:nil];
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) { fprintf(stderr, "usage: band-appkit-spike RUNTIME [--snapshot FILE]\n"); return 2; }
        gRuntime = [[NSURL fileURLWithPath:@(argv[1])].URLByStandardizingPath path];
        AppDelegate *delegate = [AppDelegate new];
        if (argc == 4 && !strcmp(argv[2], "--snapshot")) delegate.snapshot = @(argv[3]);
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
