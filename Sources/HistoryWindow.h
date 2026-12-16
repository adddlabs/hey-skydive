#pragma once
#import <Cocoa/Cocoa.h>
#import "History.h"

@interface HistoryWindow : NSWindowController <NSTableViewDataSource, NSTableViewDelegate>
- (void)update:(History &)history;
@end
