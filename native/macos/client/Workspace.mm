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

NSArray<Workspace *> *BandSavedWorkspaces(NSString *state, NSString **error) {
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
        workspace.theme = savedTheme(state, entry[@"id"]);
        workspace.panes = [NSMutableArray new];
        for (NSDictionary *terminal in entry[@"terminals"]) {
            NSString *identity = terminal[@"id"], *name = terminal[@"name"];
            if (![identity isKindOfClass:NSString.class]) continue;
            Pane *pane = [Pane new];
            pane.savedName = [name isKindOfClass:NSString.class] && name.length ? name : @"Terminal";
            pane.socket = [state stringByAppendingPathComponent:[identity stringByAppendingPathExtension:@"sock"]];
            NSDictionary *app = terminal[@"app"];
            if ([app isKindOfClass:NSDictionary.class] && [app[@"id"] isKindOfClass:NSString.class]) pane.appId = app[@"id"];
            // Following a runtime's facts attaches nothing: every pane is described, in every workspace.
            [pane watch];
            [workspace.panes addObject:pane];
        }
        [workspaces addObject:workspace];
    }
    return workspaces;
}
