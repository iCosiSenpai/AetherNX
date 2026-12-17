// The Mac's notice that the game's progress was not saved (save_failed.h, save_failed_mac.h), without a game: its texts in English and from DM_SAVE_FAILED_TEXT ({errno}
// replaced, an empty line keeping the English one), the full-disk message for ENOSPC and EDQUOT, the general one otherwise; shown as a sheet on the game's window, one at a time
// (a second failure while it is up adds nothing), and again once the player has closed it. Expected values are written by hand from save_failed.h's comment.
#import "../save_failed_mac.h"
#include <stdio.h>

static int checks, fails;
#define CHECK(c, ...) do { checks++; if (!(c)) { fails++; fprintf(stderr, "FAIL (line %d): ", __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } } while (0)

static void spin(double s) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

int main(void) {
    @autoreleasepool {
        char b[1024];
        sf_text(NULL, SF_TEXT_TITLE, ENOSPC, b, sizeof b);
        CHECK(!strcmp(b, "Progress was not saved"), "English title: %s", b);
        sf_text(NULL, sf_message(ENOSPC), ENOSPC, b, sizeof b);
        CHECK(!strcmp(b, "The disk is full, so the game's progress was not saved. Free up space, then save again in the game."), "full disk: %s", b);
        CHECK(sf_message(EDQUOT) == SF_TEXT_FULL && sf_message(EIO) == SF_TEXT_OTHER && sf_message(EACCES) == SF_TEXT_OTHER, "ENOSPC and EDQUOT are a full disk, other errors are not");
        sf_text(NULL, sf_message(EIO), EIO, b, sizeof b);
        CHECK(!strcmp(b, "Saving failed (error 5), so the game's progress was not saved. Save again in the game; the log has the details."), "other error, {errno} replaced: %s", b);
        const char *it = "Salvataggio non riuscito\n\nErrore {errno}: progressi non salvati ({errno})\nVa bene";
        sf_text(it, SF_TEXT_TITLE, EIO, b, sizeof b); CHECK(!strcmp(b, "Salvataggio non riuscito"), "translated title: %s", b);
        sf_text(it, SF_TEXT_FULL, ENOSPC, b, sizeof b); CHECK(!strcmp(b, sf_text_default[SF_TEXT_FULL]), "an empty line keeps the English text: %s", b);
        sf_text(it, SF_TEXT_OTHER, 28, b, sizeof b); CHECK(!strcmp(b, "Errore 28: progressi non salvati (28)"), "translated, each {errno} replaced: %s", b);
        sf_text(it, SF_TEXT_OK, 0, b, sizeof b); CHECK(!strcmp(b, "Va bene"), "translated button: %s", b);
        sf_text("one line only", SF_TEXT_OK, 0, b, sizeof b); CHECK(!strcmp(b, "OK"), "a missing line keeps the English text: %s", b);
        char small[8]; sf_text(NULL, SF_TEXT_OTHER, 12345, small, sizeof small); CHECK(strlen(small) == 7, "a text cut to its buffer stays terminated (%s)", small);

        [NSApplication sharedApplication];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 640, 360) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO; [win orderFront:nil];
        CHECK(save_failed_show(ENOSPC, win, NULL) == 1, "the first failure shows the notice");
        spin(0.3);
        NSWindow *sheet = win.attachedSheet;
        CHECK(sheet != nil && g_sf_shown && [g_sf_shown.informativeText isEqualToString:@(sf_text_default[SF_TEXT_FULL])], "as a sheet on the game's window, with the full-disk message");
        CHECK(g_sf_shown.alertStyle == NSAlertStyleCritical && g_sf_shown.buttons.count == 1 && [g_sf_shown.buttons[0].title isEqualToString:@"OK"], "critical, one OK button");
        CHECK(save_failed_show(EIO, win, NULL) == 0 && g_sf_count == 1 && win.attachedSheet == sheet, "a second failure while it is up adds nothing");
        if (sheet) [win endSheet:sheet returnCode:NSAlertFirstButtonReturn];
        for (int i = 0; i < 50 && g_sf_shown; i++) spin(0.05);
        CHECK(!g_sf_shown && !win.attachedSheet, "the player closes it");
        CHECK(save_failed_show(EIO, win, "Titolo") == 1, "the next failure shows it again");
        spin(0.3);
        CHECK([g_sf_shown.messageText isEqualToString:@"Titolo"] && [g_sf_shown.informativeText containsString:@"error 5"], "with the texts of that failure");
        if (win.attachedSheet) [win endSheet:win.attachedSheet returnCode:NSAlertFirstButtonReturn];
        for (int i = 0; i < 50 && g_sf_shown; i++) spin(0.05);
        [win close];
    }
    printf("save failed notice: %d checks, %d failed\n", checks, fails);
    return fails != 0;
}
