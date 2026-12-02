#import "AppDelegate.h"
#import "SidebarController.h"
#import "StripController.h"
#import "Workspace.h"
#import "SessionService.h"
#import "SSHSession.h"
#import "SSHWorkspaceStore.h"
#import "ViewState.h"
#import "HostPanes.h"
#import "Applications.h"
#import "Commands.h"
#import "Common.h"
#include <unistd.h>

// One scoped attachment in the local window. Its catalog, socket IDs and
// in-flight requests belong to this connection alone.
@interface SSHWorkspaceConnection : NSObject
@property SSHSession *ssh;
@property NSString *identity;
@property Workspace *workspace;
@property NSDictionary *catalog;
@property NSString *error;
@property BOOL connected, choosing, mutating;
@property NSTimeInterval lastMutation;
@property NSMutableSet<NSString *> *takeover;
@property NSMutableSet<NSString *> *forwarded;
@end
@implementation SSHWorkspaceConnection
@end

@implementation AppDelegate {
    NSWindow *_window;
    StripController *_strip;
    SidebarController *_sidebar;
    SessionService *_service;
    CommandPalette *_palette;
    BOOL _showingOverview;
    NSToolbarItem *_newToolbarItem;
    NSMenu *_recentSSHMenu;
    NSMenu *_sessionsMenu;
    BOOL _rememberedSSH;
    TerminalView *_findTerminal;
    NSSearchField *_findField;
    NSTextField *_findStatus;
    NSButton *_findPrevious, *_findNext;
    BOOL _catalogAvailable;
    BOOL _mutationInFlight;
    BOOL _localWatchPending, _loadingCatalog, _closing;
    BOOL _localWatchEstablished, _localRetryPending;
    NSTimeInterval _lastMutation;
    NSDictionary *_lastCatalog;
    NSMutableSet<NSString *> *_forwardedTerminals;
    NSMutableSet<NSString *> *_takeoverPending;
    NSDictionary *_hostCatalog;
    NSString *_workspaceScope;
    NSString *_rememberedWorkspaceName;
    BOOL _choosingWorkspace;
    NSArray<Workspace *> *_primaryWorkspaces;
    NSMutableArray<SSHWorkspaceConnection *> *_sshWorkspaces;
    NSString *_primarySubtitle;
    BOOL _restoredSSHWorkspaces;
    BOOL _testingSSHWorkspace;
    BOOL _testingSSHRestore;
    BOOL _testingViewRestore;
    BOOL _testingHostPane;
    NSString *_viewStateDirectory;
    NSDictionary *_lastViewState;
    NSMutableDictionary *_paneWidths;
    NSString *_pendingWorkspaceKey, *_pendingPaneID;
    BOOL _rebuildingWorkspaces, _viewStateDirty;
}
// The commands this client runs, by the ID both clients and config.conf use.
// The rest of Band's list (the settings windows)
// is not in the Mac client yet and is not offered.
static NSArray<NSString *> *implementedCommands() {
    return @[@"commands", @"overview", @"appearance", @"terminal.new", @"terminal.rename", @"workspace.new", @"workspace.rename", @"workspace.folder",
        @"terminal.previous", @"terminal.next", @"workspace.previous", @"workspace.next",
        @"terminal.recover", @"terminal.stop", @"workspace.stop", @"session.stop", @"copy", @"paste", @"terminal.search",
        @"terminal.width.cycle", @"terminal.width.full", @"terminal.width.third", @"terminal.width.half", @"terminal.width.two-thirds",
        @"terminal.font.increase", @"terminal.font.decrease", @"terminal.font.reset", @"agent.input.next", @"agent.input.previous", @"host.new", @"apps"];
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
    [file addItemWithTitle:@"Open Local Session…" action:@selector(openLocalSession:) keyEquivalent:@""];
    [file addItemWithTitle:@"Open SSH Session…" action:@selector(openSSHSession:) keyEquivalent:@""];
    [file addItemWithTitle:@"Open SSH Workspace…" action:@selector(openSSHWorkspace:) keyEquivalent:@""];
    [file addItemWithTitle:@"Take Over Workspace" action:@selector(takeOverSSHWorkspace:) keyEquivalent:@""];
    [file addItemWithTitle:@"Detach SSH Workspace" action:@selector(detachSSHWorkspace:) keyEquivalent:@""];
    NSMenuItem *recent = [file addItemWithTitle:@"Recent SSH Sessions" action:NULL keyEquivalent:@""];
    _recentSSHMenu = [[NSMenu alloc] initWithTitle:recent.title];
    _recentSSHMenu.delegate = self;
    recent.submenu = _recentSSHMenu;
    [file addItem:NSMenuItem.separatorItem];
    [self item:@"terminal.new" in:file]; [self item:@"workspace.new" in:file];
    [self item:@"host.new" in:file];
    [self item:@"apps" in:file];
    [file addItem:NSMenuItem.separatorItem];
    // Closing is not one of Band's commands yet; Command+W unless the owner bound it.
    BOOL taken = NO;
    for (int i = 0; i < band_command_count(); ++i) taken = taken || (BandCurrentSettings.shortcuts[i].key == 'W' && BandCurrentSettings.shortcuts[i].mods == 8);
    [file addItemWithTitle:@"Close Pane…" action:@selector(closePane:) keyEquivalent:taken ? @"" : @"w"];
    [file addItemWithTitle:@"Close Workspace…" action:@selector(closeWorkspace:) keyEquivalent:@""];
    [file addItemWithTitle:@"Move Pane…" action:@selector(movePane:) keyEquivalent:@""];
    [file addItemWithTitle:@"Reconnect Session" action:@selector(reconnectSession:) keyEquivalent:@""];
    [file addItem:NSMenuItem.separatorItem];
    for (NSString *command in @[@"terminal.recover", @"terminal.stop", @"workspace.stop", @"session.stop"]) [self item:command in:file];
    NSMenu *edit = menu(@"Edit");
    [self item:@"copy" in:edit]; [self item:@"paste" in:edit];
    [self item:@"terminal.search" in:edit];
    [self item:@"terminal.rename" in:edit]; [self item:@"workspace.rename" in:edit];
    [self item:@"workspace.folder" in:edit];
    NSMenu *view = menu(@"View");
    [self item:@"appearance" in:view];
    [view addItem:NSMenuItem.separatorItem];
    for (NSString *command in @[@"terminal.width.cycle", @"terminal.width.full", @"terminal.width.third", @"terminal.width.half", @"terminal.width.two-thirds"]) [self item:command in:view];
    [view addItem:NSMenuItem.separatorItem];
    for (NSString *command in @[@"terminal.font.increase", @"terminal.font.decrease", @"terminal.font.reset"]) [self item:command in:view];
    NSMenu *go = menu(@"Go");
    [self item:@"overview" in:go];
    for (NSString *command in @[@"terminal.previous", @"terminal.next", @"workspace.previous", @"workspace.next"]) [self item:command in:go];
    [go addItem:NSMenuItem.separatorItem];
    [self item:@"agent.input.next" in:go]; [self item:@"agent.input.previous" in:go];
    NSApp.mainMenu = bar;
}
- (void)runCommand:(NSMenuItem *)item { [self run:@(band_command_id(int(item.tag)))]; }
- (BOOL)available:(NSString *)command {
    PaneCard *card = _strip.focusedCard;
    if ([command isEqualToString:@"overview"]) return _strip.workspaces.count > 0;
    if ([command isEqualToString:@"appearance"]) return _viewStateDirectory && self.currentWorkspace.identity.length;
    if ([command isEqualToString:@"terminal.search"]) return card.terminal.live && !_findTerminal;
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:self.currentWorkspace];
    const BOOL saved = self.state && (connection ? connection.connected : _catalogAvailable);
    if ([command isEqualToString:@"terminal.new"]) return _strip.current >= 0 && (!self.state || saved);
    if ([command isEqualToString:@"host.new"] || [command isEqualToString:@"apps"]) return saved && _strip.current >= 0;
    if ([command isEqualToString:@"terminal.rename"]) return saved && card;
    if ([command isEqualToString:@"workspace.rename"] || [command isEqualToString:@"workspace.folder"]) return saved && _strip.current >= 0;
    if ([command isEqualToString:@"workspace.new"]) return _catalogAvailable && !self.chooseRemoteWorkspace;
    if ([command isEqualToString:@"session.stop"]) return saved && !self.chooseRemoteWorkspace && !connection;
    if ([command isEqualToString:@"workspace.stop"]) return saved && _strip.current >= 0;
    if ([command isEqualToString:@"terminal.recover"]) return saved && [card.terminal.status isEqualToString:@"Stopped"];
    if ([command isEqualToString:@"terminal.stop"]) return saved && card.terminal.live;
    if ([command isEqualToString:@"copy"] || [command isEqualToString:@"paste"] || [command hasPrefix:@"terminal.width"]) return card != nil;
    return YES;
}
- (void)run:(NSString *)command {
    if (![self available:command]) return;
    PaneCard *card = _strip.focusedCard;
    Workspace *workspace = self.currentWorkspace;
    if ([command isEqualToString:@"commands"]) [self openCommands];
    else if ([command isEqualToString:@"overview"]) [self openOverview];
    else if ([command isEqualToString:@"appearance"]) [self openWorkspaceAppearance];
    else if ([command isEqualToString:@"terminal.new"]) [self newPane:nil];
    else if ([command isEqualToString:@"host.new"]) [self newHostPane];
    else if ([command isEqualToString:@"apps"]) [self openApplications];
    else if ([command isEqualToString:@"workspace.new"]) [self newWorkspace:nil];
    else if ([command isEqualToString:@"terminal.rename"]) [self rename:@"terminal.rename" identity:card.pane.identity title:card.pane.savedName inWorkspace:workspace];
    else if ([command isEqualToString:@"terminal.search"]) [self findInTerminal:card.terminal];
    else if ([command isEqualToString:@"workspace.rename"]) [self rename:@"workspace.rename" identity:workspace.identity title:workspace.name inWorkspace:workspace];
    else if ([command isEqualToString:@"workspace.folder"]) [self changeFolderForWorkspace:workspace];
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
            then:^{ [self perform:@"session.stop" fields:@{@"terminal_ids": @[card.pane.identity]} inWorkspace:workspace then:nil]; }];
    else if ([command isEqualToString:@"workspace.stop"])
        [self confirm:[NSString stringWithFormat:@"Stop the shells of %@?", workspace.name] detail:@"Its terminals stay in place; their shells and the programs running in them stop." button:@"Stop Workspace"
            then:^{ [self perform:@"session.stop" fields:@{@"terminal_ids": [workspace.panes valueForKey:@"identity"]} inWorkspace:workspace then:nil]; }];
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
        NSString *key = [self viewKeyForID:pane.identity workspace:workspace];
        if (key) _paneWidths[key] = @[@(pane.width), @(pane.full)];
        [self scheduleViewStateSave];
        [_strip arrange];
        [_strip focusPane:_strip.focusedIndex];
    }
    else if ([command hasPrefix:@"terminal.font"]) {
        // The window's terminal text only; config.conf's size is where Reset returns.
        const int base = BandCurrentSettings.font_size;
        if ([command hasSuffix:@"reset"]) BandFontZoom = 0;
        else BandFontZoom = MAX(10, MIN(32, base + BandFontZoom + ([command hasSuffix:@"increase"] ? 1 : -1))) - base;
        for (PaneCard *each in _strip.allCards) [each.terminal fontChanged];
        [self scheduleViewStateSave];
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
    if (_palette.visible && !_showingOverview) { [_palette close]; return; }
    _showingOverview = NO;
    [_palette showOver:_window placeholder:@"Commands" entries:self.paletteEntries run:^(NSString *command) { [self run:command]; }];
}
static NSString *overviewWorkspaceID(Workspace *workspace) {
    return [NSString stringWithFormat:@"workspace:%@/%@", workspace.sessionState ?: @"", workspace.identity ?: @"disposable"];
}
static NSString *overviewPaneID(Pane *pane) {
    return [@"pane:" stringByAppendingString:pane.socket ?: @""];
}
- (NSArray<NSDictionary *> *)overviewEntries {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray new];
    for (Workspace *workspace in _strip.workspaces) {
        NSUInteger count = workspace.panes.count;
        NSString *summary = [NSString stringWithFormat:@"%lu %@", (unsigned long)count, count == 1 ? @"terminal" : @"terminals"];
        if (workspace.hostLabel.length) summary = [summary stringByAppendingFormat:@" · %@", workspace.hostLabel];
        if (workspace.directory.length) summary = [summary stringByAppendingFormat:@" · %@", workspace.directory];
        [entries addObject:@{@"id": overviewWorkspaceID(workspace), @"title": workspace.name, @"detail": summary, @"keys": @""}];
        for (Pane *pane in workspace.panes) {
            NSString *title = pane.hostPane || !pane.savedName.length ? pane.name : pane.savedName;
            NSMutableArray<NSString *> *detail = [NSMutableArray arrayWithObject:workspace.name];
            if (workspace.hostLabel.length) [detail addObject:workspace.hostLabel];
            if (pane.name.length && ![pane.name isEqualToString:title]) [detail addObject:pane.name];
            if (pane.place.length) [detail addObject:pane.place];
            if (pane.state.length) [detail addObject:pane.state];
            [entries addObject:@{@"id": overviewPaneID(pane), @"title": title, @"detail": [detail componentsJoinedByString:@" · "], @"keys": @""}];
        }
    }
    return entries;
}
- (void)openOverview {
    if (!_palette) _palette = [CommandPalette new];
    if (_palette.visible && _showingOverview) { [_palette close]; return; }
    _showingOverview = YES;
    [_palette showOver:_window placeholder:@"Find a workspace or terminal" entries:self.overviewEntries
        run:^(NSString *identity) { [self jumpToOverviewEntry:identity]; }];
}
- (void)jumpToOverviewEntry:(NSString *)identity {
    // Resolve against the live catalog in case a different window just moved or closed it.
    for (NSUInteger index = 0; index < _strip.workspaces.count; ++index) {
        Workspace *workspace = _strip.workspaces[index];
        if ([overviewWorkspaceID(workspace) isEqualToString:identity]) {
            [_strip showWorkspace:index];
            [_strip focusPane:MAX(0, _strip.focusedIndex)];
            return;
        }
        for (Pane *pane in workspace.panes) {
            if ([overviewPaneID(pane) isEqualToString:identity]) { [_strip showPane:pane]; return; }
        }
    }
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
    [self loadViewState];

    NSArray<Workspace *> *workspaces = nil;
    if (self.state) {
        _service = self.sshSession.service ?: [[SessionService alloc] initWithState:self.state];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(remoteAttachmentChanged:)
            name:BandTerminalAttachmentChanged object:nil];
        workspaces = @[];
    } else {
        Workspace *workspace = [Workspace new];
        workspace.name = @"Tools";
        workspace.inheritedTheme = workspace.theme = BandCurrentSettings.theme;
        workspace.panes = [@[[Pane new], [Pane new], [Pane new]] mutableCopy];
        workspaces = @[workspace];
    }

    _strip = [StripController new];
    _primaryWorkspaces = workspaces;
    _sshWorkspaces = [NSMutableArray new];
    _strip.workspaces = workspaces;
    _sidebar = [SidebarController new];
    _sidebar.strip = _strip;
    __weak SidebarController *sidebar = _sidebar;
    __weak AppDelegate *weakSelf = self;
    _strip.changed = ^{ [sidebar reload]; [weakSelf updateWorkspaceLocation]; [weakSelf workspaceViewChanged]; };
    _strip.wantsNewShell = ^(Pane *pane) { [weakSelf checkOrStartShell:pane]; };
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
    _window.title = @"Band";
    _primarySubtitle = self.sshSession ? [@"Connecting · " stringByAppendingString:self.remoteHost] :
        self.remoteHost ?: (self.state ? @"This Mac" : @"Band · disposable shells");
    _window.subtitle = _primarySubtitle;
    _window.toolbarStyle = NSWindowToolbarStyleUnified; _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"band"];
    toolbar.delegate = self; toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    _window.toolbar = toolbar;
    [_window setContentSize:NSMakeSize(1280, 800)];
    [_window center];
    // Test and snapshot runs stay behind the other windows and take no keys
    // from whoever is typing elsewhere.
    if (self.snapshot || self.selfTest || self.serviceTest || self.forwardedTest) [_window orderBack:nil];
    else { [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    [_strip showWorkspace:0];
    [_strip focusPane:0];
    if (self.serviceTest) [self runServiceTest];
    else if (self.selfTest) [self runSelfTest];
    else if (self.snapshot) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self writeSnapshot]; [NSApp terminate:nil]; });
    if (self.sshSession) {
        _forwardedTerminals = [NSMutableSet new];
        if (self.chooseRemoteWorkspace) [self.sshSession limitForwardsToWorkspace:@""];
        [self.sshSession start:^(NSDictionary *catalog, NSSet<NSString *> *added, NSString *error, NSTimeInterval readAt) {
            [weakSelf updateSSH:catalog added:added error:error readAt:readAt];
        }];
    } else if (self.state && !self.serviceTest) [self refreshStartingLocalService:!self.remoteHost reconnect:NO];
    if (self.forwardedTest && !self.chooseRemoteWorkspace) [self runForwardedTest];
}
- (void)remoteAttachmentChanged:(NSNotification *)notification {
    TerminalView *terminal = notification.object;
    if (![terminal.status isEqualToString:@"Connection unavailable"]) return;
    __weak AppDelegate *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        AppDelegate *owner = weak;
        if (!owner || owner->_closing ||
            ![terminal.status isEqualToString:@"Connection unavailable"]) return;
        for (PaneCard *card in owner->_strip.allCards) {
            if (card.terminal != terminal) continue;
            Workspace *workspace = [owner workspaceForPane:card.pane];
            SessionService *service = [owner availableServiceForWorkspace:workspace];
            [service terminalStatus:card.pane.identity completion:^(NSString *status, NSString *error) {
                if ([status isEqualToString:@"stopped"]) [terminal markRemoteStopped];
            }];
            break;
        }
    });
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
    else if (_testingViewRestore) printf("PASS: AppKit local view state and workspace theme fixture\n");
    else if (_testingHostPane) printf("PASS: AppKit opened the SSH host, configured app and installed catalog app in the selected workspace\n");
    else if (_testingSSHRestore) printf("PASS: AppKit restored the SSH workspace, pane layout and theme without moving input from Linux\n");
    else if (_testingSSHWorkspace) printf("PASS: AppKit switched between local and Linux workspaces and routed pane management to Linux\n");
    else if (self.forwardedTest && self.chooseRemoteWorkspace) printf("PASS: AppKit took over the selected workspace and released both panes when Linux took it back\n");
    else if (self.forwardedTest) printf("PASS: AppKit managed Linux panes and reattached to the same shell over SSH\n");
    else if (self.serviceTest) printf("PASS: Mac session service: pane and workspace management, overview navigation, retained attachment on moves, and live updates from a second client\n");
    else printf("PASS: AppKit settings, attach, keyboard, selection, clipboard, text input, runtime facts, commands, and PTY mouse reporting with Shift bypass\n");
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
- (void)runForwardedTest {
    [self wait:@"a forwarded terminal to attach" until:^BOOL { return self.testTerminal.live; } then:^{
        Workspace *workspace = self->_strip.workspaces.firstObject;
        if (self->_strip.workspaces.count != 1 || workspace.panes.count != 1 ||
            ![workspace.name isEqualToString:@"Band SSH Test"]) {
            [self finishSelfTest:@"the forwarded test requires an isolated Band SSH Test catalog"];
            return;
        }
        if (self.sshSession) {
            printf("RENAME WORKSPACE\n"); fflush(stdout);
            [self wait:@"a catalog update made on Linux" until:^BOOL {
                return [workspace.name isEqualToString:@"Band SSH Updated"];
            } then:^{ [self exerciseForwardedWorkspace:workspace]; }];
        } else [self exerciseForwardedWorkspace:workspace];
    }];
}
- (void)exerciseForwardedWorkspace:(Workspace *)workspace {
    [self typeSample:[NSString stringWithFormat:
        @"BAND_TEST_PID=$$; BAND_TEST_VALUE=retained; set -- $(stty size); [ \"$2\" = %d ] && "
        @"printf 'BAND_REMOTE_%%s\\n' INITIAL; seq 100; printf 'BAND_REMOTE_%%s\\n' END\r", self.testTerminal.columns]];
    [self wait:@"remote shell output, with the first marker in scrollback" until:^BOOL {
        return [self rowMatching:^BOOL(NSString *row) { return [row hasPrefix:@"BAND_REMOTE_END"]; }] >= 0;
    } then:^{
        if ([self rowMatching:^BOOL(NSString *row) { return [row hasPrefix:@"BAND_REMOTE_INITIAL"]; }] >= 0) {
            [self finishSelfTest:@"remote history marker did not scroll off screen"];
            return;
        }
        [self testForwardedFolder:workspace];
    }];
}
- (void)testForwardedFolder:(Workspace *)workspace {
    NSString *originalFolder = workspace.directory;
    if (!originalFolder.length) { [self finishSelfTest:@"the remote test workspace has no folder"]; return; }
    NSString *folder = [originalFolder stringByAppendingPathComponent:@"SSH project"];
    [self changeWorkspace:workspace folder:folder then:^{
        if (![workspace.directory isEqualToString:folder] || !self.testTerminal.live) {
            [self finishSelfTest:@"changing the remote folder did not preserve the live terminal"]; return;
        }
        [self perform:@"terminal.create" fields:@{@"identity": workspace.identity, @"title": @"SSH Spare"} then:^{
            Pane *spare = workspace.panes.lastObject;
            if (workspace.panes.count != 2 || spare == self.testPane) {
                [self finishSelfTest:@"remote create did not add a second pane"]; return;
            }
            [self wait:@"the new terminal to receive a managed forward" until:^BOOL {
                return !self.sshSession || [self->_strip cardForPane:spare].terminal.live;
            } then:^{ [self verifyForwardedFolders:workspace spare:spare original:originalFolder expected:folder]; }];
        }];
    }];
}
- (void)verifyForwardedFolders:(Workspace *)workspace spare:(Pane *)spare original:(NSString *)original expected:(NSString *)expected {
    NSString *probe = @"printf 'BAND_FOLDER=%s\\n' \"$PWD\"\r";
    TerminalView *newTerminal = self.sshSession ? [_strip cardForPane:spare].terminal : nil;
    [self typeSample:probe];
    if (newTerminal) [self typeSample:probe inTerminal:newTerminal];
    [self wait:@"the new Linux shell in the selected folder and the original shell in its old folder" until:^BOOL {
        NSString *oldRows = [self.testTerminal.screenRows componentsJoinedByString:@""];
        NSString *newRows = [newTerminal.screenRows componentsJoinedByString:@""];
        return [oldRows containsString:[@"BAND_FOLDER=" stringByAppendingString:original]] &&
            (!newTerminal || [newRows containsString:[@"BAND_FOLDER=" stringByAppendingString:expected]]);
    } then:^{ [self removeForwardedSpare:spare.identity workspace:workspace]; }];
}
- (void)removeForwardedSpare:(NSString *)spare workspace:(Workspace *)workspace {
    [self perform:@"terminal.rename" fields:@{@"identity": spare, @"title": @"SSH Renamed"} then:^{
        if (![workspace.panes.lastObject.savedName isEqualToString:@"SSH Renamed"]) {
            [self finishSelfTest:@"remote rename was not reflected in the catalog"]; return;
        }
        [self perform:@"terminal.close" fields:@{@"identity": spare} then:^{
            if (workspace.panes.count != 1 || !self.testTerminal.live) {
                [self finishSelfTest:@"remote close affected the original pane"]; return;
            }
            [self breakForwardedConnection];
        }];
    }];
}
- (void)breakForwardedConnection {
    if (self.sshSession) [self.sshSession interrupt];
    else { printf("BREAK SSH\n"); fflush(stdout); }
    [self wait:@"SSH to disconnect" until:^BOOL {
        return [self.testTerminal.status isEqualToString:@"Connection unavailable"];
    } then:^{
        if (self.sshSession) [self verifyForwardedReconnect];
        else {
            printf("RESTORE SSH\n"); fflush(stdout);
            [self wait:@"test tunnel restored" until:^BOOL {
                return [NSFileManager.defaultManager fileExistsAtPath:[self.state stringByAppendingPathComponent:@"test.ready"]];
            } then:^{ [self verifyForwardedReconnect]; }];
        }
    }];
}
- (void)verifyForwardedReconnect {
    if (!self.sshSession) [self reconnectSession:nil];
    [self wait:@"snapshot after SSH reconnect" until:^BOOL { return self.testTerminal.live; } then:^{
        __block BOOL found = NO;
        [self.testTerminal findText:@"BAND_REMOTE_INITIAL" update:^(NSString *status, BOOL hasMatches) {
            found = hasMatches;
        }];
        [self wait:@"search to find and reveal the remote history marker" until:^BOOL {
            return found && [self rowMatching:^BOOL(NSString *row) { return [row hasPrefix:@"BAND_REMOTE_INITIAL"]; }] >= 0;
        } then:^{
            [self.testTerminal endFind];
            [self typeSample:@"test \"$BAND_TEST_PID\" = \"$$\" && printf 'BAND_REMOTE_%s\\n' \"$BAND_TEST_VALUE\"\r"];
            [self wait:@"the original Linux shell PID and variable" until:^BOOL {
                return [self rowMatching:^BOOL(NSString *row) { return [row hasPrefix:@"BAND_REMOTE_retained"]; }] >= 0;
            } then:^{ [self finishSelfTest:nil]; }];
        }];
    }];
}
- (void)runServiceTest {
    __weak AppDelegate *weak = self;
    [self perform:@"initialize" fields:nil then:^{
        NSString *hostConfig = NSProcessInfo.processInfo.environment[@"BAND_TEST_HOST_CONFIG"];
        if (hostConfig.length) {
            self->_testingHostPane = YES;
            [self testHostPaneWithConfig:hostConfig];
            return;
        }
        NSString *viewPhase = NSProcessInfo.processInfo.environment[@"BAND_TEST_VIEW_RESTORE_PHASE"];
        if (viewPhase.length) {
            self->_testingViewRestore = YES;
            [self testLocalViewRestoration:viewPhase];
            return;
        }
        NSString *fixture = NSProcessInfo.processInfo.environment[@"BAND_TEST_SSH_WORKSPACE"];
        if (fixture.length) {
            self->_testingSSHWorkspace = YES;
            id profile = [NSJSONSerialization JSONObjectWithData:[fixture dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if (![profile isKindOfClass:NSDictionary.class] || !BandValidSessionIdentity(profile[@"workspace"])) {
                [self finishSelfTest:@"Invalid SSH workspace fixture"];
                return;
            }
            self->_testingSSHRestore = [NSProcessInfo.processInfo.environment[@"BAND_TEST_SSH_RESTORE_PHASE"] isEqualToString:@"restore"];
            if (self->_testingSSHRestore) [self testRestoreEmbeddedWorkspace:profile];
            else [self testEmbeddedWorkspace:profile];
            return;
        }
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
                            TerminalView *other = [[TerminalView alloc] initWithSocket:pane.socket forwarded:NO];
                            [weak wait:@"a second attachment to be refused" until:^BOOL { return [other.status isEqualToString:@"Open in another window"]; } then:^{
                                [other attach:YES];
                                [weak wait:@"the pane to leave for the other attachment" until:^BOOL { return other.live && [weak.firstCard.terminal.status isEqualToString:@"Open in another window"]; } then:^{
                                    [weak.firstCard.terminal attach:YES];
                                    [weak wait:@"Move Here to bring the pane back" until:^BOOL { return weak.firstCard.terminal.live && [other.status isEqualToString:@"Open in another window"]; } then:^{
                                        [other stop];
                                        [weak createWorkspace:@"Trial" folder:weak.state];
                                        [weak wait:@"a new workspace, shown" until:^BOOL { return strip.workspaces.count == workspaces + 1 && strip.current >= 0 && [strip.workspaces[strip.current].name isEqualToString:@"Trial"] && strip.focusedCard.terminal.live; } then:^{
                                            [weak testMovePane:pane to:strip.workspaces[strip.current]];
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
- (void)testHostPaneWithConfig:(NSString *)config {
    NSString *ui = [self.state stringByAppendingPathComponent:@"ui"];
    NSDictionary *saved = @{@"version": @1, @"hosts": @[
        @{@"id": @"fixture", @"name": @"Build fixture", @"destination": @"fixture-host",
          @"directory": @"~/folder with 'quotes' and $cash"}
    ]};
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:saved options:0 error:nil];
    if (![NSFileManager.defaultManager createDirectoryAtPath:ui withIntermediateDirectories:YES attributes:nil error:nil] ||
        ![encoded writeToFile:[ui stringByAppendingPathComponent:@"hosts.json"] atomically:YES]) {
        [self finishSelfTest:@"Could not write the test host list"];
        return;
    }
    NSArray<NSDictionary *> *hosts = BandLocalHosts(config, self.state);
    NSDictionary *fixture = hosts.firstObject;
    if (hosts.count != 2 || ![fixture[@"destination"] isEqualToString:@"fixture-host"] ||
        ![hosts.lastObject[@"destination"] isEqualToString:@"mac-override"]) {
        [self finishSelfTest:@"The saved list or macOS configuration override was ignored"];
        return;
    }
    NSString *error = nil;
    NSDictionary *duplicate = BandHostPaneRequest(fixture, [NSSet setWithObject:@"_host-fixture"], &error);
    if (![duplicate[@"app"][@"id"] isEqualToString:@"_host-fixture_2"] ||
        BandHostPaneRequest(@{@"destination": @"-oProxyCommand=echo"}, [NSSet set], &error)) {
        [self finishSelfTest:@"SSH launch validation or duplicate host IDs failed"];
        return;
    }

    Workspace *original = _primaryWorkspaces.firstObject, *workspace = _primaryWorkspaces.lastObject;
    const NSUInteger originalCount = original.panes.count, paneCount = workspace.panes.count;
    [self showWorkspace:workspace];
    if (![[self.paletteEntries valueForKey:@"id"] containsObject:@"host.new"]) {
        [self finishSelfTest:@"New Host Pane is missing from Commands"];
        return;
    }
    error = [self startHostPane:fixture inWorkspace:workspace then:^(Pane *pane) {
        [self wait:@"the SSH pane to greet its viewer" until:^BOOL {
            TerminalView *terminal = [self->_strip cardForPane:pane].terminal;
            for (NSString *row in terminal.screenRows) if ([row hasPrefix:@"BAND_HOST_READY"]) return terminal.live;
            return NO;
        } then:^{
            if (self->_strip.focusedCard.pane == pane && [pane.kind isEqualToString:@"SSH"] &&
                [pane.name isEqualToString:@"Build fixture"] && workspace.panes.count == paneCount + 1 &&
                original.panes.count == originalCount) [self testConfiguredApp:config inWorkspace:workspace];
            else [self finishSelfTest:@"SSH did not open in the focused workspace with the host's label"];
        }];
    }];
    if (error) [self finishSelfTest:error];
}
- (void)testConfiguredApp:(NSString *)config inWorkspace:(Workspace *)workspace {
    NSDictionary *definition = BandConfiguredApplications(config, YES).firstObject;
    NSDictionary *linux = BandConfiguredApplications(config, NO).firstObject;
    if (![definition[@"id"] isEqualToString:@"fixture-app"] ||
        ![linux[@"command"] isEqualToString:@"printf BAND_APP_LINUX"] ||
        ![[self.paletteEntries valueForKey:@"id"] containsObject:@"apps"]) {
        [self finishSelfTest:@"Application settings or the Add Applications command are missing"];
        return;
    }
    NSString *directory = [self.state stringByAppendingPathComponent:definition[@"directory"]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil]) {
        [self finishSelfTest:@"Could not create the configured application folder"];
        return;
    }
    const NSUInteger paneCount = workspace.panes.count;
    [self chooseApplication:definition[@"id"] definition:definition inWorkspace:workspace then:^(Pane *pane) {
        [self wait:@"the app to run its macOS command in the configured folder" until:^BOOL {
            TerminalView *terminal = [self->_strip cardForPane:pane].terminal;
            return terminal.live && [terminal.screenRows containsObject:@"BAND_APP_READY:Fixture app"];
        } then:^{
            [self->_strip focusPane:0];
            [self chooseApplication:definition[@"id"] definition:definition inWorkspace:workspace then:^(Pane *existing) {
                if (existing == pane && self->_strip.focusedCard.pane == pane &&
                    [pane.name isEqualToString:@"Fixture app"] && workspace.panes.count == paneCount + 1)
                    [self testInstalledApp:config inWorkspace:workspace];
                else [self finishSelfTest:@"Choosing the same app did not focus its existing pane"];
            }];
        }];
    }];
}
- (void)testInstalledApp:(NSString *)config inWorkspace:(Workspace *)workspace {
    NSArray<NSDictionary *> *apps = BandAvailableApplications(config, YES);
    NSDictionary *builtIn = nil;
    NSUInteger lazygit = 0;
    for (NSDictionary *definition in apps) {
        if ([definition[@"id"] isEqualToString:@"btop"]) builtIn = definition;
        if ([definition[@"id"] isEqualToString:@"lazygit"] && [definition[@"name"] isEqualToString:@"Custom Git"]) ++lazygit;
    }
    if (!builtIn || lazygit != 1 || [[BandAvailableApplications(config, NO) valueForKey:@"id"] containsObject:@"btop"]) {
        [self finishSelfTest:@"The Mac catalog ignored the executable, configuration override or workspace platform"];
        return;
    }
    [self chooseApplication:@"btop" definition:builtIn inWorkspace:workspace then:^(Pane *pane) {
        [self wait:@"the catalog app to run from its discovered absolute path" until:^BOOL {
            TerminalView *terminal = [self->_strip cardForPane:pane].terminal;
            return terminal.live && [terminal.screenRows containsObject:@"BAND_CATALOG_READY"];
        } then:^{ [self finishSelfTest:nil]; }];
    }];
}
- (void)setTestPaneLayout {
    [_strip focusPane:0];
    [self run:@"terminal.width.full"];
    [_strip focusPane:1];
    [self run:@"terminal.width.two-thirds"];
    [self run:@"terminal.font.increase"];
}
- (BOOL)restoredTestPaneLayout:(Workspace *)workspace {
    return self.currentWorkspace == workspace && workspace.cards.count == 2 &&
        _strip.focusedCard.pane == workspace.panes[1] && workspace.panes[0].full &&
        !workspace.panes[1].full && fabs(workspace.panes[1].width - 2.0 / 3) < 0.001 && BandFontZoom == 1;
}
- (BOOL)testAppearancePreviewInWorkspace:(Workspace *)workspace {
    if (![self applyWorkspaceTheme:nil to:workspace]) return NO;
    [self run:@"appearance"];
    NSWindow *panel = _window.childWindows.lastObject;
    NSSearchField *search = nil;
    for (NSView *view in panel.contentView.subviews)
        if ([view isKindOfClass:NSSearchField.class]) search = (NSSearchField *)view;
    PaneCard *focused = _strip.focusedCard;
    id<NSTextFieldDelegate> delegate = search.delegate;
    NSTextView *editor = [NSTextView new];
    for (int step = 0; step < 2; ++step)
        [delegate control:search textView:editor doCommandBySelector:@selector(moveRight:)];
    [delegate control:search textView:editor doCommandBySelector:@selector(moveDown:)];
    if (![workspace.previewThemeID isEqualToString:@"Catppuccin Frappe"]) return NO;
    [delegate control:search textView:editor doCommandBySelector:@selector(moveUp:)];
    NSString *key = [self viewKeyForID:workspace.identity workspace:workspace];
    if (![workspace.previewThemeID isEqualToString:@"Workbench Dawn"] || workspace.themeName ||
        BandReadWorkspaceTheme(_viewStateDirectory, key) || ![_window.appearance.name isEqualToString:NSAppearanceNameAqua])
        return NO;
    [self rebuildWorkspaces];
    for (PaneCard *card in workspace.cards) if (!card.theme.light) return NO;
    [delegate control:search textView:editor doCommandBySelector:@selector(cancelOperation:)];
    if (_palette.visible || workspace.previewThemeID || _strip.focusedCard != focused ||
        focused.theme.light != workspace.inheritedTheme.light || BandReadWorkspaceTheme(_viewStateDirectory, key)) return NO;

    [self run:@"appearance"];
    search = nil;
    for (NSView *view in _window.childWindows.lastObject.contentView.subviews)
        if ([view isKindOfClass:NSSearchField.class]) search = (NSSearchField *)view;
    search.stringValue = @"Latte";
    [search.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
    if (![workspace.previewThemeID isEqualToString:@"Catppuccin Latte"] || BandReadWorkspaceTheme(_viewStateDirectory, key))
        return NO;
    [search.delegate control:search textView:editor doCommandBySelector:@selector(insertNewline:)];
    return !_palette.visible && !workspace.previewThemeID &&
        [BandReadWorkspaceTheme(_viewStateDirectory, key) isEqualToString:@"Catppuccin Latte"];
}
- (void)testLocalViewRestoration:(NSString *)phase {
    Workspace *workspace = _primaryWorkspaces.lastObject;
    const BOOL saving = [phase isEqualToString:@"save"];
    if (saving) {
        [self showWorkspace:workspace];
        [self setTestPaneLayout];
        if (![[self.paletteEntries valueForKey:@"id"] containsObject:@"appearance"] ||
            ![self testAppearancePreviewInWorkspace:workspace]) {
            [self finishSelfTest:@"The workspace theme preview, cancellation or confirmation failed"]; return;
        }
    }
    if (![self restoredTestPaneLayout:workspace] || ![workspace.themeName isEqualToString:@"Catppuccin Latte"] ||
        !self->_strip.focusedCard.theme.light || ![self->_window.appearance.name isEqualToString:NSAppearanceNameAqua] ||
        _primaryWorkspaces.firstObject.themeName) {
        [self finishSelfTest:@"The local workspace layout or theme did not come back"];
        return;
    }
    if (saving) { [self finishSelfTest:nil]; return; }
    PaneCard *card = _strip.focusedCard;
    [self wait:@"the restored themed pane to attach" until:^BOOL { return card.terminal.live; } then:^{
        if ([self applyWorkspaceTheme:nil to:workspace] && !workspace.themeName &&
            card == self->_strip.focusedCard && card.terminal.live && card.theme.light == workspace.inheritedTheme.light)
            [self finishSelfTest:nil];
        else [self finishSelfTest:@"Returning to the default theme disturbed the active pane"];
    }];
}
- (void)testEmbeddedWorkspace:(NSDictionary *)profile {
    Workspace *local = _primaryWorkspaces.firstObject;
    TerminalView *localTerminal = local.cards.firstObject.terminal;
    const NSUInteger localCount = local.panes.count;
    const NSUInteger localWorkspaceCount = _primaryWorkspaces.count;
    NSUInteger remoteRow = 0;
    for (Workspace *workspace in _primaryWorkspaces) remoteRow += 1 + workspace.panes.count;
    NSTableView *table = (NSTableView *)[(NSScrollView *)_sidebar.view documentView];
    [self wait:@"the local shell" until:^BOOL { return localTerminal.live; } then:^{
        NSMenuItem *item = [NSMenuItem new];
        item.representedObject = profile;
        [self openRecentSSHWorkspace:item];
        [self wait:@"the two Linux panels in the local window" until:^BOOL {
            Workspace *remote = [self workspaceConnectionForProfile:profile].workspace;
            return self.currentWorkspace == remote && [remote.name isEqualToString:@"Renamed takeover test"] &&
                remote.cards.count == 2 && remote.cards[0].terminal.live && remote.cards[1].terminal.live;
        } then:^{
            Workspace *remote = [self workspaceConnectionForProfile:profile].workspace;
            TerminalView *remoteTerminal = remote.cards.firstObject.terminal;
            NSTableCellView *heading = (NSTableCellView *)[table viewAtColumn:0 row:remoteRow makeIfNecessary:YES];
            NSString *location = [@"SSH · " stringByAppendingString:profile[@"host"]];
            NSTextField *host = nil;
            NSImageView *server = nil;
            for (NSView *view in heading.subviews) {
                if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqualToString:location])
                    host = (NSTextField *)view;
                if ([view.identifier isEqualToString:@"workspace-ssh-icon"] && [view isKindOfClass:NSImageView.class])
                    server = (NSImageView *)view;
            }
            [heading layoutSubtreeIfNeeded];
            if (!host || !server.image || NSMaxX(heading.textField.frame) >= NSMinX(server.frame) ||
                NSMaxX(server.frame) >= NSMinX(host.frame) ||
                [table rectOfRow:remoteRow].size.height != [table rectOfRow:0].size.height) {
                [self finishSelfTest:@"The remote sidebar heading did not keep the title, icon and SSH location on one line"];
                return;
            }
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
            if (self.currentWorkspace != local || self->_window.firstResponder != localTerminal || !remoteTerminal.live) {
                [self finishSelfTest:@"Switching to the local sidebar row lost focus or the SSH attachment"];
                return;
            }
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:remoteRow] byExtendingSelection:NO];
            if (self.currentWorkspace != remote || self->_window.firstResponder != remoteTerminal || !localTerminal.live) {
                [self finishSelfTest:@"Switching to the Linux sidebar row lost focus or the local attachment"];
                return;
            }
            [self newPane:nil];
            [self wait:@"a third pane on Linux" until:^BOOL {
                return remote.cards.count == 3 && remote.cards.lastObject.terminal.live;
            } then:^{
                [self closeSavedPane:remote.panes.lastObject];
                [self wait:@"the spare Linux pane to close" until:^BOOL { return remote.panes.count == 2; } then:^{
                    const BOOL savingView = [NSProcessInfo.processInfo.environment[@"BAND_TEST_SSH_RESTORE_PHASE"] isEqualToString:@"save"];
                    if (savingView) {
                        [self setTestPaneLayout];
                        if (![self applyWorkspaceTheme:@"Dracula" to:remote]) return;
                    }
                    puts("TAKEOVER READY"); fflush(stdout);
                    [self wait:@"Linux to take the panes back" until:^BOOL {
                        return [remote.cards[0].terminal.status isEqualToString:@"Open in another window"] &&
                            [remote.cards[1].terminal.status isEqualToString:@"Open in another window"];
                    } then:^{
                        if (BandOpenSSHWorkspaces(self.sshWorkspaceStoreState).count != 1) {
                            [self finishSelfTest:@"The open SSH workspace was not saved"];
                            return;
                        }
                        if (savingView) {
                            [self finishSelfTest:nil];
                            return;
                        }
                        [self detachSSHWorkspace:nil];
                        if (self->_strip.workspaces.count == localWorkspaceCount && self.currentWorkspace == local &&
                            local.panes.count == localCount && localTerminal.live && !BandOpenSSHWorkspaces(self.sshWorkspaceStoreState).count)
                            [self finishSelfTest:nil];
                        else [self finishSelfTest:@"The local workspace changed while managing or detaching Linux"];
                    }];
                }];
            }];
        }];
    }];
}
- (NSString *)testSidebarInputStatus:(Workspace *)workspace {
    NSInteger row = 0;
    for (Workspace *other in _strip.workspaces) {
        if (other == workspace) {
            NSTableView *table = (NSTableView *)[(NSScrollView *)_sidebar.view documentView];
            NSView *heading = [table viewAtColumn:0 row:row makeIfNecessary:YES];
            for (NSView *view in heading.subviews)
                if ([view.identifier isEqualToString:@"workspace-input-status"]) return ((NSTextField *)view).stringValue;
            return nil;
        }
        row += 1 + other.panes.count;
    }
    return nil;
}
- (void)testRestoreEmbeddedWorkspace:(NSDictionary *)profile {
    Workspace *local = _primaryWorkspaces.firstObject;
    TerminalView *localTerminal = local.cards.firstObject.terminal;
    const NSUInteger localWorkspaceCount = _primaryWorkspaces.count;
    [self restoreSSHWorkspaces];
    [self rebuildWorkspaces];
    Workspace *remote = [self workspaceConnectionForProfile:profile].workspace;
    if (!remote || self.currentWorkspace != remote || _strip.workspaces.count != localWorkspaceCount + 1 ||
        ![remote.hostLabel isEqualToString:profile[@"host"]]) {
        [self finishSelfTest:@"The saved SSH workspace did not reappear beside the local workspaces"];
        return;
    }
    [self wait:@"the restored SSH layout with input on Linux" until:^BOOL {
        return [self restoredTestPaneLayout:remote] && localTerminal.live && [remote.themeName isEqualToString:@"Dracula"] &&
            self->_strip.focusedCard.theme.background.r == 0x28 && !local.themeName &&
            [[self testSidebarInputStatus:remote] isEqualToString:@"Elsewhere"];
    } then:^{
        [[self connectionForWorkspace:remote].ssh interrupt];
        [self wait:@"the interrupted workspace to show Offline" until:^BOOL {
            return [[self testSidebarInputStatus:remote] isEqualToString:@"Offline"];
        } then:^{ [self testWorkspaceInputReconnect:remote keeping:localTerminal workspaceCount:localWorkspaceCount]; }];
    }];
}
- (void)testWorkspaceInputReconnect:(Workspace *)remote keeping:(TerminalView *)localTerminal workspaceCount:(NSUInteger)localWorkspaceCount {
    [self wait:@"the reconnected workspace to show Elsewhere again" until:^BOOL {
        return [[self testSidebarInputStatus:remote] isEqualToString:@"Elsewhere"];
    } then:^{
        [remote.cards.firstObject.terminal attach:YES];
        [self wait:@"the partly controlled workspace to show Split" until:^BOOL {
            return [[self testSidebarInputStatus:remote] isEqualToString:@"Split"];
        } then:^{ [self testWorkspaceInputTakeover:remote keeping:localTerminal workspaceCount:localWorkspaceCount]; }];
    }];
}
- (void)testWorkspaceInputTakeover:(Workspace *)remote keeping:(TerminalView *)localTerminal workspaceCount:(NSUInteger)localWorkspaceCount {
    [self menuNeedsUpdate:_sessionsMenu];
    [_sessionsMenu update];
    NSInteger index = [_sessionsMenu indexOfItemWithTarget:self andAction:@selector(takeOverSSHWorkspace:)];
    if (index < 0 || ![_sessionsMenu itemAtIndex:index].enabled) {
        [self finishSelfTest:@"The Sessions menu did not offer to take over the remaining panel"];
        return;
    }
    [_sessionsMenu performActionForItemAtIndex:index];
    [self wait:@"the workspace under this Mac's control to show Here" until:^BOOL {
        return [[self testSidebarInputStatus:remote] isEqualToString:@"Here"];
    } then:^{
        [self->_sessionsMenu update];
        if ([self->_sessionsMenu itemAtIndex:index].enabled) {
            [self finishSelfTest:@"The takeover action was still enabled after both panels came back"];
            return;
        }
        [self detachSSHWorkspace:nil];
        if (self->_strip.workspaces.count == localWorkspaceCount && localTerminal.live &&
            !BandOpenSSHWorkspaces(self.sshWorkspaceStoreState).count)
            [self finishSelfTest:nil];
        else [self finishSelfTest:@"An explicitly detached SSH workspace was still saved"];
    }];
}
- (void)testMovePane:(Pane *)pane to:(Workspace *)destination {
    Workspace *source = _strip.workspaces.firstObject;
    Pane *trialPane = destination.panes.firstObject;
    NSArray *search = [[CommandPalette filter:self.overviewEntries query:@"trial"] valueForKey:@"id"];
    if (![search containsObject:overviewWorkspaceID(destination)] || ![search containsObject:overviewPaneID(trialPane)]) {
        [self finishSelfTest:@"the overview search did not find the workspace and its pane"]; return;
    }
    [self jumpToOverviewEntry:overviewWorkspaceID(source)];
    if (_strip.current < 0 || _strip.workspaces[_strip.current] != source) {
        [self finishSelfTest:@"the overview did not open the selected workspace"]; return;
    }
    [self jumpToOverviewEntry:overviewPaneID(trialPane)];
    if (_strip.focusedCard.pane != trialPane) {
        [self finishSelfTest:@"the overview did not focus the pane in the other workspace"]; return;
    }
    TerminalView *terminal = [_strip cardForPane:pane].terminal;
    [self perform:@"terminal.move" fields:@{@"identity": pane.identity, @"destination": destination.identity} then:^{
        if (![destination.panes containsObject:pane] || [self->_strip cardForPane:pane].terminal != terminal || !terminal.live) {
            [self finishSelfTest:@"moving a live pane changed its attachment"];
            return;
        }
        [self perform:@"terminal.move" fields:@{@"identity": pane.identity, @"destination": source.identity, @"position": @0} then:^{
            if (source.panes.firstObject != pane || !terminal.live) {
                [self finishSelfTest:@"the pane did not move back to its original position"];
                return;
            }
            [self perform:@"workspace.close" fields:@{@"identity": destination.identity} then:^{
                BOOL closed = ![self->_strip.workspaces containsObject:destination] && self->_strip.current >= 0;
                if (closed) [self testLocalCatalogWatch:source terminal:terminal];
                else [self finishSelfTest:@"the workspace did not close"];
            }];
        }];
    }];
}
- (void)testLocalCatalogWatch:(Workspace *)workspace terminal:(TerminalView *)terminal {
    [self refreshStartingLocalService:NO reconnect:NO];
    [self wait:@"a local catalog watch" until:^BOOL { return self->_localWatchPending; } then:^{
        SessionService *peer = [[SessionService alloc] initWithState:self.state];
        [peer perform:@"workspace.rename" fields:@{@"identity": workspace.identity, @"title": @"Renamed by peer"}
            completion:^(NSDictionary *catalog, NSString *error) {
            if (!catalog) { [self finishSelfTest:error ?: @"The peer could not rename the workspace"]; return; }
            [self wait:@"the peer rename without a focus change" until:^BOOL {
                return [workspace.name isEqualToString:@"Renamed by peer"];
            } then:^{
                if (terminal.live) [self testLocalWorkspaceFolder:workspace terminal:terminal];
                else [self finishSelfTest:@"A catalog update detached the terminal"];
            }];
        }];
    }];
}
- (void)testLocalWorkspaceFolder:(Workspace *)workspace terminal:(TerminalView *)terminal {
    NSString *folder = [self.state stringByAppendingPathComponent:@"Local project"];
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:&error]) {
        [self finishSelfTest:error.localizedDescription]; return;
    }
    char resolved[PATH_MAX];
    NSString *canonical = realpath(folder.fileSystemRepresentation, resolved) ? @(resolved) : folder;
    [self changeWorkspace:workspace folder:folder then:^{
        NSString *failure = nil;
        if (!terminal.live) failure = @"Changing the workspace folder detached the terminal";
        else if (![workspace.directory isEqualToString:canonical])
            failure = [NSString stringWithFormat:@"Workspace folder %@ does not match %@", workspace.directory, canonical];
        [self finishSelfTest:failure];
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
        [weak wait:@"the columns back after Reset" until:^BOOL { return terminal.columns == columns; } then:^{ [weak testMouseReporting]; }];
    }];
}
- (void)testMouseReporting {
    [self typeSample:@"stty raw -echo; printf '\\033[?1002h\\033[?1006h\\r\\nMOUSE READY\\r\\n'; "
                     @"dd bs=1 count=28 2>/dev/null | od -An -tx1 | tr -d ' \\n'; "
                     @"stty sane; printf '\\033[?1002l\\033[?1006l\\r\\n'\r"];
    [self wait:@"the shell to enable mouse reports" until:^BOOL {
        return [self rowMatching:^BOOL(NSString *row) { return [row isEqualToString:@"MOUSE READY"]; }] >= 0;
    } then:^{
        TerminalView *terminal = self.testTerminal;
        const CGFloat cell = (terminal.bounds.size.width - 16) / terminal.columns;
        NSEvent *(^mouse)(NSEventType, int, NSEventModifierFlags) = ^NSEvent *(NSEventType type, int column, NSEventModifierFlags flags) {
            const NSPoint point = [terminal convertPoint:NSMakePoint(8 + (column + 0.5) * cell, 8) toView:nil];
            return [NSEvent mouseEventWithType:type location:point modifierFlags:flags timestamp:2000
                windowNumber:self->_window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
        };
        [terminal mouseDown:mouse(NSEventTypeLeftMouseDown, 0, NSEventModifierFlagShift)];
        [terminal mouseUp:mouse(NSEventTypeLeftMouseUp, 0, NSEventModifierFlagShift)];
        [terminal mouseDown:mouse(NSEventTypeLeftMouseDown, 0, 0)];
        [terminal mouseDragged:mouse(NSEventTypeLeftMouseDragged, 1, 0)];
        [terminal mouseUp:mouse(NSEventTypeLeftMouseUp, 1, 0)];
        [self wait:@"mouse press, drag and release bytes at the PTY" until:^BOOL {
            NSString *screen = [terminal.screenRows componentsJoinedByString:@""];
            return [screen containsString:@"1b5b3c303b313b314d1b5b3c33323b323b314d1b5b3c303b323b316d"];
        } then:^{ [self finishSelfTest:nil]; }];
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
    [self menuNeedsUpdate:_sessionsMenu];
    if (_sessionsMenu.numberOfItems < 2 || [_sessionsMenu itemAtIndex:0].action != @selector(openLocalSession:) ||
        [_sessionsMenu itemAtIndex:1].action != @selector(openSSHSession:)) return @"the Sessions toolbar menu is missing a connection action";
    return nil;
}
- (NSString *)hostPanePresentationFailure {
    NSDictionary *catalog = @{@"workspaces": @[@{@"id": @"tools", @"terminals": @[
        @{@"id": @"host-1", @"name": @"madras-2", @"app": @{@"id": @"_host-madras-2", @"command": @"ssh -t -- 'madras'"}},
        @{@"id": @"host-2", @"name": @"Build server", @"app": @{@"id": @"_host-build_2", @"command": @"ssh -t -- 'builder@build' 'cd /tmp'"}},
        @{@"id": @"host-3", @"name": @"_host-old_2", @"app": @{@"id": @"_host-old_2"}},
        @{@"id": @"app-1", @"name": @"Git", @"app": @{@"id": @"lazygit", @"command": @"lazygit"}},
    ]}]};
    Workspace *workspace = BandWorkspacesFromCatalog(catalog, nil, @"syros", @[]).firstObject;
    NSArray<Pane *> *panes = workspace.panes;
    if (panes.count != 4 || ![workspace.hostLabel isEqualToString:@"syros"] || !panes[0].forwarded ||
        ![panes[0].name isEqualToString:@"madras"] || ![panes[0].symbol isEqualToString:@"globe"] ||
        ![panes[1].name isEqualToString:@"Build server"] || ![panes[1].shortPlace isEqualToString:@"builder@build"] ||
        ![panes[2].name isEqualToString:@"old"] || ![panes[3].symbol isEqualToString:@"square.grid.2x2"])
        return @"the SSH host panel did not display its destination and globe";
    return nil;
}
- (void)runSelfTest {
    if (NSString *failure = [self settingsFailure]) { [self finishSelfTest:failure]; return; }
    if (NSString *failure = [self hostPanePresentationFailure]) { [self finishSelfTest:failure]; return; }
    NSToolbarItem *toggle = nil;
    for (NSToolbarItem *item in _window.toolbar.items)
        if ([item.itemIdentifier isEqualToString:@"sidebar"]) toggle = item;
    NSSplitViewController *split = (NSSplitViewController *)_window.contentViewController;
    NSSplitViewItem *sidebar = split.splitViewItems.firstObject;
    const BOOL wasCollapsed = sidebar.isCollapsed;
    if (!toggle || toggle.isBordered || toggle.target != split ||
        ![NSApp sendAction:toggle.action to:toggle.target from:toggle]) {
        [self finishSelfTest:@"The borderless sidebar button did not send its action"];
        return;
    }
    [self wait:@"the sidebar button to collapse or expand the sidebar" until:^BOOL {
        return sidebar.isCollapsed != wasCollapsed;
    } then:^{
        [NSApp sendAction:toggle.action to:toggle.target from:toggle];
        [self wait:@"the sidebar button to restore the sidebar" until:^BOOL {
            return sidebar.isCollapsed == wasCollapsed;
        } then:^{ [self runTerminalSelfTest]; }];
    }];
}
- (void)runTerminalSelfTest {
    __weak AppDelegate *weak = self;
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
- (void)apply:(NSDictionary *)catalog {
    catalog = [self scopedCatalog:catalog];
    _catalogAvailable = YES;
    _lastCatalog = [catalog copy];
    _primaryWorkspaces = BandWorkspacesFromCatalog(catalog, self.state, self.remoteHost, _primaryWorkspaces);
    if (self.remoteHost)
        for (Workspace *workspace in _primaryWorkspaces) workspace.sshState = WorkspaceSSHConnected;
    [self rebuildWorkspaces];
}
static NSDictionary *catalogForWorkspace(NSDictionary *catalog, NSString *identity) {
    if (!identity) return catalog;
    NSArray *workspaces = [catalog[@"workspaces"] isKindOfClass:NSArray.class] ? catalog[@"workspaces"] : @[];
    for (id workspace in workspaces) {
        if ([workspace isKindOfClass:NSDictionary.class] && [workspace[@"id"] isEqual:identity])
            return @{@"workspaces": @[workspace]};
    }
    return @{@"workspaces": @[]};
}
- (NSDictionary *)scopedCatalog:(NSDictionary *)catalog { return catalogForWorkspace(catalog, _workspaceScope); }
- (Workspace *)currentWorkspace {
    return _strip.current >= 0 ? _strip.workspaces[_strip.current] : nil;
}
- (Workspace *)workspaceForPane:(Pane *)pane {
    if (!pane) return nil;
    for (Workspace *workspace in _strip.workspaces)
        if ([workspace.panes containsObject:pane]) return workspace;
    return nil;
}
- (SSHWorkspaceConnection *)connectionForWorkspace:(Workspace *)workspace {
    if (!workspace) return nil;
    for (SSHWorkspaceConnection *connection in _sshWorkspaces)
        if (connection.workspace == workspace) return connection;
    return nil;
}
- (SessionService *)availableServiceForWorkspace:(Workspace *)workspace {
    if (!workspace || ![_strip.workspaces containsObject:workspace]) return nil;
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:workspace];
    if (connection) return connection.connected ? connection.ssh.service : nil;
    return _catalogAvailable ? _service : nil;
}
- (void)loadViewState {
    if (!self.canAddSSHWorkspace || self.snapshot) return;
    _viewStateDirectory = self.sshWorkspaceStoreState;
    _lastViewState = BandReadViewState(_viewStateDirectory);
    id widths = _lastViewState[@"widths"];
    _paneWidths = [widths isKindOfClass:NSDictionary.class] ? [widths mutableCopy] : [NSMutableDictionary new];
    id workspace = _lastViewState[@"workspace"], pane = _lastViewState[@"pane"];
    if ([workspace isKindOfClass:NSString.class] && [workspace length] <= 512) {
        _pendingWorkspaceKey = workspace;
        if (BandValidSessionIdentity(pane)) _pendingPaneID = pane;
    }
    id zoom = _lastViewState[@"zoom"];
    if ([zoom isKindOfClass:NSNumber.class]) {
        const int base = BandCurrentSettings.font_size;
        const NSInteger offset = MAX(-32, MIN(32, [zoom integerValue]));
        BandFontZoom = MAX(10, MIN(32, base + offset)) - base;
    }
}
- (NSString *)viewKeyForID:(NSString *)identity workspace:(Workspace *)workspace {
    if (!_viewStateDirectory || !identity.length || !workspace) return nil;
    NSDictionary *profile = [self connectionForWorkspace:workspace].ssh.profile;
    // Namespace IDs by the SSH destination, whose temporary forward directory
    // changes on every launch. The local state has its own view file.
    return profile ? [NSString stringWithFormat:@"ssh\n%@\n%@\n%@", profile[@"host"], profile[@"directory"], identity] :
        [@"local\n" stringByAppendingString:identity];
}
- (void)workspaceViewChanged {
    if (_rebuildingWorkspaces || !self.currentWorkspace) return;
    NSString *key = [self viewKeyForID:self.currentWorkspace.identity workspace:self.currentWorkspace];
    if (_pendingWorkspaceKey && ![key isEqualToString:_pendingWorkspaceKey]) {
        _pendingWorkspaceKey = nil;
        _pendingPaneID = nil;
    }
    [self scheduleViewStateSave];
}
- (void)scheduleViewStateSave {
    if (!_viewStateDirectory || _closing) return;
    _viewStateDirty = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveViewState) object:nil];
    [self performSelector:@selector(saveViewState) withObject:nil afterDelay:0.15];
}
- (void)saveViewState {
    if (!_viewStateDirty) return;
    _viewStateDirty = NO;
    Workspace *workspace = self.currentWorkspace;
    NSString *key = _pendingWorkspaceKey ?: [self viewKeyForID:workspace.identity workspace:workspace];
    NSString *pane = _pendingWorkspaceKey ? _pendingPaneID : _strip.focusedCard.pane.identity;
    NSMutableDictionary *view = [@{@"version": @1, @"zoom": @(BandFontZoom), @"widths": [_paneWidths copy]} mutableCopy];
    if (key) view[@"workspace"] = key;
    if (key && pane) view[@"pane"] = pane;
    if ([view isEqual:_lastViewState]) return;
    if (BandWriteViewState(_viewStateDirectory, view)) _lastViewState = view;
}
- (void)rebuildWorkspaces {
    NSMutableArray<Workspace *> *workspaces = [_primaryWorkspaces mutableCopy];
    for (SSHWorkspaceConnection *connection in _sshWorkspaces)
        if (connection.workspace) [workspaces addObject:connection.workspace];
    Workspace *preferred = nil;
    if (_viewStateDirectory) for (Workspace *workspace in workspaces) {
        NSString *key = [self viewKeyForID:workspace.identity workspace:workspace];
        if ([key isEqualToString:_pendingWorkspaceKey]) preferred = workspace;
        NSString *themeName = BandReadWorkspaceTheme(_viewStateDirectory, key);
        BandTheme theme = workspace.inheritedTheme;
        workspace.themeName = band_built_in_theme(themeName.UTF8String, &theme) ? themeName : nil;
        workspace.theme = theme;
        for (Pane *pane in workspace.panes) {
            id size = _paneWidths[[self viewKeyForID:pane.identity workspace:workspace]];
            if (![size isKindOfClass:NSArray.class] || [size count] != 2 ||
                ![size[0] isKindOfClass:NSNumber.class] || ![size[1] isKindOfClass:NSNumber.class]) continue;
            const double width = [size[0] doubleValue];
            if (!(width >= 0 && width <= 1)) continue;
            pane.width = width;
            pane.full = [size[1] boolValue];
        }
    }
    _rebuildingWorkspaces = YES;
    [_strip setWorkspaces:workspaces showing:preferred];
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:preferred];
    if (preferred && (!connection || connection.catalog)) {
        const NSUInteger index = [preferred.panes indexOfObjectPassingTest:^BOOL(Pane *pane, NSUInteger index, BOOL *stop) {
            return [pane.identity isEqualToString:self->_pendingPaneID];
        }];
        [_strip focusPane:index == NSNotFound ? 0 : index];
        _pendingWorkspaceKey = nil;
        _pendingPaneID = nil;
    } else if (_restoredSSHWorkspaces && _catalogAvailable && !preferred) {
        _pendingWorkspaceKey = nil;
        _pendingPaneID = nil;
    }
    _rebuildingWorkspaces = NO;
    if (!workspaces.count) _window.title = @"No Workspaces";
    [self updateWorkspaceLocation];
}
- (void)openWorkspaceAppearance {
    Workspace *workspace = self.currentWorkspace;
    if (!workspace) return;
    NSString *defaultTitle = @"Workspace Default";
    const BOOL usesDefault = !workspace.themeName;
    NSMutableArray<NSDictionary *> *choices = [NSMutableArray arrayWithObject:
        @{@"id": @"", @"title": defaultTitle, @"detail": usesDefault ? @"Current theme" : @"",
          @"current": @(usesDefault), @"card": BandThemeCard(defaultTitle, workspace.inheritedTheme, usesDefault)}];
    for (int i = 0; i < band_built_in_theme_count(); ++i) {
        NSString *name = @(band_built_in_theme_name(i));
        BandTheme theme;
        if (!band_built_in_theme(name.UTF8String, &theme)) continue;
        const BOOL current = [workspace.themeName isEqualToString:name];
        NSString *detail = current ? @"Current theme" : theme.light ? @"Light theme" : @"Dark theme";
        [choices addObject:@{@"id": name, @"title": name, @"detail": detail, @"current": @(current), @"card": BandThemeCard(name, theme, current)}];
    }
    if (!_palette) _palette = [CommandPalette new];
    _showingOverview = NO;
    __weak AppDelegate *weakSelf = self;
    [_palette showOver:_window placeholder:@"Find a workspace theme" entries:choices preview:^(NSString *identity) {
        [weakSelf previewWorkspaceTheme:identity in:workspace];
    } run:^(NSString *name) {
        AppDelegate *owner = weakSelf;
        if (owner.currentWorkspace == workspace) [owner applyWorkspaceTheme:(name.length ? name : nil) to:workspace];
    }];
}
- (void)previewWorkspaceTheme:(NSString *)identity in:(Workspace *)workspace {
    NSString *preview = self.currentWorkspace == workspace && ![(workspace.themeName ?: @"") isEqualToString:identity] ?
        identity : nil;
    if (workspace.previewThemeID == preview || [workspace.previewThemeID isEqualToString:preview]) return;
    workspace.previewThemeID = preview;
    [_strip refreshAppearanceOfWorkspace:workspace];
}
- (BOOL)applyWorkspaceTheme:(NSString *)name to:(Workspace *)workspace {
    if (![_strip.workspaces containsObject:workspace]) return NO;
    BandTheme theme = workspace.inheritedTheme;
    if (name && !band_built_in_theme(name.UTF8String, &theme)) return NO;
    NSString *key = [self viewKeyForID:workspace.identity workspace:workspace];
    NSError *error = nil;
    if (!BandWriteWorkspaceTheme(_viewStateDirectory, key, name, &error)) {
        [self report:error.localizedDescription ?: @"Band could not save this workspace’s theme."];
        return NO;
    }
    workspace.themeName = name;
    workspace.theme = theme;
    workspace.previewThemeID = nil;
    [_strip refreshAppearanceOfWorkspace:workspace];
    return YES;
}
- (void)updateSSHState:(WorkspaceSSHState)state forWorkspaces:(NSArray<Workspace *> *)workspaces {
    BOOL changed = NO;
    for (Workspace *workspace in workspaces) {
        if (workspace.sshState == state) continue;
        workspace.sshState = state;
        changed = YES;
    }
    if (changed) [_sidebar reload];
}
- (void)updateWorkspaceLocation {
    if (!_window) return;
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:self.currentWorkspace];
    if (connection) {
        NSString *host = connection.ssh.profile[@"host"];
        _window.subtitle = connection.connected ? host :
            [(connection.error ? @"Disconnected · " : @"Connecting · ") stringByAppendingString:host];
        _window.contentView.toolTip = connection.error;
    } else {
        _window.subtitle = _primarySubtitle;
        if (!self.remoteHost) _window.contentView.toolTip = nil;
    }
    _newToolbarItem.label = self.currentWorkspace ? @"New Pane" : @"New Workspace";
    _newToolbarItem.toolTip = _newToolbarItem.label;
}
- (void)report:(NSString *)error {
    if (self.serviceTest || self.forwardedTest) { [self finishSelfTest:error ?: @"Unknown session service error"]; return; }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Band could not do that"; alert.informativeText = error;
    [alert beginSheetModalForWindow:_window completionHandler:nil];
}
- (void)perform:(NSString *)method fields:(NSDictionary *)fields then:(void (^)(void))then {
    if (_mutationInFlight || (!_catalogAvailable && !self.serviceTest)) return;
    _mutationInFlight = YES;
    [_service perform:method fields:fields completion:^(NSDictionary *catalog, NSString *error) {
        _mutationInFlight = NO;
        _lastMutation = NSProcessInfo.processInfo.systemUptime;
        [self.sshSession refresh];
        if (!catalog) {
            if (self.remoteHost && !self.forwardedTest) {
                _catalogAvailable = NO;
                if (!self.sshSession) [self refreshStartingLocalService:NO reconnect:NO];
            }
            [self report:error ?: @"The session service returned no catalog."];
            return;
        }
        [self apply:catalog];
        if (then) then();
    }];
}
- (void)perform:(NSString *)method fields:(NSDictionary *)fields inWorkspace:(Workspace *)workspace then:(void (^)(void))then {
    if (![self availableServiceForWorkspace:workspace]) return;
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:workspace];
    if (!connection) { [self perform:method fields:fields then:then]; return; }
    if (connection.mutating) return;
    connection.mutating = YES;
    [connection.ssh.service perform:method fields:fields completion:^(NSDictionary *catalog, NSString *error) {
        connection.mutating = NO;
        connection.lastMutation = NSProcessInfo.processInfo.systemUptime;
        if (self->_closing || ![self->_sshWorkspaces containsObject:connection]) return;
        [connection.ssh refresh];
        if (!catalog) {
            [self report:error ?: @"The session service returned no catalog."];
            return;
        }
        [self applyEmbeddedCatalog:catalog to:connection];
        if (then) then();
    }];
}
- (void)updateSSH:(NSDictionary *)catalog added:(NSSet<NSString *> *)added error:(NSString *)error readAt:(NSTimeInterval)readAt {
    if (added.count) [_forwardedTerminals unionSet:added];
    if (_mutationInFlight || readAt < _lastMutation) return;
    if (!catalog) {
        _catalogAvailable = NO;
        [self updateSSHState:WorkspaceSSHDisconnected forWorkspaces:_primaryWorkspaces];
        _primarySubtitle = [@"Disconnected · " stringByAppendingString:self.remoteHost];
        if ([error containsString:@"Permission denied"] || [error containsString:@"Host key verification failed"])
            _primarySubtitle = [@"SSH authentication required · " stringByAppendingString:self.remoteHost];
        else if ([error containsString:@"No route to host"])
            error = [error stringByAppendingString:@"\nCheck Band Preview under System Settings → Privacy & Security → Local Network."];
        [self updateWorkspaceLocation];
        _window.contentView.toolTip = error;
        return;
    }
    _primarySubtitle = self.remoteHost;
    [self updateWorkspaceLocation];
    _window.contentView.toolTip = nil;
    if (self.chooseRemoteWorkspace && !_workspaceScope) {
        _hostCatalog = catalog;
        if (self.forwardedTest) [self testWorkspaceTakeover:catalog];
        else if (!_choosingWorkspace) {
            NSString *preferred = self.preferredWorkspaceID;
            self.preferredWorkspaceID = nil;
            NSArray *workspaces = [catalog[@"workspaces"] isKindOfClass:NSArray.class] ? catalog[@"workspaces"] : @[];
            for (id workspace in workspaces) {
                if (preferred && [workspace isKindOfClass:NSDictionary.class] && [workspace[@"id"] isEqual:preferred]) {
                    [self openWorkspaceScope:preferred catalog:catalog];
                    break;
                }
            }
            if (!_workspaceScope) [self chooseWorkspaceFromCatalog:catalog];
        }
        return;
    }
    _catalogAvailable = YES;
    if (!_rememberedSSH && !self.forwardedTest && !self.snapshot) {
        _rememberedSSH = YES;
        [self rememberSSHProfile:self.sshSession.profile];
    }
    if (![[self scopedCatalog:catalog] isEqual:_lastCatalog]) [self apply:catalog];
    else [self updateSSHState:WorkspaceSSHConnected forWorkspaces:_primaryWorkspaces];
    Workspace *selectedWorkspace = _workspaceScope ? _strip.workspaces.firstObject : nil;
    if (!self.forwardedTest && !self.snapshot && selectedWorkspace.name.length &&
        ![_rememberedWorkspaceName isEqualToString:selectedWorkspace.name]) {
        _rememberedWorkspaceName = [selectedWorkspace.name copy];
        [self rememberSSHWorkspace:selectedWorkspace profile:self.sshSession.profile];
    }
    [self takeAvailableWorkspacePanes];
    if (_forwardedTerminals.count) {
        for (Pane *pane in self.allPanes) {
            if (![_forwardedTerminals containsObject:pane.identity]) continue;
            [pane watch];
            TerminalView *terminal = [_strip cardForPane:pane].terminal;
            [terminal recheckForwardedAttachment];
        }
    }
    [_forwardedTerminals removeAllObjects];
}
- (void)testWorkspaceTakeover:(NSDictionary *)catalog {
    NSArray *workspaces = catalog[@"workspaces"];
    NSDictionary *chosen = workspaces.firstObject;
    if (workspaces.count != 2 || ![chosen[@"name"] isEqual:@"Renamed takeover test"] ||
        ![chosen[@"id"] isEqual:self.preferredWorkspaceID] || [chosen[@"terminals"] count] != 2) {
        [self finishSelfTest:@"the workspace takeover test requires its isolated two-workspace catalog"]; return;
    }
    [self openWorkspaceScope:self.preferredWorkspaceID catalog:catalog];
    [self wait:@"both selected terminals connected" until:^BOOL {
        NSArray<PaneCard *> *cards = self->_strip.allCards;
        return self->_strip.workspaces.count == 1 && cards.count == 2 &&
            cards[0].terminal.live && cards[1].terminal.live;
    } then:^{
        puts("TAKEOVER READY"); fflush(stdout);
        [self wait:@"Linux to take back both live panes" until:^BOOL {
            for (PaneCard *card in self->_strip.allCards)
                if (![card.terminal.status isEqualToString:@"Open in another window"]) return NO;
            return self->_strip.allCards.count == 2;
        } then:^{ [self finishSelfTest:nil]; }];
    }];
}
- (void)chooseWorkspaceFromCatalog:(NSDictionary *)catalog {
    if (![catalog[@"workspaces"] isKindOfClass:NSArray.class] || ![catalog[@"workspaces"] count]) {
        _window.title = @"No Workspaces";
        return;
    }
    _choosingWorkspace = YES;
    [self chooseWorkspaceFromCatalog:catalog host:self.remoteHost completion:^(NSString *identity) {
        self->_choosingWorkspace = NO;
        if (!identity) { [self->_window close]; return; }
        [self openWorkspaceScope:identity catalog:self->_hostCatalog];
    }];
}
- (void)chooseWorkspaceFromCatalog:(NSDictionary *)catalog host:(NSString *)host completion:(void (^)(NSString *identity))completion {
    NSArray *workspaces = [catalog[@"workspaces"] isKindOfClass:NSArray.class] ? catalog[@"workspaces"] : @[];
    NSPopUpButton *choices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 300, 26)];
    for (id workspace in workspaces) {
        if (![workspace isKindOfClass:NSDictionary.class] || !BandValidSessionIdentity(workspace[@"id"]) ||
            ![workspace[@"name"] isKindOfClass:NSString.class]) continue;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:workspace[@"name"] action:NULL keyEquivalent:@""];
        item.representedObject = workspace[@"id"];
        [choices.menu addItem:item];
    }
    if (!choices.numberOfItems) {
        [self report:[NSString stringWithFormat:@"There are no workspaces on %@.", host]];
        completion(nil);
        return;
    }
    [choices selectItemAtIndex:0];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Open a Workspace on %@", host];
    alert.informativeText = @"The terminals in this workspace move to this window. Their shells keep running on the remote host.";
    alert.accessoryView = choices;
    [alert addButtonWithTitle:@"Open & Take Over Workspace"]; [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        completion(response == NSAlertFirstButtonReturn ? choices.selectedItem.representedObject : nil);
    }];
}
- (void)openWorkspaceScope:(NSString *)identity catalog:(NSDictionary *)catalog {
    if (!identity.length) return;
    _workspaceScope = identity;
    [self.sshSession limitForwardsToWorkspace:identity];
    [self apply:catalog];
    _hostCatalog = nil;
    _takeoverPending = [NSMutableSet new];
    for (Pane *pane in self.allPanes) [_takeoverPending addObject:pane.identity];
    [self takeAvailableWorkspacePanes];
}
- (void)takeAvailableWorkspacePanes {
    [self takeAvailablePanes:_primaryWorkspaces.firstObject.cards pending:_takeoverPending];
}
- (void)takeAvailablePanes:(NSArray<PaneCard *> *)cards pending:(NSMutableSet<NSString *> *)pending {
    if (!pending.count) return;
    for (PaneCard *card in cards) {
        NSString *identity = card.pane.identity;
        if (![pending containsObject:identity]) continue;
        NSString *control = [card.pane.socket.stringByDeletingPathExtension stringByAppendingPathExtension:@"ctl"];
        if (![NSFileManager.defaultManager fileExistsAtPath:control]) continue;
        [pending removeObject:identity];
        [card.terminal attach:YES];
    }
}
- (BOOL)canAddSSHWorkspace { return self.state && !self.remoteHost; }
- (NSString *)sshWorkspaceStoreState {
    NSString *fixture = NSProcessInfo.processInfo.environment[@"BAND_TEST_SSH_RESTORE_STATE"];
    return self.serviceTest && fixture.length ? fixture : self.state;
}
- (BOOL)restoreSSHWorkspaces {
    if (_restoredSSHWorkspaces || !self.canAddSSHWorkspace) return NO;
    _restoredSSHWorkspaces = YES;
    NSArray<NSDictionary *> *profiles = BandOpenSSHWorkspaces(self.sshWorkspaceStoreState);
    for (NSDictionary *profile in profiles) [self addSSHWorkspace:profile restoring:YES];
    return profiles.count != 0;
}
- (SSHWorkspaceConnection *)workspaceConnectionForProfile:(NSDictionary *)profile {
    for (SSHWorkspaceConnection *connection in _sshWorkspaces) {
        NSDictionary *destination = connection.ssh.profile;
        if ([destination[@"host"] isEqual:profile[@"host"]] &&
            [destination[@"directory"] isEqual:profile[@"directory"]] &&
            ((!connection.identity && !profile[@"workspace"]) ||
             [connection.identity isEqual:profile[@"workspace"]])) return connection;
    }
    return nil;
}
- (void)showWorkspace:(Workspace *)workspace {
    NSUInteger index = [_strip.workspaces indexOfObjectIdenticalTo:workspace];
    if (index == NSNotFound) return;
    [_strip showWorkspace:index];
    [_strip focusPane:MAX(0, _strip.focusedIndex)];
}
- (void)addSSHWorkspace:(NSDictionary *)profile restoring:(BOOL)restoring {
    SSHWorkspaceConnection *existing = [self workspaceConnectionForProfile:profile];
    if (existing) {
        if (!restoring && existing.workspace) {
            [self showWorkspace:existing.workspace];
            if (!existing.connected) [existing.ssh reconnect];
        }
        return;
    }
    NSString *error = nil;
    SSHSession *ssh = [[SSHSession alloc] initWithHost:profile[@"host"] directory:profile[@"directory"]
                                       relayRuntime:profile[@"relay"] error:&error];
    if (!ssh) {
        if (restoring) NSLog(@"Band could not restore an SSH workspace: %@", error);
        else [self report:error];
        return;
    }
    SSHWorkspaceConnection *connection = [SSHWorkspaceConnection new];
    connection.ssh = ssh;
    connection.identity = profile[@"workspace"];
    connection.forwarded = [NSMutableSet new];
    if (restoring) {
        Workspace *workspace = [Workspace new];
        workspace.identity = connection.identity;
        workspace.name = profile[@"name"];
        workspace.hostLabel = profile[@"host"];
        workspace.sessionState = ssh.service.state;
        workspace.inheritedTheme = workspace.theme = BandCurrentSettings.theme;
        workspace.panes = [NSMutableArray new];
        connection.workspace = workspace;
    }
    [_sshWorkspaces addObject:connection];
    // Browse the catalog before forwarding any terminals for the workspace.
    [ssh limitForwardsToWorkspace:connection.identity ?: @""];
    __weak AppDelegate *weak = self;
    __weak SSHWorkspaceConnection *weakConnection = connection;
    [ssh start:^(NSDictionary *catalog, NSSet<NSString *> *added, NSString *failure, NSTimeInterval readAt) {
        [weak updateEmbeddedWorkspace:weakConnection catalog:catalog added:added error:failure readAt:readAt];
    }];
}
- (void)updateEmbeddedWorkspace:(SSHWorkspaceConnection *)connection catalog:(NSDictionary *)catalog
                           added:(NSSet<NSString *> *)added error:(NSString *)error readAt:(NSTimeInterval)readAt {
    if (!connection || _closing || ![_sshWorkspaces containsObject:connection]) return;
    if (added.count) [connection.forwarded unionSet:added];
    if (connection.mutating || readAt < connection.lastMutation) return;
    connection.connected = catalog != nil;
    connection.error = error;
    if (connection.workspace)
        [self updateSSHState:(catalog ? WorkspaceSSHConnected : WorkspaceSSHDisconnected) forWorkspaces:@[connection.workspace]];
    if (!catalog) {
        if (!connection.workspace && !connection.choosing) {
            [self removeSSHWorkspace:connection];
            [self report:error ?: @"No workspace catalog available."];
        } else [self updateWorkspaceLocation];
        return;
    }
    if (connection.choosing) { connection.catalog = catalog; return; }
    NSDictionary *scoped = catalogForWorkspace(catalog, connection.identity);
    if (!connection.workspace && (!connection.identity || ![scoped[@"workspaces"] count])) {
        connection.choosing = YES;
        connection.catalog = catalog;
        [self chooseWorkspaceFromCatalog:catalog host:connection.ssh.profile[@"host"] completion:^(NSString *identity) {
            connection.choosing = NO;
            if (!identity) { [self removeSSHWorkspace:connection]; return; }
            NSMutableDictionary *profile = [connection.ssh.profile mutableCopy];
            profile[@"workspace"] = identity;
            SSHWorkspaceConnection *existing = [self workspaceConnectionForProfile:profile];
            if (existing && existing != connection) {
                [self removeSSHWorkspace:connection];
                if (existing.workspace) [self showWorkspace:existing.workspace];
                return;
            }
            NSDictionary *latest = connection.catalog;
            connection.catalog = nil;
            if (![catalogForWorkspace(latest, identity)[@"workspaces"] count]) {
                [self removeSSHWorkspace:connection];
                [self report:@"That workspace was removed before it could be opened."];
                return;
            }
            connection.identity = identity;
            [connection.ssh limitForwardsToWorkspace:identity];
            [self applyEmbeddedCatalog:latest to:connection];
        }];
        return;
    }
    [self applyEmbeddedCatalog:catalog to:connection];
    for (PaneCard *card in connection.workspace.cards) {
        if (![connection.forwarded containsObject:card.pane.identity]) continue;
        [card.pane watch];
        if (![connection.takeover containsObject:card.pane.identity]) [card.terminal recheckForwardedAttachment];
    }
    [connection.forwarded removeAllObjects];
    [self takeAvailablePanes:connection.workspace.cards pending:connection.takeover];
    [self updateWorkspaceLocation];
}
- (void)applyEmbeddedCatalog:(NSDictionary *)catalog to:(SSHWorkspaceConnection *)connection {
    NSDictionary *scoped = catalogForWorkspace(catalog, connection.identity);
    if ([scoped isEqual:connection.catalog]) return;
    const BOOL opening = !connection.workspace;
    NSArray *previous = opening ? @[] : @[connection.workspace];
    NSString *oldName = connection.workspace.name;
    connection.catalog = scoped;
    Workspace *workspace = BandWorkspacesFromCatalog(scoped, connection.ssh.service.state, connection.ssh.profile[@"host"], previous).firstObject;
    if (!workspace) { [self removeSSHWorkspace:connection]; return; }
    workspace.sshState = connection.connected ? WorkspaceSSHConnected : WorkspaceSSHDisconnected;
    connection.workspace = workspace;
    [self rebuildWorkspaces];
    if (opening) {
        NSMutableDictionary *profile = [connection.ssh.profile mutableCopy];
        profile[@"workspace"] = connection.identity;
        profile[@"name"] = workspace.name;
        BandSaveOpenSSHWorkspace(self.sshWorkspaceStoreState, profile);
        [self showWorkspace:connection.workspace];
        connection.takeover = [NSMutableSet setWithArray:[connection.workspace.panes valueForKey:@"identity"]];
        if (connection.connected) [self takeAvailablePanes:connection.workspace.cards pending:connection.takeover];
        if (!self.serviceTest) [self rememberSSHProfile:connection.ssh.profile];
    }
    if (!self.serviceTest && ![oldName isEqualToString:connection.workspace.name])
        [self rememberSSHWorkspace:connection.workspace profile:connection.ssh.profile];
}
- (void)removeSSHWorkspace:(SSHWorkspaceConnection *)connection {
    if (!connection) return;
    const BOOL wasSelected = connection.workspace && connection.workspace == self.currentWorkspace;
    if (connection.workspace) {
        NSMutableDictionary *profile = [connection.ssh.profile mutableCopy];
        profile[@"workspace"] = connection.identity;
        BandForgetOpenSSHWorkspace(self.sshWorkspaceStoreState, profile);
    }
    for (Pane *pane in connection.workspace.panes) [pane stopWatching];
    [_sshWorkspaces removeObjectIdenticalTo:connection];
    [self rebuildWorkspaces];
    if (wasSelected) [self workspaceViewChanged];
    [connection.ssh stop];
}
- (void)detachSSHWorkspace:(id)sender {
    [self removeSSHWorkspace:[self connectionForWorkspace:self.currentWorkspace]];
}
- (NSArray<PaneCard *> *)sshWorkspaceTakeoverTargets {
    Workspace *workspace = self.currentWorkspace;
    if (!(workspace.hostLabel.length || self.remoteHost.length) || ![self availableServiceForWorkspace:workspace]) return @[];
    NSMutableArray<PaneCard *> *targets = [NSMutableArray new];
    for (PaneCard *card in workspace.cards)
        if (card.terminal.inputOwnership == BandInputElsewhere) [targets addObject:card];
    return targets;
}
- (void)takeOverSSHWorkspace:(id)sender {
    for (PaneCard *card in self.sshWorkspaceTakeoverTargets) [card.terminal attach:YES];
}
- (void)openSession:(NSArray<NSString *> *)arguments {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject];
    task.arguments = [@[BandRuntimePath] arrayByAddingObjectsFromArray:arguments];
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) [self report:error.localizedDescription];
}
- (void)openLocalSession:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES; panel.canChooseFiles = NO; panel.canCreateDirectories = YES;
    panel.prompt = @"Open Session";
    panel.message = @"Choose the local Band state directory.";
    NSString *state = NSProcessInfo.processInfo.environment[@"BAND_STATE_DIR"] ?:
        [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/band"];
    panel.directoryURL = [NSURL fileURLWithPath:state isDirectory:YES];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK && panel.URL) [self openSession:@[@"--state", panel.URL.path]];
    }];
}
- (void)findInTerminal:(TerminalView *)terminal {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Find in Terminal";
    _findTerminal = terminal;
    _findField = [NSSearchField new];
    _findField.placeholderString = @"Search scrollback";
    _findField.delegate = self;
    _findField.target = self;
    _findField.action = @selector(nextFindMatch:);
    _findField.sendsWholeSearchString = YES;
    _findStatus = [NSTextField labelWithString:@""];
    _findPrevious = [NSButton buttonWithTitle:@"Previous" target:self action:@selector(previousFindMatch:)];
    _findNext = [NSButton buttonWithTitle:@"Next" target:self action:@selector(nextFindMatch:)];
    _findPrevious.enabled = _findNext.enabled = NO;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[_findPrevious, _findNext, _findStatus]];
    NSStackView *fields = [NSStackView stackViewWithViews:@[_findField, buttons]];
    fields.orientation = NSUserInterfaceLayoutOrientationVertical;
    fields.alignment = NSLayoutAttributeLeading;
    [_findField.widthAnchor constraintEqualToConstant:300].active = YES;
    fields.frame = NSMakeRect(0, 0, 300, fields.fittingSize.height);
    alert.accessoryView = fields;
    [alert addButtonWithTitle:@"Done"].keyEquivalent = @"\033";
    [alert.window setInitialFirstResponder:_findField];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        [terminal endFind];
        self->_findTerminal = nil;
        self->_findField = nil;
        self->_findStatus = nil;
        self->_findPrevious = self->_findNext = nil;
        if (terminal.window == self->_window) [self->_window makeFirstResponder:terminal];
    }];
}
- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object != _findField) return;
    __weak AppDelegate *weak = self;
    [_findTerminal findText:_findField.stringValue update:^(NSString *status, BOOL hasMatches) {
        AppDelegate *owner = weak;
        if (owner) {
            owner->_findStatus.stringValue = status;
            owner->_findPrevious.enabled = owner->_findNext.enabled = hasMatches;
        }
    }];
}
- (void)nextFindMatch:(id)sender { [_findTerminal moveFindMatch:1]; }
- (void)previousFindMatch:(id)sender { [_findTerminal moveFindMatch:-1]; }

- (void)openSSHSession:(id)sender {
    [self editSSHConnectionForWorkspace:NO];
}
- (void)openSSHWorkspace:(id)sender {
    [self editSSHConnectionForWorkspace:YES];
}
- (void)editSSHConnectionForWorkspace:(BOOL)workspaceOnly {
    NSDictionary *profile = self.recentSSHProfiles.firstObject;
    NSString *directory = profile[@"directory"] ?:
        [NSString stringWithFormat:@"/home/%@/.local/state/band", NSUserName()];
    [self showSSHSessionWithHost:profile[@"host"] ?: @"" directory:directory relay:profile[@"relay"] ?: @""
                   workspaceOnly:workspaceOnly message:nil];
}
- (NSArray<NSDictionary *> *)recentSSHProfiles {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *saved = [defaults arrayForKey:@"RecentSSHSessions"];
    // Carry forward the single destination used by older previews.
    if (!saved) saved = @[@{@"host": [defaults stringForKey:@"SSHHost"] ?: @"",
                            @"directory": [defaults stringForKey:@"SSHDirectory"] ?: @"",
                            @"relay": [defaults stringForKey:@"SSHRelay"] ?: @""}];
    NSMutableArray *profiles = [NSMutableArray new];
    for (id entry in saved) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSString *host = entry[@"host"], *directory = entry[@"directory"], *relay = entry[@"relay"];
        if ([host isKindOfClass:NSString.class] && [directory isKindOfClass:NSString.class] &&
            [relay isKindOfClass:NSString.class] && [SSHSession validHost:host directory:directory] &&
            [SSHSession validRelayRuntime:relay]) [profiles addObject:entry];
    }
    return profiles;
}
- (void)rememberSSHProfile:(NSDictionary *)profile {
    NSMutableArray *profiles = [NSMutableArray arrayWithObject:profile];
    for (NSDictionary *saved in self.recentSSHProfiles) {
        if ([profile[@"host"] isEqual:saved[@"host"]] && [profile[@"directory"] isEqual:saved[@"directory"]]) continue;
        [profiles addObject:saved];
        if (profiles.count == 8) break;
    }
    [NSUserDefaults.standardUserDefaults setObject:profiles forKey:@"RecentSSHSessions"];
}
- (NSArray<NSDictionary *> *)recentSSHWorkspaces {
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:@"RecentSSHWorkspaces"];
    NSMutableArray *workspaces = [NSMutableArray new];
    for (id entry in saved) {
        if (![entry isKindOfClass:NSDictionary.class] || !BandValidSessionIdentity(entry[@"workspace"]) ||
            ![entry[@"name"] isKindOfClass:NSString.class]) continue;
        NSString *host = entry[@"host"], *directory = entry[@"directory"], *relay = entry[@"relay"];
        if ([host isKindOfClass:NSString.class] && [directory isKindOfClass:NSString.class] &&
            [relay isKindOfClass:NSString.class] && [SSHSession validHost:host directory:directory] &&
            [SSHSession validRelayRuntime:relay]) [workspaces addObject:entry];
    }
    return workspaces;
}
- (void)rememberSSHWorkspace:(Workspace *)workspace profile:(NSDictionary *)profile {
    NSMutableDictionary *entry = [profile mutableCopy];
    entry[@"workspace"] = workspace.identity;
    entry[@"name"] = workspace.name;
    NSMutableArray *recent = [NSMutableArray arrayWithObject:entry];
    for (NSDictionary *saved in self.recentSSHWorkspaces) {
        if ([saved[@"host"] isEqual:entry[@"host"]] && [saved[@"directory"] isEqual:entry[@"directory"]] &&
            [saved[@"workspace"] isEqual:entry[@"workspace"]]) continue;
        [recent addObject:saved];
        if (recent.count == 8) break;
    }
    [NSUserDefaults.standardUserDefaults setObject:recent forKey:@"RecentSSHWorkspaces"];
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != _recentSSHMenu && menu != _sessionsMenu) return;
    NSArray<NSDictionary *> *profiles = self.recentSSHProfiles;
    [menu removeAllItems];
    if (menu == _sessionsMenu) {
        NSMenuItem *local = [menu addItemWithTitle:@"Open Local Session…" action:@selector(openLocalSession:) keyEquivalent:@""];
        NSMenuItem *remote = [menu addItemWithTitle:@"Open SSH Session…" action:@selector(openSSHSession:) keyEquivalent:@""];
        [menu addItemWithTitle:@"Open SSH Workspace…" action:@selector(openSSHWorkspace:) keyEquivalent:@""].target = self;
        if (self.currentWorkspace && (self.currentWorkspace.hostLabel.length || self.remoteHost.length))
            [menu addItemWithTitle:@"Take Over Workspace" action:@selector(takeOverSSHWorkspace:) keyEquivalent:@""].target = self;
        if ([self connectionForWorkspace:self.currentWorkspace])
            [menu addItemWithTitle:@"Detach SSH Workspace" action:@selector(detachSSHWorkspace:) keyEquivalent:@""].target = self;
        local.target = remote.target = self;
        NSArray *workspaces = self.recentSSHWorkspaces;
        if (workspaces.count) {
            [menu addItem:NSMenuItem.separatorItem];
            for (NSDictionary *workspace in workspaces) {
                BOOL showing = [self workspaceConnectionForProfile:workspace].workspace != nil;
                NSString *title = [NSString stringWithFormat:@"%@ %@ on %@", showing ? @"Show" : @"Take Over", workspace[@"name"], workspace[@"host"]];
                NSMenuItem *item = [menu addItemWithTitle:title action:@selector(openRecentSSHWorkspace:) keyEquivalent:@""];
                item.target = self;
                item.representedObject = workspace;
            }
        }
        if (!profiles.count) return;
        [menu addItem:NSMenuItem.separatorItem];
    }
    for (NSDictionary *profile in profiles) {
        NSString *title = [NSString stringWithFormat:@"%@ · %@", profile[@"host"], profile[@"directory"]];
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(openRecentSSHSession:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = profile;
    }
    if (!menu.numberOfItems) [menu addItemWithTitle:@"No Recent SSH Sessions" action:NULL keyEquivalent:@""];
}
- (void)openRecentSSHWorkspace:(NSMenuItem *)item {
    NSDictionary *profile = item.representedObject;
    if (self.canAddSSHWorkspace) { [self addSSHWorkspace:profile restoring:NO]; return; }
    NSString *relay = profile[@"relay"];
    NSArray *arguments = relay.length ? @[@"--ssh-relay", profile[@"host"], profile[@"directory"], relay] :
        @[@"--ssh", profile[@"host"], profile[@"directory"]];
    [self openSession:[arguments arrayByAddingObjectsFromArray:@[@"--workspace-id", profile[@"workspace"]]]];
}
- (void)openRecentSSHSession:(NSMenuItem *)item {
    NSDictionary *profile = item.representedObject;
    [self openSSHHost:profile[@"host"] directory:profile[@"directory"] relay:profile[@"relay"] workspaceOnly:NO];
}
- (void)openSSHHost:(NSString *)host directory:(NSString *)directory relay:(NSString *)relay workspaceOnly:(BOOL)workspaceOnly {
    if (workspaceOnly && self.canAddSSHWorkspace) {
        [self addSSHWorkspace:@{@"host": host, @"directory": directory, @"relay": relay} restoring:NO];
        return;
    }
    NSArray *arguments = relay.length ? @[@"--ssh-relay", host, directory, relay] : @[@"--ssh", host, directory];
    [self openSession:workspaceOnly ? [arguments arrayByAddingObject:@"--choose-workspace"] : arguments];
}
- (void)showSSHSessionWithHost:(NSString *)hostValue directory:(NSString *)directoryValue
                        relay:(NSString *)relayValue workspaceOnly:(BOOL)workspaceOnly message:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.messageText = workspaceOnly ? @"Open SSH Workspace" : @"Open SSH Session";
    alert.informativeText = message ?: @"Band's session service must already be running on the Linux host.";
    NSTextField *host = [NSTextField textFieldWithString:hostValue];
    host.placeholderString = @"SSH alias or user@host";
    NSTextField *directory = [NSTextField textFieldWithString:directoryValue];
    directory.placeholderString = @"/home/user/.local/state/band";
    NSTextField *relay = [NSTextField textFieldWithString:relayValue];
    relay.placeholderString = @"/home/user/.local/bin/band-session-relay";
    NSStackView *fields = [NSStackView stackViewWithViews:@[
        [NSTextField labelWithString:@"SSH host"], host,
        [NSTextField labelWithString:@"Linux state directory"], directory,
        [NSTextField labelWithString:@"Linux relay executable (optional)"], relay]];
    fields.orientation = NSUserInterfaceLayoutOrientationVertical;
    fields.alignment = NSLayoutAttributeLeading;
    [host.widthAnchor constraintEqualToConstant:300].active = YES;
    [directory.widthAnchor constraintEqualToAnchor:host.widthAnchor].active = YES;
    [relay.widthAnchor constraintEqualToAnchor:host.widthAnchor].active = YES;
    fields.frame = NSMakeRect(0, 0, 300, fields.fittingSize.height);
    alert.accessoryView = fields;
    [alert addButtonWithTitle:workspaceOnly ? @"Choose Workspace" : @"Open Session"]; [alert addButtonWithTitle:@"Cancel"];
    [alert.window setInitialFirstResponder:host];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSCharacterSet *whitespace = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *destination = [host.stringValue stringByTrimmingCharactersInSet:whitespace];
        NSString *path = [directory.stringValue stringByTrimmingCharactersInSet:whitespace];
        NSString *runtime = [relay.stringValue stringByTrimmingCharactersInSet:whitespace];
        NSString *error = nil;
        if (![SSHSession validHost:destination directory:@"/tmp"]) error = @"Enter just the SSH alias or user@host in the host field.";
        else if (![SSHSession validHost:destination directory:path]) error = @"Enter the absolute path to Band’s state directory on Linux, beginning with /.";
        else if (![SSHSession validRelayRuntime:runtime]) error = @"Enter the absolute path to the relay executable on Linux, or leave it empty.";
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showSSHSessionWithHost:destination directory:path relay:runtime workspaceOnly:workspaceOnly message:error];
            });
            return;
        }
        [self openSSHHost:destination directory:path relay:runtime workspaceOnly:workspaceOnly];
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
    for (Workspace *workspace in _primaryWorkspaces) [panes addObjectsFromArray:workspace.panes];
    return panes;
}
- (void)newPane:(id)sender {
    if (!self.state) { [_strip addPane]; return; }
    Workspace *workspace = self.currentWorkspace;
    if (!workspace) return;
    NSSet<Pane *> *before = [NSSet setWithArray:workspace.panes];
    [self perform:@"terminal.create" fields:@{@"identity": workspace.identity, @"title": @"Shell"} inWorkspace:workspace then:^{
        if (self.currentWorkspace != workspace) return;
        for (Pane *pane in workspace.panes) if (![before containsObject:pane]) [self->_strip showPane:pane];
    }];
}
- (void)newHostPane {
    Workspace *workspace = self.currentWorkspace;
    if (![self availableServiceForWorkspace:workspace]) return;
    // The SSH process starts on the workspace's host, whose alias list is
    // independent of this Mac's. The local host chooser only applies here.
    NSArray<NSDictionary *> *hosts = workspace.hostLabel.length ? @[] : BandLocalHosts(self.configPath, self.state);
    if (!hosts.count) {
        [self enterSSHDestinationInWorkspace:workspace initial:@"" message:nil];
        return;
    }

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray new];
    NSMutableDictionary<NSString *, NSDictionary *> *choices = [NSMutableDictionary new];
    for (NSDictionary *host in hosts) {
        NSString *key = [@"host:" stringByAppendingString:host[@"id"]];
        choices[key] = host;
        [entries addObject:@{@"id": key, @"title": host[@"name"], @"detail": host[@"destination"], @"keys": @""}];
    }
    [entries addObject:@{@"id": @"manual", @"title": @"Other SSH Host…", @"detail": @"Enter an SSH alias, hostname or user@host", @"keys": @""}];
    if (!_palette) _palette = [CommandPalette new];
    _showingOverview = NO;
    [_palette showOver:_window placeholder:@"Find an SSH host" entries:entries run:^(NSString *identity) {
        NSDictionary *host = choices[identity];
        if (host) {
            if (NSString *error = [self startHostPane:host inWorkspace:workspace then:nil]) [self report:error];
        } else [self enterSSHDestinationInWorkspace:workspace initial:@"" message:nil];
    }];
}
- (void)enterSSHDestinationInWorkspace:(Workspace *)workspace initial:(NSString *)initial message:(NSString *)message {
    if (![self availableServiceForWorkspace:workspace]) {
        if (message) [self report:message];
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"New Host Pane";
    alert.informativeText = message ?: (workspace.hostLabel.length
        ? [NSString stringWithFormat:@"SSH will start on %@.", workspace.hostLabel]
        : @"Enter an SSH alias, hostname or user@host.");
    NSTextField *destination = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 24)];
    destination.stringValue = initial;
    destination.placeholderString = @"user@host";
    [destination setAccessibilityLabel:@"SSH destination"];
    alert.accessoryView = destination;
    [alert addButtonWithTitle:@"Connect"]; [alert addButtonWithTitle:@"Cancel"];
    [alert.window setInitialFirstResponder:destination];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSString *address = [destination.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *error = [self startHostPane:@{@"destination": address} inWorkspace:workspace then:nil];
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            [self enterSSHDestinationInWorkspace:workspace initial:address message:error];
        });
    }];
}
- (NSString *)startHostPane:(NSDictionary *)host inWorkspace:(Workspace *)workspace then:(void (^)(Pane *))then {
    if (![self availableServiceForWorkspace:workspace]) return @"The workspace is unavailable.";
    NSMutableSet<NSString *> *appIDs = [NSMutableSet new];
    for (Pane *pane in workspace.panes) if (pane.appId) [appIDs addObject:pane.appId];
    NSString *error = nil;
    NSDictionary *request = BandHostPaneRequest(host, appIDs, &error);
    if (!request) return error;
    [self createAppPane:request[@"app"] title:request[@"title"] inWorkspace:workspace then:then];
    return nil;
}
- (Pane *)appPane:(NSString *)identity inWorkspace:(Workspace *)workspace {
    for (Pane *pane in workspace.panes) if ([pane.appId isEqualToString:identity]) return pane;
    return nil;
}
- (void)createAppPane:(NSDictionary *)app title:(NSString *)title inWorkspace:(Workspace *)workspace then:(void (^)(Pane *))then {
    NSDictionary *fields = @{@"identity": workspace.identity, @"title": title, @"app": app};
    [self perform:@"terminal.create" fields:fields inWorkspace:workspace then:^{
        Pane *pane = [self appPane:app[@"id"] inWorkspace:workspace];
        if (!pane) return;
        if (self.currentWorkspace == workspace) [self->_strip showPane:pane];
        if (then) then(pane);
    }];
}
- (void)chooseApplication:(NSString *)identity definition:(NSDictionary *)definition inWorkspace:(Workspace *)workspace then:(void (^)(Pane *))then {
    if (![self availableServiceForWorkspace:workspace]) return;
    Pane *existing = [self appPane:identity inWorkspace:workspace];
    if (existing) {
        if (self.currentWorkspace == workspace) [_strip showPane:existing];
        if (then) then(existing);
        return;
    }
    if (!definition) return;
    NSMutableDictionary *app = [@{@"id": identity, @"command": definition[@"command"]} mutableCopy];
    if ([definition[@"directory"] length]) app[@"directory"] = definition[@"directory"];
    [self createAppPane:app title:definition[@"name"] inWorkspace:workspace then:then];
}
- (void)openApplications {
    Workspace *workspace = self.currentWorkspace;
    if (![self availableServiceForWorkspace:workspace]) return;
    NSArray<NSDictionary *> *definitions = BandAvailableApplications(self.configPath, !workspace.hostLabel.length);
    NSMutableDictionary<NSString *, NSDictionary *> *choices = [NSMutableDictionary new];
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray new];
    for (NSDictionary *definition in definitions) {
        NSString *identity = definition[@"id"];
        choices[identity] = definition;
        Pane *existing = [self appPane:identity inWorkspace:workspace];
        NSString *detail = existing ? @"Open pane" : (definition[@"detail"] ?: definition[@"directory"]);
        [entries addObject:@{@"id": identity, @"title": existing ? existing.name : definition[@"name"], @"detail": detail, @"keys": @""}];
    }
    for (Pane *pane in workspace.panes) {
        if (!pane.appId.length || [pane.appId hasPrefix:@"_"] || choices[pane.appId]) continue;
        [entries addObject:@{@"id": pane.appId, @"title": pane.name, @"detail": @"Open pane", @"keys": @""}];
    }
    if (!entries.count) {
        [self report:@"Add a terminal app to config.conf with an [app.ID] section and a command."];
        return;
    }
    if (!_palette) _palette = [CommandPalette new];
    _showingOverview = NO;
    NSString *placeholder = workspace.hostLabel.length ? [NSString stringWithFormat:@"Find an app on %@", workspace.hostLabel] : @"Find a terminal app";
    [_palette showOver:_window placeholder:placeholder entries:entries run:^(NSString *identity) {
        [self chooseApplication:identity definition:choices[identity] inWorkspace:workspace then:nil];
    }];
}
- (void)newFromToolbar:(id)sender {
    if (self.state && !_strip.workspaces.count) [self newWorkspace:sender];
    else [self newPane:sender];
}
- (void)closeSavedPane:(Pane *)pane {
    [self perform:@"terminal.close" fields:@{@"identity": pane.identity} inWorkspace:[self workspaceForPane:pane] then:nil];
}
- (void)closePane:(id)sender {
    PaneCard *card = _strip.focusedCard;
    if (!card) return;
    if (!self.state) { [_strip removeFocusedPane]; return; }
    // A stopped pane has nothing left to lose.
    if ([card.terminal.status isEqualToString:@"Stopped"]) { [self closeSavedPane:card.pane]; return; }
    [self confirm:[NSString stringWithFormat:@"Close %@?", card.pane.name] detail:@"Its shell and the programs running in it stop." button:@"Close Pane" then:^{ [self closeSavedPane:card.pane]; }];
}
- (void)newWorkspace:(id)sender {
    if (!_catalogAvailable || self.chooseRemoteWorkspace) return;
    [self chooseWorkspaceFolderWithTitle:@"New Workspace" initial:nil host:self.remoteHost completion:^(NSString *folder) {
        [self createWorkspace:folder.lastPathComponent folder:folder];
    }];
}
- (void)changeFolderForWorkspace:(Workspace *)workspace {
    NSString *host = workspace.hostLabel ?: self.remoteHost;
    [self chooseWorkspaceFolderWithTitle:@"Change Workspace Folder" initial:workspace.directory host:host completion:^(NSString *folder) {
        [self changeWorkspace:workspace folder:folder then:nil];
    }];
}
- (void)changeWorkspace:(Workspace *)workspace folder:(NSString *)folder then:(void (^)(void))then {
    [self perform:@"workspace.directory" fields:@{@"identity": workspace.identity, @"project_directory": folder} inWorkspace:workspace then:then];
}
- (void)chooseWorkspaceFolderWithTitle:(NSString *)title initial:(NSString *)initial host:(NSString *)host completion:(void (^)(NSString *folder))completion {
    if (host) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = [NSString stringWithFormat:@"%@ on %@", title, host];
        alert.informativeText = @"Enter the absolute path where new shells should start.";
        NSTextField *folder = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
        folder.placeholderString = @"/home/user/project";
        folder.stringValue = initial ?: @"";
        alert.accessoryView = folder;
        [alert addButtonWithTitle:title]; [alert addButtonWithTitle:@"Cancel"];
        [alert.window setInitialFirstResponder:folder];
        [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
            if (response != NSAlertFirstButtonReturn) return;
            if (![folder.stringValue hasPrefix:@"/"]) { [self report:@"Enter an absolute path on the remote machine."]; return; }
            completion(folder.stringValue);
        }];
        return;
    }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES; panel.canChooseFiles = NO; panel.canCreateDirectories = YES;
    panel.message = @"Choose where new shells should start."; panel.prompt = title;
    if (initial.length) panel.directoryURL = [NSURL fileURLWithPath:initial isDirectory:YES];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK && panel.URL) completion(panel.URL.path);
    }];
}
- (void)rename:(NSString *)method identity:(NSString *)identity title:(NSString *)title inWorkspace:(Workspace *)workspace {
    NSAlert *alert = [NSAlert new];
    alert.messageText = [method hasPrefix:@"terminal."] ? @"Rename Pane" : @"Rename Workspace";
    NSTextField *name = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 24)];
    name.stringValue = title;
    alert.accessoryView = name;
    [alert addButtonWithTitle:@"Rename"]; [alert addButtonWithTitle:@"Cancel"];
    [alert.window setInitialFirstResponder:name];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn)
            [self perform:method fields:@{@"identity": identity, @"title": name.stringValue} inWorkspace:workspace then:nil];
    }];
}
- (void)movePane:(id)sender {
    Pane *pane = _strip.focusedCard.pane;
    Workspace *source = self.currentWorkspace;
    if (!pane || !_catalogAvailable || self.chooseRemoteWorkspace || [self connectionForWorkspace:source]) return;
    NSArray<Workspace *> *workspaces = _primaryWorkspaces;
    NSPopUpButton *destination = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 280, 26)];
    for (Workspace *workspace in workspaces)
        [destination.menu addItem:[[NSMenuItem alloc] initWithTitle:workspace.name action:NULL keyEquivalent:@""]];
    [destination selectItemAtIndex:[workspaces indexOfObjectIdenticalTo:source]];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Move %@ to the end of a workspace", pane.name];
    alert.accessoryView = destination;
    [alert addButtonWithTitle:@"Move"]; [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn || destination.indexOfSelectedItem < 0) return;
        Workspace *workspace = workspaces[destination.indexOfSelectedItem];
        [self perform:@"terminal.move" fields:@{@"identity": pane.identity, @"destination": workspace.identity} inWorkspace:source
            then:^{ [self->_strip showPane:pane]; }];
    }];
}
- (void)createWorkspace:(NSString *)name folder:(NSString *)folder {
    NSSet<Workspace *> *before = [NSSet setWithArray:_primaryWorkspaces];
    [self perform:@"workspace.create_at" fields:@{@"title": name, @"project_directory": folder} then:^{
        for (Workspace *workspace in self->_primaryWorkspaces)
            if (![before containsObject:workspace]) [self showWorkspace:workspace];
    }];
}
- (void)closeWorkspace:(id)sender {
    if (_strip.current < 0) return;
    Workspace *workspace = _strip.workspaces[_strip.current];
    [self confirm:[NSString stringWithFormat:@"Close the workspace %@?", workspace.name]
        detail:[NSString stringWithFormat:@"Its %lu terminals close; their shells and the programs running in them stop.", (unsigned long)workspace.panes.count]
        button:@"Close Workspace" then:^{ [self perform:@"workspace.close" fields:@{@"identity": workspace.identity} inWorkspace:workspace then:nil]; }];
}
// A stopped pane keeps its place and name; the new shell is a new process in the workspace's folder.
- (void)checkOrStartShell:(Pane *)pane {
    if (!pane.forwarded) { [self startNewShell:pane]; return; }
    SessionService *service = [self availableServiceForWorkspace:[self workspaceForPane:pane]];
    if (!service) { [self report:@"Reconnect to the SSH session to check this terminal."]; return; }
    [service terminalStatus:pane.identity completion:^(NSString *status, NSString *error) {
        if ([status isEqualToString:@"stopped"]) {
            [self confirm:@"Start a new shell on the remote host?"
                   detail:@"The session service reports that this terminal has stopped."
                   button:@"Start New Shell" then:^{ [self startNewShell:pane]; }];
        } else if ([status isEqualToString:@"running"]) {
            [[self->_strip cardForPane:pane].terminal attach:NO];
        } else [self report:error ?: @"The session service could not determine whether the remote shell is running."];
    }];
}
- (void)startNewShell:(Pane *)pane {
    [self perform:@"terminal.recover" fields:@{@"identity": pane.identity} inWorkspace:[self workspaceForPane:pane] then:^{
        [pane watch];
        [[self->_strip cardForPane:pane].terminal attach:NO];
    }];
}
// Older services lack revisions and still get a refresh when the window gains focus.
- (void)windowDidBecomeKey:(NSNotification *)notification {
    if (!self.sshSession && !_localWatchPending && _lastCatalog && !self.serviceTest)
        [self refreshStartingLocalService:NO reconnect:NO];
}
- (void)reconnectSession:(id)sender {
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:self.currentWorkspace];
    if (connection) [connection.ssh reconnect];
    else if (self.sshSession) [self.sshSession reconnect];
    else [self refreshStartingLocalService:!self.remoteHost reconnect:YES];
}
- (void)refreshStartingLocalService:(BOOL)start reconnect:(BOOL)reconnect {
    if (_closing || _loadingCatalog) return;
    _loadingCatalog = YES;
    [_service loadCatalogStartingLocalService:start completion:^(NSDictionary *catalog, NSString *revision, NSString *error) {
        _loadingCatalog = NO;
        if (_closing) return;
        BOOL restored = !self.snapshot && [self restoreSSHWorkspaces];
        if (!catalog) {
            _catalogAvailable = NO;
            if (self.remoteHost) [self updateSSHState:WorkspaceSSHDisconnected forWorkspaces:_primaryWorkspaces];
            _primarySubtitle = self.remoteHost ? [@"Disconnected · " stringByAppendingString:self.remoteHost] : @"Session unavailable";
            [self updateWorkspaceLocation];
            if (start || reconnect) [self report:error ?: @"No catalog available."];
            if (_localWatchEstablished) [self retryLocalCatalog];
            if (restored) [self rebuildWorkspaces];
            return;
        }
        _primarySubtitle = self.remoteHost ?: @"This Mac";
        [self updateWorkspaceLocation];
        _catalogAvailable = YES;
        if (![catalog isEqual:_lastCatalog]) [self apply:catalog];
        else if (restored) [self rebuildWorkspaces];
        else if (self.remoteHost) [self updateSSHState:WorkspaceSSHConnected forWorkspaces:_primaryWorkspaces];
        if (reconnect) for (Workspace *workspace in _primaryWorkspaces)
            for (PaneCard *card in workspace.cards) if (!card.terminal.live) [card.terminal attach:NO];
        if (!self.remoteHost && revision.length) [self watchLocalCatalog:revision];
    }];
}
- (void)watchLocalCatalog:(NSString *)revision {
    if (_closing || _localWatchPending) return;
    _localWatchEstablished = YES;
    _localWatchPending = YES;
    SessionService *service = _service;
    __weak AppDelegate *weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *error = nil;
        NSNumber *changed = [service waitForCatalogChange:revision error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            AppDelegate *owner = weak;
            if (!owner || owner->_closing) return;
            owner->_localWatchPending = NO;
            if (!changed) [owner retryLocalCatalog];
            else if (changed.boolValue) [owner refreshStartingLocalService:NO reconnect:NO];
            else [owner watchLocalCatalog:revision];
        });
    });
}
- (void)retryLocalCatalog {
    if (_closing || _localRetryPending) return;
    _localRetryPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        self->_localRetryPending = NO;
        if (!self->_localWatchPending) [self refreshStartingLocalService:NO reconnect:NO];
    });
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(runCommand:)) return [self available:@(band_command_id(int(item.tag)))];
    if (item.action == @selector(takeOverSSHWorkspace:)) return self.sshWorkspaceTakeoverTargets.count != 0;
    if (item.action == @selector(reconnectSession:)) return self.state != nil;
    if (item.action == @selector(newWorkspace:)) return [self available:@"workspace.new"];
    Workspace *workspace = self.currentWorkspace;
    SSHWorkspaceConnection *connection = [self connectionForWorkspace:workspace];
    if (item.action == @selector(detachSSHWorkspace:)) return connection != nil;
    if (item.action == @selector(closeWorkspace:)) return [self availableServiceForWorkspace:workspace] != nil;
    if (item.action == @selector(movePane:)) return !connection && _catalogAvailable && !self.chooseRemoteWorkspace && _strip.focusedCard != nil;
    if (item.action == @selector(closePane:)) return _strip.focusedCard != nil && (!self.state || [self availableServiceForWorkspace:workspace]);
    return YES;
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"sidebar", NSToolbarSidebarTrackingSeparatorItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier, @"sessions", @"new"];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSImageSymbolConfiguration *symbols = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightRegular];
    if ([identifier isEqualToString:@"sessions"]) {
        NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = @"Sessions";
        item.toolTip = @"Open a local or SSH session";
        item.image = [[NSImage imageWithSystemSymbolName:@"server.rack" accessibilityDescription:item.label] imageWithSymbolConfiguration:symbols];
        item.bordered = NO;
        item.showsIndicator = NO;
        _sessionsMenu = [[NSMenu alloc] initWithTitle:item.label];
        _sessionsMenu.delegate = self;
        item.menu = _sessionsMenu;
        [self menuNeedsUpdate:_sessionsMenu];
        return item;
    }
    const BOOL sidebar = [identifier isEqualToString:@"sidebar"];
    if (!sidebar && ![identifier isEqualToString:@"new"]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = sidebar ? @"Toggle Sidebar" : @"New Pane";
    item.toolTip = sidebar ? @"Show or hide the sidebar" : @"New pane";
    item.image = [[NSImage imageWithSystemSymbolName:(sidebar ? @"sidebar.left" : @"plus") accessibilityDescription:item.label] imageWithSymbolConfiguration:symbols];
    item.bordered = NO;
    item.target = sidebar ? (id)_window.contentViewController : self;
    item.action = sidebar ? @selector(toggleSidebar:) : @selector(newFromToolbar:);
    if (!sidebar) _newToolbarItem = item;
    return item;
}
// Keys as the keyboard would send them; a control character is Control with its letter.
- (void)typeSample:(NSString *)text {
    [self typeSample:text inTerminal:self.testTerminal];
}
- (void)typeSample:(NSString *)text inTerminal:(TerminalView *)terminal {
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
    _closing = YES;
    [self saveViewState];
    for (PaneCard *card in _strip.allCards) [card.terminal stop];
    for (SSHWorkspaceConnection *connection in _sshWorkspaces) [connection.ssh stop];
    [self.sshSession stop];
    if (!self.state) [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-mac-%d", getpid()]] error:nil];
}
@end
