#import "AppDelegate.h"
#import "Common.h"
#import "SSHSession.h"
#import "SessionService.h"

NSString *BandRuntimePath;
NSString *BandDisposableShell;
BandSettings BandCurrentSettings;
int BandFontZoom;

// Band's native macOS client, grown from the AppKit trial of 2026-11-15
// (docs/design.md). It is not yet the installed app: the Qt client is, until
// this one covers daily use (docs/roadmap.md).
//
//   band-mac RUNTIME [--state DIR] [--self-test | --service-test] [--snapshot FILE]
//
// RUNTIME is the band-session binary. With --state DIR (Band's state folder)
// the window shows the saved workspaces from the session service and attaches
// to their running terminals the ordinary way: a terminal another window has
// stays there and quitting only detaches. If no local service is listening,
// Band starts it; stopped saved shells still require explicit recovery.
// --ssh manages OpenSSH for an existing Band service on another host.
// --forwarded-state attaches through sockets provided separately.
// Without a session argument the panes are three
// disposable shells, stopped on quit. --self-test drives the input paths on a
// disposable /bin/sh and exits 0 or 1; --service-test drives management
// against a session service it starts on a temporary state folder of its own. --snapshot writes the window's content
// to a PNG and quits (the sidebar's material is not in the picture).
static int usage() { fprintf(stderr, "usage: band-mac RUNTIME [--state DIR | --ssh HOST DIR | --ssh-relay HOST DIR REMOTE_RUNTIME | --forwarded-state DIR HOST] [--choose-workspace | --workspace-id ID] [--self-test | --service-test] [--snapshot FILE]\n"); return 2; }

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const BOOL bundled = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"io.github.eelcoh.band.appkit-preview"];
        const BOOL useBundledRuntime = bundled && (argc == 1 || !strncmp(argv[1], "--", 2));
        if (argc < 2 && !useBundledRuntime) return usage();
        BandRuntimePath = useBundledRuntime
            ? [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"band/bin/band-session"]
            : [[NSURL fileURLWithPath:@(argv[1])].URLByStandardizingPath path];
        AppDelegate *delegate = [AppDelegate new];
        if (argc == 1) {
            NSDictionary *environment = NSProcessInfo.processInfo.environment;
            NSString *root = environment[@"XDG_STATE_HOME"] ?: [NSHomeDirectory() stringByAppendingPathComponent:@".local/state"];
            NSString *state = [environment[@"BAND_STATE_DIR"] length] ? environment[@"BAND_STATE_DIR"] : [root stringByAppendingPathComponent:@"band"];
            delegate.state = state.stringByStandardizingPath;
        }
        NSString *remoteDirectory = nil;
        NSString *relayRuntime = nil;
        for (int i = useBundledRuntime ? 1 : 2; i < argc; ++i) {
            if (!strcmp(argv[i], "--self-test")) { delegate.selfTest = YES; BandDisposableShell = @"/bin/sh"; }
            else if (!strcmp(argv[i], "--service-test")) delegate.serviceTest = YES;
            else if (!strcmp(argv[i], "--forwarded-test")) delegate.forwardedTest = YES;
            else if (!strcmp(argv[i], "--choose-workspace")) delegate.chooseRemoteWorkspace = YES;
            else if (!strcmp(argv[i], "--workspace-id") && i + 1 < argc) {
                delegate.preferredWorkspaceID = @(argv[++i]);
                if (!BandValidSessionIdentity(delegate.preferredWorkspaceID)) return usage();
                delegate.chooseRemoteWorkspace = YES;
            }
            else if (!strcmp(argv[i], "--snapshot") && i + 1 < argc) delegate.snapshot = @(argv[++i]);
            else if (!strcmp(argv[i], "--state") && !delegate.state && !delegate.remoteHost && i + 1 < argc) delegate.state = [@(argv[++i]) stringByStandardizingPath];
            else if (!strcmp(argv[i], "--ssh") && !delegate.state && !delegate.remoteHost && i + 2 < argc) {
                delegate.remoteHost = @(argv[++i]);
                remoteDirectory = @(argv[++i]);
            }
            else if (!strcmp(argv[i], "--ssh-relay") && !delegate.state && !delegate.remoteHost && i + 3 < argc) {
                delegate.remoteHost = @(argv[++i]);
                remoteDirectory = @(argv[++i]);
                relayRuntime = @(argv[++i]);
            }
            else if (!strcmp(argv[i], "--forwarded-state") && !delegate.state && !delegate.remoteHost && i + 2 < argc) {
                delegate.state = [@(argv[++i]) stringByStandardizingPath];
                delegate.remoteHost = @(argv[++i]);
            }
            else return usage();
        }
        if ((delegate.selfTest || delegate.serviceTest) && (delegate.state || delegate.remoteHost)) return usage();
        if (delegate.selfTest && delegate.serviceTest) return usage();
        if (delegate.forwardedTest && !delegate.remoteHost) return usage();
        if (delegate.chooseRemoteWorkspace && !remoteDirectory) return usage();
        if (remoteDirectory) {
            NSString *error = nil;
            delegate.sshSession = [[SSHSession alloc] initWithHost:delegate.remoteHost directory:remoteDirectory
                                                    relayRuntime:relayRuntime error:&error];
            if (!delegate.sshSession) { fprintf(stderr, "%s\n", error.UTF8String); return 2; }
            delegate.state = delegate.sshSession.service.state;
        }
        if (delegate.serviceTest) {
            // A session service of the test's own, on a short private path
            // (socket paths are limited), in the temporary folder.
            NSString *state = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"band-mac-s%d", getpid()]];
            [NSFileManager.defaultManager createDirectoryAtPath:state withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
            state = state.stringByResolvingSymlinksInPath;
            NSTask *service = [NSTask new];
            service.executableURL = [NSURL fileURLWithPath:BandRuntimePath];
            service.arguments = @[@"service", @"--state-dir", state, @"--runtime", BandRuntimePath, @"--cwd", state];
            service.standardOutput = NSFileHandle.fileHandleWithNullDevice; service.standardError = NSFileHandle.fileHandleWithNullDevice;
            if (![service launchAndReturnError:nil]) { fprintf(stderr, "FAIL: the session service did not start\n"); return 1; }
            NSString *endpoint = [state stringByAppendingPathComponent:@"service.rpc"];
            for (int tries = 0; tries < 100 && ![NSFileManager.defaultManager fileExistsAtPath:endpoint]; ++tries) usleep(50000);
            delegate.state = state; delegate.ownService = service;
        }
        // config.conf, where the runtime says it is. The self-test runs on
        // Band's defaults so it does not depend on the owner's settings.
        band_settings_defaults(&BandCurrentSettings);
        if (!delegate.selfTest && !delegate.serviceTest && !delegate.forwardedTest) {
            NSTask *where = [NSTask new]; NSPipe *pipe = [NSPipe pipe];
            where.executableURL = [NSURL fileURLWithPath:BandRuntimePath]; where.arguments = @[@"config-path"];
            where.standardOutput = pipe; where.standardError = NSFileHandle.fileHandleWithNullDevice;
            if ([where launchAndReturnError:nil]) {
                NSString *path = [[[NSString alloc] initWithData:[pipe.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                [where waitUntilExit];
                char error[512] = "";
                delegate.configPath = path;
                if (path.length && !band_settings_load(path.fileSystemRepresentation, &BandCurrentSettings, error, sizeof(error)))
                    fprintf(stderr, "config.conf is not used: %s\n", error);
            }
        }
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
