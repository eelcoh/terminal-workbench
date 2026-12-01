#import <Foundation/Foundation.h>

// Host selections of the local Mac. The saved Band host list overrides
// matching IDs from the portable configuration.
NSArray<NSDictionary *> *BandLocalHosts(NSString *config, NSString *state);
NSDictionary *BandHostPaneRequest(NSDictionary *host, NSSet<NSString *> *runningAppIDs, NSString **error);
