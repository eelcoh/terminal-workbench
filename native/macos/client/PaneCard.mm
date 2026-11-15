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
    self.layer.borderWidth = 1;
    _icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    _name = [NSTextField labelWithString:name]; _name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _place = [NSTextField labelWithString:socket ? @"" : @"~"]; _place.font = [NSFont systemFontOfSize:12];
    _terminal = [[TerminalView alloc] initWithSocket:socket];
    for (NSView *view in @[_icon, _name, _place, _terminal]) [self addSubview:view];
    self.theme = BandCurrentSettings.theme;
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
// The tones are the Qt client's: text and lines are steps between the
// theme's background and foreground, the accent is its cursor color.
- (void)setTheme:(BandTheme)theme {
    _theme = theme;
    self.layer.backgroundColor = color(vt(theme.background)).CGColor;
    _icon.contentTintColor = mix(theme.background, theme.foreground, 0.65);
    _place.textColor = mix(theme.background, theme.foreground, 0.5);
    _terminal.theme = theme;
    self.focused = _focused;
}
- (void)setFocused:(BOOL)focused {
    _focused = focused;
    self.layer.borderColor = (focused ? color(vt(_theme.cursor), 0.55) : mix(_theme.background, _theme.foreground, 0.19)).CGColor;
    _name.textColor = focused ? color(vt(_theme.foreground)) : mix(_theme.background, _theme.foreground, 0.65);
}
@end
