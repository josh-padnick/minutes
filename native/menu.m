// The items of the Minutes menu that Blood does not make itself.
#import <AppKit/AppKit.h>
#import <stdatomic.h>

enum { ABOUT = 1, UPDATES = 2, SETTINGS = 3 };

static _Atomic uint32_t picked;

@interface MinutesMenu : NSObject
@end

@implementation MinutesMenu

- (void)pick:(NSMenuItem *)item {
    atomic_store(&picked, (uint32_t)item.tag);
    // The app sleeps until something happens in the window, and a menu is not in the window.
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
}

- (void)about:(id)sender {
    (void)sender;
    NSString *commit = [NSBundle.mainBundle objectForInfoDictionaryKey:@"MinutesCommit"] ?: @"";
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionVersion: [commit substringToIndex:MIN(commit.length, 7u)]}];
}

- (NSMenuItem *)item:(NSString *)title tag:(NSInteger)tag key:(NSString *)key {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:tag == ABOUT ? @selector(about:) : @selector(pick:) keyEquivalent:key];
    item.target = self;
    item.tag = tag;
    return item;
}

- (void)addTo:(NSMenu *)menu {
    NSMenuItem *settings = [self item:@"Settings…" tag:SETTINGS key:@","];
    settings.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    NSMenuItem *services = [[NSMenuItem alloc] initWithTitle:@"Services" action:nil keyEquivalent:@""];
    services.submenu = [[NSMenu alloc] initWithTitle:@"Services"];
    NSArray<NSMenuItem *> *items = @[
        [self item:@"About Minutes" tag:ABOUT key:@""], [self item:@"Check for Updates…" tag:UPDATES key:@""], NSMenuItem.separatorItem,
        settings, NSMenuItem.separatorItem, services, NSMenuItem.separatorItem,
    ];
    for (NSUInteger i = 0; i < items.count; i++) [menu insertItem:items[i] atIndex:(NSInteger)i];
    NSApp.servicesMenu = services.submenu;
}

@end

/// Returns the item chosen since the last call, or 0. Adds the items first when the menu does not have them.
uint32_t minutes_menu_take(void) {
    static MinutesMenu *target;
    NSMenu *menu = NSApp.mainMenu.itemArray.firstObject.submenu;
    if (menu && ![menu itemWithTag:UPDATES]) {
        if (!target) target = [[MinutesMenu alloc] init];
        [target addTo:menu];
    }
    return atomic_exchange(&picked, 0);
}
