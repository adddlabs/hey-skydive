#import "HistoryWindow.h"

static NSString *sourceName(const WakeEvent &e) {
    return e.phrase ?: e.source ?: @"Other / unknown";
}
static NSString *ms(int value) {
    return value < 0 ? @"—" : [NSString stringWithFormat:@"%d ms",value];
}

@implementation HistoryWindow {
    History *_history; // Owned by the app delegate for the lifetime of this window.
    NSTableView *_table;
    NSSegmentedControl *_tabs;
    NSButton *_flag;
    NSTextField *_summary, *_note, *_detail;
    std::vector<SessionRecord> _rows;
    std::vector<WakeEvent> _events;
    NSDateFormatter *_date, *_time, *_precise;
    unsigned _revision;
    double _priorSeconds;
    BOOL _loaded, _reloading;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,924,490)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                  NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    window.title = @"Usage History";
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(860,365);
    [window center];
    _date = [NSDateFormatter new];
    _date.dateStyle = NSDateFormatterMediumStyle;
    _date.timeStyle = NSDateFormatterMediumStyle;
    _time = [NSDateFormatter new];
    _time.timeStyle = NSDateFormatterMediumStyle;
    _precise = [NSDateFormatter new];
    _precise.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    _tabs = [NSSegmentedControl segmentedControlWithLabels:@[@"Sessions",@"Activations"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changeTab:)];
    _tabs.selectedSegment = 0;
    _flag = [NSButton buttonWithTitle:@"Mark False Activation" target:self action:@selector(toggleFlag:)];
    _flag.enabled = NO;
    _summary = [NSTextField labelWithString:@""];
    _summary.font = [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
    _detail = [NSTextField wrappingLabelWithString:@""];
    _detail.font = [NSFont systemFontOfSize:13];
    _detail.selectable = YES;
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
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.documentView = _table;
    NSView *body = window.contentView;
    for (NSView *v in @[_tabs,_summary,scroll,_detail,_flag,_note]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [body addSubview:v];
        if (v != _tabs && v != _flag)
            [v.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:20].active = YES;
        if (v != _summary && v != _detail)
            [v.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-20].active = YES;
    }
    [NSLayoutConstraint activateConstraints:@[
        [_tabs.topAnchor constraintEqualToAnchor:body.topAnchor constant:16],
        [_summary.centerYAnchor constraintEqualToAnchor:_tabs.centerYAnchor],
        [_summary.trailingAnchor constraintLessThanOrEqualToAnchor:_tabs.leadingAnchor constant:-10],
        [scroll.topAnchor constraintEqualToAnchor:_tabs.bottomAnchor constant:14],
        [_detail.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:12],
        [_detail.heightAnchor constraintGreaterThanOrEqualToConstant:42],
        [_detail.trailingAnchor constraintEqualToAnchor:_flag.leadingAnchor constant:-12],
        [_flag.centerYAnchor constraintEqualToAnchor:_detail.centerYAnchor],
        [_flag.widthAnchor constraintGreaterThanOrEqualToConstant:178],
        [_note.topAnchor constraintEqualToAnchor:_detail.bottomAnchor constant:8],
        [_note.bottomAnchor constraintEqualToAnchor:body.bottomAnchor constant:-16]]];
    [self changeTab:nil];
    return self;
}

- (void)changeTab:(id)sender {
    _reloading = YES;
    [_table deselectAll:nil];
    for (NSTableColumn *c in _table.tableColumns.copy) [_table removeTableColumn:c];
    BOOL events = _tabs.selectedSegment == 1;
    NSArray *names = events ? @[@"Detected", @"Source", @"Sensitivity", @"Microphone", @"Result"] :
        @[@"Started", @"Ended", @"Duration", @"Weekly used", @"Source", @"Status"];
    NSArray *widths = events ? @[@190,@122,@138,@152,@228] : @[@190,@98,@94,@98,@130,@170];
    for (NSUInteger i=0; i<names.count; ++i) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:names[i]];
        column.title = names[i];
        column.minWidth = [widths[i] doubleValue];
        column.width = column.minWidth;
        [_table addTableColumn:column];
    }
    _loaded = _reloading = NO;
    if (_history) [self update:*_history];
    if (_table.numberOfRows) [_table scrollRowToVisible:0];
}

- (sqlite3_int64)selectedSession {
    NSInteger i = _table.selectedRow;
    if (i < 0) return 0;
    if (_tabs.selectedSegment == 1) return i < (NSInteger)_events.size() ? _events[i].session : 0;
    return i < (NSInteger)_rows.size() ? _rows[i].id : 0;
}

- (void)toggleFlag:(id)sender {
    auto session = [self selectedSession];
    for (const auto &r : _rows) if (r.id == session) {
        if (!_history->flag(session,!r.flagged)) {
            _detail.stringValue = @"Couldn’t save the flag. Close and reopen Usage History to retry.";
            return;
        }
        [self update:*_history];
        return;
    }
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateSelection];
}

- (void)updateSelection {
    if (_reloading) return;
    auto session = [self selectedSession];
    NSInteger i = _table.selectedRow;
    bool flagged = false;
    for (const auto &r : _rows) if (r.id == session) { flagged = r.flagged; break; }
    _flag.enabled = session > 0;
    _flag.title = flagged ? @"Undo False Activation" : @"Mark False Activation";
    _detail.stringValue = @"Select a row for detection details. Flags are saved locally and can be undone.";
    if (i < 0) return;
    WakeEvent e;
    if (_tabs.selectedSegment == 1 && i < (NSInteger)_events.size()) e = _events[i];
    else if (_tabs.selectedSegment == 0 && i < (NSInteger)_rows.size()) e = _rows[i].event;
    if (!e.id) {
        _detail.stringValue = [NSString stringWithFormat:@"Session #%lld  ·  No matching start request from Hey Skydive. Earlier versions didn’t record activation details.",session];
        return;
    }
    NSString *when = [_precise stringFromDate:[NSDate dateWithTimeIntervalSince1970:e.detected]];
    NSString *link = session ? [NSString stringWithFormat:@"Session #%lld",session] : @"No linked session";
    _detail.stringValue = [NSString stringWithFormat:@"%@  ·  %@  ·  %@  ·  %@  ·  %@\n%@  ·  %@  ·  Token span %@  ·  Quiet before %@  ·  After %@",
        when, link, e.source, e.phrase ?: @"—", e.outcome, e.mic, e.sensitivity ?: @"—",
        ms(e.metrics.spanMs), ms(e.metrics.beforeMs), ms(e.metrics.afterMs)];
}

- (void)update:(History &)h {
    _history = &h;
    BOOL events = _tabs.selectedSegment == 1;
    if (!_loaded || _revision != h.revision) {
        NSInteger i = _table.selectedRow;
        sqlite3_int64 selection = 0;
        if (_loaded && i >= 0 && i < _table.numberOfRows)
            selection = events ? _events[i].id : _rows[i].id;
        _loaded = _reloading = YES;
        _revision = h.revision;
        _rows = h.records();
        if (events) _events = h.events();
        _priorSeconds = 0;
        for (size_t j=1; j<_rows.size(); ++j) _priorSeconds += _rows[j].seconds;
        _note.stringValue = h.failed ? @"History storage unavailable. Some sessions may be missing." :
            events ? @"Includes blocked attempts. Timing and microphone details stay on this Mac. No audio or transcripts are saved. A dash means no measurement was available." :
            @"Usage includes other activity on this account. 0% means no visible change. A dash means too few readings. Partial or interrupted sessions show only what was observed.";
        [_table reloadData];
        [_table deselectAll:nil];
        for (NSInteger j=0; selection && j<_table.numberOfRows; ++j)
            if ((events ? _events[j].id : _rows[j].id) == selection) {
                [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:j] byExtendingSelection:NO];
                break;
            }
        _reloading = NO;
        [self updateSelection];
    } else if (!events && h.current.state == SessionState::live && !_rows.empty() && _rows.front().id == h.current.id) {
        _rows.front().seconds = h.current.seconds;
        [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:0] columnIndexes:[NSIndexSet indexSetWithIndex:2]];
    }
    if (events) _summary.stringValue = _events.empty() ? @"No activation attempts yet" :
        [NSString stringWithFormat:@"%zu activation attempt%@",_events.size(),_events.size()==1?@"":@"s"];
    else _summary.stringValue = _rows.empty() ? @"No listening sessions yet" :
        [NSString stringWithFormat:@"%zu session%@  ·  %@ observed", _rows.size(),
            _rows.size()==1 ? @"" : @"s", durationLabel(_priorSeconds + _rows.front().seconds)];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return _tabs.selectedSegment == 1 ? _events.size() : _rows.size();
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    NSString *key = column.identifier;
    NSTextField *cell = [table makeViewWithIdentifier:key owner:self];
    if (!cell) {
        cell = [NSTextField labelWithString:@""];
        cell.identifier = key;
        cell.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        cell.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    cell.textColor = NSColor.labelColor;
    cell.toolTip = nil;
    if (_tabs.selectedSegment == 1) {
        if (i < 0 || i >= (NSInteger)_events.size()) return nil;
        const auto &e = _events[i];
        if ([key isEqual:@"Detected"]) cell.stringValue = [_date stringFromDate:[NSDate dateWithTimeIntervalSince1970:e.detected]];
        else if ([key isEqual:@"Source"]) cell.stringValue = sourceName(e);
        else if ([key isEqual:@"Sensitivity"]) cell.stringValue = e.sensitivity ?: @"—";
        else if ([key isEqual:@"Microphone"]) cell.stringValue = e.mic ?: @"—";
        else cell.stringValue = e.outcome ?: @"—";
        cell.toolTip = cell.stringValue;
        return cell;
    }
    if (i < 0 || i >= (NSInteger)_rows.size()) return nil;
    const auto &r = _rows[i];
    if ([key isEqual:@"Started"]) cell.stringValue = [_date stringFromDate:[NSDate dateWithTimeIntervalSince1970:r.start]];
    else if ([key isEqual:@"Ended"]) {
        NSDate *end = [NSDate dateWithTimeIntervalSince1970:r.end];
        cell.stringValue = r.state == SessionState::live ? @"—" : [_time stringFromDate:end];
        cell.toolTip = r.state == SessionState::live ? nil : [_date stringFromDate:end];
    } else if ([key isEqual:@"Duration"]) cell.stringValue = durationLabel(r.seconds);
    else if ([key isEqual:@"Source"]) cell.stringValue = sourceName(r.event);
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
        if (r.flagged) {
            cell.stringValue = [cell.stringValue stringByAppendingString:@" · False start"];
            cell.textColor = NSColor.systemOrangeColor;
        }
    }
    return cell;
}
@end
