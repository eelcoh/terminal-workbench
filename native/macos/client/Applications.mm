#import "Applications.h"
#import "Settings.h"
#include "curated_apps.h"

static void addConfiguredApp(void *context, const char *identity, const char *name, const char *command, const char *directory) {
    NSMutableArray *apps = (__bridge NSMutableArray *)context;
    NSString *appID = @(identity), *title = @(name), *launch = @(command), *folder = @(directory);
    if (!appID.length || !launch.length || !folder) return;
    [apps addObject:@{@"id": appID, @"name": title.length ? title : appID, @"command": launch, @"directory": folder}];
}

NSArray<NSDictionary *> *BandConfiguredApplications(NSString *config, BOOL apple) {
    NSMutableArray<NSDictionary *> *apps = [NSMutableArray new];
    band_visit_configured_apps(config.fileSystemRepresentation, apple, addConfiguredApp, (__bridge void *)apps);
    return apps;
}

NSArray<NSDictionary *> *BandAvailableApplications(NSString *config, BOOL apple) {
    NSArray<NSDictionary *> *configured = BandConfiguredApplications(config, apple);
    // The Mac's executable paths say nothing about what's installed in a Linux workspace.
    if (!apple) return configured;

    NSMutableArray<NSDictionary *> *apps = [configured mutableCopy];
    NSSet *configuredIDs = [NSSet setWithArray:[configured valueForKey:@"id"]];
    NSString *path = NSProcessInfo.processInfo.environment[@"PATH"] ?: @"";
    NSMutableOrderedSet<NSString *> *directories = [NSMutableOrderedSet orderedSetWithArray:[path componentsSeparatedByString:@":"]];
    // Apps launched from Finder may start without the Homebrew or MacPorts path.
    [directories addObjectsFromArray:@[@"/opt/homebrew/bin", @"/usr/local/bin", @"/opt/local/bin"]];
    NSFileManager *files = NSFileManager.defaultManager;
    for (const BandCuratedApp &app : band_curated_apps) {
        NSString *identity = @(app.id);
        if ([configuredIDs containsObject:identity]) continue;
        for (NSString *directory in directories) {
            if (!directory.isAbsolutePath) continue;
            NSString *program = [directory stringByAppendingPathComponent:@(app.command)];
            BOOL isDirectory = NO;
            if ([program rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
                ![files fileExistsAtPath:program isDirectory:&isDirectory] || isDirectory ||
                ![files isExecutableFileAtPath:program]) continue;
            // Launch the exact executable we found, even when the session's shell has another PATH.
            NSString *command = [NSString stringWithFormat:@"'%@'", [program stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
            if ([command lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 1023) continue;
            [apps addObject:@{@"id": identity, @"name": @(app.name), @"command": command, @"directory": @"", @"detail": @(app.description)}];
            break;
        }
    }
    return apps;
}
