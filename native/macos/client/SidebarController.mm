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
}
- (void)reload {
    _reloading = YES;
    _rowKeys.clear();
    NSInteger selected = -1;
    for (NSUInteger w = 0; w < self.strip.workspaces.count; ++w) {
        _rowKeys.push_back({int(w), -1});
        for (NSUInteger k = 0; k < self.strip.workspaces[w].panes.count; ++k) {
            if (NSInteger(w) == self.strip.current && NSInteger(k) == self.strip.focusedIndex) selected = _rowKeys.size();
            _rowKeys.push_back({int(w), int(k)});
        }
    }
    [_table reloadData];
    if (selected >= 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:NO];
    _reloading = NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _rowKeys.size(); }
- (BOOL)tableView:(NSTableView *)table isGroupRow:(NSInteger)row { return _rowKeys[row].second < 0; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return _rowKeys[row].second >= 0; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const auto key = _rowKeys[row];
    Workspace *workspace = self.strip.workspaces[key.first];
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *label = [NSTextField labelWithString:key.second < 0 ? workspace.name : workspace.panes[key.second][@"name"]];
    label.translatesAutoresizingMaskIntoConstraints = NO; label.lineBreakMode = NSLineBreakByTruncatingTail;
    [cell addSubview:label]; cell.textField = label;
    if (key.second < 0) {
        [NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
        return cell;
    }
    NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:nil]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:icon]; cell.imageView = icon;
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2], [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor], [icon.widthAnchor constraintEqualToConstant:18],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4]]];
    return cell;
}
// A pane of another workspace brings that workspace into the strip.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    const NSInteger row = _table.selectedRow;
    if (_reloading || row < 0) return;
    const auto key = _rowKeys[row];
    if (key.first != self.strip.current) [self.strip showWorkspace:key.first];
    if (key.second != self.strip.focusedIndex) [self.strip focusPane:key.second];
}
@end
