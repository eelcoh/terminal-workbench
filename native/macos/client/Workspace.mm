#import "Workspace.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

@implementation Workspace
@end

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
