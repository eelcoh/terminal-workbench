#import <Foundation/Foundation.h>

@class SessionService;

// A private OpenSSH master and its local Unix sockets for one window.
@interface SSHSession : NSObject
@property(readonly) SessionService *service;
@property(readonly) NSDictionary<NSString *, NSString *> *profile;
+ (BOOL)validHost:(NSString *)host directory:(NSString *)directory;
+ (BOOL)validRelayRuntime:(NSString *)runtime;
- (instancetype)initWithHost:(NSString *)host directory:(NSString *)directory relayRuntime:(NSString *)runtime error:(NSString **)error;
// Called on the main thread. Added socket names are terminal IDs without .ctl.
- (void)start:(void (^)(NSDictionary *catalog, NSSet<NSString *> *added, NSString *error, NSTimeInterval readAt))update;
- (void)refresh;
- (void)limitForwardsToWorkspace:(NSString *)identity;
- (void)reconnect;
- (void)stop;
// Acceptance test only: simulate loss of the transport, leaving the service up.
- (void)interrupt;
@end
