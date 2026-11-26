#import "SSHSession.h"
#import "SessionService.h"
#include <atomic>
#include <limits>
#include <fcntl.h>
#include <unistd.h>

@implementation SSHSession {
    NSString *_host, *_remote, *_control, *_log;
    NSString *_relayRuntime, *_tunnelDirectory;
    NSString *_workspaceScope;
    NSPipe *_relayInput, *_relayOutput;
    NSMutableData *_relayHello;
    NSTask *_master;
    dispatch_queue_t _queue;
    dispatch_queue_t _watchQueue;
    dispatch_source_t _timer;
    NSMutableSet<NSString *> *_forwards;
    NSMutableSet<NSString *> *_added;
    void (^_update)(NSDictionary *, NSSet<NSString *> *, NSString *, NSTimeInterval);
    std::atomic_bool _stopped;
    NSTimeInterval _startedAt, _retryAt, _delay;
    NSDictionary *_catalog;
    NSString *_revision;
    NSTimeInterval _catalogReadAt, _watchRetryAt;
    NSUInteger _connectionGeneration;
    BOOL _watchPending;
}

+ (BOOL)validHost:(NSString *)host directory:(NSString *)directory {
    if (!host.length || host.length > 255 || [host hasPrefix:@"-"] ||
        [host rangeOfString:@"[^a-zA-Z0-9_.@-]" options:NSRegularExpressionSearch].location != NSNotFound) return NO;
    return [directory hasPrefix:@"/"] && directory.length <= 90 &&
        [directory rangeOfString:@"[^a-zA-Z0-9_./-]" options:NSRegularExpressionSearch].location == NSNotFound;
}

+ (BOOL)validRelayRuntime:(NSString *)runtime {
    return !runtime.length || ([runtime hasPrefix:@"/"] &&
        [runtime rangeOfString:@"[^a-zA-Z0-9_./-]" options:NSRegularExpressionSearch].location == NSNotFound);
}
- (NSDictionary<NSString *, NSString *> *)profile {
    return @{@"host": _host, @"directory": _remote, @"relay": _relayRuntime ?: @""};
}
- (instancetype)initWithHost:(NSString *)host directory:(NSString *)directory relayRuntime:(NSString *)runtime error:(NSString **)error {
    self = [super init];
    if (!self) return nil;
    if (![SSHSession validHost:host directory:directory]) {
        *error = @"Enter an SSH alias or user@host and a short, absolute Linux state directory.";
        return nil;
    }
    if (![SSHSession validRelayRuntime:runtime]) {
        *error = @"Enter the absolute path to band-session on Linux.";
        return nil;
    }
    // Keep the path short for sockaddr_un, even under a long macOS TMPDIR.
    char folder[] = "/tmp/band-ssh.XXXXXX";
    if (!mkdtemp(folder)) { *error = @"Could not create the private SSH socket directory."; return nil; }
    NSString *state = @(folder);
    _host = [host copy];
    _remote = [directory copy];
    _relayRuntime = runtime.length ? [runtime copy] : nil;
    _control = [state stringByAppendingPathComponent:@"master"];
    _log = [state stringByAppendingPathComponent:@"ssh.log"];
    _service = [[SessionService alloc] initWithState:state];
    _queue = dispatch_queue_create("band.ssh-session", DISPATCH_QUEUE_SERIAL);
    _watchQueue = dispatch_queue_create("band.ssh-catalog-watch", DISPATCH_QUEUE_SERIAL);
    _forwards = [NSMutableSet new];
    _added = [NSMutableSet new];
    _delay = 1;
    return self;
}

- (NSTask *)sshTask:(NSArray<NSString *> *)arguments {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ssh"];
    task.arguments = arguments;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return task;
}

- (BOOL)startMaster {
    @synchronized (self) {
        if (_stopped) return NO;
        NSFileManager *files = NSFileManager.defaultManager;
        [files removeItemAtPath:_control error:nil];
        for (NSString *name in _forwards) [files removeItemAtPath:[_service.state stringByAppendingPathComponent:name] error:nil];
        [_forwards removeAllObjects];
        [_added removeAllObjects];
        ++_connectionGeneration;
        _watchPending = NO;
        _watchRetryAt = 0;
        _catalog = nil;
        _revision = nil;
        [NSData.data writeToFile:_log atomically:NO];
        NSMutableArray *arguments = [@[_relayRuntime ? @"-T" : @"-NT", @"-M", @"-S", _control, @"-a", @"-x",
            @"-o", @"ControlPersist=no", @"-o", @"ClearAllForwardings=yes",
            @"-o", @"ForkAfterAuthentication=no",
            @"-o", @"PermitLocalCommand=no", @"-o", @"RemoteCommand=none",
            @"-o", @"BatchMode=yes", @"-o", @"StrictHostKeyChecking=yes",
            @"-o", @"ConnectTimeout=8", @"-o", @"ServerAliveInterval=5",
            @"-o", @"ServerAliveCountMax=2", @"-o", @"StreamLocalBindUnlink=yes",
            @"-o", @"StreamLocalBindMask=0177", @"--", _host] mutableCopy];
        _tunnelDirectory = _relayRuntime ? nil : _remote;
        if (_relayRuntime) {
            [arguments addObjectsFromArray:@[_relayRuntime, @"ssh-relay", _remote]];
            _relayInput = [NSPipe pipe];
            _relayOutput = [NSPipe pipe];
            _relayHello = [NSMutableData new];
            const int fd = _relayOutput.fileHandleForReading.fileDescriptor;
            if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) return NO;
        }
        _master = [self sshTask:arguments];
        if (_relayRuntime) {
            _master.standardInput = _relayInput;
            _master.standardOutput = _relayOutput;
        }
        _master.standardError = [NSFileHandle fileHandleForWritingAtPath:_log] ?: NSFileHandle.fileHandleWithNullDevice;
        return [_master launchAndReturnError:nil];
    }
}

- (NSString *)diagnostic {
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:_log];
    NSData *data = [file readDataOfLength:2048];
    [file closeFile];
    if (!data.length) return @"SSH connection unavailable.";
    return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"SSH connection unavailable.";
}

- (BOOL)forward:(NSString *)name command:(NSString *)command {
    if (_stopped) return NO;
    NSString *local = [_service.state stringByAppendingPathComponent:name];
    NSString *remote = [_tunnelDirectory stringByAppendingPathComponent:name];
    if (remote.length > 107) return NO;
    NSString *spec = [NSString stringWithFormat:@"%@:%@", local, remote];
    // Mux commands use only the already authenticated private control socket.
    // Skip ssh_config here so unrelated configured forwards are never repeated.
    NSTask *task = [self sshTask:@[@"-F", @"/dev/null", @"-S", _control, @"-O", command,
                                  @"-L", spec, @"--", _host]];
    if (![task launchAndReturnError:nil]) return NO;
    for (int i = 0; i < 200 && task.running && !_stopped; ++i) usleep(10000);
    if (task.running) { [task terminate]; return NO; }
    return task.terminationStatus == 0;
}

- (BOOL)readRelayEndpoint {
    char bytes[128];
    const ssize_t count = read(_relayOutput.fileHandleForReading.fileDescriptor, bytes, sizeof(bytes));
    if (count > 0) [_relayHello appendBytes:bytes length:count];
    NSString *line = [[NSString alloc] initWithData:_relayHello encoding:NSUTF8StringEncoding];
    if ([line hasSuffix:@"\n"]) {
        NSString *path = [line substringToIndex:line.length - 1];
        if ([path rangeOfString:@"\\A/tmp/band-relay-[a-zA-Z0-9]{6}\\z" options:NSRegularExpressionSearch].location != NSNotFound) {
            _tunnelDirectory = path;
            return YES;
        }
        [_master terminate];
    } else if (_relayHello.length >= sizeof(bytes)) [_master terminate];
    return NO;
}

- (void)publish:(NSDictionary *)catalog added:(NSSet<NSString *> *)added error:(NSString *)error readAt:(NSTimeInterval)readAt {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_stopped) self->_update(catalog, added, error, readAt);
    });
}

- (void)watchCatalog {
    if (_watchPending || !_revision.length || _stopped) return;
    _watchPending = YES;
    const NSUInteger generation = _connectionGeneration;
    NSString *revision = _revision;
    dispatch_async(_watchQueue, ^{
        if (self->_stopped) return;
        NSString *error = nil;
        NSNumber *changed = [self->_service waitForCatalogChange:revision error:&error];
        dispatch_async(self->_queue, ^{
            if (self->_stopped || generation != self->_connectionGeneration) return;
            self->_watchPending = NO;
            if (!changed) self->_watchRetryAt = NSProcessInfo.processInfo.systemUptime + 12;
            if (!changed || changed.boolValue) {
                self->_catalog = nil;
                [self poll];
            } else [self watchCatalog];
        });
    });
}

- (void)poll {
    if (_stopped) return;
    NSTask *master;
    @synchronized (self) { master = _master; }
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!master.running) {
        if (_startedAt > 0) {
            _startedAt = 0;
            _retryAt = now + _delay;
            _delay = MIN(30, _delay * 2);
            NSString *error = self.diagnostic;
            if ([error containsString:@"Permission denied"] || [error containsString:@"Host key verification failed"])
                _retryAt = std::numeric_limits<NSTimeInterval>::infinity();
            [self publish:nil added:nil error:error readAt:now];
        }
        if (now < _retryAt) return;
        if (![self startMaster]) {
            _retryAt = now + _delay;
            _delay = MIN(30, _delay * 2);
            [self publish:nil added:nil error:self.diagnostic readAt:now];
            return;
        }
        _startedAt = now;
        return;
    }
    if (![NSFileManager.defaultManager fileExistsAtPath:_control]) {
        if (now - _startedAt > 12) [master terminate];
        return;
    }
    if (!_tunnelDirectory && ![self readRelayEndpoint]) {
        if (master.running && now - _startedAt > 12) [master terminate];
        return;
    }
    if (![_forwards containsObject:@"service.rpc"]) {
        if (![self forward:@"service.rpc" command:@"forward"]) {
            [master terminate];
            return;
        }
        [_forwards addObject:@"service.rpc"];
    }
    if (!_catalog || !_revision.length || now < _watchRetryAt) {
        NSString *error = nil;
        _catalogReadAt = NSProcessInfo.processInfo.systemUptime;
        NSDictionary *reply = [_service readCatalogSnapshot:&error];
        _catalog = [reply[@"data"] isKindOfClass:NSDictionary.class] ? reply[@"data"] : nil;
        _revision = [reply[@"revision"] isKindOfClass:NSString.class] ? reply[@"revision"] : nil;
        if (!_catalog) {
            [self publish:nil added:nil error:error ?: @"No workspace catalog available." readAt:_catalogReadAt];
            return;
        }
    }
    if (now >= _watchRetryAt) [self watchCatalog];
    _delay = 1;
    // Leave time for connection-loss detection when a catalog adds many sockets.
    const NSTimeInterval forwardUntil = NSProcessInfo.processInfo.systemUptime + 2;
    NSMutableSet *wanted = [NSMutableSet setWithObject:@"service.rpc"];
    NSArray *workspaces = [_catalog[@"workspaces"] isKindOfClass:NSArray.class] ? _catalog[@"workspaces"] : @[];
    NSUInteger remaining = 256;
    for (id workspace in workspaces) {
        if (_workspaceScope && (!_workspaceScope.length || ![workspace isKindOfClass:NSDictionary.class] ||
                               ![workspace[@"id"] isEqual:_workspaceScope])) continue;
        NSArray *terminals = [workspace isKindOfClass:NSDictionary.class] ? workspace[@"terminals"] : nil;
        if (![terminals isKindOfClass:NSArray.class]) continue;
        for (id entry in terminals) {
            if (!remaining || _stopped) break;
            NSString *identity = [entry isKindOfClass:NSDictionary.class] ? entry[@"id"] : nil;
            if (!BandValidSessionIdentity(identity)) continue;
            --remaining;
            NSString *name = [identity stringByAppendingPathExtension:@"ctl"];
            [wanted addObject:name];
            if (![_forwards containsObject:name] && NSProcessInfo.processInfo.systemUptime < forwardUntil &&
                [self forward:name command:@"forward"]) {
                [_forwards addObject:name];
                [_added addObject:identity];
            }
        }
    }
    for (NSString *name in [_forwards copy]) {
        if (_stopped || NSProcessInfo.processInfo.systemUptime >= forwardUntil) break;
        if ([wanted containsObject:name]) continue;
        if ([self forward:name command:@"cancel"]) {
            [_forwards removeObject:name];
            [_added removeObject:name.stringByDeletingPathExtension];
            [NSFileManager.defaultManager removeItemAtPath:[_service.state stringByAppendingPathComponent:name] error:nil];
        }
    }
    [self publish:_catalog added:[_added copy] error:nil readAt:_catalogReadAt];
    [_added removeAllObjects];
}

- (void)start:(void (^)(NSDictionary *, NSSet<NSString *> *, NSString *, NSTimeInterval))update {
    _update = [update copy];
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 10);
    __weak SSHSession *weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak poll]; });
    dispatch_resume(_timer);
}

- (void)refresh {
    dispatch_async(_queue, ^{
        self->_catalog = nil;
        [self poll];
    });
}
- (void)limitForwardsToWorkspace:(NSString *)identity {
    dispatch_async(_queue, ^{ self->_workspaceScope = [identity copy]; });
}
- (void)reconnect {
    dispatch_async(_queue, ^{
        self->_retryAt = 0;
        self->_catalog = nil;
        for (NSString *name in self->_forwards)
            if ([name.pathExtension isEqualToString:@"ctl"]) [self->_added addObject:name.stringByDeletingPathExtension];
        [self poll];
    });
}

- (void)interrupt {
    @synchronized (self) { if (_master.running) [_master terminate]; }
}

- (void)stop {
    _stopped = true;
    if (_timer) dispatch_source_cancel(_timer);
    @synchronized (self) {
        [_relayInput.fileHandleForWriting closeFile];
        [self interrupt];
    }
    if (_service) [NSFileManager.defaultManager removeItemAtPath:_service.state error:nil];
}
@end
