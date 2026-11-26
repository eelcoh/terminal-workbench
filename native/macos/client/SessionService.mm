#import "SessionService.h"
#import "Common.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

BOOL BandValidSessionIdentity(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *identity = value;
    return identity.length > 0 && identity.length <= 40 &&
        [identity rangeOfString:@"[^a-zA-Z0-9_-]" options:NSRegularExpressionSearch].location == NSNotFound;
}

@implementation SessionService {
    dispatch_queue_t _queue;
    // The service's own launch configuration, which a changing request must
    // name back (it refuses a caller that assumes another runtime or folder).
    NSString *_runtime, *_cwd;
}
- (instancetype)initWithState:(NSString *)state {
    self = [super init];
    _state = state;
    _queue = dispatch_queue_create("band.session-service", DISPATCH_QUEUE_SERIAL);
    return self;
}
- (NSDictionary *)send:(NSDictionary *)message error:(NSString **)error {
    NSMutableDictionary *body = [message mutableCopy];
    body[@"protocol"] = @1;
    NSMutableData *request = [[NSJSONSerialization dataWithJSONObject:body options:0 error:nil] mutableCopy];
    [request appendBytes:"\n" length:1];
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    if (strlcpy(address.sun_path, [_state stringByAppendingPathComponent:@"service.rpc"].fileSystemRepresentation,
                sizeof(address.sun_path)) >= sizeof(address.sun_path)) {
        *error = @"The session service socket path is too long.";
        return nil;
    }
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || connect(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) {
        if (fd >= 0) close(fd);
        *error = @"Cannot reach the session service.";
        return nil;
    }
    // Starting shells takes a moment; a service that never answers is an error.
    const timeval timeout{20, 0};
    const int noSignal = 1;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal));
    NSMutableData *reply = [NSMutableData new];
    size_t sent = 0;
    while (sent < request.length) { const ssize_t n = write(fd, static_cast<const char *>(request.bytes) + sent, request.length - sent); if (n <= 0) break; sent += n; }
    if (sent == request.length) {
        char buffer[65536]; ssize_t count;
        while ((count = read(fd, buffer, sizeof(buffer))) > 0) { [reply appendBytes:buffer length:count]; if (buffer[count - 1] == '\n' || reply.length > 1024 * 1024) break; }
    }
    close(fd);
    NSDictionary *answer = reply.length <= 1024 * 1024 ? [NSJSONSerialization JSONObjectWithData:reply options:0 error:nil] : nil;
    if (![answer isKindOfClass:NSDictionary.class]) { *error = @"The session service gave no answer."; return nil; }
    if (![answer[@"protocol"] isEqual:@1]) { *error = @"Incompatible session service protocol."; return nil; }
    if (![answer[@"ok"] isEqual:@YES]) { *error = [answer[@"error"] isKindOfClass:NSString.class] ? answer[@"error"] : @"The session service refused the request."; return nil; }
    return answer;
}
- (NSDictionary *)readCatalogSnapshot:(NSString **)error {
    NSDictionary *answer = [self send:@{@"method": @"catalog.read"} error:error];
    NSDictionary *catalog = answer[@"data"];
    if (answer && ![catalog isKindOfClass:NSDictionary.class]) { *error = @"The session service gave no workspace catalog."; return nil; }
    return answer;
}
- (NSNumber *)waitForCatalogChange:(NSString *)revision error:(NSString **)error {
    NSDictionary *answer = [self send:@{@"method": @"catalog.watch", @"revision": revision} error:error];
    if ([answer[@"changed"] isKindOfClass:NSNumber.class]) return answer[@"changed"];
    if (answer) *error = @"The session service gave no catalog change status.";
    return nil;
}
- (void)loadCatalogStartingLocalService:(BOOL)start completion:(void (^)(NSDictionary *, NSString *, NSString *))completion {
    dispatch_async(_queue, ^{
        self->_runtime = nil;
        self->_cwd = nil;
        NSString *error = nil;
        NSDictionary *reply = [self readCatalogSnapshot:&error];
        if (!reply && start) {
            NSDictionary *health = [self send:@{@"method": @"health"} error:&error];
            if (health) {
                NSDictionary *request = @{@"method": @"initialize", @"runtime": health[@"runtime_binary"] ?: @"",
                                          @"cwd": health[@"directory"] ?: @""};
                NSDictionary *initialized = [self send:request error:&error];
                if (initialized) {
                    reply = [self readCatalogSnapshot:&error];
                    if (!reply && [initialized[@"data"] isKindOfClass:NSDictionary.class]) reply = initialized;
                }
            } else {
                NSTask *task = [NSTask new];
                task.executableURL = [NSURL fileURLWithPath:BandRuntimePath];
                task.arguments = @[@"session-init", self.state, NSHomeDirectory()];
                task.standardInput = NSFileHandle.fileHandleWithNullDevice;
                task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
                NSPipe *log = [NSPipe pipe];
                task.standardError = log;
                NSError *launchError = nil;
                if ([task launchAndReturnError:&launchError]) {
                    NSData *data = [log.fileHandleForReading readDataToEndOfFile];
                    [task waitUntilExit];
                    reply = [self readCatalogSnapshot:&error];
                    if (!reply && data.length)
                        error = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: error;
                } else error = launchError.localizedDescription;
            }
        }
        NSString *revision = [reply[@"revision"] isKindOfClass:NSString.class] ? reply[@"revision"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(reply[@"data"], revision, reply ? nil : error); });
    });
}
- (void)perform:(NSString *)method fields:(NSDictionary *)fields completion:(void (^)(NSDictionary *, NSString *))completion {
    dispatch_async(_queue, ^{
        NSString *error = nil; NSDictionary *catalog = nil;
        if (!self->_runtime) {
            // health reads only; it tells which runtime and folder the service was started with.
            NSDictionary *health = [self send:@{@"method": @"health"} error:&error];
            if ([health[@"runtime_binary"] isKindOfClass:NSString.class] && [health[@"directory"] isKindOfClass:NSString.class]) { self->_runtime = health[@"runtime_binary"]; self->_cwd = health[@"directory"]; }
            else if (health) error = @"The session service did not name its runtime.";
        }
        if (self->_runtime) {
            NSMutableDictionary *message = [fields ?: @{} mutableCopy];
            message[@"method"] = method; message[@"runtime"] = self->_runtime; message[@"cwd"] = self->_cwd;
            if (!message[@"identity"]) message[@"identity"] = @"";
            if (!message[@"title"]) message[@"title"] = @"";
            NSDictionary *answer = [self send:message error:&error];
            catalog = [answer[@"data"] isKindOfClass:NSDictionary.class] ? answer[@"data"] : nil;
            if (answer && !catalog) error = @"The session service answered without a catalog.";
            if (!catalog) { self->_runtime = nil; self->_cwd = nil; }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(catalog, catalog ? nil : error); });
    });
}
- (void)terminalStatus:(NSString *)identity completion:(void (^)(NSString *, NSString *))completion {
    dispatch_async(_queue, ^{
        NSString *error = nil;
        NSDictionary *reply = [self send:@{@"method": @"terminal.status", @"identity": identity} error:&error];
        NSString *status = [reply[@"state"] isKindOfClass:NSString.class] ? reply[@"state"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(status, error); });
    });
}
@end
