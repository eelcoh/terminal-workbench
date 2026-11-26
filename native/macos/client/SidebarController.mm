#import "SidebarController.h"
#include <utility>
#include <vector>

@implementation SidebarController {
    NSTableView *_table;
    // Rows: (workspace, -1) for a group, (workspace, pane) below it.
    std::vector<std::pair<int, int>> _rowKeys;
    BOOL _reloading;
}
- (void)loadView {
    _table = [NSTableView new];
    _table.style = NSTableViewStyleSourceList; _table.headerView = nil; _table.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    _table.floatsGroupRows = NO; _table.allowsEmptySelection = YES;
    [_table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"pane"]];
    _table.dataSource = self; _table.delegate = self;
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = _table; scroll.drawsBackground = NO; scroll.hasVerticalScroller = YES; scroll.autohidesScrollers = YES;
    self.view = scroll;
    // A changed fact redraws the list; a burst of them (a shell starting) once.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(factsChanged) name:PaneFactsChanged object:nil];
}
- (void)factsChanged {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self performSelector:@selector(reload) withObject:nil afterDelay:0.05];
}
- (void)reload {
    _reloading = YES;
    _rowKeys.clear();
    NSInteger selected = -1;
    for (NSUInteger w = 0; w < self.strip.workspaces.count; ++w) {
        Workspace *workspace = self.strip.workspaces[w];
        if (NSInteger(w) == self.strip.current && !workspace.panes.count) selected = _rowKeys.size();
        _rowKeys.push_back({int(w), -1});
        for (NSUInteger k = 0; k < workspace.panes.count; ++k) {
            if (NSInteger(w) == self.strip.current && NSInteger(k) == self.strip.focusedIndex) selected = _rowKeys.size();
            _rowKeys.push_back({int(w), int(k)});
        }
    }
    [_table reloadData];
    if (selected >= 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:NO];
    else [_table deselectAll:nil];
    _reloading = NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _rowKeys.size(); }
// A pane's row, as in the Qt client's sidebar: kind, program, changes, then
// the repository or outside one the folder, fainter. An agent's icon carries
// its state: needs input, ready, or working.
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const auto key = _rowKeys[row];
    Workspace *workspace = self.strip.workspaces[key.first];
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *label = [NSTextField labelWithString:@""];
    label.translatesAutoresizingMaskIntoConstraints = NO; label.lineBreakMode = NSLineBreakByTruncatingTail;
    [cell addSubview:label]; cell.textField = label;
    if (key.second < 0) {
        label.stringValue = workspace.name;
        label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
        NSString *location = workspace.hostLabel.length ? [@"SSH · " stringByAppendingString:workspace.hostLabel] : nil;
        cell.toolTip = location ? [NSString stringWithFormat:@"%@ (%@)", workspace.name, location] : workspace.name;
        NSLayoutXAxisAnchor *end = cell.trailingAnchor;
        if (location) {
            NSTextField *host = [NSTextField labelWithString:location];
            host.translatesAutoresizingMaskIntoConstraints = NO;
            host.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
            host.textColor = NSColor.secondaryLabelColor;
            host.lineBreakMode = NSLineBreakByTruncatingTail;
            [host setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [cell addSubview:host];
            [NSLayoutConstraint activateConstraints:@[
                [host.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
                [host.widthAnchor constraintLessThanOrEqualToAnchor:cell.widthAnchor multiplier:0.45],
                [host.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
            end = host.leadingAnchor;
        }
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [label.trailingAnchor constraintLessThanOrEqualToAnchor:end constant:-4],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
        return cell;
    }
    Pane *pane = workspace.panes[key.second];
    NSString *name = pane.name, *place = pane.shortPlace;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:name];
    if (pane.dirty) [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"  \u25cf" attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:7], NSForegroundColorAttributeName: NSColor.secondaryLabelColor, NSBaselineOffsetAttributeName: @2}]];
    if (place.length && ![place isEqualToString:name]) [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:place] attributes:@{NSForegroundColorAttributeName: NSColor.tertiaryLabelColor}]];
    label.attributedStringValue = text;
    NSString *fullPlace = pane.place;
    NSArray<NSString *> *details = [@[name, [fullPlace isEqualToString:name] ? @"" : fullPlace, pane.state,
                                      pane.dirty ? @"uncommitted changes" : @""] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    cell.toolTip = [details componentsJoinedByString:@" · "];
    NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:pane.symbol accessibilityDescription:pane.kind]];
    if (pane.needsInput) icon.contentTintColor = NSColor.systemOrangeColor;
    else if ([pane.state isEqualToString:@"Ready"]) icon.contentTintColor = NSColor.systemGreenColor;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:icon]; cell.imageView = icon;
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:10], [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor], [icon.widthAnchor constraintEqualToConstant:18],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4]]];
    return cell;
}
// A pane of another workspace brings that workspace into the strip.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    const NSInteger row = _table.selectedRow;
    if (_reloading || row < 0 || row >= NSInteger(_rowKeys.size())) return;
    const auto key = _rowKeys[row];
    const BOOL switched = key.first != self.strip.current;
    if (switched) [self.strip showWorkspace:key.first];
    const NSInteger pane = key.second < 0 ? MAX(0, self.strip.focusedIndex) : key.second;
    [self.strip focusPane:pane];
}
@end
