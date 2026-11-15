#import <AppKit/AppKit.h>
#import "TerminalView.h"

// A pane: a rounded card with a one-line header over its terminal.
@interface PaneCard : NSView
@property(readonly) TerminalView *terminal;
@property(nonatomic) BOOL focused;
- (instancetype)initWithName:(NSString *)name socket:(NSString *)socket;
@end
