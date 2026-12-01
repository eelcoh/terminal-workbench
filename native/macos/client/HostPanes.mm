#import "HostPanes.h"
#import "Settings.h"

static BOOL plainText(id value, NSUInteger maximum) {
    return [value isKindOfClass:NSString.class] &&
        [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= maximum &&
        [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound;
}

static BOOL validDestination(id destination) {
    return plainText(destination, 255) && band_ssh_destination_valid([destination UTF8String]);
}

static void addConfiguredHost(void *context, const char *identity, const char *name, const char *destination, const char *directory) {
    NSMutableDictionary *hosts = (__bridge NSMutableDictionary *)context;
    hosts[@(identity)] = @{@"id": @(identity), @"name": @(name), @"destination": @(destination), @"directory": @(directory)};
}

NSArray<NSDictionary *> *BandLocalHosts(NSString *config, NSString *state) {
    NSMutableDictionary<NSString *, NSDictionary *> *hosts = [NSMutableDictionary new];
    band_visit_configured_hosts(config.fileSystemRepresentation, addConfiguredHost, (__bridge void *)hosts);
    NSString *path = [state stringByAppendingPathComponent:@"ui/hosts.json"];
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if ([attributes[NSFileType] isEqual:NSFileTypeRegular] && [attributes fileSize] <= 1024 * 1024) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        id saved = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([saved isKindOfClass:NSDictionary.class] && [saved[@"version"] isEqual:@1] &&
            [saved[@"hosts"] isKindOfClass:NSArray.class]) {
            for (id host in saved[@"hosts"]) {
                if (![host isKindOfClass:NSDictionary.class]) continue;
                NSString *identity = host[@"id"], *name = host[@"name"], *directory = host[@"directory"] ?: @"";
                if (!plainText(identity, 34) || !band_host_id_valid(identity.UTF8String) ||
                    !validDestination(host[@"destination"]) || !plainText(directory, 1023)) continue;
                hosts[identity] = @{@"id": identity, @"name": plainText(name, 63) && name.length ? name : identity,
                                    @"destination": host[@"destination"], @"directory": directory};
            }
        }
    }
    return [hosts.allValues sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES
                                                                                         selector:@selector(localizedStandardCompare:)],
                                                         [NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];
}

static NSString *shellQuote(NSString *text) {
    return [NSString stringWithFormat:@"'%@'", [text stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

static NSString *hostPaneBase(NSString *destination) {
    NSString *lowercase = destination.lowercaseString;
    NSString *base = [lowercase stringByReplacingOccurrencesOfString:@"[^a-z0-9]+" withString:@"-" options:NSRegularExpressionSearch
                                                               range:NSMakeRange(0, lowercase.length)];
    base = [base stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-"]];
    return base.length ? [base substringToIndex:MIN(base.length, 34)] : @"host";
}

NSDictionary *BandHostPaneRequest(NSDictionary *host, NSSet<NSString *> *runningAppIDs, NSString **error) {
    NSString *destination = host[@"destination"], *directory = host[@"directory"] ?: @"";
    if (!validDestination(destination)) {
        *error = @"Enter an SSH alias, hostname or user@host without spaces or a leading dash.";
        return nil;
    }
    if (!plainText(directory, 1023)) {
        *error = @"The remote folder is too long or contains control characters.";
        return nil;
    }
    NSString *command = [@"ssh -t -- " stringByAppendingString:shellQuote(destination)];
    if (directory.length) {
        NSString *cd = @"cd";
        if ([directory hasPrefix:@"~/"] && directory.length > 2)
            cd = [@"cd ~/" stringByAppendingString:shellQuote([directory substringFromIndex:2])];
        else if (![directory isEqualToString:@"~"] && ![directory isEqualToString:@"~/"])
            cd = [@"cd " stringByAppendingString:shellQuote([directory hasPrefix:@"-"] ? [@"./" stringByAppendingString:directory] : directory)];
        NSString *remote = [cd stringByAppendingString:@" && exec \"$SHELL\" -l"];
        command = [command stringByAppendingFormat:@" %@", shellQuote(remote)];
    }
    if (!plainText(command, 1023)) {
        *error = @"The SSH destination and remote folder make the command too long.";
        return nil;
    }

    NSString *base = host[@"id"];
    if (!plainText(base, 34) || !band_host_id_valid(base.UTF8String)) base = hostPaneBase(destination);
    NSString *identity = [@"_host-" stringByAppendingString:base];
    for (NSUInteger index = 2; [runningAppIDs containsObject:identity]; ++index) {
        NSString *suffix = [NSString stringWithFormat:@"_%lu", (unsigned long)index];
        identity = [NSString stringWithFormat:@"_host-%@%@", [base substringToIndex:MIN(base.length, 34 - suffix.length)], suffix];
    }
    NSString *name = host[@"name"];
    if (!plainText(name, 63) || !name.length)
        name = destination.length > 63 ? [[destination substringToIndex:60] stringByAppendingString:@"…"] : destination;
    return @{@"title": name, @"app": @{@"id": identity, @"command": command}};
}
