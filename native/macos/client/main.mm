#import "AppDelegate.h"
#import "Common.h"

NSString *BandRuntimePath;
NSString *BandDisposableShell;

// Band's native macOS client, grown from the AppKit trial of 2026-11-15
// (docs/design.md). It is not yet the installed app: the Qt client is, until
// this one covers daily use (docs/roadmap.md).
//
//   band-mac RUNTIME [--state DIR] [--self-test] [--snapshot FILE]
//
// RUNTIME is the band-session binary. With --state DIR (Band's state folder)
// the window shows the saved workspaces from the session service and attaches
// to their running terminals the ordinary way: a terminal another window has
// stays there, nothing is taken over, started, stopped or written to the
// catalog, and quitting only detaches. Without it the panes are three
// disposable shells, stopped on quit. --self-test drives the input paths on a
// disposable /bin/sh and exits 0 or 1. --snapshot writes the window's content
// to a PNG and quits (the sidebar's material is not in the picture).
static int usage() { fprintf(stderr, "usage: band-mac RUNTIME [--state DIR] [--self-test] [--snapshot FILE]\n"); return 2; }

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return usage();
        BandRuntimePath = [[NSURL fileURLWithPath:@(argv[1])].URLByStandardizingPath path];
        AppDelegate *delegate = [AppDelegate new];
        for (int i = 2; i < argc; ++i) {
            if (!strcmp(argv[i], "--self-test")) { delegate.selfTest = YES; BandDisposableShell = @"/bin/sh"; }
            else if (!strcmp(argv[i], "--snapshot") && i + 1 < argc) delegate.snapshot = @(argv[++i]);
            else if (!strcmp(argv[i], "--state") && i + 1 < argc) delegate.state = [@(argv[++i]) stringByStandardizingPath];
            else return usage();
        }
        if (delegate.selfTest && delegate.state) return usage();
        // Terminal defaults (owner, 2026-11-15): a held key repeats; macOS's
        // press-and-hold accent menu is off, as in Terminal.app.
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"ApplePressAndHoldEnabled": @NO}];
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
