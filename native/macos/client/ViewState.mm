#import "ViewState.h"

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
