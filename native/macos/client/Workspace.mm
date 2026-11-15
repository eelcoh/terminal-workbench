#import "Workspace.h"
#import "Common.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

@implementation Workspace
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

NSArray<Workspace *> *BandWorkspacesFromCatalog(NSDictionary *catalog, NSString *state, NSArray<Workspace *> *previous) {
    NSMutableDictionary<NSString *, Workspace *> *knownWorkspaces = [NSMutableDictionary new];
    NSMutableDictionary<NSString *, Pane *> *knownPanes = [NSMutableDictionary new];
    for (Workspace *workspace in previous) {
        if (workspace.identity) knownWorkspaces[workspace.identity] = workspace;
        for (Pane *pane in workspace.panes) if (pane.identity) knownPanes[pane.identity] = pane;
    }
    NSMutableArray<Workspace *> *workspaces = [NSMutableArray new];
    NSArray *entries = [catalog[@"workspaces"] isKindOfClass:NSArray.class] ? catalog[@"workspaces"] : @[];
    for (NSDictionary *entry in entries) {
        NSString *identity = entry[@"id"];
        if (![entry isKindOfClass:NSDictionary.class] || ![identity isKindOfClass:NSString.class]) continue;
        Workspace *workspace = knownWorkspaces[identity] ?: [Workspace new];
        workspace.identity = identity;
        workspace.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"Workspace";
        workspace.theme = savedTheme(state, identity);
        NSMutableArray<Pane *> *panes = [NSMutableArray new];
        for (NSDictionary *terminal in entry[@"terminals"]) {
            NSString *terminalId = terminal[@"id"], *name = terminal[@"name"];
            if (![terminalId isKindOfClass:NSString.class]) continue;
            Pane *pane = knownPanes[terminalId];
            if (!pane) {
                pane = [Pane new];
                pane.identity = terminalId;
                pane.socket = [state stringByAppendingPathComponent:[terminalId stringByAppendingPathExtension:@"sock"]];
            }
            pane.savedName = [name isKindOfClass:NSString.class] && name.length ? name : @"Terminal";
            NSDictionary *app = terminal[@"app"];
            pane.appId = [app isKindOfClass:NSDictionary.class] && [app[@"id"] isKindOfClass:NSString.class] ? app[@"id"] : nil;
            // Following a runtime's facts attaches nothing: every pane is described, in every workspace.
            [pane watch];
            [panes addObject:pane];
        }
        workspace.panes = panes;
        [workspaces addObject:workspace];
    }
    return workspaces;
}
