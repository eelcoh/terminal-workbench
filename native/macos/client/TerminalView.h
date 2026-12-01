#import <AppKit/AppKit.h>
#import "Settings.h"

@class TerminalView;
extern NSNotificationName const BandTerminalAttachmentChanged;
typedef NS_ENUM(NSInteger, BandInputOwnership) {
    BandInputUnknown,
    BandInputConnecting,
    BandInputHere,
    BandInputElsewhere,
    BandInputStopped,
};
@protocol TerminalOwner
- (void)terminalTookFocus:(TerminalView *)terminal;
// The user asked for a new shell in a terminal whose runtime has stopped.
- (void)terminalWantsNewShell:(TerminalView *)terminal;
@end

// One terminal: a runtime of its own, the socket, the VT state and the drawing.
@interface TerminalView : NSView <NSTextInputClient>
@property(weak) id<TerminalOwner> owner;
@property(readonly) NSString *socketPath;
// The terminal's colors: its workspace's theme. Changing it repaints.
@property(nonatomic) BandTheme theme;
// socket nil: start a disposable runtime of its own, stopped by -stop.
- (instancetype)initWithSocket:(NSString *)socket forwarded:(BOOL)forwarded;
- (void)stop;
// The terminal text size changed (the zoom, in Common.h): new metrics, a new grid.
- (void)fontChanged;
- (void)scrollRows:(int)rows;
- (void)findText:(NSString *)text update:(void (^)(NSString *status, BOOL hasMatches))update;
- (void)moveFindMatch:(int)direction;
- (void)endFind;
@property(readonly) int columns;
// Attach again: after a new shell was started, or with `takeover` to move a
// terminal here from the window that has it (the user's Move Here).
- (void)attach:(BOOL)takeover;
// Why there is no terminal to show (stopped, open in another window,
// connecting), or nil while it is live.
@property(readonly) NSString *status;
@property(readonly) BandInputOwnership inputOwnership;
- (void)recheckForwardedAttachment;
- (void)markRemoteStopped;
// For the self-test: a double click on a cell, and copy and paste through
// a pasteboard of the caller's choice.
- (void)doubleClickColumn:(int)column row:(int)row;
- (void)copyTo:(NSPasteboard *)pasteboard;
- (void)pasteFrom:(NSPasteboard *)pasteboard;
// Attached and showing live output; the screen's rows as text, for the self-test.
@property(readonly) BOOL live;
- (NSArray<NSString *> *)screenRows;
@end
