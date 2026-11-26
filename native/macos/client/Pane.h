#import <Foundation/Foundation.h>

// A pane as the client knows it: what the catalog saved, and what its runtime
// reports about itself. The facts are the runtime's (the foreground program,
// its folder and Git state, an agent and its state), followed over two
// subscriptions on the control endpoint; they need no attachment, so a pane
// another window has is described all the same. Presentation follows the Qt
// client: the program leads, the place follows.
@interface Pane : NSObject
@property NSString *identity;    // the terminal's ID in the catalog; nil for a disposable pane
@property NSString *savedName;   // the catalog's name, shown until the runtime answers
@property NSString *socket;      // the session socket; nil until a disposable runtime exists
@property NSString *appId;       // an app pane's ID, or nil
@property NSString *sshDestination; // destination saved by a New Host Pane launcher
// Its share of the strip (0: config.conf's), or the whole of it. The window's own; not saved yet.
@property double width;
@property BOOL full;
@property BOOL forwarded;

@property(readonly) NSString *process, *cwd, *repository, *branch, *worktree, *agent, *state;
@property(readonly) BOOL contextAvailable, remote, detached, dirty, needsInput;

@property(readonly) BOOL hostPane;
@property(readonly) NSString *kind;        // shell, app, agent or SSH
@property(readonly) NSString *symbol;      // its SF Symbol
@property(readonly) NSString *name;        // the program, app or agent
@property(readonly) NSString *place;       // the pane header's: repository and branch, or the folder
@property(readonly) NSString *shortPlace;  // the sidebar's: the repository, or outside one the folder

// Start following the runtime (once the socket is known); again after it was lost.
- (void)watch;
- (void)stopWatching;
@end

// Posted with the pane as object when a fact changed.
extern NSNotificationName const PaneFactsChanged;
