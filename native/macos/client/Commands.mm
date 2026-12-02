#import "Commands.h"

static unichar keyCharacter(int key) {
    if (key >= 'A' && key <= 'Z') return unichar(key + 32);
    if ((key >= '0' && key <= '9') || key == 61 || key == 45 || key == 47 || key == 32) return unichar(key);
    switch (key) {
    case 262: return NSRightArrowFunctionKey;
    case 263: return NSLeftArrowFunctionKey;
    case 264: return NSDownArrowFunctionKey;
    case 265: return NSUpArrowFunctionKey;
    case 258: return NSTabCharacter;
    case 257: return NSCarriageReturnCharacter;
    case 259: return NSBackspaceCharacter;
    case 261: return NSDeleteFunctionKey;
    case 268: return NSHomeFunctionKey;
    case 269: return NSEndFunctionKey;
    case 266: return NSPageUpFunctionKey;
    case 267: return NSPageDownFunctionKey;
    case 260: return NSInsertFunctionKey;
    }
    if (key >= 290 && key <= 300) return unichar(NSF1FunctionKey + key - 290);
    return 0;
}
NSString *BandKeyEquivalent(BandChord chord, NSEventModifierFlags *modifiers) {
    const unichar character = keyCharacter(chord.key);
    if (!character) return nil;
    *modifiers = (chord.mods & 1 ? NSEventModifierFlagControl : 0) | (chord.mods & 2 ? NSEventModifierFlagShift : 0)
        | (chord.mods & 4 ? NSEventModifierFlagOption : 0) | (chord.mods & 8 ? NSEventModifierFlagCommand : 0);
    return [NSString stringWithCharacters:&character length:1];
}
NSString *BandChordSymbols(BandChord chord) {
    if (!keyCharacter(chord.key)) return @"";
    NSString *key;
    switch (chord.key) {
    case 262: key = @"→"; break;
    case 263: key = @"←"; break;
    case 264: key = @"↓"; break;
    case 265: key = @"↑"; break;
    case 32: key = @"Space"; break;
    case 258: key = @"⇥"; break;
    case 257: key = @"↩"; break;
    case 259: key = @"⌫"; break;
    case 261: key = @"⌦"; break;
    case 268: key = @"↖"; break;
    case 269: key = @"↘"; break;
    case 266: key = @"⇞"; break;
    case 267: key = @"⇟"; break;
    case 260: key = @"Ins"; break;
    default: key = chord.key >= 290 ? [NSString stringWithFormat:@"F%d", chord.key - 289] : [NSString stringWithFormat:@"%c", char(chord.key)];
    }
    return [NSString stringWithFormat:@"%@%@%@%@%@", chord.mods & 1 ? @"⌃" : @"", chord.mods & 4 ? @"⌥" : @"", chord.mods & 2 ? @"⇧" : @"", chord.mods & 8 ? @"⌘" : @"", key];
}

static NSColor *themeColor(BandRgb color) {
    return [NSColor colorWithSRGBRed:color.r / 255.0 green:color.g / 255.0 blue:color.b / 255.0 alpha:1];
}
static NSAttributedString *sampleLine(NSArray<NSString *> *parts, NSArray<NSColor *> *colors) {
    NSFont *font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular];
    NSMutableAttributedString *line = [NSMutableAttributedString new];
    for (NSUInteger i = 0; i < parts.count; ++i)
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:parts[i]
            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: colors[i]}]];
    return line;
}
NSImage *BandThemeCard(NSString *title, BandTheme theme, BOOL current) {
    NSColor *background = themeColor(theme.background), *foreground = themeColor(theme.foreground);
    NSColor *green = themeColor(theme.palette[2]), *blue = themeColor(theme.palette[4]), *red = themeColor(theme.palette[1]);
    NSAttributedString *prompt = sampleLine(@[@"❯ ", @"git diff --stat"], @[green, foreground]);
    NSAttributedString *result = sampleLine(@[@"main.rs  ", @"+12 ", @"−3"], @[blue, green, red]);
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *heading = @{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: foreground, NSParagraphStyleAttributeName: paragraph};
    return [NSImage imageWithSize:NSMakeSize(144, 74) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5) xRadius:7 yRadius:7];
        [background setFill]; [frame fill];
        [[foreground colorWithAlphaComponent:0.18] setStroke]; [frame stroke];
        const CGFloat left = NSMinX(rect) + 9, top = NSMaxY(rect);
        [title drawInRect:NSMakeRect(left, top - 25, NSWidth(rect) - 18, 17) withAttributes:heading];
        if (current) [@"✓" drawAtPoint:NSMakePoint(NSMaxX(rect) - 19, top - 55) withAttributes:heading];
        [prompt drawAtPoint:NSMakePoint(left, top - 42)];
        [result drawAtPoint:NSMakePoint(left, top - 55)];
        const CGFloat barWidth = (NSWidth(rect) - 18 - 5 * 2) / 6;
        for (int i = 0; i < 6; ++i) {
            [themeColor(theme.palette[i + 1]) setFill];
            NSRect bar = NSMakeRect(left + i * (barWidth + 2), NSMinY(rect) + 9, barWidth, 3);
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1 yRadius:1] fill];
        }
        return YES;
    }];
}

@interface PalettePanel : NSPanel
@end
@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface ThemePaletteCard : NSButton
@property(nonatomic) BOOL highlightedChoice;
@end
@implementation ThemePaletteCard
- (void)setHighlightedChoice:(BOOL)highlightedChoice {
    _highlightedChoice = highlightedChoice;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [self.image drawInRect:NSInsetRect(self.bounds, 3, 3) fromRect:NSZeroRect
        operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    if (self.highlightedChoice) {
        [NSColor.controlAccentColor setStroke];
        NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:9 yRadius:9];
        outline.lineWidth = 2;
        [outline stroke];
    }
}
@end

static const CGFloat themeCardHeight = 80, themeGridGap = 6, themeGridInset = 12;

@interface ThemePaletteGrid : NSView
@property(readonly) NSInteger columns;
@property(nonatomic) NSInteger selectedIndex;
@property(copy) void (^hover)(NSInteger index);
- (void)showEntries:(NSArray<NSDictionary *> *)entries target:(id)target action:(SEL)action;
- (void)revealSelection;
@end
@implementation ThemePaletteGrid {
    NSTrackingArea *_hoverArea;
    NSArray<ThemePaletteCard *> *_cards;
}
- (BOOL)isFlipped { return YES; }
- (NSInteger)columns {
    return MAX(1, MIN(4, NSInteger((NSWidth(self.bounds) - 2 * themeGridInset + themeGridGap) / 146)));
}
- (void)showEntries:(NSArray<NSDictionary *> *)entries target:(id)target action:(SEL)action {
    self.subviews = @[];
    _selectedIndex = -1;
    const NSInteger columns = self.columns;
    const NSUInteger rows = (entries.count + columns - 1) / columns;
    const CGFloat width = MIN(164, floor((NSWidth(self.bounds) - 2 * themeGridInset - (columns - 1) * themeGridGap) / columns));
    const CGFloat left = floor((NSWidth(self.bounds) - columns * width - (columns - 1) * themeGridGap) / 2);
    [self setFrameSize:NSMakeSize(NSWidth(self.bounds), MAX(themeCardHeight, rows * (themeCardHeight + themeGridGap)))];
    NSMutableArray<ThemePaletteCard *> *cards = [NSMutableArray new];
    for (NSDictionary *entry in entries) {
        const NSInteger index = cards.count;
        const CGFloat x = left + (index % columns) * (width + themeGridGap);
        const CGFloat y = index / columns * (themeCardHeight + themeGridGap);
        ThemePaletteCard *card = [[ThemePaletteCard alloc] initWithFrame:NSMakeRect(x, y, width, themeCardHeight)];
        card.bordered = NO;
        card.image = entry[@"card"];
        card.tag = index;
        card.target = target;
        card.action = action;
        NSString *title = entry[@"title"];
        [card setAccessibilityLabel:[entry[@"current"] boolValue] ? [title stringByAppendingString:@", current theme"] : title];
        [self addSubview:card];
        [cards addObject:card];
    }
    _cards = cards;
    if (!entries.count) {
        NSTextField *empty = [NSTextField labelWithString:@"No matching themes"];
        empty.textColor = NSColor.secondaryLabelColor;
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, 20, NSWidth(self.bounds), 20);
        [self addSubview:empty];
    }
}
- (void)setSelectedIndex:(NSInteger)index {
    if (_selectedIndex >= 0) _cards[_selectedIndex].highlightedChoice = NO;
    _selectedIndex = index;
    if (index >= 0) _cards[index].highlightedChoice = YES;
}
- (void)revealSelection {
    if (_selectedIndex >= 0) [self scrollRectToVisible:_cards[_selectedIndex].frame];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_hoverArea) [self removeTrackingArea:_hoverArea];
    _hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:_hoverArea];
}
- (void)mouseMoved:(NSEvent *)event {
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    for (ThemePaletteCard *card in _cards) {
        if (!NSPointInRect(point, card.frame)) continue;
        if (card.tag != self.selectedIndex && self.hover) self.hover(card.tag);
        break;
    }
}
@end

@interface CommandPalette () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate>
@end

@implementation CommandPalette {
    PalettePanel *_panel;
    NSSearchField *_search;
    NSTableView *_table;
    ThemePaletteGrid *_grid;
    NSArray<NSDictionary *> *_entries, *_shown;
    void (^_run)(NSString *);
    void (^_preview)(NSString *);
    __weak NSWindow *_parent;
}
- (BOOL)visible { return _panel.visible; }
+ (NSArray<NSDictionary *> *)filter:(NSArray<NSDictionary *> *)entries query:(NSString *)query {
    NSArray<NSString *> *words = [[query.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    if (!words.count) return entries;
    return [entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
        NSString *text = [NSString stringWithFormat:@"%@ %@", entry[@"title"], entry[@"detail"]].lowercaseString;
        for (NSString *word in words) if (![text containsString:word]) return NO;
        return YES;
    }]];
}
- (void)showOver:(NSWindow *)window placeholder:(NSString *)placeholder
         entries:(NSArray<NSDictionary *> *)entries run:(void (^)(NSString *))run {
    [self showOver:window placeholder:placeholder entries:entries preview:nil run:run];
}
- (void)showOver:(NSWindow *)window placeholder:(NSString *)placeholder entries:(NSArray<NSDictionary *> *)entries
         preview:(void (^)(NSString *))preview run:(void (^)(NSString *))run {
    [self close];
    _entries = entries; _shown = entries; _run = run; _preview = preview; _parent = window;
    const CGFloat width = MIN(preview ? 628 : 560, window.frame.size.width - (preview ? 32 : 80));
    const CGFloat footerHeight = preview ? 30 : 0;
    CGFloat height = 340;
    if (preview) {
        _grid = [[ThemePaletteGrid alloc] initWithFrame:NSMakeRect(0, 0, width, 0)];
        const NSInteger columns = _grid.columns;
        const NSUInteger rows = (entries.count + columns - 1) / columns;
        height = MIN(48 + footerHeight + MAX(1, rows) * (themeCardHeight + themeGridGap),
            MAX(140, window.frame.size.height - 64));
    }
    _panel = [[PalettePanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    _panel.titleVisibility = NSWindowTitleHidden; _panel.titlebarAppearsTransparent = YES; _panel.movable = NO;
    _panel.delegate = self; _panel.appearance = window.appearance;
    _panel.acceptsMouseMovedEvents = preview != nil;
    NSVisualEffectView *background = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    background.material = NSVisualEffectMaterialMenu; background.state = NSVisualEffectStateActive;
    _panel.contentView = background;
    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, height - 40, width - 24, 28)];
    _search.placeholderString = placeholder; _search.delegate = self; _search.focusRingType = NSFocusRingTypeNone;
    _search.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, footerHeight, width, height - 48 - footerHeight)];
    scroll.drawsBackground = NO; scroll.hasVerticalScroller = YES; scroll.autohidesScrollers = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    if (preview) {
        scroll.scrollerStyle = NSScrollerStyleOverlay;
        scroll.documentView = _grid;
        [_grid showEntries:_shown target:self action:@selector(runCard:)];
        __weak CommandPalette *owner = self;
        _grid.hover = ^(NSInteger index) { [owner selectThemeAtIndex:index]; };
    } else {
        _table = [NSTableView new];
        _table.headerView = nil; _table.style = NSTableViewStyleInset; _table.rowHeight = 40; _table.backgroundColor = NSColor.clearColor;
        _table.allowsEmptySelection = NO; _table.dataSource = self; _table.delegate = self;
        _table.target = self; _table.doubleAction = @selector(runSelected);
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"command"];
        column.width = width;
        column.resizingMask = NSTableColumnAutoresizingMask;
        [_table addTableColumn:column];
        _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
        scroll.documentView = _table;
        [_table sizeLastColumnToFit];
    }
    [background addSubview:scroll]; [background addSubview:_search];
    if (preview) {
        NSTextField *hint = [NSTextField labelWithString:@"↑ ↓ ← →  Preview     ↵  Apply     Esc  Cancel"];
        hint.font = [NSFont systemFontOfSize:11]; hint.textColor = NSColor.secondaryLabelColor;
        hint.frame = NSMakeRect(16, 7, width - 32, 16);
        [background addSubview:hint];
    }
    const NSRect frame = window.frame;
    [_panel setFrameOrigin:preview ? NSMakePoint(NSMaxX(frame) - width - 16, NSMaxY(frame) - height - 48) :
        NSMakePoint(NSMidX(frame) - width / 2, NSMaxY(frame) - height - 96)];
    [window addChildWindow:_panel ordered:NSWindowAbove];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_search];
    if (_grid) {
        const NSUInteger current = [_shown indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger index, BOOL *stop) {
            return [entry[@"current"] boolValue];
        }];
        [self selectThemeAtIndex:_shown.count ? (current == NSNotFound ? 0 : NSInteger(current)) : -1];
        [_grid revealSelection];
    } else {
        [_table reloadData];
        if (_shown.count) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
}
- (void)close {
    if (!_panel) return;
    PalettePanel *panel = _panel;
    void (^preview)(NSString *) = _preview;
    _panel = nil;
    _run = nil;
    _preview = nil;
    _grid.hover = nil; _grid = nil;
    _table.delegate = nil; _table.dataSource = nil; _table.target = nil; _table = nil;
    _search.delegate = nil; _search = nil;
    if (preview) preview(nil);
    [_parent removeChildWindow:panel];
    [panel orderOut:nil];
    [_parent makeKeyWindow];
}
- (void)windowDidResignKey:(NSNotification *)notification { if (notification.object == _panel) [self close]; }
- (void)runEntryAtIndex:(NSInteger)index {
    if (!_run || index < 0 || index >= NSInteger(_shown.count)) return;
    NSString *entry = _shown[index][@"id"];
    void (^run)(NSString *) = _run;
    void (^preview)(NSString *) = _preview;
    // Keep the draft visible through confirmation, then clear it even if saving failed.
    _preview = nil;
    [self close];
    run(entry);
    if (preview) preview(nil);
}
- (void)runSelected { [self runEntryAtIndex:_grid ? _grid.selectedIndex : _table.selectedRow]; }
- (void)runCard:(NSButton *)card {
    if (_grid && card.superview == _grid) [self runEntryAtIndex:card.tag];
}
- (void)selectThemeAtIndex:(NSInteger)index {
    _grid.selectedIndex = index;
    if (_preview) _preview(index >= 0 ? _shown[index][@"id"] : nil);
}
- (void)controlTextDidChange:(NSNotification *)notification {
    _shown = [CommandPalette filter:_entries query:_search.stringValue];
    if (_grid) {
        [_grid showEntries:_shown target:self action:@selector(runCard:)];
        [self selectThemeAtIndex:_shown.count ? 0 : -1];
        [_grid revealSelection];
    } else {
        [_table reloadData];
        if (_shown.count) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)selector {
    const NSInteger count = _shown.count;
    const BOOL left = selector == @selector(moveLeft:), right = selector == @selector(moveRight:);
    if (_grid && (left || right)) {
        const NSRange range = view.selectedRange;
        if (range.length || (left ? range.location > 0 : NSMaxRange(range) < view.string.length)) return NO;
        if (count) {
            const NSInteger index = _grid.selectedIndex, column = index % _grid.columns;
            if ((left && column > 0) || (right && column < _grid.columns - 1 && index + 1 < count)) {
                [self selectThemeAtIndex:index + (left ? -1 : 1)];
                [_grid revealSelection];
            }
        }
        return YES;
    }
    if (selector == @selector(moveDown:) || selector == @selector(moveUp:)) {
        if (!count) return YES;
        const BOOL down = selector == @selector(moveDown:);
        if (_grid) {
            const NSInteger index = _grid.selectedIndex, columns = _grid.columns;
            const NSInteger row = index / columns + (down ? 1 : -1);
            if (row >= 0 && row * columns < count) {
                [self selectThemeAtIndex:MIN(count - 1, row * columns + index % columns)];
                [_grid revealSelection];
            }
        } else {
            const NSInteger next = MAX(0, MIN(count - 1, _table.selectedRow + (down ? 1 : -1)));
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:next] byExtendingSelection:NO];
            [_table scrollRowToVisible:next];
        }
        return YES;
    }
    if (selector == @selector(insertNewline:)) { [self runSelected]; return YES; }
    if (selector == @selector(cancelOperation:)) { [self close]; return YES; }
    return NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _shown.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSDictionary *entry = _shown[row];
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *title = [NSTextField labelWithString:entry[@"title"]], *detail = [NSTextField labelWithString:entry[@"detail"]], *keys = [NSTextField labelWithString:entry[@"keys"]];
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    detail.font = [NSFont systemFontOfSize:11]; detail.textColor = NSColor.secondaryLabelColor; detail.lineBreakMode = NSLineBreakByTruncatingTail;
    keys.textColor = NSColor.secondaryLabelColor; keys.alignment = NSTextAlignmentRight;
    [keys setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *view in @[title, detail, keys]) { view.translatesAutoresizingMaskIntoConstraints = NO; [cell addSubview:view]; }
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
        [title.topAnchor constraintEqualToAnchor:cell.topAnchor constant:4],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:keys.leadingAnchor constant:-12],
        [detail.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [detail.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:1],
        [detail.trailingAnchor constraintLessThanOrEqualToAnchor:keys.leadingAnchor constant:-12],
        [keys.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8], [keys.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
    return cell;
}
@end
