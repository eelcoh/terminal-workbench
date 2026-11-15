#import <AppKit/AppKit.h>

// The window: a sidebar of workspaces and panes beside the strip.
//   state        Band's state folder: show its saved workspaces and manage
//                them through its session service. Nil: three disposable
//                shells, stopped on quit.
//   selfTest     drive the input paths on a disposable shell, report and exit.
//   serviceTest  drive management against `ownService`, a session service the
//                caller started on a state folder of its own; both are
//                stopped and removed at the end.
//   snapshot     write the window's content to this PNG, then quit.
@interface AppDelegate : NSObject <NSApplicationDelegate, NSToolbarDelegate, NSWindowDelegate>
@property NSString *snapshot, *state;
@property BOOL selfTest, serviceTest;
@property NSTask *ownService;
@end
