#import "SessionService.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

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
    strlcpy(address.sun_path, [_state stringByAppendingPathComponent:@"service.rpc"].fileSystemRepresentation, sizeof(address.sun_path));
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(fd); *error = @"The session service is not running; open Band once to start it."; return nil; }
    // Starting shells takes a moment; a service that never answers is an error.
    timeval timeout{20, 0}; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    NSMutableData *reply = [NSMutableData new];
    size_t sent = 0;
    while (sent < request.length) { const ssize_t n = write(fd, static_cast<const char *>(request.bytes) + sent, request.length - sent); if (n <= 0) break; sent += n; }
    if (sent == request.length) {
        char buffer[65536]; ssize_t count;
        while ((count = read(fd, buffer, sizeof(buffer))) > 0) { [reply appendBytes:buffer length:count]; if (buffer[count - 1] == '\n' || reply.length > 1024 * 1024) break; }
    }
    close(fd);
    NSDictionary *answer = reply.length ? [NSJSONSerialization JSONObjectWithData:reply options:0 error:nil] : nil;
    if (![answer isKindOfClass:NSDictionary.class]) { *error = @"The session service gave no answer."; return nil; }
    if (![answer[@"ok"] isEqual:@YES]) { *error = [answer[@"error"] isKindOfClass:NSString.class] ? answer[@"error"] : @"The session service refused the request."; return nil; }
    return answer;
}
- (NSDictionary *)readCatalog:(NSString **)error {
    NSDictionary *answer = [self send:@{@"method": @"catalog.read"} error:error];
    NSDictionary *catalog = answer[@"data"];
    if (answer && ![catalog isKindOfClass:NSDictionary.class]) { *error = @"The session service gave no workspace catalog."; return nil; }
    return catalog;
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
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(catalog, catalog ? nil : error); });
    });
}
@end
