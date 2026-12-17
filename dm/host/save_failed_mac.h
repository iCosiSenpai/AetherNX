// The Mac's notice that the game's progress was not saved (front_mac.m front_save_failed), kept apart from the game window's setup so tests/t_save_failed_mac.m shows it on
// a window of its own. Main thread only. The notice is a sheet on the game's window: the window stops being key while it is up, so the game's input is released and the game
// is told it lost the focus as for any other window, and both come back when the player closes it. One notice at a time: a failure while the player reads one adds nothing
// (each refused Commit fails the same way until space is freed), and the log has every one.
#pragma once
#import <Cocoa/Cocoa.h>
#include "save_failed.h"

static NSAlert *g_sf_shown;   // the notice on screen, nil when none
static int g_sf_count;        // notices shown (tests)

static inline NSAlert *save_failed_alert(int err, const char *text) {
    char title[256], msg[1024], ok[64];
    sf_text(text, SF_TEXT_TITLE, err, title, sizeof title); sf_text(text, sf_message(err), err, msg, sizeof msg); sf_text(text, SF_TEXT_OK, err, ok, sizeof ok);
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleCritical;
    a.messageText = @(title) ?: @"";   // @(): the texts are UTF-8, which %s would not read as such
    a.informativeText = @(msg) ?: @"";
    [a addButtonWithTitle:@(ok) ?: @"OK"];
    return a;
}
// Shows the notice for err on win (a sheet), or as a window of its own when there is no game window. Returns whether it is on screen now (0: one already was)
static inline int save_failed_show(int err, NSWindow *win, const char *text) {
    if (g_sf_shown) return 0;
    NSAlert *a = save_failed_alert(err, text);
    g_sf_shown = a; g_sf_count++;
    if (win) { [a beginSheetModalForWindow:win completionHandler:^(NSModalResponse r) { (void)r; g_sf_shown = nil; }]; return 1; }
    [a runModal];
    g_sf_shown = nil;
    return 1;
}
