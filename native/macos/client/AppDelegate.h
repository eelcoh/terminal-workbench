#import <AppKit/AppKit.h>

// The window: a sidebar of workspaces and panes beside the strip.
//   state      Band's state folder: show its saved workspaces. Nil: three
//              disposable shells, stopped on quit.
//   selfTest   drive the input paths on a disposable shell, report and exit.
//   snapshot   write the window's content to this PNG, then quit.
@interface AppDelegate : NSObject <NSApplicationDelegate, NSToolbarDelegate>
@property NSString *snapshot, *state;
@property BOOL selfTest;
@end
