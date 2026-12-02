#import "ViewState.h"
#include <CommonCrypto/CommonDigest.h>
#include <cerrno>
#include <unistd.h>

static NSString *viewDirectory(NSString *state) {
    return [state stringByAppendingPathComponent:@"ui/macos"];
}

NSDictionary *BandReadViewState(NSString *state) {
    if (!state.length) return nil;
    NSString *path = [viewDirectory(state) stringByAppendingPathComponent:@"view.plist"];
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attributes[NSFileType] isEqual:NSFileTypeRegular] || [attributes fileSize] > 4 * 1024 * 1024) return nil;
    NSDictionary *view = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
    return [view[@"version"] isEqual:@1] ? view : nil;
}

BOOL BandWriteViewState(NSString *state, NSDictionary *view) {
    if (!state.length) return NO;
    NSString *directory = viewDirectory(state);
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:view format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    if (data && [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES
                                                         attributes:@{NSFilePosixPermissions: @0700} error:&error] &&
        [data writeToURL:[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"view.plist"]] options:NSDataWritingAtomic error:&error])
        return YES;
    NSLog(@"Band could not save the window's view: %@", error.localizedDescription);
    return NO;
}
static NSString *workspaceThemePath(NSString *state, NSString *workspaceKey) {
    if (!state.length || !workspaceKey.length) return nil;
    NSString *directory = [viewDirectory(state) stringByAppendingPathComponent:@"workspace-appearance"];
    // Both the host and the workspace ID are part of the key for SSH workspaces.
    NSData *key = [workspaceKey dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.bytes, (CC_LONG)key.length, hash);
    NSMutableString *filename = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (unsigned char byte : hash) [filename appendFormat:@"%02x", (unsigned)byte];
    return [directory stringByAppendingPathComponent:[filename stringByAppendingPathExtension:@"txt"]];
}

NSString *BandReadWorkspaceTheme(NSString *state, NSString *workspaceKey) {
    NSString *path = workspaceThemePath(state, workspaceKey);
    if (!path) return nil;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attributes[NSFileType] isEqual:NSFileTypeRegular] || [attributes fileSize] > 256) return nil;
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
}

BOOL BandWriteWorkspaceTheme(NSString *state, NSString *workspaceKey, NSString *name, NSError **error) {
    NSString *path = workspaceThemePath(state, workspaceKey);
    if (!path) return NO;
    NSFileManager *files = NSFileManager.defaultManager;
    if (!name) {
        if (unlink(path.fileSystemRepresentation) == 0) return YES;
        const int reason = errno;
        if (reason == ENOENT) return YES;
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:reason userInfo:@{NSFilePathErrorKey: path}];
        return NO;
    }
    return [files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                            attributes:@{NSFilePosixPermissions: @0700} error:error] &&
        [name writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error];
}
