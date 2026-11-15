#import "StripController.h"
#import "Common.h"

@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

@implementation StripController {
    NSScrollView *_scroll;
    NSView *_document;
}
- (void)loadView {
    _current = -1;
    _scroll = [NSScrollView new];
    _scroll.hasHorizontalScroller = YES; _scroll.autohidesScrollers = YES; _scroll.drawsBackground = YES;
    _scroll.horizontalScrollElasticity = NSScrollElasticityAllowed; _scroll.verticalScrollElasticity = NSScrollElasticityNone;
    // The cards start under the toolbar's height, which the window's safe area reports.
    _scroll.automaticallyAdjustsContentInsets = NO;
    _document = [FlippedView new];
    _scroll.documentView = _document;
    _scroll.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(arrange) name:NSViewFrameDidChangeNotification object:_scroll];
    self.view = _scroll;
}
- (NSArray<PaneCard *> *)cards { return _current < 0 ? @[] : self.workspaces[_current].cards; }
- (NSArray<PaneCard *> *)allCards {
    NSMutableArray *all = [NSMutableArray new];
    for (Workspace *workspace in self.workspaces) if (workspace.cards) [all addObjectsFromArray:workspace.cards];
    return all;
}
- (void)arrange {
    const NSSize visible = _scroll.contentSize;
    const CGFloat gap = 12, top = _scroll.safeAreaInsets.top;
    const CGFloat width = MAX(280, floor((visible.width - gap * 3) / 2)), height = MAX(120, visible.height - top - gap);
    CGFloat x = gap;
    for (PaneCard *card in self.cards) { card.frame = NSMakeRect(x, top, width, height); x += width + gap; }
    _document.frame = NSMakeRect(0, 0, MAX(visible.width, x), visible.height);
}
- (void)viewDidLayout { [super viewDidLayout]; [self arrange]; }
- (PaneCard *)cardFor:(NSDictionary *)pane {
    PaneCard *card = [[PaneCard alloc] initWithName:pane[@"name"] socket:pane[@"socket"]];
    card.theme = self.workspaces[_current].theme;
    card.terminal.owner = self;
    return card;
}
// Other workspaces' cards leave the strip but keep their attachment.
- (void)showWorkspace:(NSInteger)index {
    if (index < 0 || index >= NSInteger(self.workspaces.count) || index == _current) return;
    for (PaneCard *card in self.cards) [card removeFromSuperview];
    _current = index;
    Workspace *workspace = self.workspaces[index];
    if (!workspace.cards) {
        workspace.cards = [NSMutableArray new];
        for (NSDictionary *pane in workspace.panes) [workspace.cards addObject:[self cardFor:pane]];
    }
    for (PaneCard *card in workspace.cards) [_document addSubview:card];
    // The ground under the cards is a step from the workspace's background
    // (darker on dark themes, the surface tone on light ones), and the window
    // is light or dark with it.
    const BandTheme theme = workspace.theme;
    _scroll.backgroundColor = theme.light ? mix(theme.background, theme.foreground, 0.035) : mix(theme.background, BandRgb{0, 0, 0}, 0.3);
    self.view.window.appearance = [NSAppearance appearanceNamed:theme.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    [self arrange];
    [_scroll.contentView scrollToPoint:NSZeroPoint];
    self.view.window.title = workspace.name;
    if (self.changed) self.changed();
}
- (void)addPane {
    if (_current < 0) return;
    Workspace *workspace = self.workspaces[_current];
    NSDictionary *pane = @{@"name": @"zsh"};
    [workspace.panes addObject:pane];
    PaneCard *card = [self cardFor:pane];
    [workspace.cards addObject:card]; [_document addSubview:card];
    [self arrange];
    [self focusPane:workspace.cards.count - 1];
}
- (void)focusPane:(NSInteger)index {
    NSArray<PaneCard *> *cards = self.cards;
    if (index < 0 || index >= NSInteger(cards.count)) return;
    [self.view.window makeFirstResponder:cards[index].terminal];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.22; context.allowsImplicitAnimation = YES;
        [cards[index] scrollRectToVisible:NSInsetRect(cards[index].bounds, -12, 0)];
    }];
}
- (void)terminalTookFocus:(TerminalView *)terminal {
    for (PaneCard *card in self.cards) card.focused = card.terminal == terminal;
    if (self.changed) self.changed();
}
- (NSInteger)focusedIndex { NSArray<PaneCard *> *cards = self.cards; for (NSUInteger i = 0; i < cards.count; ++i) if (cards[i].focused) return i; return -1; }
@end
