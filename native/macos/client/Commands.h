#import <AppKit/AppKit.h>
#import "Settings.h"

// A chord as a menu item's key equivalent and modifier mask; nil when unbound.
NSString *BandKeyEquivalent(BandChord chord, NSEventModifierFlags *modifiers);
// A chord as the Mac writes it: ⌃⌥⇧⌘ and the key. Empty when unbound.
NSString *BandChordSymbols(BandChord chord);
NSImage *BandThemeCard(NSString *title, BandTheme theme, BOOL current);

// Commands: a panel over the window with a search field and the commands the
// client can run, each with its description and keys. Typing narrows the
// list by words; Return runs the selected command, Escape closes.
@interface CommandPalette : NSObject
// Entries are dictionaries with id, title, detail and keys.
- (void)showOver:(NSWindow *)window placeholder:(NSString *)placeholder
         entries:(NSArray<NSDictionary *> *)entries run:(void (^)(NSString *entryId))run;
// Theme entries also include a card image and whether the theme is current.
// Preview takes the highlighted id, or nil to clear the preview.
- (void)showOver:(NSWindow *)window placeholder:(NSString *)placeholder
         entries:(NSArray<NSDictionary *> *)entries preview:(void (^)(NSString *entryId))preview
             run:(void (^)(NSString *entryId))run;
- (void)close;
@property(readonly) BOOL visible;
// The entries a query leaves, in order: every word must occur in the title or description.
+ (NSArray<NSDictionary *> *)filter:(NSArray<NSDictionary *> *)entries query:(NSString *)query;
@end
