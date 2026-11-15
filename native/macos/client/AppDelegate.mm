#import "AppDelegate.h"
#import "SidebarController.h"
#import "StripController.h"
#import "Workspace.h"
#import "SessionService.h"
#import "Commands.h"
#import "Common.h"
#include <unistd.h>

@implementation AppDelegate {
    NSWindow *_window;
    StripController *_strip;
    SidebarController *_sidebar;
    SessionService *_service;
    CommandPalette *_palette;
}
// The commands this client runs, by the ID both clients and config.conf use.
// The rest of Band's list (Overview, Appearance, renaming, search, apps,
// hosts, the settings windows) is not in the Mac client yet and is not offered.
static NSArray<NSString *> *implementedCommands() {
    return @[@"commands", @"terminal.new", @"workspace.new", @"terminal.previous", @"terminal.next", @"workspace.previous", @"workspace.next",
        @"terminal.recover", @"terminal.stop", @"workspace.stop", @"session.stop", @"copy", @"paste",
        @"terminal.width.cycle", @"terminal.width.full", @"terminal.width.third", @"terminal.width.half", @"terminal.width.two-thirds",
        @"terminal.font.increase", @"terminal.font.decrease", @"terminal.font.reset", @"agent.input.next", @"agent.input.previous"];
}
static BandChord chordFor(NSString *command) {
    const int index = band_command_index(command.UTF8String);
    return index < 0 ? BandChord{0, 0} : BandCurrentSettings.shortcuts[index];
}
// The menus carry Band's commands with the owner's keys from config.conf
// ([shortcuts], [macos.shortcuts], modifiers), so a key is handled where the
// Mac handles menu keys, before the terminal sees it.
- (NSMenuItem *)item:(NSString *)command in:(NSMenu *)menu {
    const int index = band_command_index(command.UTF8String);
    NSEventModifierFlags modifiers = 0;
    NSString *key = BandKeyEquivalent(chordFor(command), &modifiers);
    NSMenuItem *item = [menu addItemWithTitle:@(band_command_title(index)) action:@selector(runCommand:) keyEquivalent:key ?: @""];
    if (key) item.keyEquivalentModifierMask = modifiers;
    item.target = self; item.tag = index; item.toolTip = @(band_command_detail(index));
    return item;
}
- (void)buildMenus {
    NSMenu *bar = [NSMenu new];
    NSMenu *(^menu)(NSString *) = ^(NSString *title) {
        NSMenuItem *item = [NSMenuItem new];
        item.submenu = [[NSMenu alloc] initWithTitle:title];
        [bar addItem:item];
        return item.submenu;
    };
    NSMenu *app = menu(@"Band");
    [self item:@"commands" in:app];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Quit Band" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *file = menu(@"File");
    [self item:@"terminal.new" in:file]; [self item:@"workspace.new" in:file];
    [file addItem:NSMenuItem.separatorItem];
    // Closing is not one of Band's commands yet; Command+W unless the owner bound it.
    BOOL taken = NO;
    for (int i = 0; i < band_command_count(); ++i) taken = taken || (BandCurrentSettings.shortcuts[i].key == 'W' && BandCurrentSettings.shortcuts[i].mods == 8);
    [file addItemWithTitle:@"Close Pane…" action:@selector(closePane:) keyEquivalent:taken ? @"" : @"w"];
    [file addItemWithTitle:@"Close Workspace…" action:@selector(closeWorkspace:) keyEquivalent:@""];
    [file addItem:NSMenuItem.separatorItem];
    for (NSString *command in @[@"terminal.recover", @"terminal.stop", @"workspace.stop", @"session.stop"]) [self item:command in:file];
    NSMenu *edit = menu(@"Edit");
    [self item:@"copy" in:edit]; [self item:@"paste" in:edit];
    NSMenu *view = menu(@"View");
    for (NSString *command in @[@"terminal.width.cycle", @"terminal.width.full", @"terminal.width.third", @"terminal.width.half", @"terminal.width.two-thirds"]) [self item:command in:view];
    [view addItem:NSMenuItem.separatorItem];
    for (NSString *command in @[@"terminal.font.increase", @"terminal.font.decrease", @"terminal.font.reset"]) [self item:command in:view];
    NSMenu *go = menu(@"Go");
    for (NSString *command in @[@"terminal.previous", @"terminal.next", @"workspace.previous", @"workspace.next"]) [self item:command in:go];
    [go addItem:NSMenuItem.separatorItem];
    [self item:@"agent.input.next" in:go]; [self item:@"agent.input.previous" in:go];
    NSApp.mainMenu = bar;
}
- (void)runCommand:(NSMenuItem *)item { [self run:@(band_command_id(int(item.tag)))]; }
- (BOOL)available:(NSString *)command {
    PaneCard *card = _strip.focusedCard;
    const BOOL saved = self.state != nil;
    if ([command isEqualToString:@"workspace.new"] || [command isEqualToString:@"session.stop"]) return saved;
    if ([command isEqualToString:@"workspace.stop"]) return saved && _strip.current >= 0;
    if ([command isEqualToString:@"terminal.recover"]) return saved && [card.terminal.status isEqualToString:@"Stopped"];
    if ([command isEqualToString:@"terminal.stop"]) return saved && card.terminal.live;
    if ([command isEqualToString:@"copy"] || [command isEqualToString:@"paste"] || [command hasPrefix:@"terminal.width"]) return card != nil;
    return YES;
}
- (void)run:(NSString *)command {
    if (![self available:command]) return;
    PaneCard *card = _strip.focusedCard;
    Workspace *workspace = _strip.current >= 0 ? _strip.workspaces[_strip.current] : nil;
    if ([command isEqualToString:@"commands"]) [self openCommands];
    else if ([command isEqualToString:@"terminal.new"]) [self newPane:nil];
    else if ([command isEqualToString:@"workspace.new"]) [self newWorkspace:nil];
    else if ([command isEqualToString:@"terminal.previous"]) [_strip focusPane:_strip.focusedIndex - 1];
    else if ([command isEqualToString:@"terminal.next"]) [_strip focusPane:_strip.focusedIndex + 1];
    else if ([command isEqualToString:@"workspace.previous"] || [command isEqualToString:@"workspace.next"]) {
        const NSInteger next = _strip.current + ([command hasSuffix:@"next"] ? 1 : -1);
        if (next < 0 || next >= NSInteger(_strip.workspaces.count)) return;
        [_strip showWorkspace:next];
        // The pane that had the focus there, or the first.
        [_strip focusPane:MAX(0, _strip.focusedIndex)];
    }
    else if ([command isEqualToString:@"terminal.recover"]) [self startNewShell:card.pane];
    else if ([command isEqualToString:@"terminal.stop"])
        [self confirm:[NSString stringWithFormat:@"Stop %@?", card.pane.name] detail:@"Its shell and the programs running in it stop. The pane stays, and a new shell can be started in it." button:@"Stop Terminal"
            then:^{ [self perform:@"session.stop" fields:@{@"terminal_ids": @[card.pane.identity]} then:nil]; }];
    else if ([command isEqualToString:@"workspace.stop"])
        [self confirm:[NSString stringWithFormat:@"Stop the shells of %@?", workspace.name] detail:@"Its terminals stay in place; their shells and the programs running in them stop." button:@"Stop Workspace"
            then:^{ [self perform:@"session.stop" fields:@{@"terminal_ids": [workspace.panes valueForKey:@"identity"]} then:nil]; }];
    else if ([command isEqualToString:@"session.stop"])
        [self confirm:@"Stop all terminals?" detail:@"Every shell in every workspace stops, in all of Band's windows. The workspaces and panes stay for a restart." button:@"Stop All"
            then:^{ [self perform:@"session.stop" fields:@{@"terminal_ids": [self.allPanes.allObjects valueForKey:@"identity"]} then:nil]; }];
    else if ([command isEqualToString:@"copy"]) [card.terminal copyTo:NSPasteboard.generalPasteboard];
    else if ([command isEqualToString:@"paste"]) [card.terminal pasteFrom:NSPasteboard.generalPasteboard];
    else if ([command hasPrefix:@"terminal.width"]) {
        Pane *pane = card.pane;
        const double share = pane.width > 0 ? pane.width : BandCurrentSettings.terminal_width;
        if ([command hasSuffix:@"full"]) pane.full = !pane.full;
        else {
            pane.full = NO;
            // Cycle: half, two thirds, one third.
            if ([command hasSuffix:@"cycle"]) pane.width = share > 0.6 ? 1.0 / 3 : share > 0.4 ? 2.0 / 3 : 0.5;
            else pane.width = [command hasSuffix:@"two-thirds"] ? 2.0 / 3 : [command hasSuffix:@"third"] ? 1.0 / 3 : 0.5;
        }
        [_strip arrange];
        [_strip focusPane:_strip.focusedIndex];
    }
    else if ([command hasPrefix:@"terminal.font"]) {
        // The window's terminal text only; config.conf's size is where Reset returns.
        const int base = BandCurrentSettings.font_size;
        if ([command hasSuffix:@"reset"]) BandFontZoom = 0;
        else BandFontZoom = MAX(10, MIN(32, base + BandFontZoom + ([command hasSuffix:@"increase"] ? 1 : -1))) - base;
        for (PaneCard *each in _strip.allCards) [each.terminal fontChanged];
    }
    else if ([command hasPrefix:@"agent.input"]) {
        // The next pane, in the catalog's order from the focused one, whose agent's last report needs input.
        NSMutableArray<Pane *> *panes = [NSMutableArray new];
        for (Workspace *each in _strip.workspaces) [panes addObjectsFromArray:each.panes];
        const NSInteger count = panes.count, from = card ? [panes indexOfObjectIdenticalTo:card.pane] : 0, step = [command hasSuffix:@"next"] ? 1 : -1;
        for (NSInteger k = 1; k <= count; ++k) {
            Pane *pane = panes[((from + step * k) % count + count) % count];
            if (pane.needsInput) { [_strip showPane:pane]; return; }
        }
    }
}
- (void)openCommands {
    if (!_palette) _palette = [CommandPalette new];
    if (_palette.visible) { [_palette close]; return; }
    [_palette showOver:_window entries:self.paletteEntries run:^(NSString *command) { [self run:command]; }];
}
- (NSArray<NSDictionary *> *)paletteEntries {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray new];
    for (NSString *command in implementedCommands()) {
        const int index = band_command_index(command.UTF8String);
        if (index < 0 || [command isEqualToString:@"commands"] || ![self available:command]) continue;
        [entries addObject:@{@"id": command, @"title": @(band_command_title(index)), @"detail": @(band_command_detail(index)), @"keys": BandChordSymbols(chordFor(command))}];
    }
    return entries;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self buildMenus];

    NSArray<Workspace *> *workspaces = nil;
    if (self.serviceTest) {
        _service = [[SessionService alloc] initWithState:self.state];
        workspaces = @[];
    } else if (self.state) {
        NSString *error = nil;
        _service = [[SessionService alloc] initWithState:self.state];
        NSDictionary *catalog = [_service readCatalog:&error];
        workspaces = catalog ? BandWorkspacesFromCatalog(catalog, self.state, nil) : nil;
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
    __weak AppDelegate *weakSelf = self;
    _strip.changed = ^{ [sidebar reload]; };
    _strip.wantsNewShell = ^(Pane *pane) { [weakSelf startNewShell:pane]; };
    NSSplitViewController *split = [NSSplitViewController new];
    NSSplitViewItem *side = [NSSplitViewItem sidebarWithViewController:_sidebar];
    side.minimumThickness = 200; side.maximumThickness = 320;
    [split addSplitViewItem:side];
    [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:_strip]];

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1280, 800)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _window.contentViewController = split;
    _window.delegate = self;
    _window.subtitle = self.state ? @"Band" : @"Band · disposable shells";
    _window.toolbarStyle = NSWindowToolbarStyleUnified; _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"band"];
    toolbar.delegate = self; toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    _window.toolbar = toolbar;
    [_window setContentSize:NSMakeSize(1280, 800)];
    [_window center];
    // Test and snapshot runs stay behind the other windows and take no keys
    // from whoever is typing elsewhere.
    if (self.snapshot || self.selfTest || self.serviceTest) [_window orderBack:nil];
    else { [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    [_strip showWorkspace:0];
    [_strip focusPane:0];
    if (self.serviceTest) [self runServiceTest];
    else if (self.selfTest) [self runSelfTest];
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
    else if (self.serviceTest) printf("PASS: session service in the Mac client: initial workspaces, new pane, close pane, a stopped shell and a new one, Move Here from another attachment, new workspace, close workspace\n");
    else printf("PASS: settings (theme text, config.conf theme and font), attach, keys, UTF-8 output, double-click selection, copy, paste, text input, the runtime's facts (program, folder), shortcuts from config.conf and commands (focus, width, text size) in the Mac client\n");
    if (self.snapshot) [self writeSnapshot];
    [self applicationWillTerminate:[NSNotification notificationWithName:NSApplicationWillTerminateNotification object:nil]];
    if (self.serviceTest) [self endOwnService];
    exit(failure ? 1 : 0);
}
// The test's own state folder: every shell in it is stopped, then the
// service, and the folder goes. Nothing of the owner's is touched.
- (void)endOwnService {
    for (Pane *pane in self.allPanes) [self runtime:@[@"stop", pane.socket]];
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.state error:nil] ?: @[])
        if ([file.pathExtension isEqualToString:@"sock"]) [self runtime:@[@"stop", [self.state stringByAppendingPathComponent:file]]];
    if (self.ownService.running) { [self.ownService terminate]; [self.ownService waitUntilExit]; }
    [NSFileManager.defaultManager removeItemAtPath:self.state error:nil];
}
- (void)runtime:(NSArray<NSString *> *)arguments {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:BandRuntimePath]; task.arguments = arguments;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice; task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([task launchAndReturnError:nil]) [task waitUntilExit];
}
- (void)wait:(NSString *)what until:(BOOL (^)(void))ready then:(void (^)(void))next { [self wait:what tries:0 until:ready then:next]; }
- (void)wait:(NSString *)what tries:(int)tries until:(BOOL (^)(void))ready then:(void (^)(void))next {
    if (ready()) { next(); return; }
    if (tries > 200) { [self finishSelfTest:[@"timed out waiting for " stringByAppendingString:what]]; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self wait:what tries:tries + 1 until:ready then:next]; });
}
// Management against a session service of the test's own: what the service
// seeds, a new pane and closing it, a shell that stops and a new one in its
// place, moving a pane here from another attachment, and a workspace made
// and closed. Confirmations are the user's; the test calls past them.
- (PaneCard *)firstCard { return _strip.workspaces.firstObject.cards.firstObject; }
- (void)runServiceTest {
    __weak AppDelegate *weak = self;
    [self perform:@"initialize" fields:nil then:^{
        StripController *strip = self->_strip;
        if (!strip.workspaces.count || !strip.workspaces.firstObject.panes.count) { [weak finishSelfTest:@"a fresh state folder got no workspace with a terminal"]; return; }
        const NSUInteger panes = strip.workspaces.firstObject.panes.count, workspaces = strip.workspaces.count;
        [weak wait:@"the first seeded terminal to attach" until:^BOOL { return weak.firstCard.terminal.live; } then:^{
            [weak newPane:nil];
            [weak wait:@"a new pane, attached and focused" until:^BOOL {
                Workspace *first = strip.workspaces.firstObject;
                return first.panes.count == panes + 1 && first.cards.lastObject.terminal.live && strip.focusedCard == first.cards.lastObject;
            } then:^{
                [weak closeSavedPane:strip.workspaces.firstObject.panes.lastObject];
                [weak wait:@"the pane to close" until:^BOOL { return strip.workspaces.firstObject.panes.count == panes && strip.workspaces.firstObject.cards.count == panes; } then:^{
                    Pane *pane = weak.firstCard.pane;
                    [weak runtime:@[@"stop", pane.socket]];
                    [weak wait:@"the stopped shell to show as stopped" until:^BOOL { return [weak.firstCard.terminal.status isEqualToString:@"Stopped"]; } then:^{
                        [weak startNewShell:pane];
                        [weak wait:@"a new shell in the stopped pane" until:^BOOL { return weak.firstCard.terminal.live; } then:^{
                            // Another attachment takes the terminal, as a second window would; Move Here brings it back.
                            TerminalView *other = [[TerminalView alloc] initWithSocket:pane.socket];
                            [weak wait:@"a second attachment to be refused" until:^BOOL { return [other.status isEqualToString:@"Open in another window"]; } then:^{
                                [other attach:YES];
                                [weak wait:@"the pane to leave for the other attachment" until:^BOOL { return other.live && [weak.firstCard.terminal.status isEqualToString:@"Open in another window"]; } then:^{
                                    [weak.firstCard.terminal attach:YES];
                                    [weak wait:@"Move Here to bring the pane back" until:^BOOL { return weak.firstCard.terminal.live && [other.status isEqualToString:@"Open in another window"]; } then:^{
                                        [other stop];
                                        [weak createWorkspace:@"Trial" folder:weak.state];
                                        [weak wait:@"a new workspace, shown" until:^BOOL { return strip.workspaces.count == workspaces + 1 && strip.current >= 0 && [strip.workspaces[strip.current].name isEqualToString:@"Trial"] && strip.focusedCard.terminal.live; } then:^{
                                            [weak perform:@"workspace.close" fields:@{@"identity": strip.workspaces[strip.current].identity} then:nil];
                                            [weak wait:@"the workspace to close" until:^BOOL { return strip.workspaces.count == workspaces && strip.current >= 0; } then:^{ [weak finishSelfTest:nil]; }];
                                        }];
                                    }];
                                }];
                            }];
                        }];
                    }];
                }];
            }];
        }];
    }];
}
// Band's commands by ID, as a key or Commands would run them: moving the
// focus, a pane's width, and the terminal text size.
- (void)commandsTest {
    __weak AppDelegate *weak = self;
    StripController *strip = _strip;
    PaneCard *card = strip.workspaces.firstObject.cards.firstObject;
    [self run:@"terminal.next"];
    if (strip.focusedIndex != 1) { [self finishSelfTest:@"Next terminal did not move the focus"]; return; }
    [self run:@"terminal.previous"];
    if (strip.focusedIndex != 0) { [self finishSelfTest:@"Previous terminal did not move the focus back"]; return; }
    const CGFloat half = card.frame.size.width;
    [self run:@"terminal.width.cycle"];
    const CGFloat wide = card.frame.size.width;
    [self run:@"terminal.width.full"];
    const CGFloat full = card.frame.size.width;
    [self run:@"terminal.width.half"];
    if (!(wide > half * 1.2 && full > wide * 1.2 && fabs(card.frame.size.width - half) < 1)) { [self finishSelfTest:[NSString stringWithFormat:@"the width commands gave %.0f, %.0f, %.0f, %.0f", half, wide, full, card.frame.size.width]]; return; }
    TerminalView *terminal = card.terminal;
    const int columns = terminal.columns;
    for (int i = 0; i < 4; ++i) [self run:@"terminal.font.increase"];
    [self wait:@"fewer columns with larger text" until:^BOOL { return terminal.columns < columns; } then:^{
        [weak run:@"terminal.font.reset"];
        [weak wait:@"the columns back after Reset" until:^BOOL { return terminal.columns == columns; } then:^{ [weak finishSelfTest:nil]; }];
    }];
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
    // Shortcuts: Band's defaults, then config.conf's modifiers and an explicit binding.
    const int create = band_command_index("terminal.new"), search = band_command_index("terminal.search"), previous = band_command_index("terminal.previous");
    if (create < 0 || search < 0 || previous < 0 || strcmp(band_command_title(create), "New terminal")) return @"the shared command list changed";
    if (defaults.shortcuts[create].key != 'T' || defaults.shortcuts[create].mods != 12) return @"Band's default key for New terminal changed";
    [@"band-config-v1\n[macos.shortcuts]\nmodifiers = Command\nterminal.search = Command+Shift+F\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    const bool keys = band_settings_load(path.fileSystemRepresentation, &settings, error, sizeof(error));
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    if (!keys) return [NSString stringWithFormat:@"a config.conf with shortcuts did not load: %s", error];
    if (settings.shortcuts[create].mods != 8 || settings.shortcuts[search].key != 'F' || settings.shortcuts[search].mods != 10) return @"config.conf's shortcuts did not arrive";
    NSEventModifierFlags modifiers = 0;
    if (![BandKeyEquivalent(settings.shortcuts[create], &modifiers) isEqualToString:@"t"] || modifiers != NSEventModifierFlagCommand) return @"a chord became the wrong menu key";
    if (![BandChordSymbols(defaults.shortcuts[previous]) isEqualToString:@"\u2325\u2318\u2190"]) return @"a chord is written with the wrong symbols";
    NSArray<NSString *> *found = [[CommandPalette filter:self.paletteEntries query:@"width third"] valueForKey:@"id"];
    if (![found isEqualToArray:@[@"terminal.width.cycle", @"terminal.width.third", @"terminal.width.two-thirds"]]) return [NSString stringWithFormat:@"Commands found %@ for \"width third\"", [found componentsJoinedByString:@", "]];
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
                        [weak commandsTest];
                    }];
                }];
            }];
        }];
    }];
}
// Management goes through the session service, which answers a change with
// the new catalog; the window then shows what the service says. Disposable
// shells have no catalog and are handled in the window alone.
- (void)apply:(NSDictionary *)catalog { _strip.workspaces = BandWorkspacesFromCatalog(catalog, self.state, _strip.workspaces); }
- (void)report:(NSString *)error {
    if (self.serviceTest) { [self finishSelfTest:error]; return; }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Band could not do that"; alert.informativeText = error;
    [alert beginSheetModalForWindow:_window completionHandler:nil];
}
- (void)perform:(NSString *)method fields:(NSDictionary *)fields then:(void (^)(void))then {
    [_service perform:method fields:fields completion:^(NSDictionary *catalog, NSString *error) {
        if (!catalog) { [self report:error]; return; }
        [self apply:catalog];
        if (then) then();
    }];
}
- (void)confirm:(NSString *)question detail:(NSString *)detail button:(NSString *)button then:(void (^)(void))then {
    NSAlert *alert = [NSAlert new];
    alert.messageText = question; alert.informativeText = detail;
    [alert addButtonWithTitle:button]; [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) { if (response == NSAlertFirstButtonReturn) then(); }];
}
- (NSSet<Pane *> *)allPanes {
    NSMutableSet<Pane *> *panes = [NSMutableSet new];
    for (Workspace *workspace in _strip.workspaces) [panes addObjectsFromArray:workspace.panes];
    return panes;
}
- (void)newPane:(id)sender {
    if (!self.state) { [_strip addPane]; return; }
    if (_strip.current < 0) return;
    NSSet<Pane *> *before = self.allPanes;
    [self perform:@"terminal.create" fields:@{@"identity": _strip.workspaces[_strip.current].identity, @"title": @"Shell"} then:^{
        for (Pane *pane in self.allPanes) if (![before containsObject:pane]) [self->_strip showPane:pane];
    }];
}
- (void)closeSavedPane:(Pane *)pane { [self perform:@"terminal.close" fields:@{@"identity": pane.identity} then:nil]; }
- (void)closePane:(id)sender {
    PaneCard *card = _strip.focusedCard;
    if (!card) return;
    if (!self.state) { [_strip removeFocusedPane]; return; }
    // A stopped pane has nothing left to lose.
    if ([card.terminal.status isEqualToString:@"Stopped"]) { [self closeSavedPane:card.pane]; return; }
    [self confirm:[NSString stringWithFormat:@"Close %@?", card.pane.name] detail:@"Its shell and the programs running in it stop." button:@"Close Pane" then:^{ [self closeSavedPane:card.pane]; }];
}
- (void)newWorkspace:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES; panel.canChooseFiles = NO; panel.canCreateDirectories = YES;
    panel.message = @"The folder a new workspace's shells start in"; panel.prompt = @"New Workspace";
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK && panel.URL) [self createWorkspace:panel.URL.lastPathComponent folder:panel.URL.path];
    }];
}
- (void)createWorkspace:(NSString *)name folder:(NSString *)folder {
    NSSet<Workspace *> *before = [NSSet setWithArray:_strip.workspaces];
    [self perform:@"workspace.create_at" fields:@{@"title": name, @"project_directory": folder} then:^{
        for (NSUInteger i = 0; i < self->_strip.workspaces.count; ++i) if (![before containsObject:self->_strip.workspaces[i]]) { [self->_strip showWorkspace:i]; [self->_strip focusPane:0]; }
    }];
}
- (void)closeWorkspace:(id)sender {
    if (_strip.current < 0) return;
    Workspace *workspace = _strip.workspaces[_strip.current];
    [self confirm:[NSString stringWithFormat:@"Close the workspace %@?", workspace.name]
        detail:[NSString stringWithFormat:@"Its %lu terminals close; their shells and the programs running in them stop.", (unsigned long)workspace.panes.count]
        button:@"Close Workspace" then:^{ [self perform:@"workspace.close" fields:@{@"identity": workspace.identity} then:nil]; }];
}
// A stopped pane keeps its place and name; the new shell is a new process in the workspace's folder.
- (void)startNewShell:(Pane *)pane {
    [self perform:@"terminal.recover" fields:@{@"identity": pane.identity} then:^{
        [pane watch];
        [[self->_strip cardForPane:pane].terminal attach:NO];
    }];
}
// Another window may have changed the catalog meanwhile; the service has no
// subscription, so the window asks when it comes to the front.
- (void)windowDidBecomeKey:(NSNotification *)notification {
    if (!self.state || self.serviceTest) return;
    SessionService *service = _service;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        NSDictionary *catalog = [service readCatalog:&error];
        if (catalog) dispatch_async(dispatch_get_main_queue(), ^{ [self apply:catalog]; });
    });
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(runCommand:)) return [self available:@(band_command_id(int(item.tag)))];
    if (item.action == @selector(newWorkspace:) || item.action == @selector(closeWorkspace:)) return self.state != nil;
    if (item.action == @selector(closePane:)) return _strip.focusedCard != nil;
    return YES;
}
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
