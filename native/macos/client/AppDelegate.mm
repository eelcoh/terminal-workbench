#import "AppDelegate.h"
#import "SidebarController.h"
#import "StripController.h"
#import "Workspace.h"
#import "Common.h"
#include <unistd.h>

@implementation AppDelegate {
    NSWindow *_window;
    StripController *_strip;
    SidebarController *_sidebar;
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSMenu *bar = [NSMenu new], *app = [NSMenu new], *file = [[NSMenu alloc] initWithTitle:@"File"];
    [app addItemWithTitle:@"Quit Band" action:@selector(terminate:) keyEquivalent:@"q"];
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
        workspaces = BandSavedWorkspaces(self.state, &error);
        if (!workspaces.count) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"No saved workspaces to show"; alert.informativeText = error ?: @"The catalog is empty.";
            [alert runModal]; [NSApp terminate:nil]; return;
        }
    } else {
        Workspace *workspace = [Workspace new];
        workspace.name = @"Tools";
        workspace.theme = BandCurrentSettings.theme;
        workspace.panes = [@[[Pane new], [Pane new], [Pane new]] mutableCopy];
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
    _window.subtitle = self.state ? @"Band" : @"Band · disposable shells";
    _window.toolbarStyle = NSWindowToolbarStyleUnified; _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"band"];
    toolbar.delegate = self; toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    _window.toolbar = toolbar;
    [_window setContentSize:NSMakeSize(1280, 800)];
    [_window center];
    // Test and snapshot runs stay behind the other windows and take no keys
    // from whoever is typing elsewhere.
    if (self.snapshot || self.selfTest) [_window orderBack:nil];
    else { [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    [_strip showWorkspace:0];
    [_strip focusPane:0];
    if (self.selfTest) [self runSelfTest];
    else if (self.snapshot) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self writeSnapshot]; [NSApp terminate:nil]; });
}

// The self-test: keys, a double-click selection, copy and paste through a
// pasteboard of its own (not the user's clipboard) and composed text, on a
// disposable /bin/sh. It never runs against saved workspaces.
- (TerminalView *)testTerminal { return _strip.workspaces.firstObject.cards.firstObject.terminal; }
- (Pane *)testPane { return _strip.workspaces.firstObject.panes.firstObject; }
- (NSInteger)rowMatching:(BOOL (^)(NSString *row))match {
    NSArray<NSString *> *rows = self.testTerminal.screenRows;
    for (NSUInteger i = 0; i < rows.count; ++i) if (match(rows[i])) return i;
    return -1;
}
- (void)finishSelfTest:(NSString *)failure {
    if (failure) fprintf(stderr, "FAIL: %s\nscreen:\n%s\n", failure.UTF8String, [self.testTerminal.screenRows componentsJoinedByString:@"\n"].UTF8String);
    else printf("PASS: settings (theme text, config.conf theme and font), attach, keys, UTF-8 output, double-click selection, copy, paste, text input and the runtime's facts (program, folder) in the Mac client\n");
    if (self.snapshot) [self writeSnapshot];
    [self applicationWillTerminate:[NSNotification notificationWithName:NSApplicationWillTerminateNotification object:nil]];
    exit(failure ? 1 : 0);
}
- (void)wait:(NSString *)what until:(BOOL (^)(void))ready then:(void (^)(void))next { [self wait:what tries:0 until:ready then:next]; }
- (void)wait:(NSString *)what tries:(int)tries until:(BOOL (^)(void))ready then:(void (^)(void))next {
    if (ready()) { next(); return; }
    if (tries > 200) { [self finishSelfTest:[@"timed out waiting for " stringByAppendingString:what]]; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self wait:what tries:tries + 1 until:ready then:next]; });
}
// The shared settings code through the bridge: a Ghostty-format theme, and a
// config.conf with a font and a bundled theme by name.
- (NSString *)settingsFailure {
    BandTheme theme;
    if (!band_theme_parse("background = #102030\nforeground = #f0e0d0\npalette = 1=#aa0000\n", &theme)) return @"a theme text did not parse";
    if (theme.background.r != 0x10 || theme.background.b != 0x30 || theme.foreground.r != 0xf0 || theme.palette[1].r != 0xaa || theme.light) return @"a parsed theme has the wrong colors";
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-mac-%d.conf", getpid()]];
    [@"band-config-v1\n[appearance]\nterminal-theme = Dracula\n[font]\nfamily = Fira Code\nsize = 15\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    BandSettings settings; char error[256] = "";
    const bool loaded = band_settings_load(path.fileSystemRepresentation, &settings, error, sizeof(error));
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    if (!loaded) return [NSString stringWithFormat:@"a config.conf did not load: %s", error];
    if (settings.font_size != 15 || strcmp(settings.font_family, "Fira Code")) return @"config.conf's font did not arrive";
    if (settings.theme.background.r != 0x28 || settings.theme.background.g != 0x2a || settings.theme.background.b != 0x36) return @"config.conf's terminal theme did not arrive";
    BandSettings defaults; band_settings_defaults(&defaults);
    if (defaults.font_size != 16 || strcmp(defaults.font_family, "JetBrains Mono")) return @"Band's default font changed";
    return nil;
}
- (void)runSelfTest {
    __weak AppDelegate *weak = self;
    if (NSString *failure = [self settingsFailure]) { [self finishSelfTest:failure]; return; }
    [self wait:@"the shell's prompt" until:^BOOL { return weak.testTerminal.live && [weak rowMatching:^BOOL(NSString *row) { return [row hasSuffix:@"$"]; }] >= 0; } then:^{
        // /bin/sh has no UTF-8 locale for its own line editing, so the accented
        // text is checked in a program's output and the composed text is ASCII.
        [weak typeSample:@"echo alpha-beta; printf 'caf\\303\\251\\n'\r"];
        [weak wait:@"the command's output" until:^BOOL { return [weak rowMatching:^BOOL(NSString *row) { return [row isEqualToString:@"caf\u00e9"]; }] >= 0; } then:^{
            TerminalView *terminal = weak.testTerminal;
            const NSInteger row = [weak rowMatching:^BOOL(NSString *line) { return [line isEqualToString:@"alpha-beta"]; }];
            NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
            [terminal doubleClickColumn:2 row:int(row)];
            [terminal copyTo:board];
            NSString *copied = [board stringForType:NSPasteboardTypeString];
            if (![copied isEqualToString:@"alpha-beta"]) { [board releaseGlobally]; [weak finishSelfTest:[NSString stringWithFormat:@"a double click copied \"%@\", not the word", copied]]; return; }
            [terminal pasteFrom:board];
            [board releaseGlobally];
            [terminal insertText:@" composed" replacementRange:NSMakeRange(NSNotFound, 0)];
            [weak wait:@"the pasted and composed text" until:^BOOL { return [weak rowMatching:^BOOL(NSString *line) { return [line hasSuffix:@"$ alpha-beta composed"]; }] >= 0; } then:^{
                // The runtime's facts: the shell and its folder, then the folder after a cd.
                Pane *pane = weak.testPane;
                [weak wait:@"the runtime's facts (the program and its folder)" until:^BOOL { return [pane.name isEqualToString:@"sh"] && [pane.place isEqualToString:@"~"]; } then:^{
                    [weak typeSample:@"\x15" @"cd /usr/share\r"];
                    [weak wait:@"the folder after cd" until:^BOOL { return [pane.place isEqualToString:@"/usr/share"] && [pane.shortPlace isEqualToString:@"/usr/share"]; } then:^{
                        [terminal doubleClickColumn:2 row:int(row)];
                        [weak finishSelfTest:nil];
                    }];
                }];
            }];
        }];
    }];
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
// Keys as the keyboard would send them; a control character is Control with its letter.
- (void)typeSample:(NSString *)text {
    TerminalView *terminal = self.testTerminal;
    for (NSUInteger i = 0; i < text.length; ++i) {
        NSString *character = [text substringWithRange:NSMakeRange(i, 1)];
        const unichar c = [character characterAtIndex:0];
        const BOOL control = c < 0x20 && c != '\r';
        NSString *plain = control ? [NSString stringWithFormat:@"%c", 'a' + c - 1] : character;
        [terminal keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:control ? NSEventModifierFlagControl : 0 timestamp:0 windowNumber:_window.windowNumber context:nil
            characters:character charactersIgnoringModifiers:plain isARepeat:NO keyCode:c == '\r' ? 36 : c == ' ' ? 49 : 0xFFFF]];
    }
}
- (void)writeSnapshot {
    NSView *view = _window.contentView;
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:self.snapshot atomically:YES];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
// Quitting detaches every terminal; only disposable runtimes are stopped.
- (void)applicationWillTerminate:(NSNotification *)notification {
    for (PaneCard *card in _strip.allCards) [card.terminal stop];
    if (!self.state) [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-mac-%d", getpid()]] error:nil];
}
@end
