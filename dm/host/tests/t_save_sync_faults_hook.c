// The platform's fetch for t_save_sync_faults.c, in a file of its own so that it replaces save_sync.c's weak default at link time, as save_sync_apple.m does in the apps.
// Mode 0: a plain copy (the default's behaviour). Mode 1: writes OLD_DOWNLOAD to its destination, says so, and holds until released, as a download iCloud
// finishes after the host stopped waiting for it.
#include "../save_sync.h"
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

_Atomic int hook_fetch_mode, hook_fetch_ready, hook_fetch_release, hook_fetch_calls;
char hook_fetch_dest[4096];

int front_save_sync_fetch(const char *cloud, const char *local, ss_cloud_id *id) {
    atomic_fetch_add(&hook_fetch_calls, 1);
    snprintf(hook_fetch_dest, sizeof hook_fetch_dest, "%s", local);
    if (atomic_load(&hook_fetch_mode) == 1) {
        if (id) memset(id, 0, sizeof *id);
        FILE *f = fopen(local, "w"); if (!f) return -1;
        fputs("OLD_DOWNLOAD", f); fclose(f);
        atomic_store(&hook_fetch_ready, 1);
        while (!atomic_load(&hook_fetch_release)) usleep(1000);
        return 1;
    }
    return ss_fetch_copy(cloud, local, id);
}
