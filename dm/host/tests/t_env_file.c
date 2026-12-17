// Which lines of a player's env.txt the apps take (env_file.h): the settings players set, and the diagnostic switches that name no file, are taken; a switch whose value is a
// file or folder (relative to the folder that holds the save), a test switch, a switch only the app sets, and a value that is a path are refused. Expected values are written by
// hand from env_file.h's comment and docs/settings.md. Then the list itself: docs/env_switches.tsv's player, switch and diagnostic rows, less the file and folder switches, the
// test switches and dm_env_app_only, must be exactly dm_env_player's DM_ names, in strcmp order, so a new switch is taken or refused deliberately.
#include "../env_file.h"
#include <stdio.h>

static int checks, fails;
#define CHECK(c, ...) do { checks++; if (!(c)) { fails++; printf("  FAIL "); } else printf("  ok   "); printf(__VA_ARGS__); printf("\n"); } while (0)

#ifdef DM_ENV_FILE_LIST
// A value that is a file, folder or path, as the table's meaning writes it: a `=...` form naming one, or a meaning that starts with the word
static int names_a_file(const char *m) {
    static const char *const word[] = {"Folder", "folder", "Path", "path", "File ", "file "};
    for (unsigned i = 0; i < sizeof word / sizeof *word; i++) if (!strncmp(m, word[i], strlen(word[i]))) return 1;
    for (const char *s = strchr(m, '`'); s; ) {
        const char *e = strchr(s + 1, '`'); if (!e) break;
        if (s[1] == '=') {
            static const char *const form[] = {"<file", "<path", "<dir", "<folder", "<tsv", "[:file]"};
            for (unsigned i = 0; i < sizeof form / sizeof *form; i++) { const char *f = strstr(s + 1, form[i]); if (f && f < e) return 1; }
        }
        s = strchr(e + 1, '`');
    }
    return 0;
}
static int listed(const char *n, const char *const *v, size_t k) { for (size_t i = 0; i < k; i++) if (!strcmp(n, v[i])) return 1; return 0; }
#endif

int main(void) {
    printf("env.txt lines a player's file may set\n");
    static const char *const ok[][2] = {
        {"DM_FPS_TARGET", "60"}, {"DM_RENDER_SCALE", "0.75"}, {"DM_LANG", "ja"}, {"DM_OPMODE", "0"}, {"DM_PRESENT_SNAP", "0"}, {"DM_LAUNCHER", "0"},
        {"DM_SAVED_CHOICES", "0"}, {"DM_SAVE_BACKUPS", "0"}, {"DM_SAVE_SYNC", "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/Saves"}, {"DM_SAVE_SYNC", "icloud"},
        {"DM_PHONE_MOTION", "0"}, {"DM_NVN_GPUPROF", "every:60"}, {"DM_FS", "1"}, {"MTL_HUD_ENABLED", "1"}, {"MTL_SHADER_VALIDATION", "1"}, {"DM_HOME_QUIT_TEXT", "Tieni premuto"},
    };
    for (unsigned i = 0; i < sizeof ok / sizeof *ok; i++) CHECK(dm_env_file_ok(ok[i][0], ok[i][1]), "%s=%s is taken", ok[i][0], ok[i][1]);
    static const char *const no[][2] = {
        {"DM_FSLOG", "save.pull"}, {"DM_PSO_ARCHIVE", "save"}, {"DM_ALBUM_DIR", "save"}, {"DM_SYSTEM_DIR", "save"}, {"DM_GUEST_FILE_DIR", "save"},
        {"DM_NVN_MISSING_KEYS", "save.sync"}, {"DM_CHEATS", "save"}, {"DM_PROGRAMS", "x"}, {"DM_CONTROL_NACP", "x"}, {"DM_ROMFS_PROGRAMS", "x"}, {"DM_NVN_TSV", "t.tsv"},
        {"DM_AUDIO_DUMP", "a.pcm"}, {"DM_CTL", "cmds.txt"}, {"DM_KEYS", "@steps.txt"}, {"DM_NVN_SHOT", "60:shot.png"},
        {"DM_TEST_FS_FAIL", "write:1:28"}, {"DM_TEST_FS_FAILAT", "mountclone:99"}, {"DM_TEST_KILL_AT", "write:3"}, {"DM_TEST_ANYTHING", "1"},
        {"DM_SAVE_SYNC_CHOICE", "offline"}, {"DM_SAVE_SYNC_PAIRED", "1"}, {"DM_SAVE_SYNC_MIRROR", "x"}, {"DM_NEXTENDO_SERVER", "evil.example"}, {"DM_ONLINE", "nextendo"},
        {"DM_WATCH", "60"}, {"DM_WATCH_STALL", "5"}, {"DM_TEMP", "save"}, {"DM_SAVE", "x"}, {"DM_ROOT", "x"}, {"DM_PSO_USER", "x"},
        {"DM_FPS_TARGET", "../60"}, {"DM_LANG", "."}, {"DM_LANG", ".."}, {"DYLD_INSERT_LIBRARIES", "x.dylib"}, {"MTL_NO_SUCH", "1"}, {"dm_fps_target", "60"}, {"DM_NO_SUCH_SWITCH", "1"},
    };
    for (unsigned i = 0; i < sizeof no / sizeof *no; i++) CHECK(!dm_env_file_ok(no[i][0], no[i][1]), "%s=%s is refused", no[i][0], no[i][1]);
#ifdef DM_ENV_FILE_LIST
    CHECK(!strcmp(dm_env_file_why("DM_TEST_FS_FAIL", "write:1"), "a test switch, which makes saves fail or ends the game") &&
          !strcmp(dm_env_file_why("DM_ONLINE", "nextendo"), "only the app sets it") && !strcmp(dm_env_file_why("DM_LANG", "a/b"), "its value is a path") &&
          !dm_env_file_why("DM_LANG", "ja"), "each refusal says why");

    printf("the list is docs/env_switches.tsv's, less files, folders, tests and the app's own\n");
    size_t np = sizeof dm_env_player / sizeof *dm_env_player, na = sizeof dm_env_app_only / sizeof *dm_env_app_only;
    int sorted = 1; for (size_t i = 1; i < np; i++) if (strcmp(dm_env_player[i - 1], dm_env_player[i]) >= 0) { sorted = 0; printf("  out of order: %s, %s\n", dm_env_player[i - 1], dm_env_player[i]); }
    CHECK(sorted, "dm_env_player is in strcmp order (%zu names)", np);
    FILE *f = fopen("../../../docs/env_switches.tsv", "r");
    CHECK(f != NULL, "docs/env_switches.tsv opens (run from dm/host/tests)");
    if (!f) { printf("%d checks, %d failed\n", checks, fails); return 1; }
    char line[8192]; int extra = 0, missing = 0, apps = 0, rows = 0;
    static char derived[1024][64]; size_t nd = 0;
    while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\n")] = 0;
        char *t1 = strchr(line, '\t'); if (!t1 || strncmp(line, "DM_", 3)) continue;
        *t1 = 0; char *cls = t1 + 1, *t2 = strchr(cls, '\t'); if (!t2) continue;
        *t2 = 0; const char *meaning = t2 + 1; rows++;
        if (listed(line, dm_env_app_only, na)) { apps++; continue; }
        int take = !strcmp(cls, "player") || ((!strcmp(cls, "switch") || !strcmp(cls, "diagnostic")) && strncmp(line, "DM_TEST_", 8) && !names_a_file(meaning));
        if (take && nd < sizeof derived / sizeof *derived) snprintf(derived[nd++], sizeof derived[0], "%s", line);
    }
    fclose(f);
    for (size_t i = 0; i < nd; i++) if (!listed(derived[i], dm_env_player, np)) { missing++; printf("  the table takes %s, the list does not: add it to dm_env_player (or to dm_env_app_only)\n", derived[i]); }
    for (size_t i = 0; i < np; i++) {
        if (strncmp(dm_env_player[i], "DM_", 3)) continue;
        int found = 0; for (size_t k = 0; k < nd && !found; k++) found = !strcmp(derived[k], dm_env_player[i]);
        if (!found) { extra++; printf("  the list takes %s, which the table does not (a file, folder or test switch, or no longer read)\n", dm_env_player[i]); }
    }
    CHECK(rows > 400 && !missing && !extra, "%d rows: the list is the table's %zu switches (%d missing, %d extra)", rows, nd, missing, extra);
    CHECK(apps == (int)na, "every switch only the app sets is a row of the table (%d of %zu)", apps, na);
#endif
    printf("%d checks, %d failed\n", checks, fails);
    return fails != 0;
}
