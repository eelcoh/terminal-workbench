#import <AppKit/AppKit.h>
#import "StripController.h"

// The sidebar: a source list (the system's own material, selection and row
// metrics) with each workspace as a group over its panes.
@interface SidebarController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property(weak) StripController *strip;
- (void)reload;
@end
