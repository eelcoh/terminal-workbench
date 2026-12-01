#import "TerminalView.h"
#import "Common.h"
#include "search_bridge.h"

NSNotificationName const BandTerminalAttachmentChanged = @"BandTerminalAttachmentChanged";
#import <CoreText/CoreText.h>
#include <vector>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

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
    GhosttyMouseEncoder _mouse;
    GhosttyMouseEvent _mouseEvent;
    NSUInteger _reportedButtons;
    NSTrackingArea *_mouseArea;
    std::vector<std::vector<Cell>> _grid;
    std::vector<uint8_t> _inbox, _snapshot;
    std::vector<unsigned char> _findMask;
    WorkbenchSearch *_find;
    NSString *_findText;
    void (^_findUpdate)(NSString *, BOOL);
    BOOL _findDirty, _findPending, _findComplete;
    int _findDirection, _findColumns, _findRows;
    size_t _snapshotSize;
    BOOL _restored;
    NSString *_status;
    NSButton *_action;
    BOOL _takeover, _forwarded;
    NSUInteger _connectionAttempt;
    int _forwardedRetries;
    NSTask *_task;
    dispatch_source_t _source;
    int _fd;
    BOOL _live, _cursorVisible;
    int _columns, _lines, _cursorX, _cursorY;
    CTFontRef _font, _bold;
    CGFloat _cellWidth, _cellHeight, _ascent;
}

// [font] in config.conf: a bundled family (JetBrains Mono, Fira Code) or an
// installed one; a family that is missing gives the system's monospaced font.
static NSFont *terminalFont() {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The bundled faces: the app's resources once packaged, the checkout until then.
        for (NSString *file in @[@"jetbrains-mono/JetBrainsMono-Regular.ttf", @"fira-code/FiraCode-Regular.ttf"]) {
            NSURL *url = [NSBundle.mainBundle URLForResource:file.lastPathComponent.stringByDeletingPathExtension withExtension:@"ttf"]
                ?: [NSURL fileURLWithPath:[@BAND_FONTS_DIR stringByAppendingPathComponent:file]];
            CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, nullptr);
        }
    });
    const CGFloat size = MAX(10, MIN(32, BandCurrentSettings.font_size + BandFontZoom));
    NSFontDescriptor *descriptor = [NSFontDescriptor fontDescriptorWithFontAttributes:@{NSFontFamilyAttribute: @(BandCurrentSettings.font_family)}];
    NSFont *font = [NSFont fontWithDescriptor:descriptor size:size];
    const bool found = font && [font.familyName caseInsensitiveCompare:@(BandCurrentSettings.font_family)] == NSOrderedSame;
    return found ? font : [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
}

static void reply(GhosttyTerminal, void *userdata, const uint8_t *bytes, size_t size) {
    TerminalView *view = (__bridge TerminalView *)userdata;
    // Replies to queries in replayed history must not reach the current shell.
    if (view->_live) [view send:16 bytes:bytes length:size];
}

- (instancetype)initWithSocket:(NSString *)socket forwarded:(BOOL)forwarded {
    self = [super initWithFrame:NSZeroRect];
    _forwarded = forwarded;
    _fd = -1; _columns = 80; _lines = 24; _status = @"Connecting…";
    _theme = BandCurrentSettings.theme;
    [self loadFont];
    ghostty_terminal_new(nullptr, &_terminal, _columns, _lines);
    ghostty_render_state_new(nullptr, &_render);
    ghostty_render_state_row_iterator_new(nullptr, &_rows);
    ghostty_render_state_row_cells_new(nullptr, &_cells);
    ghostty_key_encoder_new(nullptr, &_encoder);
    ghostty_key_event_new(nullptr, &_event);
    ghostty_mouse_encoder_new(nullptr, &_mouse);
    ghostty_mouse_event_new(nullptr, &_mouseEvent);
    ghostty_selection_gesture_event_new(nullptr, &_press, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_PRESS);
    ghostty_selection_gesture_event_new(nullptr, &_drag, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_DRAG);
    ghostty_selection_gesture_event_new(nullptr, &_release, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_RELEASE);
    ghostty_selection_gesture_new(nullptr, &_gesture);
    [self configureTerminal];
    // What can be done about a terminal that is not here: start a new shell
    // when its runtime stopped, or move it here from another window.
    _action = [NSButton buttonWithTitle:@"" target:self action:@selector(act:)];
    _action.controlSize = NSControlSizeSmall; _action.bezelStyle = NSBezelStyleRounded; _action.hidden = YES;
    [self addSubview:_action];
    if (socket) { _socketPath = socket; _forwardedRetries = forwarded ? 5 : 0; [self connectAfter:95]; }
    else [self startRuntime];
    return self;
}

- (void)loadFont {
    if (_font) { CFRelease(_font); CFRelease(_bold); }
    NSFont *font = terminalFont();
    _font = (__bridge_retained CTFontRef)font;
    // A family without a bold face keeps its regular one.
    _bold = (__bridge_retained CTFontRef)[NSFontManager.sharedFontManager convertFont:font toHaveTrait:NSBoldFontMask];
    UniChar m = 'M'; CGGlyph glyph = 0; CGSize advance = CGSizeZero;
    CTFontGetGlyphsForCharacters(_font, &m, &glyph, 1);
    CTFontGetAdvancesForGlyphs(_font, kCTFontOrientationHorizontal, &glyph, &advance, 1);
    _cellWidth = advance.width; _ascent = ceil(CTFontGetAscent(_font));
    _cellHeight = _ascent + ceil(CTFontGetDescent(_font)) + ceil(CTFontGetLeading(_font)) + 2;
}
- (void)fontChanged { [self loadFont]; [self fitGrid]; self.needsDisplay = YES; }
- (int)columns { return _columns; }

- (void)configureTerminal {
    GhosttyColorRgb fg = vt(_theme.foreground), bg = vt(_theme.background), cursor = vt(_theme.cursor);
    GhosttyColorRgb palette[256];
    for (int i = 0; i < 256; ++i) palette[i] = vt(_theme.palette[i]);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, &palette);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_USERDATA, (__bridge void *)self);
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, reinterpret_cast<const void *>(reply));
}

// The runtime owns the PTY and outlives the view until -stop; the client only attaches.
- (void)startRuntime {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-mac-%d", getpid()]];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
    static int next = 0;
    _socketPath = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"t%d.sock", next++]];
    _task = [NSTask new];
    _task.executableURL = [NSURL fileURLWithPath:BandRuntimePath];
    _task.arguments = BandDisposableShell ? @[_socketPath, BandDisposableShell] : @[_socketPath, @"--login-shell"];
    _task.currentDirectoryURL = [NSURL fileURLWithPath:NSHomeDirectory()];
    // A disposable runtime's own log lines (listening, the shell's end) are not the client's to print.
    _task.standardOutput = NSFileHandle.fileHandleWithNullDevice; _task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![_task launchAndReturnError:nil]) return;
    [self connectAfter:0];
}

- (void)connectAfter:(int)tries {
    // The control endpoint beside the session socket takes the snapshot attach.
    NSString *control = [[_socketPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"ctl"];
    if (tries > 100) { [self fail:@"Stopped"]; return; }
    if (![NSFileManager.defaultManager fileExistsAtPath:control]) {
        const NSUInteger attempt = _connectionAttempt;
        __weak TerminalView *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            TerminalView *view = weak;
            if (view && attempt == view->_connectionAttempt) [view connectAfter:tries + 1];
        });
        return;
    }
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    if (strlcpy(address.sun_path, control.fileSystemRepresentation, sizeof(address.sun_path)) >= sizeof(address.sun_path)) {
        [self fail:@"Terminal socket path is too long"];
        return;
    }
    _fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(_fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(_fd); _fd = -1; [self fail:@"Stopped"]; return; }
    const int noSignal = 1;
    setsockopt(_fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal));
    // An ordinary attach with a snapshot (ATS1), never the takeover (ATM1): a
    // terminal another window has answers "a window is already attached".
    // ATM1 is the takeover, sent only after the user's Move Here.
    const std::string hello = std::string(_takeover ? "ATM1\n" : "ATS1\n") + "f64f4aca2c29b554d111b36c3d946a9bddd159ff";
    _takeover = NO;
    if (write(_fd, hello.data(), hello.size()) != ssize_t(hello.size())) { close(_fd); _fd = -1; [self fail:@"Stopped"]; return; }
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _fd, 0, dispatch_get_main_queue());
    __weak TerminalView *weak = self;
    dispatch_source_set_event_handler(_source, ^{ [weak readSocket]; });
    dispatch_resume(_source);
}

- (void)fail:(NSString *)status {
    _reportedButtons = 0;
    _dragging = NO;
    [self invalidateFind];
    // A shell that ended while attached has stopped like one found stopped.
    if ([status isEqualToString:@"a window is already attached"]) status = @"Open in another window";
    else if ([status isEqualToString:@"Disconnected"] || [status isEqualToString:@"Stopped"])
        status = _forwarded ? @"Connection unavailable" : @"Stopped";
    _status = status; _live = NO;
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    [self showAction];
    self.needsDisplay = YES;
}
- (NSString *)status { return _live ? nil : _status; }
- (BandInputOwnership)inputOwnership {
    if (_live) return BandInputHere;
    if ([_status isEqualToString:@"Open in another window"]) return BandInputElsewhere;
    if ([_status isEqualToString:@"Connecting…"]) return BandInputConnecting;
    if ([_status isEqualToString:@"Stopped"]) return BandInputStopped;
    return BandInputUnknown;
}
- (void)recheckForwardedAttachment {
    if (self.inputOwnership == BandInputElsewhere || [self.status isEqualToString:@"Connection unavailable"]) [self attach:NO];
}
- (void)markRemoteStopped {
    if (!_forwarded || ![self.status isEqualToString:@"Connection unavailable"]) return;
    _status = @"Stopped";
    [self showAction];
    self.needsDisplay = YES;
}
- (void)showAction {
    const BOOL elsewhere = [_status isEqualToString:@"Open in another window"], stopped = [_status isEqualToString:@"Stopped"] && !_task;
    const BOOL unavailable = _forwarded && [_status isEqualToString:@"Connection unavailable"];
    _action.hidden = _live || !(elsewhere || stopped || unavailable);
    _action.title = elsewhere ? @"Move Here" : unavailable ? @"Check Terminal" : @"Start New Shell";
    [_action sizeToFit];
    _action.frameOrigin = NSMakePoint(12, 34);
    [NSNotificationCenter.defaultCenter postNotificationName:BandTerminalAttachmentChanged object:self];
}
- (void)act:(id)sender {
    if ([_status isEqualToString:@"Open in another window"]) [self attach:YES];
    else [self.owner terminalWantsNewShell:self];
}
- (void)attach:(BOOL)takeover {
    _reportedButtons = 0;
    if (_mouse) ghostty_mouse_encoder_reset(_mouse);
    [self invalidateFind];
    _forwardedRetries = _forwarded && !takeover ? 5 : 0;
    ++_connectionAttempt;
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    _inbox.clear(); _snapshot.clear(); _snapshotSize = 0; _restored = NO; _live = NO;
    _status = @"Connecting…"; _takeover = takeover;
    [self showAction];
    self.needsDisplay = YES;
    [self connectAfter:0];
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
    if (count <= 0) {
        if (!_live && !_restored && _inbox.empty() && _forwardedRetries > 0) {
            --_forwardedRetries;
            [self fail:@"Connecting…"];
            const NSUInteger attempt = _connectionAttempt;
            __weak TerminalView *weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                TerminalView *view = weak;
                if (view && attempt == view->_connectionAttempt) [view connectAfter:95];
            });
        } else [self fail:_live ? @"Disconnected" : @"Stopped"];
        return;
    }
    _inbox.insert(_inbox.end(), buffer, buffer + count);
    size_t at = 0;
    // Frames: a kind byte, a big-endian length, the payload (docs/spike-protocol.md).
    while (_inbox.size() - at >= 5) {
        const uint8_t kind = _inbox[at];
        const size_t length = (size_t(_inbox[at + 1]) << 24) | (size_t(_inbox[at + 2]) << 16) | (size_t(_inbox[at + 3]) << 8) | _inbox[at + 4];
        if (length > 65536) { [self fail:@"Invalid terminal frame"]; return; }
        if (_inbox.size() - at - 5 < length) break;
        const uint8_t *payload = _inbox.data() + at + 5;
        if (kind == 4) { [self fail:[[NSString alloc] initWithBytes:payload length:length encoding:NSUTF8StringEncoding] ?: @"Rejected"]; return; }
        if (kind == 10) { [self fail:@"Open in another window"]; return; }
        if (kind == 7 && length == 4 && !_restored) {
            _snapshotSize = (size_t(payload[0]) << 24) | (size_t(payload[1]) << 16) | (size_t(payload[2]) << 8) | payload[3];
            if (_snapshotSize > 64 * 1024 * 1024) { [self fail:@"Terminal snapshot is too large"]; return; }
        }
        else if (kind == 8 && !_restored && _snapshot.size() + length <= _snapshotSize) _snapshot.insert(_snapshot.end(), payload, payload + length);
        else if (kind == 9 && !_restored && _snapshot.size() == _snapshotSize) { if (![self restore]) { [self fail:@"Snapshot failed"]; return; } _restored = YES; }
        else if (kind == 1 && _restored) {
            ghostty_terminal_vt_write(_terminal, payload, length);
            [self invalidateFind];
        }
        else if (kind == 2 && length == 4 && _restored) {
            _columns = (payload[0] << 8) | payload[1]; _lines = (payload[2] << 8) | payload[3];
            ghostty_terminal_resize(_terminal, _columns, _lines, 0, 0);
            [self invalidateFind];
        } else if (kind == 3 && _restored) { _live = YES; [self invalidateFind]; [self showAction]; [self fitGrid]; }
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
            if (cell.selected) { cell.bg = vt(_theme.selection_background); cell.fg = vt(_theme.selection_foreground); }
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
    [self updateFindMask];
    self.needsDisplay = YES;
}

- (void)setTheme:(BandTheme)theme {
    _theme = theme;
    [self configureTerminal];
    [self refresh];
}
- (BOOL)live { return _live; }
- (NSArray<NSString *> *)screenRows {
    NSMutableArray<NSString *> *rows = [NSMutableArray new];
    for (const auto &row : _grid) {
        std::string line;
        for (const auto &cell : row) if (cell.wide != GHOSTTY_CELL_WIDE_SPACER_HEAD && cell.wide != GHOSTTY_CELL_WIDE_SPACER_TAIL) line += cell.text.empty() ? " " : cell.text;
        while (!line.empty() && line.back() == ' ') line.pop_back();
        [rows addObject:[[NSString alloc] initWithBytes:line.data() length:line.size() encoding:NSUTF8StringEncoding] ?: @""];
    }
    return rows;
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
    [color(vt(_theme.background)) setFill]; NSRectFill(self.bounds);
    if (!_live) {
        // Why there is no terminal here: attached elsewhere, stopped, connecting.
        [_status drawAtPoint:NSMakePoint(14, 10) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: NSColor.tertiaryLabelColor}];
        return;
    }
    CGContextSetTextMatrix(context, CGAffineTransformMakeScale(1, -1));
    const BOOL focused = self.window.firstResponder == self && self.window.isKeyWindow;
    for (int r = 0; r < int(_grid.size()); ++r) {
        const auto &row = _grid[r];
        for (int c = 0; c < int(row.size()); ++c) {
            if (same(row[c].bg, vt(_theme.background))) continue;
            [color(row[c].bg) setFill];
            NSRectFill(NSMakeRect(8 + c * _cellWidth, 6 + r * _cellHeight, _cellWidth * (row[c].wide == GHOSTTY_CELL_WIDE_WIDE ? 2 : 1), _cellHeight));
        }
        if (!_findMask.empty() && r < _findRows) {
            for (int c = 0; c < _findColumns; ++c) {
                const unsigned char match = _findMask[r * _findColumns + c];
                if (!match) continue;
                [[NSColor.systemYellowColor colorWithAlphaComponent:match == 2 ? 0.62 : 0.28] setFill];
                NSRectFillUsingOperation(NSMakeRect(8 + c * _cellWidth, 6 + r * _cellHeight, _cellWidth, _cellHeight), NSCompositingOperationSourceOver);
            }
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
        NSDictionary *attributes = @{NSFontAttributeName: (__bridge NSFont *)_font, NSForegroundColorAttributeName: color(vt(_theme.foreground)),
            NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle), NSBackgroundColorAttributeName: color(vt(_theme.background))};
        [_marked drawAtPoint:NSMakePoint(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight) withAttributes:attributes];
    } else if (_cursorVisible) {
        const NSRect caret = NSMakeRect(8 + _cursorX * _cellWidth, 6 + _cursorY * _cellHeight, _cellWidth, _cellHeight);
        if (focused) { [color(vt(_theme.cursor), 0.85) setFill]; NSRectFillUsingOperation(caret, NSCompositingOperationSourceOver); }
        else { [color(vt(_theme.cursor), 0.7) setStroke]; [NSBezierPath strokeRect:NSInsetRect(caret, 0.5, 0.5)]; }
    }
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [self.owner terminalTookFocus:self]; self.needsDisplay = YES; return YES; }
- (BOOL)resignFirstResponder { self.needsDisplay = YES; return YES; }
// Typing, pasting and new input return to the live screen and drop the selection.
- (void)returnToLive {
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
static GhosttyMods terminalMods(NSEventModifierFlags flags) {
    GhosttyMods mods = 0;
    if (flags & NSEventModifierFlagShift) mods |= GHOSTTY_MODS_SHIFT;
    if (flags & NSEventModifierFlagControl) mods |= GHOSTTY_MODS_CTRL;
    if (flags & NSEventModifierFlagOption) mods |= GHOSTTY_MODS_ALT;
    return mods;
}
static GhosttyMouseButton mouseButton(NSInteger number) {
    switch (number) {
        case 0: return GHOSTTY_MOUSE_BUTTON_LEFT;
        case 1: return GHOSTTY_MOUSE_BUTTON_RIGHT;
        case 2: return GHOSTTY_MOUSE_BUTTON_MIDDLE;
        case 3: return GHOSTTY_MOUSE_BUTTON_EIGHT;
        case 4: return GHOSTTY_MOUSE_BUTTON_NINE;
        default: return GHOSTTY_MOUSE_BUTTON_UNKNOWN;
    }
}
- (BOOL)mouseTracking {
    bool tracking = false;
    if (_live && _mouse && _mouseEvent)
        ghostty_terminal_get(_terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &tracking);
    return tracking;
}
- (void)reportMouse:(GhosttyMouseAction)action button:(GhosttyMouseButton)button event:(NSEvent *)event {
    if (!_live || !_mouse || !_mouseEvent || !_columns || !_lines) return;
    ghostty_mouse_encoder_setopt_from_terminal(_mouse, _terminal);
    auto geometry = sized<GhosttyMouseEncoderSize>();
    const CGFloat scale = self.window.backingScaleFactor ?: 1;
    geometry.screen_width = uint32_t(MAX(1, self.bounds.size.width * scale));
    geometry.screen_height = uint32_t(MAX(1, self.bounds.size.height * scale));
    geometry.cell_width = uint32_t(MAX(1, round(_cellWidth * scale)));
    geometry.cell_height = uint32_t(MAX(1, round(_cellHeight * scale)));
    geometry.padding_left = uint32_t(8 * scale);
    geometry.padding_top = uint32_t(6 * scale);
    geometry.padding_right = uint32_t(MAX(0, self.bounds.size.width * scale - geometry.padding_left - _columns * geometry.cell_width));
    geometry.padding_bottom = uint32_t(MAX(0, self.bounds.size.height * scale - geometry.padding_top - _lines * geometry.cell_height));
    ghostty_mouse_encoder_setopt(_mouse, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &geometry);
    const bool pressed = _reportedButtons != 0, track = true;
    ghostty_mouse_encoder_setopt(_mouse, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &pressed);
    ghostty_mouse_encoder_setopt(_mouse, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &track);
    ghostty_mouse_event_set_action(_mouseEvent, action);
    if (button == GHOSTTY_MOUSE_BUTTON_UNKNOWN) ghostty_mouse_event_clear_button(_mouseEvent);
    else ghostty_mouse_event_set_button(_mouseEvent, button);
    ghostty_mouse_event_set_mods(_mouseEvent, terminalMods(event.modifierFlags));
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    // Map the painted cells to the encoder's integer geometry without cumulative rounding drift.
    ghostty_mouse_event_set_position(_mouseEvent, GhosttyMousePosition{
        float(geometry.padding_left + (point.x - 8) / _cellWidth * geometry.cell_width),
        float(geometry.padding_top + (point.y - 6) / _cellHeight * geometry.cell_height)});
    char bytes[128];
    size_t written = 0;
    if (ghostty_mouse_encoder_encode(_mouse, _mouseEvent, bytes, sizeof(bytes), &written) == GHOSTTY_SUCCESS && written)
        [self send:16 bytes:reinterpret_cast<const uint8_t *>(bytes) length:written];
}
- (BOOL)mousePressToApp:(NSEvent *)event {
    const GhosttyMouseButton button = mouseButton(event.buttonNumber);
    if (button == GHOSTTY_MOUSE_BUTTON_UNKNOWN || _dragging ||
        (!_reportedButtons && (![self mouseTracking] || (event.modifierFlags & NSEventModifierFlagShift)))) return NO;
    _reportedButtons |= NSUInteger(1) << int(button);
    [self.window makeFirstResponder:self];
    [self returnToLive];
    [self reportMouse:GHOSTTY_MOUSE_ACTION_PRESS button:button event:event];
    [self refresh];
    return YES;
}
- (BOOL)mouseContinueToApp:(NSEvent *)event release:(BOOL)release {
    const GhosttyMouseButton button = mouseButton(event.buttonNumber);
    const NSUInteger mask = NSUInteger(1) << int(button);
    if (!(_reportedButtons & mask)) return NO;
    if (release) _reportedButtons &= ~mask;
    [self reportMouse:release ? GHOSTTY_MOUSE_ACTION_RELEASE : GHOSTTY_MOUSE_ACTION_MOTION button:button event:event];
    return YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_mouseArea) [self removeTrackingArea:_mouseArea];
    _mouseArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:_mouseArea];
}
- (void)mouseMoved:(NSEvent *)event {
    if (!_dragging && !_reportedButtons && !(event.modifierFlags & NSEventModifierFlagShift) && [self mouseTracking])
        [self reportMouse:GHOSTTY_MOUSE_ACTION_MOTION button:GHOSTTY_MOUSE_BUTTON_UNKNOWN event:event];
}
- (void)mouseDown:(NSEvent *)event {
    if ([self mousePressToApp:event] || !_live) return;
    [self.window makeFirstResponder:self];
    ghostty_terminal_set(_terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    _dragging = YES;
    [self gesture:_press at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp];
}
- (void)mouseDragged:(NSEvent *)event { if (![self mouseContinueToApp:event release:NO] && _dragging) [self gesture:_drag at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp]; }
- (void)mouseUp:(NSEvent *)event { if (![self mouseContinueToApp:event release:YES] && _dragging) { [self gesture:_release at:[self convertPoint:event.locationInWindow fromView:nil] time:event.timestamp]; _dragging = NO; } }
- (void)rightMouseDown:(NSEvent *)event { if (![self mousePressToApp:event]) [super rightMouseDown:event]; }
- (void)rightMouseDragged:(NSEvent *)event { if (![self mouseContinueToApp:event release:NO]) [super rightMouseDragged:event]; }
- (void)rightMouseUp:(NSEvent *)event { if (![self mouseContinueToApp:event release:YES]) [super rightMouseUp:event]; }
- (void)otherMouseDown:(NSEvent *)event { if (![self mousePressToApp:event]) [super otherMouseDown:event]; }
- (void)otherMouseDragged:(NSEvent *)event { if (![self mouseContinueToApp:event release:NO]) [super otherMouseDragged:event]; }
- (void)otherMouseUp:(NSEvent *)event { if (![self mouseContinueToApp:event release:YES]) [super otherMouseUp:event]; }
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
    [self returnToLive];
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
    if (!(event.modifierFlags & NSEventModifierFlagShift) && [self mouseTracking]) {
        const CGFloat remainder = _scrollRows;
        [self returnToLive];
        _scrollRows = remainder;
        const auto button = rows > 0 ? GHOSTTY_MOUSE_BUTTON_FOUR : GHOSTTY_MOUSE_BUTTON_FIVE;
        for (int step = 0; step < MIN(abs(rows), 12); ++step) {
            [self reportMouse:GHOSTTY_MOUSE_ACTION_PRESS button:button event:event];
            [self reportMouse:GHOSTTY_MOUSE_ACTION_RELEASE button:button event:event];
        }
        [self refresh];
        return;
    }
    [self scrollRows:-rows];
}
- (void)scrollRows:(int)rows {
    GhosttyTerminalScrollViewport scroll{}; scroll.tag = GHOSTTY_SCROLL_VIEWPORT_DELTA; scroll.value.delta = rows;
    ghostty_terminal_scroll_viewport(_terminal, scroll);
    [self refresh];
}
- (void)findText:(NSString *)text update:(void (^)(NSString *, BOOL))update {
    _findText = [text copy];
    _findUpdate = [update copy];
    _findDirection = -1;
    [self invalidateFind];
    if (!text.length) _findUpdate(@"", NO);
    else _findUpdate(@"Searching…", NO);
}
- (void)invalidateFind {
    if (!_findUpdate) return;
    _findDirty = YES;
    _findComplete = NO;
    _findMask.clear();
    self.needsDisplay = YES;
    [self scheduleFindAfter:60];
}
- (void)scheduleFindAfter:(int)milliseconds {
    if (!_findText.length || !_findUpdate || _findPending) return;
    _findPending = YES;
    __weak TerminalView *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, milliseconds * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        TerminalView *view = weak;
        if (view) { view->_findPending = NO; [view stepFind]; }
    });
}
- (void)stepFind {
    if (!_findUpdate || !_findText.length) return;
    if (!_live) { _findUpdate(@"Terminal unavailable", NO); return; }
    if (_findDirty) {
        _findDirty = NO;
        if (!_find) _find = workbench_search_new();
        NSData *query = [_findText dataUsingEncoding:NSUTF8StringEncoding];
        if (query.length >= 256) { _findUpdate(@"Search text is too long", NO); return; }
        if (!_find || !workbench_search_begin(_find, _terminal, _findText.UTF8String)) {
            _findUpdate(@"Cannot search this terminal", NO); return;
        }
    }
    if (workbench_search_step(_find, _terminal, 8192)) { [self scheduleFindAfter:1]; return; }
    _findComplete = YES;
    const int direction = _findDirection;
    _findDirection = 0;
    [self moveFindMatch:direction];
}
- (void)moveFindMatch:(int)direction {
    if (!_findUpdate) return;
    if (!_findComplete) { _findDirection = direction; return; }
    if (direction) workbench_search_move(_find, _terminal, direction);
    [self refresh];
    int count, selected; bool limited, failed;
    workbench_search_status(_find, &count, &selected, &limited, &failed);
    NSString *status = failed ? @"Cannot search this terminal" : !count ? @"No matches" :
        selected < 0 ? [NSString stringWithFormat:@"%d%@ matches", count, limited ? @"+" : @""] :
        [NSString stringWithFormat:@"%d of %d%@", selected + 1, count, limited ? @"+" : @""];
    _findUpdate(status, count > 0);
}
- (void)updateFindMask {
    if (!_findComplete || !_find || _columns < 1 || _columns > 1000 || _lines < 1 || _lines > 1000) return;
    _findMask.resize(size_t(_columns) * _lines);
    if (!workbench_search_mask(_find, _terminal, _findMask.data(), _findMask.size(), &_findColumns, &_findRows))
        _findMask.clear();
}
- (void)endFind {
    _findText = nil; _findUpdate = nil; _findComplete = NO;
    _findMask.clear();
    self.needsDisplay = YES;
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
    const GhosttyMods mods = terminalMods(event.modifierFlags);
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
        [self returnToLive];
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
    else if (text.length) { std::string bytes = text.UTF8String; [self returnToLive]; [self send:16 bytes:reinterpret_cast<const uint8_t *>(bytes.data()) length:bytes.size()]; }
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
    ++_connectionAttempt;
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { close(_fd); _fd = -1; }
    if (!_task) return;
    NSTask *stop = [NSTask new];
    stop.executableURL = [NSURL fileURLWithPath:BandRuntimePath];
    stop.arguments = @[@"stop", _socketPath];
    stop.standardOutput = NSFileHandle.fileHandleWithNullDevice; stop.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([stop launchAndReturnError:nil]) [stop waitUntilExit];
    // A runtime that had not opened its control endpoint yet cannot be asked;
    // it is this view's own process, so end it directly.
    if (_task.running) { [_task terminate]; [_task waitUntilExit]; }
}

- (void)dealloc {
    workbench_search_free(_find);
    ghostty_mouse_event_free(_mouseEvent);
    ghostty_mouse_encoder_free(_mouse);
    ghostty_selection_gesture_event_free(_press); ghostty_selection_gesture_event_free(_drag); ghostty_selection_gesture_event_free(_release);
    ghostty_selection_gesture_free(_gesture, _terminal);
    ghostty_key_event_free(_event); ghostty_key_encoder_free(_encoder);
    ghostty_render_state_row_cells_free(_cells); ghostty_render_state_row_iterator_free(_rows);
    ghostty_render_state_free(_render); ghostty_terminal_free(_terminal);
    CFRelease(_font); CFRelease(_bold);
}
@end
