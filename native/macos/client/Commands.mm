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

@interface PalettePanel : NSPanel
@end
@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface CommandPalette () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate>
@end

@implementation CommandPalette {
    PalettePanel *_panel;
    NSSearchField *_search;
    NSTableView *_table;
    NSArray<NSDictionary *> *_entries, *_shown;
    void (^_run)(NSString *);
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
    [self close];
    _entries = entries; _shown = entries; _run = run; _parent = window;
    const CGFloat width = MIN(560, window.frame.size.width - 80), height = 340;
    _panel = [[PalettePanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    _panel.titleVisibility = NSWindowTitleHidden; _panel.titlebarAppearsTransparent = YES; _panel.movable = NO;
    _panel.delegate = self; _panel.appearance = window.appearance;
    NSVisualEffectView *background = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    background.material = NSVisualEffectMaterialMenu; background.state = NSVisualEffectStateActive;
    _panel.contentView = background;
    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, height - 40, width - 24, 28)];
    _search.placeholderString = placeholder; _search.delegate = self; _search.focusRingType = NSFocusRingTypeNone;
    _search.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _table = [NSTableView new];
    _table.headerView = nil; _table.style = NSTableViewStyleInset; _table.rowHeight = 40; _table.backgroundColor = NSColor.clearColor;
    _table.allowsEmptySelection = NO; _table.dataSource = self; _table.delegate = self;
    _table.target = self; _table.doubleAction = @selector(runSelected);
    [_table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"command"]];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, height - 48)];
    scroll.documentView = _table; scroll.drawsBackground = NO; scroll.hasVerticalScroller = YES; scroll.autohidesScrollers = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [background addSubview:scroll]; [background addSubview:_search];
    const NSRect frame = window.frame;
    [_panel setFrameOrigin:NSMakePoint(NSMidX(frame) - width / 2, NSMaxY(frame) - height - 96)];
    [window addChildWindow:_panel ordered:NSWindowAbove];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_search];
    [_table reloadData];
    if (_shown.count) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}
- (void)close {
    if (!_panel) return;
    PalettePanel *panel = _panel;
    _panel = nil;
    _run = nil;
    [_parent removeChildWindow:panel];
    [panel orderOut:nil];
    [_parent makeKeyWindow];
}
- (void)windowDidResignKey:(NSNotification *)notification { if (notification.object == _panel) [self close]; }
- (void)runSelected {
    const NSInteger row = _table.selectedRow;
    if (row < 0 || row >= NSInteger(_shown.count)) return;
    NSString *entry = _shown[row][@"id"];
    void (^run)(NSString *) = _run;
    [self close];
    run(entry);
}
- (void)controlTextDidChange:(NSNotification *)notification {
    _shown = [CommandPalette filter:_entries query:_search.stringValue];
    [_table reloadData];
    if (_shown.count) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)selector {
    const NSInteger row = _table.selectedRow, count = _shown.count;
    if (selector == @selector(moveDown:) || selector == @selector(moveUp:)) {
        if (!count) return YES;
        const NSInteger next = MAX(0, MIN(count - 1, row + (selector == @selector(moveDown:) ? 1 : -1)));
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:next] byExtendingSelection:NO];
        [_table scrollRowToVisible:next];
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
    for (NSTextField *field in @[title, detail, keys]) { field.translatesAutoresizingMaskIntoConstraints = NO; [cell addSubview:field]; }
    [keys setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6], [title.topAnchor constraintEqualToAnchor:cell.topAnchor constant:4],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:keys.leadingAnchor constant:-12],
        [detail.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [detail.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:1],
        [detail.trailingAnchor constraintLessThanOrEqualToAnchor:keys.leadingAnchor constant:-12],
        [keys.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8], [keys.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
    return cell;
}
@end
