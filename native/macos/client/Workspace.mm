#import "Workspace.h"
#import "Common.h"
#import "SessionService.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

@implementation Workspace
- (BandTheme)displayedTheme {
    if (!self.previewThemeID) return self.theme;
    BandTheme theme = self.inheritedTheme;
    band_built_in_theme(self.previewThemeID.UTF8String, &theme);
    return theme;
}
@end

// A workspace's own theme, as the Qt client's Appearance saved it
// (qt/workspace-appearance/ID.json: a snapshot of the colors, so a changed
// theme file does not change it). Read only; without a choice, or with a
// file this does not understand, the workspace has config.conf's theme.
static BandTheme savedTheme(NSString *state, id identity) {
    BandTheme theme = BandCurrentSettings.theme;
    if (![identity isKindOfClass:NSString.class] || [identity rangeOfString:@"^[a-zA-Z0-9_-]{1,64}$" options:NSRegularExpressionSearch].location == NSNotFound) return theme;
    NSString *path = [[state stringByAppendingPathComponent:@"qt/workspace-appearance"] stringByAppendingPathComponent:[identity stringByAppendingPathExtension:@"json"]];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length || data.length > 80 * 1024) return theme;
    NSDictionary *choice = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![choice isKindOfClass:NSDictionary.class] || [choice[@"default"] isEqual:@YES]) return theme;
    NSString *colors = [choice[@"theme"] isKindOfClass:NSDictionary.class] ? choice[@"theme"][@"colors"] : nil;
    BandTheme own;
    if ([colors isKindOfClass:NSString.class] && band_theme_parse(colors.UTF8String, &own)) theme = own;
    return theme;
}

static NSString *hostPaneDestination(id command) {
    // The Qt host launcher stores a quoted destination before any optional remote command.
    NSString *prefix = @"ssh -t -- '";
    if (![command isKindOfClass:NSString.class] || ![command hasPrefix:prefix]) return nil;
    NSString *arguments = [command substringFromIndex:prefix.length];
    const NSUInteger close = [arguments rangeOfString:@"'"].location;
    if (!close || close > 255) return nil;
    NSString *destination = [arguments substringToIndex:close];
    return [destination rangeOfString:@"^[A-Za-z0-9_@.:%\\[\\]-]+$" options:NSRegularExpressionSearch].location == NSNotFound ? nil : destination;
}

NSArray<Workspace *> *BandWorkspacesFromCatalog(NSDictionary *catalog, NSString *state, NSString *host, NSArray<Workspace *> *previous) {
    const BOOL forwarded = host.length != 0;
    NSMutableDictionary<NSString *, Workspace *> *knownWorkspaces = [NSMutableDictionary new];
    NSMutableDictionary<NSString *, Pane *> *knownPanes = [NSMutableDictionary new];
    for (Workspace *workspace in previous) {
        if (workspace.identity) knownWorkspaces[workspace.identity] = workspace;
        for (Pane *pane in workspace.panes) if (pane.identity) knownPanes[pane.identity] = pane;
    }
    NSMutableArray<Workspace *> *workspaces = [NSMutableArray new];
    NSMutableSet<NSString *> *seen = [NSMutableSet new];
    NSArray *entries = [catalog[@"workspaces"] isKindOfClass:NSArray.class] ? catalog[@"workspaces"] : @[];
    for (NSDictionary *entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSString *identity = entry[@"id"];
        if (!BandValidSessionIdentity(identity) || [seen containsObject:identity]) continue;
        [seen addObject:identity];
        Workspace *workspace = knownWorkspaces[identity] ?: [Workspace new];
        workspace.identity = identity;
        workspace.sessionState = state;
        workspace.hostLabel = host;
        workspace.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"Workspace";
        workspace.directory = [entry[@"directory"] isKindOfClass:NSString.class] ? entry[@"directory"] : nil;
        workspace.inheritedTheme = forwarded ? BandCurrentSettings.theme : savedTheme(state, identity);
        workspace.theme = workspace.inheritedTheme;
        NSMutableArray<Pane *> *panes = [NSMutableArray new];
        NSArray *terminals = [entry[@"terminals"] isKindOfClass:NSArray.class] ? entry[@"terminals"] : @[];
        for (NSDictionary *terminal in terminals) {
            if (![terminal isKindOfClass:NSDictionary.class]) continue;
            NSString *terminalId = terminal[@"id"], *name = terminal[@"name"];
            if (!BandValidSessionIdentity(terminalId) || [seen containsObject:terminalId]) continue;
            [seen addObject:terminalId];
            Pane *pane = knownPanes[terminalId];
            if (!pane) {
                pane = [Pane new];
                pane.identity = terminalId;
                pane.forwarded = forwarded;
                pane.socket = [state stringByAppendingPathComponent:[terminalId stringByAppendingPathExtension:@"sock"]];
            }
            NSString *newName = [name isKindOfClass:NSString.class] && name.length ? name : @"Terminal";
            NSString *oldApp = pane.appId, *oldDestination = pane.sshDestination;
            NSDictionary *app = terminal[@"app"];
            pane.appId = [app isKindOfClass:NSDictionary.class] && [app[@"id"] isKindOfClass:NSString.class] ? app[@"id"] : nil;
            pane.sshDestination = pane.hostPane ? hostPaneDestination(app[@"command"]) : nil;
            const BOOL changed = ![pane.savedName isEqualToString:newName] ||
                (oldApp != pane.appId && ![oldApp isEqualToString:pane.appId]) ||
                (oldDestination != pane.sshDestination && ![oldDestination isEqualToString:pane.sshDestination]);
            pane.savedName = newName;
            // Following a runtime's facts attaches nothing: every pane is described, in every workspace.
            [pane watch];
            if (changed) [NSNotificationCenter.defaultCenter postNotificationName:PaneFactsChanged object:pane];
            [panes addObject:pane];
        }
        workspace.panes = panes;
        [workspaces addObject:workspace];
    }
    return workspaces;
}
