#import <AppKit/AppKit.h>
#import "Pane.h"
#import "PaneCard.h"

typedef NS_ENUM(NSInteger, WorkspaceSSHState) {
    WorkspaceSSHConnecting,
    WorkspaceSSHConnected,
    WorkspaceSSHDisconnected,
};

// A workspace: its name, its panes as the catalog names them, and their cards
// once the workspace has been shown (a card attaches when it is made).
@interface Workspace : NSObject
@property NSString *identity;    // its ID in the catalog; nil for the disposable workspace
@property NSString *name;
@property NSString *directory;   // host-side start folder; nil uses the service default
@property NSString *hostLabel;   // SSH host for a remote workspace
@property WorkspaceSSHState sshState;
@property NSString *sessionState; // local socket directory, including for SSH forwards
// The workspace's colors: its own choice, or config.conf's terminal theme.
@property BandTheme theme;
@property BandTheme inheritedTheme;
@property NSString *themeName;    // the local AppKit override, if any
@property(copy) NSString *previewThemeID; // nil uses the saved choice, empty previews the default
@property(readonly) BandTheme displayedTheme;
@property NSMutableArray<Pane *> *panes;
@property NSMutableArray<PaneCard *> *cards;
@end

// The workspaces of a catalog as the session service gave it. Workspaces and
// panes that `previous` already has (by ID) are the same objects, so their
// cards, attachments and facts stay; new panes start following their runtime.
NSArray<Workspace *> *BandWorkspacesFromCatalog(NSDictionary *catalog, NSString *state, NSString *host, NSArray<Workspace *> *previous);
