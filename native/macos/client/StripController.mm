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
- (NSArray<PaneCard *> *)cards { return _current < 0 ? @[] : (self.workspaces[_current].cards ?: @[]); }
- (NSArray<PaneCard *> *)allCards {
    NSMutableArray *all = [NSMutableArray new];
    for (Workspace *workspace in self.workspaces) if (workspace.cards) [all addObjectsFromArray:workspace.cards];
    return all;
}
- (void)arrange {
    const NSSize visible = _scroll.contentSize;
    const CGFloat gap = 12, top = _scroll.safeAreaInsets.top;
    const CGFloat height = MAX(120, visible.height - top - gap);
    CGFloat x = gap;
    // A pane takes its share of the strip, or all of it; the gap comes out of the share.
    for (PaneCard *card in self.cards) {
        const double share = card.pane.full ? 1 : card.pane.width > 0 ? card.pane.width : BandCurrentSettings.terminal_width;
        const CGFloat width = MAX(240, floor((visible.width - gap) * share - gap));
        card.frame = NSMakeRect(x, top, width, height); x += width + gap;
    }
    _document.frame = NSMakeRect(0, 0, MAX(visible.width, x), visible.height);
}
- (void)viewDidLayout { [super viewDidLayout]; [self arrange]; }
- (PaneCard *)cardFor:(Pane *)pane in:(Workspace *)workspace {
    PaneCard *card = [[PaneCard alloc] initWithPane:pane];
    card.theme = workspace.displayedTheme;
    card.terminal.owner = self;
    return card;
}
- (PaneCard *)cardForPane:(Pane *)pane { for (PaneCard *card in self.allCards) if (card.pane == pane) return card; return nil; }
- (PaneCard *)focusedCard { for (PaneCard *card in self.cards) if (card.focused) return card; return nil; }
- (void)leave:(PaneCard *)card { [card.terminal stop]; [card removeFromSuperview]; [card.pane stopWatching]; }

- (void)setWorkspaces:(NSArray<Workspace *> *)next {
    [self setWorkspaces:next showing:nil];
}
- (void)setWorkspaces:(NSArray<Workspace *> *)next showing:(Workspace *)preferred {
    Workspace *shown = _current >= 0 ? _workspaces[_current] : nil;
    const NSInteger focused = self.focusedIndex;
    const NSPoint scrollOrigin = _scroll.contentView.bounds.origin;
    NSMutableDictionary<NSValue *, PaneCard *> *cards = [NSMutableDictionary new];
    for (PaneCard *card in self.allCards) cards[[NSValue valueWithNonretainedObject:card.pane]] = card;
    // A workspace that has been shown keeps a card per pane, in the catalog's
    // order; a pane that moved in from elsewhere brings its card along.
    for (Workspace *workspace in next) {
        if (!workspace.cards && workspace != shown) {
            BOOL hasMovedCard = NO;
            for (Pane *pane in workspace.panes) {
                if (cards[[NSValue valueWithNonretainedObject:pane]]) { hasMovedCard = YES; break; }
            }
            if (!hasMovedCard) continue;
        }
        NSMutableArray<PaneCard *> *kept = [NSMutableArray new];
        const BandTheme theme = workspace.displayedTheme;
        for (Pane *pane in workspace.panes) {
            NSValue *key = [NSValue valueWithNonretainedObject:pane];
            PaneCard *card = cards[key] ?: [self cardFor:pane in:workspace];
            [cards removeObjectForKey:key];
            card.theme = theme;
            [kept addObject:card];
        }
        workspace.cards = kept;
    }
    for (PaneCard *card in cards.allValues) [self leave:card];
    _workspaces = next;
    for (NSView *view in [_document.subviews copy]) [view removeFromSuperview];
    _current = -1;
    Workspace *target = preferred ?: shown;
    const NSUInteger index = target ? [next indexOfObjectIdenticalTo:target] : NSNotFound;
    if (!next.count) { if (self.changed) self.changed(); return; }
    [self showWorkspace:index == NSNotFound ? 0 : index];
    if (!self.focusedCard) [self focusPane:MAX(0, MIN(focused, NSInteger(self.cards.count) - 1))];
    if (index != NSNotFound && target == shown) {
        [_scroll.contentView scrollToPoint:[_scroll.contentView constrainBoundsRect:
            (NSRect){scrollOrigin, _scroll.contentView.bounds.size}].origin];
        [_scroll reflectScrolledClipView:_scroll.contentView];
    }
}
// Other workspaces' cards leave the strip but keep their attachment.
- (void)showWorkspace:(NSInteger)index {
    if (index < 0 || index >= NSInteger(self.workspaces.count) || index == _current) return;
    for (PaneCard *card in self.cards) [card removeFromSuperview];
    _current = index;
    Workspace *workspace = self.workspaces[index];
    if (!workspace.cards) {
        workspace.cards = [NSMutableArray new];
        for (Pane *pane in workspace.panes) [workspace.cards addObject:[self cardFor:pane in:workspace]];
    }
    for (PaneCard *card in workspace.cards) [_document addSubview:card];
    [self applyWorkspaceBackground:workspace.displayedTheme];
    [self arrange];
    [_scroll.contentView scrollToPoint:NSZeroPoint];
    self.view.window.title = workspace.name;
    if (self.changed) self.changed();
}
- (void)refreshAppearanceOfWorkspace:(Workspace *)workspace {
    const BandTheme theme = workspace.displayedTheme;
    for (PaneCard *card in workspace.cards) card.theme = theme;
    if (_current >= 0 && self.workspaces[_current] == workspace) [self applyWorkspaceBackground:theme];
}
- (void)applyWorkspaceBackground:(BandTheme)theme {
    // The ground under the cards is a step from the workspace's background
    // (darker on dark themes, the surface tone on light ones), and the window
    // is light or dark with it.
    _scroll.backgroundColor = theme.light ? mix(theme.background, theme.foreground, 0.035) : mix(theme.background, BandRgb{0, 0, 0}, 0.3);
    self.view.window.appearance = [NSAppearance appearanceNamed:theme.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
}
- (void)addPane {
    if (_current < 0) return;
    Workspace *workspace = self.workspaces[_current];
    Pane *pane = [Pane new];
    [workspace.panes addObject:pane];
    PaneCard *card = [self cardFor:pane in:workspace];
    [workspace.cards addObject:card]; [_document addSubview:card];
    [self arrange];
    [self focusPane:workspace.cards.count - 1];
}
- (void)removeFocusedPane {
    PaneCard *card = self.focusedCard;
    if (_current < 0 || !card) return;
    Workspace *workspace = self.workspaces[_current];
    const NSInteger index = [workspace.cards indexOfObjectIdenticalTo:card];
    [workspace.cards removeObject:card]; [workspace.panes removeObject:card.pane];
    [self leave:card];
    [self arrange];
    [self focusPane:MAX(0, MIN(index, NSInteger(workspace.cards.count) - 1))];
    if (self.changed) self.changed();
}
- (void)showPane:(Pane *)pane {
    for (NSUInteger w = 0; w < self.workspaces.count; ++w) {
        const NSUInteger index = [self.workspaces[w].panes indexOfObjectIdenticalTo:pane];
        if (index == NSNotFound) continue;
        [self showWorkspace:w];
        [self focusPane:index];
        return;
    }
}
- (void)terminalWantsNewShell:(TerminalView *)terminal {
    for (PaneCard *card in self.allCards) if (card.terminal == terminal && self.wantsNewShell) self.wantsNewShell(card.pane);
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
