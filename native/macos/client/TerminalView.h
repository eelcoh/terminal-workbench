#import <AppKit/AppKit.h>
#import "Settings.h"

@class TerminalView;
@protocol TerminalOwner
- (void)terminalTookFocus:(TerminalView *)terminal;
@end

// One terminal: a runtime of its own, the socket, the VT state and the drawing.
@interface TerminalView : NSView <NSTextInputClient>
@property(weak) id<TerminalOwner> owner;
@property(readonly) NSString *socketPath;
// The terminal's colors: its workspace's theme. Changing it repaints.
@property(nonatomic) BandTheme theme;
// socket nil: start a disposable runtime of its own, stopped by -stop.
- (instancetype)initWithSocket:(NSString *)socket;
- (void)stop;
// For the self-test: a double click on a cell, and copy and paste through
// a pasteboard of the caller's choice.
- (void)doubleClickColumn:(int)column row:(int)row;
- (void)copyTo:(NSPasteboard *)pasteboard;
- (void)pasteFrom:(NSPasteboard *)pasteboard;
// Attached and showing live output; the screen's rows as text, for the self-test.
@property(readonly) BOOL live;
- (NSArray<NSString *> *)screenRows;
@end
