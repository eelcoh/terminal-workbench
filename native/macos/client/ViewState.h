#import <Foundation/Foundation.h>

// AppKit's view preferences live beside the local state. They are never sent
// to a session service or persisted on an SSH host.
NSDictionary *BandReadViewState(NSString *state);
BOOL BandWriteViewState(NSString *state, NSDictionary *view);
NSString *BandReadWorkspaceTheme(NSString *state, NSString *workspaceKey);
BOOL BandWriteWorkspaceTheme(NSString *state, NSString *workspaceKey, NSString *name, NSError **error);
