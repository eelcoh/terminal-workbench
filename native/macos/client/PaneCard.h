#import <AppKit/AppKit.h>
#import "TerminalView.h"

// A pane: a rounded card with a one-line header over its terminal.
@interface PaneCard : NSView
@property(readonly) TerminalView *terminal;
@property(nonatomic) BOOL focused;
// The card, its header and its terminal take the workspace's theme.
@property(nonatomic) BandTheme theme;
- (instancetype)initWithName:(NSString *)name socket:(NSString *)socket;
@end
