#import "HistoryWindow.h"

@implementation HistoryWindow {
    NSTableView *_table;
    NSTextField *_summary, *_note;
    std::vector<SessionRecord> _rows;
    NSDateFormatter *_date, *_time;
    unsigned _revision;
    double _priorSeconds;
    BOOL _loaded;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,730,422)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                  NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    window.title = @"Usage History";
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(700,310);
    [window center];
    _date = [NSDateFormatter new];
    _date.dateStyle = NSDateFormatterMediumStyle;
    _date.timeStyle = NSDateFormatterShortStyle;
    _time = [NSDateFormatter new];
    _time.timeStyle = NSDateFormatterShortStyle;
    _summary = [NSTextField labelWithString:@""];
    _summary.font = [NSFont systemFontOfSize:17 weight:NSFontWeightSemibold];
    _note = [NSTextField wrappingLabelWithString:@""];
    _note.font = [NSFont systemFontOfSize:12];
    _note.textColor = NSColor.secondaryLabelColor;

    _table = [NSTableView new];
    _table.style = NSTableViewStyleFullWidth;
    _table.rowHeight = 30;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.allowsColumnReordering = NO;
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    NSArray *names = @[@"Started", @"Ended", @"Duration", @"Weekly used", @"Status"];
    CGFloat widths[] = {182, 98, 112, 110, 117};
    for (NSUInteger i = 0; i < names.count; ++i) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:names[i]];
        c.title = names[i];
        c.minWidth = widths[i];
        c.width = widths[i];
        [_table addTableColumn:c];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.documentView = _table;
    NSView *body = window.contentView;
    for (NSView *v in @[_summary,scroll,_note]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [body addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [v.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:20],
            [v.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-20]]];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_summary.topAnchor constraintEqualToAnchor:body.topAnchor constant:16],
        [scroll.topAnchor constraintEqualToAnchor:_summary.bottomAnchor constant:14],
        [_note.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:12],
        [_note.bottomAnchor constraintEqualToAnchor:body.bottomAnchor constant:-16]]];
    return self;
}

- (void)update:(History &)h {
    if (!_loaded || _revision != h.revision) {
        _loaded = YES;
        _revision = h.revision;
        _rows = h.records();
        _priorSeconds = 0;
        for (size_t i = 1; i < _rows.size(); ++i) _priorSeconds += _rows[i].seconds;
        _note.stringValue = h.failed ? @"History storage unavailable. Some sessions may be missing." :
            @"Weekly usage includes other activity on this account. 0% means no visible change. A dash means there weren’t enough readings. Partial or interrupted rows show only what was observed. Saved locally on this Mac.";
        [_table reloadData];
    } else if (h.current.state == SessionState::live && !_rows.empty() && _rows.front().id == h.current.id) {
        _rows.front() = h.current;
        [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:0]
                         columnIndexes:[NSIndexSet indexSetWithIndex:2]];
    }
    _summary.stringValue = _rows.empty() ? @"No listening sessions yet" :
        [NSString stringWithFormat:@"%zu session%@  ·  %@ observed", _rows.size(),
            _rows.size() == 1 ? @"" : @"s", durationLabel(_priorSeconds + _rows.front().seconds)];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _rows.size(); }

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    const auto &r = _rows.at(i);
    NSString *key = column.identifier;
    NSTextField *cell = [table makeViewWithIdentifier:key owner:self];
    if (!cell) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = key;
        cell.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        cell.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    cell.textColor = NSColor.labelColor;
    if ([key isEqual:@"Started"]) cell.stringValue = [_date stringFromDate:[NSDate dateWithTimeIntervalSince1970:r.start]];
    else if ([key isEqual:@"Ended"]) {
        NSDate *end = [NSDate dateWithTimeIntervalSince1970:r.end];
        cell.stringValue = r.state == SessionState::live ? @"—" : [_time stringFromDate:end];
        cell.toolTip = r.state == SessionState::live ? nil : [_date stringFromDate:end];
    } else if ([key isEqual:@"Duration"]) cell.stringValue = durationLabel(r.seconds);
    else if ([key isEqual:@"Weekly used"])
        cell.stringValue = r.used < 0 ? @"—" : [NSString stringWithFormat:@"%d%%", r.used];
    else {
        switch (r.state) {
            case SessionState::live: cell.stringValue = @"Listening"; cell.textColor = NSColor.systemGreenColor; break;
            case SessionState::finishing: cell.stringValue = @"Updating…"; break;
            case SessionState::complete: cell.stringValue = @"Finished"; break;
            case SessionState::partial: cell.stringValue = @"Partial"; break;
            default: cell.stringValue = @"Interrupted"; break;
        }
    }
    return cell;
}
@end
