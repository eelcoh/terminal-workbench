#import <AppKit/AppKit.h>
#import "TerminalView.h"
#import "Pane.h"

// A pane: a rounded card with a one-line header over its terminal.
@interface PaneCard : NSView
@property(readonly) TerminalView *terminal;
@property(nonatomic) BOOL focused;
// The card, its header and its terminal take the workspace's theme.
@property(nonatomic) BandTheme theme;
@property(readonly) Pane *pane;
- (instancetype)initWithPane:(Pane *)pane;
@end
