#import <Foundation/Foundation.h>

// Open workspace references in the local client's state directory.
NSArray<NSDictionary *> *BandOpenSSHWorkspaces(NSString *state);
void BandSaveOpenSSHWorkspace(NSString *state, NSDictionary *profile);
void BandForgetOpenSSHWorkspace(NSString *state, NSDictionary *profile);
