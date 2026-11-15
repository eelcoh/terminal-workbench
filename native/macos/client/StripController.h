#import <AppKit/AppKit.h>
#import "Workspace.h"

// The strip: the current workspace's cards side by side, half the visible
// width each, scrolling sideways.
@interface StripController : NSViewController <TerminalOwner>
@property NSArray<Workspace *> *workspaces;
@property(readonly) NSInteger current;
@property(copy) void (^changed)(void);
- (void)showWorkspace:(NSInteger)index;
- (void)addPane;
- (void)focusPane:(NSInteger)index;
- (NSInteger)focusedIndex;
- (NSArray<PaneCard *> *)allCards;
@end
