// A list of folders in one environment variable (DM_AOC_DIR): separated by ':', with "::" for a ':' that is part of a folder's path. macOS stores the '/' a Finder name
// shows as ':' (a folder named "Switch 1/2" is "Switch 1:2"), so an app moved into such a folder had its packed add-on content split in two at that ':' and lost, with no
// [RED] line naming why. The Mac launcher doubles each ':' of a path it puts in the list (dm/mac/launcher.c path_list_put); the iPhone app's paths have none.
// The mod folder lists (DM_ROMFS_OVERLAY, DM_AOC_OVERLAY_<index>) are read the same way: the mods packed in an app in such a folder were lost too.
#pragma once
#include <stddef.h>
#include <string.h>

// The next folder of the list at *s into out (its "::" made ':'), *s moved past it and its separator; 0 at the end of the list. An entry that does not fit in out comes
// back empty (the caller skips it, as an empty one), never cut short
static inline int dm_path_list_next(const char **s, char *out, size_t cap) {
    if (!*s || !**s || !cap) return 0;
    const char *p = *s; size_t o = 0; int fits = 1;
    while (*p && !(p[0] == ':' && p[1] != ':')) {
        char c = *p;
        p += p[0] == ':' ? 2 : 1;   // "::" is one ':' of the path
        if (o + 1 < cap) out[o++] = c; else fits = 0;
    }
    out[fits ? o : 0] = 0;
    *s = *p ? p + 1 : p;
    return 1;
}
