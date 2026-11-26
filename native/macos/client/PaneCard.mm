#import "PaneCard.h"
#import "Common.h"
#import <QuartzCore/QuartzCore.h>

@implementation PaneCard {
    NSImageView *_icon;
    NSTextField *_name, *_place, *_state;
    NSView *_dirty;
}
- (instancetype)initWithPane:(Pane *)pane {
    self = [super initWithFrame:NSZeroRect];
    _pane = pane;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8; self.layer.cornerCurve = kCACornerCurveContinuous; self.layer.masksToBounds = YES;
    self.layer.borderWidth = 1;
    _icon = [NSImageView new];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    _name = [NSTextField labelWithString:@""]; _name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _place = [NSTextField labelWithString:@""]; _place.font = [NSFont systemFontOfSize:12]; _place.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _state = [NSTextField labelWithString:@""]; _state.font = [NSFont systemFontOfSize:12];
    // Uncommitted changes in the pane's worktree.
    _dirty = [NSView new]; _dirty.wantsLayer = YES; _dirty.layer.cornerRadius = 3; _dirty.toolTip = @"Uncommitted changes";
    _terminal = [[TerminalView alloc] initWithSocket:pane.socket forwarded:pane.forwarded];
    // A disposable pane's runtime exists from here on; its facts can be followed.
    if (!pane.socket) { pane.socket = _terminal.socketPath; [pane watch]; }
    for (NSView *view in @[_icon, _name, _place, _dirty, _state, _terminal]) [self addSubview:view];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(factsChanged) name:PaneFactsChanged object:pane];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(factsChanged) name:BandTerminalAttachmentChanged object:_terminal];
    self.theme = BandCurrentSettings.theme;
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (BOOL)isFlipped { return YES; }
// The header, as in the Qt client: kind, program, place, changes; the agent's state at the right.
- (void)factsChanged {
    _icon.image = [NSImage imageWithSystemSymbolName:_pane.symbol accessibilityDescription:_pane.kind];
    NSString *name = _pane.name, *place = _pane.place;
    _name.stringValue = name;
    _place.stringValue = [place isEqualToString:name] ? @"" : place;
    _state.stringValue = _pane.state.length ? _pane.state : (_pane.forwarded && _terminal.live ? @"Input here" : @"");
    _state.toolTip = _terminal.live ? @"Input in this window" : _terminal.status;
    _state.textColor = _pane.needsInput ? [self tone:@"waiting"] : [_pane.state isEqualToString:@"Ready"] ? [self tone:@"ready"] : mix(_theme.background, _theme.foreground, 0.65);
    _dirty.hidden = !_pane.dirty;
    self.needsLayout = YES;
}
// The Qt client's fixed tones for an agent that needs input and one that is ready.
- (NSColor *)tone:(NSString *)name {
    const BOOL waiting = [name isEqualToString:@"waiting"];
    const unsigned hex = _theme.light ? (waiting ? 0x835612 : 0x2b704d) : (waiting ? 0xe6c689 : 0xa5d2b1);
    return [NSColor colorWithSRGBRed:(hex >> 16) / 255.0 green:((hex >> 8) & 255) / 255.0 blue:(hex & 255) / 255.0 alpha:1];
}
- (void)layout {
    [super layout];
    const CGFloat width = self.bounds.size.width;
    _icon.frame = NSMakeRect(14, 8, 16, 16);
    [_state sizeToFit]; _state.frameOrigin = NSMakePoint(width - 14 - _state.frame.size.width, 8);
    const CGFloat limit = NSMinX(_state.frame) - (_state.stringValue.length ? 12 : 0) - (_dirty.hidden ? 0 : 14);
    [_name sizeToFit];
    _name.frame = NSMakeRect(36, 8, MIN(_name.frame.size.width, MAX(0, (limit - 36) * (_place.stringValue.length ? 0.5 : 1))), _name.frame.size.height);
    [_place sizeToFit];
    _place.frame = NSMakeRect(NSMaxX(_name.frame) + 6, 8, MAX(0, MIN(_place.frame.size.width, limit - NSMaxX(_name.frame) - 6)), _place.frame.size.height);
    _dirty.frame = NSMakeRect((_place.stringValue.length ? NSMaxX(_place.frame) : NSMaxX(_name.frame)) + 7, 13, 6, 6);
    _terminal.frame = NSMakeRect(1, 32, width - 2, self.bounds.size.height - 33);
}
// The tones are the Qt client's: text and lines are steps between the
// theme's background and foreground, the accent is its cursor color.
- (void)setTheme:(BandTheme)theme {
    _theme = theme;
    self.layer.backgroundColor = color(vt(theme.background)).CGColor;
    _icon.contentTintColor = mix(theme.background, theme.foreground, 0.65);
    _place.textColor = mix(theme.background, theme.foreground, 0.5);
    _dirty.layer.backgroundColor = mix(theme.background, theme.foreground, 0.65).CGColor;
    _terminal.theme = theme;
    self.focused = _focused;
    [self factsChanged];
}
- (void)setFocused:(BOOL)focused {
    _focused = focused;
    self.layer.borderColor = (focused ? color(vt(_theme.cursor), 0.55) : mix(_theme.background, _theme.foreground, 0.19)).CGColor;
    _name.textColor = focused ? color(vt(_theme.foreground)) : mix(_theme.background, _theme.foreground, 0.65);
}
@end
