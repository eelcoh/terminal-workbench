#import <AppKit/AppKit.h>
#import "Workspace.h"

// The strip: the current workspace's cards side by side, half the visible
// width each, scrolling sideways.
@interface StripController : NSViewController <TerminalOwner>
// Setting a new list (after the session service changed the catalog) keeps
// the cards of panes that remain, drops those of panes that left, and stays
// on the workspace that was shown.
@property(nonatomic) NSArray<Workspace *> *workspaces;
- (void)setWorkspaces:(NSArray<Workspace *> *)workspaces showing:(Workspace *)preferred;
@property(readonly) NSInteger current;
@property(copy) void (^changed)(void);
// The user asked for a new shell in a stopped pane.
@property(copy) void (^wantsNewShell)(Pane *pane);
- (void)showWorkspace:(NSInteger)index;
- (void)refreshAppearanceOfWorkspace:(Workspace *)workspace;
// Lay the cards out again (a pane's width changed).
- (void)arrange;
- (void)focusPane:(NSInteger)index;
- (void)showPane:(Pane *)pane;
- (NSInteger)focusedIndex;
- (PaneCard *)focusedCard;
- (PaneCard *)cardForPane:(Pane *)pane;
- (NSArray<PaneCard *> *)allCards;
// Disposable shells only: these have no catalog to ask.
- (void)addPane;
- (void)removeFocusedPane;
@end
