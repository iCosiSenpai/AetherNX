// The notice a front end shows when the game's progress was not saved (front.h front_save_failed, which hle_fs.c calls when a save transaction is refused, its Commit fails, or
// a save mounts read-only): its texts, in English or in the player's language. A front end that shows the player another language passes the texts in DM_SAVE_FAILED_TEXT,
// one per line in this order: the title, the message when the disk is full (ENOSPC), the message for any other error, and the button. {errno} in a message is replaced by
// the error number. An empty or missing line keeps the English text (docs/frontends.md, Starting a game). Plain C, so a front end of any kind can use it (tests/t_save_failed_mac.m checks it)
#pragma once
#include <errno.h>
#include <stdio.h>
#include <string.h>

enum { SF_TEXT_TITLE, SF_TEXT_FULL, SF_TEXT_OTHER, SF_TEXT_OK, SF_TEXTS };
static const char *const sf_text_default[SF_TEXTS] = {
    "Progress was not saved",
    "The disk is full, so the game's progress was not saved. Free up space, then save again in the game.",
    "Saving failed (error {errno}), so the game's progress was not saved. Save again in the game; the log has the details.",
    "OK",
};
// Text i of text (DM_SAVE_FAILED_TEXT, NULL when unset) into out, {errno} replaced by err
static inline void sf_text(const char *text, int i, int err, char *out, size_t cap) {
    if (!cap) return;
    const char *s = text; size_t n = 0;
    for (int k = 0; s && k < i; k++) { s = strchr(s, '\n'); if (s) s++; }
    if (s) { const char *e = strchr(s, '\n'); n = e ? (size_t)(e - s) : strlen(s); }
    if (!n) { s = sf_text_default[i]; n = strlen(s); }
    static const char key[] = "{errno}";
    size_t o = 0, kl = sizeof key - 1;
    for (size_t k = 0; k < n && o + 1 < cap;) {
        if (k + kl <= n && !memcmp(s + k, key, kl)) {
            int w = snprintf(out + o, cap - o, "%d", err);
            o = w < 0 ? o : o + (size_t)w < cap ? o + (size_t)w : cap - 1; k += kl;
        } else out[o++] = s[k++];
    }
    out[o] = 0;
}
// The message for err: the full-disk one for ENOSPC (and EDQUOT, a quota that is full), the general one otherwise
static inline int sf_message(int err) { return err == ENOSPC || err == EDQUOT ? SF_TEXT_FULL : SF_TEXT_OTHER; }
