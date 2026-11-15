#import <AppKit/AppKit.h>
#import "PaneCard.h"

// A workspace: its name, its panes as the catalog names them, and their cards
// once the workspace has been shown (a card attaches when it is made).
@interface Workspace : NSObject
@property NSString *name;
// The workspace's colors: its own choice, or config.conf's terminal theme.
@property BandTheme theme;
@property NSMutableArray<NSDictionary *> *panes;   // name, socket (absent: a disposable runtime)
@property NSMutableArray<PaneCard *> *cards;
@end

// Saved workspaces from the session service's read-only catalog call. Nothing
// here probes, recovers or changes a terminal.
NSArray<Workspace *> *BandSavedWorkspaces(NSString *state, NSString **error);
