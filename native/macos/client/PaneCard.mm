#import "PaneCard.h"
#import "Common.h"
#import <QuartzCore/QuartzCore.h>

@implementation PaneCard {
    NSImageView *_icon;
    NSTextField *_name, *_place;
}
- (instancetype)initWithName:(NSString *)name socket:(NSString *)socket {
    self = [super initWithFrame:NSZeroRect];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8; self.layer.cornerCurve = kCACornerCurveContinuous; self.layer.masksToBounds = YES;
    self.layer.backgroundColor = color(kBackground).CGColor; self.layer.borderWidth = 1;
    _icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    _icon.contentTintColor = NSColor.secondaryLabelColor;
    _name = [NSTextField labelWithString:name]; _name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _place = [NSTextField labelWithString:socket ? @"" : @"~"]; _place.font = [NSFont systemFontOfSize:12]; _place.textColor = NSColor.tertiaryLabelColor;
    _terminal = [[TerminalView alloc] initWithSocket:socket];
    for (NSView *view in @[_icon, _name, _place, _terminal]) [self addSubview:view];
    self.focused = NO;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)layout {
    [super layout];
    _icon.frame = NSMakeRect(14, 8, 16, 16);
    [_name sizeToFit]; _name.frameOrigin = NSMakePoint(36, 8);
    [_place sizeToFit]; _place.frameOrigin = NSMakePoint(NSMaxX(_name.frame) + 6, 8);
    _terminal.frame = NSMakeRect(1, 32, self.bounds.size.width - 2, self.bounds.size.height - 33);
}
- (void)setFocused:(BOOL)focused {
    _focused = focused;
    self.layer.borderColor = (focused ? [NSColor.controlAccentColor colorWithAlphaComponent:0.55] : [NSColor colorWithWhite:1 alpha:0.09]).CGColor;
    _name.textColor = focused ? NSColor.labelColor : NSColor.secondaryLabelColor;
}
@end
