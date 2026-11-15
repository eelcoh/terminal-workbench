// A time-boxed trial of a native AppKit client (2026-11-15). Not a product:
// it asks what the Mac's own controls and text give Band beside the Qt client.
//
// What it is: a native window (unified toolbar, a sidebar with the system's
// source-list material, a horizontally scrolling strip of pane cards) whose
// terminals are real: each starts its own disposable band-session runtime,
// attaches over the session socket, parses with libghostty-vt and draws the
// grid with Core Text.
//
// What it leaves out, and so proves nothing about: mouse reporting, search,
// themes, config, creating or closing anything, agent state, accessibility of
// terminal content, and Linux.
//
//   band-appkit-spike RUNTIME [--state DIR] [--snapshot FILE]
//
// RUNTIME is the band-session binary. Without --state the panes are three
// disposable shells, stopped on quit. With --state DIR (Band's state folder)
// the window shows the saved workspaces from the session service and attaches
// to their running terminals the ordinary way: a terminal another window has
// stays there, nothing is taken over, started, stopped or written to the
// catalog, and quitting only detaches. --snapshot writes the window's content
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
    bool bold = false, italic = false, underline = false, selected = false;
    int wide = 0;
    std::string text;
};

static const GhosttyColorRgb kSelection{0x3a, 0x4c, 0x6b};
static const GhosttyColorRgb kBackground{0x1e, 0x21, 0x26}, kForeground{0xd8, 0xdb, 0xe2}, kCursor{0xa8, 0xc7, 0xfa};
static NSColor *color(GhosttyColorRgb c, CGFloat alpha = 1) { return [NSColor colorWithSRGBRed:c.r / 255.0 green:c.g / 255.0 blue:c.b / 255.0 alpha:alpha]; }
static bool same(GhosttyColorRgb a, GhosttyColorRgb b) { return a.r == b.r && a.g == b.g && a.b == b.b; }

static NSString *gRuntime;

@class TerminalView;
@protocol TerminalOwner
- (void)terminalTookFocus:(TerminalView *)terminal;
@end

// One terminal: a runtime of its own, the socket, the VT state and the drawing.
@interface TerminalView : NSView <NSTextInputClient>
@property(weak) id<TerminalOwner> owner;
@property(readonly) NSString *socketPath;
// socket nil: start a disposable runtime of its own, stopped by -stop.
- (instancetype)initWithSocket:(NSString *)socket;
- (void)stop;
// For the snapshot run: a double click on a cell, and copy and paste through
// a pasteboard of the caller's choice.
- (void)doubleClickColumn:(int)column row:(int)row;
- (void)copyTo:(NSPasteboard *)pasteboard;
- (void)pasteFrom:(NSPasteboard *)pasteboard;
@end

@implementation TerminalView {
    GhosttySelectionGesture _gesture;
    GhosttySelectionGestureEvent _press, _drag, _release;
    BOOL _dragging;
    CGFloat _scrollRows;
    NSString *_marked;
    NSEvent *_keyEvent;
    GhosttyTerminal _terminal;
    GhosttyRenderState _render;
    GhosttyRenderStateRowIterator _rows;
    GhosttyRenderStateRowCells _cells;
    GhosttyKeyEncoder _encoder;
    GhosttyKeyEvent _event;
    std::vector<std::vector<Cell>> _grid;
    std::vector<uint8_t> _inbox, _snapshot;
    size_t _snapshotSize;
    BOOL _restored;
    NSString *_status;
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

- (instancetype)initWithSocket:(NSString *)socket {
    self = [super initWithFrame:NSZeroRect];
    _fd = -1; _columns = 80; _lines = 24; _status = @"Connecting…";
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
    ghostty_selection_gesture_event_new(nullptr, &_press, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_PRESS);
    ghostty_selection_gesture_event_new(nullptr, &_drag, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_DRAG);
    ghostty_selection_gesture_event_new(nullptr, &_release, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_RELEASE);
    ghostty_selection_gesture_new(nullptr, &_gesture);
    [self configureTerminal];
    if (socket) { _socketPath = socket; [self connectAfter:95]; }
    else [self startRuntime];
    return self;
}

- (void)configureTerminal {
    GhosttyColorRgb fg = kForeground, bg = kBackground, cursor = kCursor;
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_USERDATA, (__bridge void *)self);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, reinterpret_cast<const void *>(reply));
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
    // The control endpoint beside the session socket takes the snapshot attach.
    NSString *control = [[_socketPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"ctl"];
    if (tries > 100) { [self fail:@"Stopped"]; return; }
    if (![NSFileManager.defaultManager fileExistsAtPath:control]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self connectAfter:tries + 1]; });
        return;
    }
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, control.fileSystemRepresentation, sizeof(address.sun_path));
    _fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(_fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(_fd); _fd = -1; [self fail:@"Stopped"]; return; }
    // An ordinary attach with a snapshot (ATS1), never the takeover (ATM1): a
    // terminal another window has answers "a window is already attached".
    static const char hello[] = "ATS1\nf64f4aca2c29b554d111b36c3d946a9bddd159ff";
    if (write(_fd, hello, sizeof(hello) - 1) != sizeof(hello) - 1) { close(_fd); _fd = -1; [self fail:@"Stopped"]; return; }
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _fd, 0, dispatch_get_main_queue());
    __weak TerminalView *weak = self;
    dispatch_source_set_event_handler(_source, ^{ [weak readSocket]; });
    dispatch_resume(_source);
}

- (void)fail:(NSString *)status {
    _status = status; _live = NO;
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    self.needsDisplay = YES;
}

// The runtime's snapshot becomes the terminal; live output follows it.
- (BOOL)restore {
    GhosttySnapshotDecoder decoder = nullptr;
    if (ghostty_snapshot_decoder_new_buf(nullptr, &decoder, _snapshot.data(), _snapshot.size()) != GHOSTTY_SUCCESS) return NO;
    GhosttyTerminal next = nullptr;
    const auto result = ghostty_snapshot_decoder_decode(decoder, &next);
    ghostty_snapshot_decoder_free(decoder);
    _snapshot.clear();
    if (result != GHOSTTY_SUCCESS) { ghostty_terminal_free(next); return NO; }
    ghostty_render_state_row_cells_free(_cells); ghostty_render_state_row_iterator_free(_rows); ghostty_render_state_free(_render);
    // The gesture belongs to the terminal it selected in.
    ghostty_selection_gesture_free(_gesture, _terminal); _dragging = NO;
    ghostty_terminal_free(_terminal); _terminal = next;
    ghostty_selection_gesture_new(nullptr, &_gesture);
    ghostty_render_state_new(nullptr, &_render);
    ghostty_render_state_row_iterator_new(nullptr, &_rows);
    ghostty_render_state_row_cells_new(nullptr, &_cells);
    [self configureTerminal];
    return YES;
}

- (void)readSocket {
    uint8_t buffer[65536];
    const ssize_t count = read(_fd, buffer, sizeof(buffer));
    if (count <= 0) { [self fail:_live ? @"Disconnected" : @"Stopped"]; return; }
    _inbox.insert(_inbox.end(), buffer, buffer + count);
    size_t at = 0;
    // Frames: a kind byte, a big-endian length, the payload (docs/spike-protocol.md).
    while (_inbox.size() - at >= 5) {
        const uint8_t kind = _inbox[at];
        const size_t length = (size_t(_inbox[at + 1]) << 24) | (size_t(_inbox[at + 2]) << 16) | (size_t(_inbox[at + 3]) << 8) | _inbox[at + 4];
        if (_inbox.size() - at - 5 < length) break;
        const uint8_t *payload = _inbox.data() + at + 5;
        if (kind == 4) { [self fail:[[NSString alloc] initWithBytes:payload length:length encoding:NSUTF8StringEncoding] ?: @"Rejected"]; return; }
        if (kind == 10) { [self fail:@"Open in another window"]; return; }
        if (kind == 7 && length == 4 && !_restored) _snapshotSize = (size_t(payload[0]) << 24) | (size_t(payload[1]) << 16) | (size_t(payload[2]) << 8) | payload[3];
        else if (kind == 8 && !_restored && _snapshot.size() + length <= _snapshotSize) _snapshot.insert(_snapshot.end(), payload, payload + length);
        else if (kind == 9 && !_restored && _snapshot.size() == _snapshotSize) { if (![self restore]) { [self fail:@"Snapshot failed"]; return; } _restored = YES; }
        else if (kind == 1 && _restored) ghostty_terminal_vt_write(_terminal, payload, length);
        else if (kind == 2 && length == 4 && _restored) {
            _columns = (payload[0] << 8) | payload[1]; _lines = (payload[2] << 8) | payload[3];
            ghostty_terminal_resize(_terminal, _columns, _lines, 0, 0);
        } else if (kind == 3 && _restored) { _live = YES; [self fitGrid]; }
        at += 5 + length;
    }
    _inbox.erase(_inbox.begin(), _inbox.begin() + at);
    [self refresh];
}

- (void)send:(uint8_t)kind bytes:(const uint8_t *)bytes length:(size_t)length {
    if (_fd < 0) return;
    if (getenv("BAND_TRIAL_DEBUG")) { fprintf(stderr, "send %d:", kind); for (size_t i = 0; i < length && i < 40; ++i) fprintf(stderr, " %02x", bytes[i]); fprintf(stderr, "\n"); }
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
            ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_SELECTED, &cell.selected);
            if (cell.selected) cell.bg = kSelection;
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
    if (!_live) {
        // Why there is no terminal here: attached elsewhere, stopped, connecting.
        NSString *status = [_status isEqualToString:@"a window is already attached"] ? @"Open in another window" : _status;
        [status drawAtPoint:NSMakePoint(14, 10) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: NSColor.tertiaryLabelColor}];
        return;
    }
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
    if (_marked.length) {
        // A composition in progress (a dead key, an input method), underlined at the cursor.
        NSDictionary *attributes = @{NSFontAttributeName: (__bridge NSFont *)_font, NSForegroundColorAttributeName: color(kForeground),
            NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle), NSBackgroundColorAttributeName: color(kBackground)};
        [_marked drawAtPoint:NSMakePoint(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight) withAttributes:attributes];
    } else if (_cursorVisible) {
        const NSRect caret = NSMakeRect(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight, _cellWidth, _cellHeight);
        if (focused) { [color(kCursor, 0.85) setFill]; NSRectFillUsingOperation(caret, NSCompositingOperationSourceOver); }
        else { [color(kCursor, 0.7) setStroke]; [NSBezierPath strokeRect:NSInsetRect(caret, 0.5, 0.5)]; }
    }
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [self.owner terminalTookFocus:self]; self.needsDisplay = YES; return YES; }
- (BOOL)resignFirstResponder { self.needsDisplay = YES; return YES; }
// Typing, pasting and new input return to the live screen and drop the selection.
- (void)live {
    GhosttyTerminalScrollViewport scroll{}; scroll.tag = GHOSTTY_SCROLL_VIEWPORT_BOTTOM;
    ghostty_terminal_scroll_viewport(_terminal, scroll);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    _scrollRows = 0;
}

// libghostty-vt owns anchors, click counting and word and line boundaries;
// the view passes the pointer's cell.
- (void)gesture:(GhosttySelectionGestureEvent)event at:(NSPoint)position time:(NSTimeInterval)time {
    if (!_live || !_columns || !_lines) return;
    GhosttyPoint point{}; point.tag = GHOSTTY_POINT_TAG_VIEWPORT;
    point.value.coordinate = {uint16_t(MAX(0, MIN(_columns - 1, int((position.x - 8) / _cellWidth)))), uint32_t(MAX(0, MIN(_lines - 1, int((position.y - 6) / _cellHeight))))};
    auto ref = sized<GhosttyGridRef>();
    if (ghostty_terminal_grid_ref(_terminal, point, &ref) != GHOSTTY_SUCCESS) return;
    if (event == _press) {
        const uint64_t now = uint64_t(time * 1e9), interval = uint64_t(NSEvent.doubleClickInterval * 1e9);
        const double distance = 5;
        ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_TIME_NS, &now);
        ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_INTERVAL_NS, &interval);
        ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_DISTANCE, &distance);
    } else if (event == _drag) {
        GhosttySelectionGestureGeometry geometry{uint16_t(_columns), uint32_t(MAX(1, _cellWidth)), 8, uint32_t(MAX(1, self.bounds.size.height))};
        ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_GEOMETRY, &geometry);
    }
    if (event != _release) {
        GhosttySurfacePosition surface{position.x, position.y};
        ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, &surface);
    }
    if (ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, &ref) != GHOSTTY_SUCCESS) return;
    auto selection = sized<GhosttySelection>();
    if (ghostty_selection_gesture_event(_gesture, _terminal, event, &selection) != GHOSTTY_SUCCESS) return;
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_SELECTION, &selection);
    [self refresh];
}
- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    _dragging = YES;
    [self gesture:_press at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp];
}
- (void)mouseDragged:(NSEvent *)event { if (_dragging) [self gesture:_drag at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp]; }
- (void)mouseUp:(NSEvent *)event { if (_dragging) { [self gesture:_release at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp]; _dragging = NO; } }
- (void)doubleClickColumn:(int)column row:(int)row {
    const NSPoint point = NSMakePoint(8 + (column + 0.5) * _cellWidth, 6 + (row + 0.5) * _cellHeight);
    for (int click = 0; click < 2; ++click) { [self gesture:_press at:point time:1000 + click * 0.05]; [self gesture:_release at:point time:1000 + click * 0.05]; }
}

- (void)copyTo:(NSPasteboard *)pasteboard {
    auto options = sized<GhosttyTerminalSelectionFormatOptions>();
    options.emit = GHOSTTY_FORMATTER_FORMAT_PLAIN; options.unwrap = true; options.trim = true;
    size_t length = 0;
    const auto result = ghostty_terminal_selection_format_buf(_terminal, options, nullptr, 0, &length);
    if ((result != GHOSTTY_OUT_OF_SPACE && result != GHOSTTY_SUCCESS) || !length || length > 1 << 20) return;
    std::string bytes(length, 0);
    if (ghostty_terminal_selection_format_buf(_terminal, options, reinterpret_cast<uint8_t *>(bytes.data()), length, &length) != GHOSTTY_SUCCESS) return;
    NSString *text = [[NSString alloc] initWithBytes:bytes.data() length:length encoding:NSUTF8StringEncoding];
    if (!text) return;
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}
// libghostty-vt encodes the paste: bracketed when the program asked for it,
// with unsafe control bytes replaced.
- (void)pasteFrom:(NSPasteboard *)pasteboard {
    NSString *string = [pasteboard stringForType:NSPasteboardTypeString];
    if (!_live || !string.length) return;
    std::string text = string.UTF8String;
    if (text.size() > 65000) return;
    GhosttyTerminalModeConfig bracketed{}; bracketed.mode = GHOSTTY_MODE_BRACKETED_PASTE;
    ghostty_terminal_get(_terminal, GHOSTTY_TERMINAL_DATA_MODE, &bracketed);
    std::string output(text.size() * 2 + 12, 0); size_t written = 0;
    if (ghostty_paste_encode(text.data(), text.size(), bracketed.value, output.data(), output.size(), &written) != GHOSTTY_SUCCESS) return;
    [self live];
    [self send:16 bytes:reinterpret_cast<const uint8_t *>(output.data()) length:written];
}
- (void)copy:(id)sender { [self copyTo:NSPasteboard.generalPasteboard]; }
- (void)paste:(id)sender { [self pasteFrom:NSPasteboard.generalPasteboard]; }

// Vertical scrolling moves through the scrollback; sideways scrolling is the strip's.
- (void)scrollWheel:(NSEvent *)event {
    if (!_live || fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY)) { [super scrollWheel:event]; return; }
    _scrollRows += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / _cellHeight : event.scrollingDeltaY * 3;
    const int rows = int(_scrollRows);
    if (!rows) return;
    _scrollRows -= rows;
    GhosttyTerminalScrollViewport scroll{}; scroll.tag = GHOSTTY_SCROLL_VIEWPORT_DELTA; scroll.value.delta = -rows;
    ghostty_terminal_scroll_viewport(_terminal, scroll);
    [self refresh];
}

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

static bool special(NSEvent *event) {
    switch (event.keyCode) { case 36: case 76: case 51: case 48: case 53: case 123: case 124: case 125: case 126: case 115: case 119: case 116: case 121: case 117: return true; }
    return false;
}

// One key through libghostty-vt's encoder, with the text it produced (if any).
- (void)encode:(NSEvent *)event text:(std::string)text {
    const NSEventModifierFlags flags = event.modifierFlags;
    GhosttyMods mods = 0;
    if (flags & NSEventModifierFlagShift) mods |= GHOSTTY_MODS_SHIFT;
    if (flags & NSEventModifierFlagControl) mods |= GHOSTTY_MODS_CTRL;
    if (flags & NSEventModifierFlagOption) mods |= GHOSTTY_MODS_ALT;
    const GhosttyKey key = keyFor(event);
    if (text.empty() && key == GHOSTTY_KEY_UNIDENTIFIED) return;
    ghostty_key_encoder_setopt_from_terminal(_encoder, _terminal);
    ghostty_key_event_set_key(_event, key);
    ghostty_key_event_set_action(_event, event.isARepeat ? GHOSTTY_KEY_ACTION_REPEAT : GHOSTTY_KEY_ACTION_PRESS);
    ghostty_key_event_set_mods(_event, mods);
    ghostty_key_event_set_consumed_mods(_event, !text.empty() && (mods & GHOSTTY_MODS_SHIFT) ? GHOSTTY_MODS_SHIFT : 0);
    ghostty_key_event_set_unshifted_codepoint(_event, key >= GHOSTTY_KEY_A && key < GHOSTTY_KEY_A + 26 ? uint32_t('a' + key - GHOSTTY_KEY_A) : 0);
    ghostty_key_event_set_utf8(_event, text.empty() ? nullptr : text.data(), text.size());
    char output[4096]; size_t written = 0;
    if (ghostty_key_encoder_encode(_encoder, _event, output, sizeof(output), &written) == GHOSTTY_SUCCESS && written) {
        [self live];
        [self send:16 bytes:reinterpret_cast<const uint8_t *>(output) length:written];
    }
}

// Control and editing keys go straight to the encoder. Everything else goes
// through the system's text input, so dead keys and input methods compose:
// the result comes back in -insertText:, a composition in -setMarkedText:.
- (void)keyDown:(NSEvent *)event {
    const NSEventModifierFlags flags = event.modifierFlags;
    if (flags & NSEventModifierFlagCommand) { [super keyDown:event]; return; }
    if (!_marked.length && (flags & NSEventModifierFlagControl)) { [self encode:event text:std::string(event.charactersIgnoringModifiers.lowercaseString.UTF8String ?: "")]; return; }
    if (!_marked.length && special(event)) { [self encode:event text:""]; return; }
    _keyEvent = event;
    [self interpretKeyEvents:@[event]];
    _keyEvent = nil;
}
- (void)insertText:(id)string replacementRange:(NSRange)range {
    NSString *text = [string isKindOfClass:NSAttributedString.class] ? [string string] : string;
    _marked = nil;
    if (_keyEvent) [self encode:_keyEvent text:std::string(text.UTF8String ?: "")];
    else if (text.length) { std::string bytes = text.UTF8String; [self live]; [self send:16 bytes:reinterpret_cast<const uint8_t *>(bytes.data()) length:bytes.size()]; }
    self.needsDisplay = YES;
}
// A key the text system turned into a command (not text): the encoder has it.
- (void)doCommandBySelector:(SEL)selector { if (_keyEvent && !_marked.length) [self encode:_keyEvent text:""]; }
- (void)setMarkedText:(id)string selectedRange:(NSRange)selected replacementRange:(NSRange)range {
    _marked = [string isKindOfClass:NSAttributedString.class] ? [string string] : [string copy];
    self.needsDisplay = YES;
}
- (void)unmarkText { _marked = nil; self.needsDisplay = YES; }
- (BOOL)hasMarkedText { return _marked.length > 0; }
- (NSRange)markedRange { return _marked.length ? NSMakeRange(0, _marked.length) : NSMakeRange(NSNotFound, 0); }
- (NSRange)selectedRange { return NSMakeRange(NSNotFound, 0); }
- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText { return @[]; }
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actual { return nil; }
- (NSUInteger)characterIndexForPoint:(NSPoint)point { return 0; }
// Where the candidate window belongs: at the cursor.
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actual {
    const NSRect caret = NSMakeRect(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight, _cellWidth, _cellHeight);
    return [self.window convertRectToScreen:[self convertRect:caret toView:nil]];
}

// Closing the socket detaches. Only a runtime this view started is stopped.
- (void)stop {
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    if (!_task) return;
    NSTask *stop = [NSTask new];
    stop.executableURL = [NSURL fileURLWithPath:gRuntime];
    stop.arguments = @[@"stop", _socketPath];
    stop.standardOutput = NSFileHandle.fileHandleWithNullDevice; stop.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([stop launchAndReturnError:nil]) [stop waitUntilExit];
}

- (void)dealloc {
    ghostty_selection_gesture_event_free(_press); ghostty_selection_gesture_event_free(_drag); ghostty_selection_gesture_event_free(_release);
    ghostty_selection_gesture_free(_gesture, _terminal);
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
- (instancetype)initWithName:(NSString *)name socket:(NSString *)socket;
@end

@implementation PaneCard {
    NSImageView *_icon;
    NSTextField *_name, *_place;
}
- (instancetype)initWithName:(NSString *)name socket:(NSString *)socket {
    self = [super initWithFrame:NSZeroRect];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8; self.layer.cornerCurve = kCACornerCurveContinuous; self.layer.masksToBounds = YES;
    self.layer.backgroundColor = color(kBackground).CGColor; self.layer.borderWidth = 1;
    _icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    _icon.contentTintColor = NSColor.secondaryLabelColor;
    _name = [NSTextField labelWithString:name]; _name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _place = [NSTextField labelWithString:socket ? @"" : @"~"]; _place.font = [NSFont systemFontOfSize:12]; _place.textColor = NSColor.tertiaryLabelColor;
    _terminal = [[TerminalView alloc] initWithSocket:socket];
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

// A workspace: its name, its panes as the catalog names them, and their cards
// once the workspace has been shown (a card attaches when it is made).
@interface Workspace : NSObject
@property NSString *name;
@property NSMutableArray<NSDictionary *> *panes;   // name, socket (absent: a disposable runtime)
@property NSMutableArray<PaneCard *> *cards;
@end
@implementation Workspace
@end

// The strip: the current workspace's cards side by side, half the visible
// width each, scrolling sideways.
@interface StripController : NSViewController <TerminalOwner>
@property NSArray<Workspace *> *workspaces;
@property(readonly) NSInteger current;
@property(copy) void (^changed)(void);
- (void)showWorkspace:(NSInteger)index;
- (void)addPane;
- (void)focusPane:(NSInteger)index;
- (NSInteger)focusedIndex;
- (NSArray<PaneCard *> *)allCards;
@end

@implementation StripController {
    NSScrollView *_scroll;
    NSView *_document;
}
- (void)loadView {
    _current = -1;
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
- (NSArray<PaneCard *> *)cards { return _current < 0 ? @[] : self.workspaces[_current].cards; }
- (NSArray<PaneCard *> *)allCards {
    NSMutableArray *all = [NSMutableArray new];
    for (Workspace *workspace in self.workspaces) if (workspace.cards) [all addObjectsFromArray:workspace.cards];
    return all;
}
- (void)arrange {
    const NSSize visible = _scroll.contentSize;
    const CGFloat gap = 12, top = _scroll.safeAreaInsets.top;
    const CGFloat width = MAX(280, floor((visible.width - gap * 3) / 2)), height = MAX(120, visible.height - top - gap);
    CGFloat x = gap;
    for (PaneCard *card in self.cards) { card.frame = NSMakeRect(x, top, width, height); x += width + gap; }
    _document.frame = NSMakeRect(0, 0, MAX(visible.width, x), visible.height);
}
- (void)viewDidLayout { [super viewDidLayout]; [self arrange]; }
- (PaneCard *)cardFor:(NSDictionary *)pane {
    PaneCard *card = [[PaneCard alloc] initWithName:pane[@"name"] socket:pane[@"socket"]];
    card.terminal.owner = self;
    return card;
}
// Other workspaces' cards leave the strip but keep their attachment.
- (void)showWorkspace:(NSInteger)index {
    if (index < 0 || index >= NSInteger(self.workspaces.count) || index == _current) return;
    for (PaneCard *card in self.cards) [card removeFromSuperview];
    _current = index;
    Workspace *workspace = self.workspaces[index];
    if (!workspace.cards) {
        workspace.cards = [NSMutableArray new];
        for (NSDictionary *pane in workspace.panes) [workspace.cards addObject:[self cardFor:pane]];
    }
    for (PaneCard *card in workspace.cards) [_document addSubview:card];
    [self arrange];
    [_scroll.contentView scrollToPoint:NSZeroPoint];
    self.view.window.title = workspace.name;
    if (self.changed) self.changed();
}
- (void)addPane {
    if (_current < 0) return;
    Workspace *workspace = self.workspaces[_current];
    NSDictionary *pane = @{@"name": @"zsh"};
    [workspace.panes addObject:pane];
    PaneCard *card = [self cardFor:pane];
    [workspace.cards addObject:card]; [_document addSubview:card];
    [self arrange];
    [self focusPane:workspace.cards.count - 1];
}
- (void)focusPane:(NSInteger)index {
    NSArray<PaneCard *> *cards = self.cards;
    if (index < 0 || index >= NSInteger(cards.count)) return;
    [self.view.window makeFirstResponder:cards[index].terminal];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.22; context.allowsImplicitAnimation = YES;
        [cards[index] scrollRectToVisible:NSInsetRect(cards[index].bounds, -12, 0)];
    }];
}
- (void)terminalTookFocus:(TerminalView *)terminal {
    for (PaneCard *card in self.cards) card.focused = card.terminal == terminal;
    if (self.changed) self.changed();
}
- (NSInteger)focusedIndex { NSArray<PaneCard *> *cards = self.cards; for (NSUInteger i = 0; i < cards.count; ++i) if (cards[i].focused) return i; return -1; }
@end

// The sidebar: a source list (the system's own material, selection and row
// metrics) with each workspace as a group over its panes.
@interface SidebarController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property(weak) StripController *strip;
- (void)reload;
@end

@implementation SidebarController {
    NSTableView *_table;
    // Rows: (workspace, -1) for a group, (workspace, pane) below it.
    std::vector<std::pair<int, int>> _rowKeys;
    BOOL _reloading;
}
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
    _reloading = YES;
    _rowKeys.clear();
    NSInteger selected = -1;
    for (NSUInteger w = 0; w < self.strip.workspaces.count; ++w) {
        _rowKeys.push_back({int(w), -1});
        for (NSUInteger k = 0; k < self.strip.workspaces[w].panes.count; ++k) {
            if (NSInteger(w) == self.strip.current && NSInteger(k) == self.strip.focusedIndex) selected = _rowKeys.size();
            _rowKeys.push_back({int(w), int(k)});
        }
    }
    [_table reloadData];
    if (selected >= 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:NO];
    _reloading = NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _rowKeys.size(); }
- (BOOL)tableView:(NSTableView *)table isGroupRow:(NSInteger)row { return _rowKeys[row].second < 0; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return _rowKeys[row].second >= 0; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const auto key = _rowKeys[row];
    Workspace *workspace = self.strip.workspaces[key.first];
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *label = [NSTextField labelWithString:key.second < 0 ? workspace.name : workspace.panes[key.second][@"name"]];
    label.translatesAutoresizingMaskIntoConstraints = NO; label.lineBreakMode = NSLineBreakByTruncatingTail;
    [cell addSubview:label]; cell.textField = label;
    if (key.second < 0) {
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
// A pane of another workspace brings that workspace into the strip.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    const NSInteger row = _table.selectedRow;
    if (_reloading || row < 0) return;
    const auto key = _rowKeys[row];
    if (key.first != self.strip.current) [self.strip showWorkspace:key.first];
    if (key.second != self.strip.focusedIndex) [self.strip focusPane:key.second];
}
@end

// Saved workspaces from the session service's read-only catalog call. Nothing
// here probes, recovers or changes a terminal.
static NSArray<Workspace *> *savedWorkspaces(NSString *state, NSString **error) {
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, [state stringByAppendingPathComponent:@"service.rpc"].fileSystemRepresentation, sizeof(address.sun_path));
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(fd); *error = @"The session service is not running; open Band once to start it."; return nil; }
    timeval timeout{3, 0}; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    static const char request[] = "{\"protocol\":1,\"method\":\"catalog.read\"}\n";
    NSMutableData *reply = [NSMutableData new];
    if (write(fd, request, sizeof(request) - 1) == sizeof(request) - 1) {
        char buffer[65536]; ssize_t count;
        while ((count = read(fd, buffer, sizeof(buffer))) > 0) { [reply appendBytes:buffer length:count]; if (buffer[count - 1] == '\n') break; }
    }
    close(fd);
    NSDictionary *message = reply.length ? [NSJSONSerialization JSONObjectWithData:reply options:0 error:nil] : nil;
    NSArray *entries = [message isKindOfClass:NSDictionary.class] ? message[@"data"][@"workspaces"] : nil;
    if (![entries isKindOfClass:NSArray.class]) { *error = @"The session service gave no workspace catalog."; return nil; }
    NSMutableArray<Workspace *> *workspaces = [NSMutableArray new];
    for (NSDictionary *entry in entries) {
        Workspace *workspace = [Workspace new];
        workspace.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"Workspace";
        workspace.panes = [NSMutableArray new];
        for (NSDictionary *terminal in entry[@"terminals"]) {
            NSString *identity = terminal[@"id"], *name = terminal[@"name"];
            if (![identity isKindOfClass:NSString.class]) continue;
            [workspace.panes addObject:@{@"name": [name isKindOfClass:NSString.class] && name.length ? name : @"Terminal",
                @"socket": [state stringByAppendingPathComponent:[identity stringByAppendingPathExtension:@"sock"]]}];
        }
        [workspaces addObject:workspace];
    }
    return workspaces;
}

@interface AppDelegate : NSObject <NSApplicationDelegate, NSToolbarDelegate>
@property NSString *snapshot, *state;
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
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    NSMenuItem *appItem = [NSMenuItem new], *fileItem = [NSMenuItem new], *editItem = [NSMenuItem new];
    appItem.submenu = app; fileItem.submenu = file; editItem.submenu = edit;
    [bar addItem:appItem]; [bar addItem:fileItem]; [bar addItem:editItem];
    NSApp.mainMenu = bar;

    NSArray<Workspace *> *workspaces = nil;
    if (self.state) {
        NSString *error = nil;
        workspaces = savedWorkspaces(self.state, &error);
        if (!workspaces.count) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"No saved workspaces to show"; alert.informativeText = error ?: @"The catalog is empty.";
            [alert runModal]; [NSApp terminate:nil]; return;
        }
    } else {
        Workspace *workspace = [Workspace new];
        workspace.name = @"Tools";
        workspace.panes = [@[@{@"name": @"zsh"}, @{@"name": @"zsh"}, @{@"name": @"zsh"}] mutableCopy];
        workspaces = @[workspace];
    }

    _strip = [StripController new];
    _strip.workspaces = workspaces;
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
    _window.subtitle = self.state ? @"Band · AppKit trial · saved workspaces" : @"Band · AppKit trial";
    _window.toolbarStyle = NSWindowToolbarStyleUnified; _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"band"];
    toolbar.delegate = self; toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    _window.toolbar = toolbar;
    [_window setContentSize:NSMakeSize(1280, 800)];
    [_window center];
    // A snapshot run stays behind the other windows and takes no keys from
    // whoever is typing elsewhere.
    if (self.snapshot) [_window orderBack:nil];
    else { [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    [_strip showWorkspace:0];
    [_strip focusPane:0];
    if (self.snapshot) {
        // With disposable shells the snapshot run also exercises the input
        // paths: keys, a double-click selection, copy and paste through a
        // pasteboard of its own (not the user's clipboard), composed text, and
        // the scrollback. It never types into saved workspaces' shells.
        if (!self.state) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self typeSample:@"echo alpha-beta && printf '\\033[1;32mgreen\\033[0m caf\\303\\251 \\342\\234\\223\\n'\r"]; });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                TerminalView *terminal = self->_strip.workspaces.firstObject.cards.firstObject.terminal;
                NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
                [terminal doubleClickColumn:2 row:[self outputRow]];
                [terminal copyTo:board];
                [terminal pasteFrom:board];
                [board releaseGlobally];
                [terminal insertText:@" é" replacementRange:NSMakeRange(NSNotFound, 0)];
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3.5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [self->_strip.workspaces.firstObject.cards.firstObject.terminal doubleClickColumn:2 row:[self outputRow]];
            });
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self writeSnapshot]; });
    }
}
// New panes are for the disposable run only: the trial never changes the catalog.
- (void)newPane:(id)sender { if (!self.state) [_strip addPane]; }
- (BOOL)validateMenuItem:(NSMenuItem *)item { return item.action != @selector(newPane:) || !self.state; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    NSMutableArray *items = [@[NSToolbarToggleSidebarItemIdentifier, NSToolbarSidebarTrackingSeparatorItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier] mutableCopy];
    if (!self.state) [items addObject:@"new"];
    return items;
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
// The row of the sample's first output line: after the prompt's two lines and
// the command's (which wraps in a narrow pane).
- (int)outputRow { return 2 + (self.snapshotColumns < 78 ? 1 : 0); }
- (int)snapshotColumns { return int((_strip.workspaces.firstObject.cards.firstObject.terminal.bounds.size.width - 16) / 7.8); }
- (void)typeSample:(NSString *)text {
    TerminalView *terminal = _strip.workspaces.firstObject.cards.firstObject.terminal;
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
// Quitting detaches every terminal; only disposable runtimes are stopped.
- (void)applicationWillTerminate:(NSNotification *)notification {
    for (PaneCard *card in _strip.allCards) [card.terminal stop];
    if (!self.state) [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-spike-%d", getpid()]] error:nil];
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) { fprintf(stderr, "usage: band-appkit-spike RUNTIME [--state DIR] [--snapshot FILE]\n"); return 2; }
        gRuntime = [[NSURL fileURLWithPath:@(argv[1])].URLByStandardizingPath path];
        AppDelegate *delegate = [AppDelegate new];
        for (int i = 2; i + 1 < argc; i += 2) {
            if (!strcmp(argv[i], "--snapshot")) delegate.snapshot = @(argv[i + 1]);
            else if (!strcmp(argv[i], "--state")) delegate.state = [@(argv[i + 1]) stringByStandardizingPath];
            else { fprintf(stderr, "usage: band-appkit-spike RUNTIME [--state DIR] [--snapshot FILE]\n"); return 2; }
        }
        // Terminal defaults (owner, 2026-11-15): a held key repeats; macOS's
        // press-and-hold accent menu is off, as in Terminal.app.
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"ApplePressAndHoldEnabled": @NO}];
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
