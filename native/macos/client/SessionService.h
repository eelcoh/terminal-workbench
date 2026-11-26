#import <Foundation/Foundation.h>

BOOL BandValidSessionIdentity(id value);

// The session service of one state folder: Band's authority over workspaces
// and terminals. One bounded JSON request and reply per connection
// (docs/session-service.md). The client asks; it keeps no catalog of its own.
@interface SessionService : NSObject
@property(readonly) NSString *state;
- (instancetype)initWithState:(NSString *)state;

// The saved catalog and optional revision, without reconciling or starting the service.
- (NSDictionary *)readCatalogSnapshot:(NSString **)error;
- (NSNumber *)waitForCatalogChange:(NSString *)revision error:(NSString **)error;
- (void)loadCatalogStartingLocalService:(BOOL)start completion:(void (^)(NSDictionary *, NSString *, NSString *))completion;
- (void)terminalStatus:(NSString *)identity completion:(void (^)(NSString *, NSString *))completion;

// A request that may change things (terminal.create, terminal.close,
// terminal.recover, workspace.create_at, workspace.close, initialize, ...),
// off the main thread. The service answers a change with the new catalog;
// `completion` runs on the main thread with it, or with the service's message.
- (void)perform:(NSString *)method fields:(NSDictionary *)fields completion:(void (^)(NSDictionary *catalog, NSString *error))completion;

// One request and its reply, on the calling thread.
- (NSDictionary *)send:(NSDictionary *)message error:(NSString **)error;
@end
