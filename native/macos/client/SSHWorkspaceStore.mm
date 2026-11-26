#import "SSHWorkspaceStore.h"
#import "SSHSession.h"
#import "SessionService.h"
#include <CommonCrypto/CommonDigest.h>

static NSString *storeDirectory(NSString *state) {
    return [state stringByAppendingPathComponent:@"ui/macos/ssh-workspaces"];
}

static NSString *filename(NSDictionary *profile) {
    // The same display name or workspace ID can appear on different hosts.
    NSString *key = [NSString stringWithFormat:@"%@\n%@\n%@", profile[@"host"], profile[@"directory"], profile[@"workspace"]];
    NSData *bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    NSMutableString *name = [NSMutableString stringWithCapacity:sizeof(hash) * 2 + 6];
    for (unsigned char byte : hash) [name appendFormat:@"%02x", (unsigned)byte];
    return [name stringByAppendingPathExtension:@"plist"];
}

static BOOL validProfile(id item) {
    if (![item isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *profile = item;
    NSString *host = profile[@"host"], *directory = profile[@"directory"], *relay = profile[@"relay"];
    return [host isKindOfClass:NSString.class] && [directory isKindOfClass:NSString.class] &&
        [relay isKindOfClass:NSString.class] && [profile[@"name"] isKindOfClass:NSString.class] &&
        BandValidSessionIdentity(profile[@"workspace"]) && [SSHSession validHost:host directory:directory] &&
        [SSHSession validRelayRuntime:relay];
}

NSArray<NSDictionary *> *BandOpenSSHWorkspaces(NSString *state) {
    NSString *directory = storeDirectory(state);
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableArray<NSDictionary *> *profiles = [NSMutableArray new];
    for (NSString *name in [files contentsOfDirectoryAtPath:directory error:nil]) {
        if (name.length != 70 || ![name.pathExtension isEqualToString:@"plist"]) continue;
        NSString *path = [directory stringByAppendingPathComponent:name];
        NSDictionary *attributes = [files attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular] || [attributes fileSize] > 64 * 1024) continue;
        NSDictionary *profile = [NSDictionary dictionaryWithContentsOfFile:path];
        if (validProfile(profile) && [name isEqualToString:filename(profile)]) [profiles addObject:profile];
    }
    [profiles sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"host" ascending:YES],
                                    [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
    return profiles;
}

void BandSaveOpenSSHWorkspace(NSString *state, NSDictionary *profile) {
    if (!state.length || !validProfile(profile)) return;
    NSString *directory = storeDirectory(state);
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES
                                                   attributes:@{NSFilePosixPermissions: @0700} error:&error] ||
        ![profile writeToURL:[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:filename(profile)]] error:&error])
        NSLog(@"Band could not save an open SSH workspace: %@", error.localizedDescription);
}

void BandForgetOpenSSHWorkspace(NSString *state, NSDictionary *profile) {
    if (!state.length || !BandValidSessionIdentity(profile[@"workspace"])) return;
    NSString *path = [storeDirectory(state) stringByAppendingPathComponent:filename(profile)];
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtPath:path error:&error] && error.code != NSFileNoSuchFileError)
        NSLog(@"Band could not forget an open SSH workspace: %@", error.localizedDescription);
}
