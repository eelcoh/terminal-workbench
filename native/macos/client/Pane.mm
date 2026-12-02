#import "Pane.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

NSNotificationName const PaneFactsChanged = @"PaneFactsChanged";

// One subscription: a request line, then frames of one kind (a kind byte, a
// big-endian length, the payload). Anything else ends it.
@interface PaneFeed : NSObject
- (instancetype)initWithRequest:(NSString *)request kind:(uint8_t)kind payload:(BOOL (^)(NSData *))payload lost:(void (^)(void))lost;
- (void)open:(NSString *)control;
- (void)close;
@end

@implementation PaneFeed {
    NSString *_request;
    uint8_t _kind;
    BOOL (^_payload)(NSData *);
    void (^_lost)(void);
    NSMutableData *_buffer;
    dispatch_source_t _source;
    int _fd, _tries;
}
- (instancetype)initWithRequest:(NSString *)request kind:(uint8_t)kind payload:(BOOL (^)(NSData *))payload lost:(void (^)(void))lost {
    self = [super init];
    _request = request; _kind = kind; _payload = payload; _lost = lost; _fd = -1;
    return self;
}
- (void)open:(NSString *)control {
    if (_fd >= 0) return;
    // A runtime that has just been started opens its endpoint a moment later.
    if (![NSFileManager.defaultManager fileExistsAtPath:control]) {
        if (++_tries > 60) return;
        __weak PaneFeed *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [weak open:control]; });
        return;
    }
    sockaddr_un address{}; address.sun_family = AF_UNIX;
    if (strlcpy(address.sun_path, control.fileSystemRepresentation, sizeof(address.sun_path)) >= sizeof(address.sun_path)) return;
    _fd = socket(AF_UNIX, SOCK_STREAM, 0);
    const int noSignal = 1;
    setsockopt(_fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal));
    const char *request = _request.UTF8String;
    if (connect(_fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0 || write(_fd, request, strlen(request)) != ssize_t(strlen(request))) { [self close]; return; }
    _buffer = [NSMutableData new];
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _fd, 0, dispatch_get_main_queue());
    __weak PaneFeed *weak = self;
    dispatch_source_set_event_handler(_source, ^{ [weak drain]; });
    dispatch_resume(_source);
}
- (void)drain {
    uint8_t bytes[4096];
    const ssize_t count = read(_fd, bytes, sizeof(bytes));
    if (count <= 0) { [self close]; _lost(); return; }
    [_buffer appendBytes:bytes length:count];
    while (_buffer.length >= 5) {
        const uint8_t *head = static_cast<const uint8_t *>(_buffer.bytes);
        const size_t size = (size_t(head[1]) << 24) | (size_t(head[2]) << 16) | (size_t(head[3]) << 8) | head[4];
        if (head[0] != _kind || size > 32768) { [self close]; _lost(); return; }
        if (_buffer.length < 5 + size) return;
        NSData *payload = [_buffer subdataWithRange:NSMakeRange(5, size)];
        [_buffer replaceBytesInRange:NSMakeRange(0, 5 + size) withBytes:nullptr length:0];
        if (!_payload(payload)) { [self close]; _lost(); return; }
    }
}
- (void)close {
    if (_source) { dispatch_source_cancel(_source); _source = nil; }
    if (_fd >= 0) { ::close(_fd); _fd = -1; }
    _tries = 0;
}
- (void)dealloc { [self close]; }
@end

@implementation Pane {
    PaneFeed *_context, *_watch;
    uint8_t _agentTag, _stateTag;
}
- (instancetype)init {
    self = [super init];
    _process = _cwd = _repository = _branch = _worktree = @"";
    _agentTag = 255;
    __weak Pane *weak = self;
    // CTX2: the foreground program's folder and Git state. WAT4: an agent, its
    // state and the foreground executable's name.
    _context = [[PaneFeed alloc] initWithRequest:@"CTX2\n" kind:10 payload:^BOOL(NSData *payload) { return [weak context:payload]; } lost:^{ [weak clearContext]; }];
    _watch = [[PaneFeed alloc] initWithRequest:@"WAT4\n" kind:6 payload:^BOOL(NSData *payload) { return [weak agentFrame:payload]; } lost:^{ [weak clearAgent]; }];
    return self;
}
- (void)watch {
    if (!self.socket) return;
    NSString *control = [[self.socket stringByDeletingPathExtension] stringByAppendingPathExtension:@"ctl"];
    [_context open:control]; [_watch open:control];
}
- (void)stopWatching { [_context close]; [_watch close]; }
- (void)changed { [NSNotificationCenter.defaultCenter postNotificationName:PaneFactsChanged object:self]; }

- (void)clearContext {
    _cwd = _repository = _branch = _worktree = @""; _contextAvailable = _remote = _detached = _dirty = NO;
    [self changed];
}
- (void)clearAgent { _agentTag = 255; _stateTag = 0; _process = @""; [self changed]; }

// Version 1, flags (available, detached, remote, dirty known, dirty), then four
// length-prefixed UTF-8 strings: folder, repository, branch, worktree.
- (BOOL)context:(NSData *)payload {
    const uint8_t *bytes = static_cast<const uint8_t *>(payload.bytes);
    if (payload.length < 10 || bytes[0] != 1 || (bytes[1] & ~31)) return NO;
    NSString *values[4]; size_t offset = 2;
    for (auto &value : values) {
        if (offset + 2 > payload.length) return NO;
        const size_t length = (size_t(bytes[offset]) << 8) | bytes[offset + 1]; offset += 2;
        if (length > 4096 || offset + length > payload.length) return NO;
        value = [[NSString alloc] initWithBytes:bytes + offset length:length encoding:NSUTF8StringEncoding];
        if (!value) return NO;
        // File names can hold control characters; they show as spaces.
        value = [[value componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
        offset += length;
    }
    if (offset != payload.length) return NO;
    const uint8_t flags = bytes[1];
    const BOOL available = (flags & 1) && !(flags & 4);
    _contextAvailable = available; _remote = (flags & 4) != 0; _detached = (flags & 2) != 0; _dirty = available && (flags & 8) && (flags & 16);
    _cwd = available ? values[0] : @""; _repository = available ? values[1] : @""; _branch = available ? values[2] : @""; _worktree = available ? values[3] : @"";
    [self changed];
    return YES;
}
// An agent tag, a state tag, then the foreground executable's file name.
- (BOOL)agentFrame:(NSData *)payload {
    const uint8_t *bytes = static_cast<const uint8_t *>(payload.bytes);
    if (payload.length < 2 || payload.length > 2 + 64) return NO;
    if ((bytes[0] > 7 && bytes[0] != 255) || bytes[1] > 3) return NO;
    NSString *process = [[NSString alloc] initWithBytes:bytes + 2 length:payload.length - 2 encoding:NSUTF8StringEncoding];
    if (!process || [process rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return NO;
    _agentTag = bytes[0]; _stateTag = bytes[1]; _process = process;
    [self changed];
    return YES;
}

- (NSString *)agent {
    static NSArray<NSString *> *names = @[@"", @"Codex", @"Claude", @"Gemini", @"OpenCode", @"Aider", @"Copilot", @"Pi"];
    return _agentTag <= 7 ? names[_agentTag] : @"";
}
- (NSString *)state {
    static NSArray<NSString *> *states = @[@"Status unknown", @"Working", @"Needs input", @"Ready"];
    return _agentTag > 0 && _agentTag <= 7 ? states[_stateTag] : @"";
}
- (BOOL)needsInput { return _agentTag > 0 && _agentTag <= 7 && _stateTag == 2; }

- (BOOL)hostPane { return self.appId.length > 6 && [self.appId hasPrefix:@"_host-"]; }
- (NSString *)kind { return self.hostPane ? @"SSH" : self.appId ? @"app" : self.agent.length ? @"agent" : @"shell"; }
- (NSString *)symbol { return self.hostPane ? @"globe" : self.appId ? @"square.grid.2x2" : self.agent.length ? @"waveform.path.ecg" : @"terminal"; }
- (NSString *)name {
    if (self.hostPane) {
        NSString *hostID = [[[self.appId substringFromIndex:6] componentsSeparatedByString:@"_"] firstObject];
        if (self.savedName.length && ![self.savedName isEqualToString:hostID] && ![self.savedName isEqualToString:self.appId])
            return self.savedName;
        return self.sshDestination ?: hostID;
    }
    if (self.appId) return self.savedName.length ? self.savedName : self.appId;
    NSString *name = self.agent.length ? self.agent : _process;
    return name.length ? name : (self.savedName ?: @"Terminal");
}
- (NSString *)folder {
    NSString *home = NSHomeDirectory();
    if ([_cwd isEqualToString:home]) return @"~";
    return [_cwd hasPrefix:[home stringByAppendingString:@"/"]] ? [@"~" stringByAppendingString:[_cwd substringFromIndex:home.length]] : _cwd;
}
- (NSString *)place {
    if (self.hostPane) return self.sshDestination ?: @"";
    if (!_contextAvailable) return _remote ? @"Remote session" : @"";
    if (!_repository.length) return self.folder;
    NSMutableArray<NSString *> *parts = [@[_repository] mutableCopy];
    if (_branch.length) [parts addObject:_branch];
    if (_worktree.length) [parts addObject:_worktree];
    if (_detached) [parts addObject:@"detached"];
    return [parts componentsJoinedByString:@" · "];
}
- (NSString *)shortPlace {
    if (self.hostPane) return self.sshDestination ?: @"";
    if (!_contextAvailable) return _remote ? @"Remote session" : @"";
    return _repository.length ? _repository : self.folder;
}
@end
