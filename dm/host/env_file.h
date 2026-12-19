// Which lines of a player's env.txt the apps take: Documents/env.txt on the iPhone and iPad (dm/ios/Sources/main.m), <Application Support>/HorizonNative/<title ID>/env.txt
// on the Mac (dm/mac/launcher.c). That file can come from anyone (a fix shared on a forum, a copied setup), and both apps run in the folder that holds the save (save/,
// save.sync, save.pull, save.size), so a bare name in it is a path to the save. It takes only the switches listed here (dm_env_player), each with a value that names no
// path (no '/', not "." or ".."); the one exception is DM_SAVE_SYNC, the cloud saves folder (docs/frontends.md), whose files are written with exclusive staging (save_sync.c).
// The list is docs/env_switches.tsv's player, switch and diagnostic rows (docs/development.md, env_switches.py), less
//   - every switch whose value names a file or folder: the path rows, and switch or diagnostic rows whose value is a file, a folder or a path (`=<file>`, `=<dir>`, ...):
//     DM_FSLOG=save.pull wrote the read log over the cloud pull's journal, and the save mount refused every start after it;
//   - every test switch (the test rows, and DM_TEST_*: DM_TEST_FS_FAIL / FAILAT / KILL_AT make save writes fail or end the process);
//   - the switches only the apps set or a harness uses (dm_env_app_only below; DM_UPDATE_CHECK is another engine's, set by the aethernx engine adapter).
// dm/host/tests/t_env_file.c derives that set from the table and fails until this list is the same: a new switch is added (or left out) here deliberately.
// Metal's own switches (MTL_*) are limited to the ones the docs name, none of which takes a path. The env.txt packed in the app (the NSP script's --env-file) is part of
// the signed build and is not filtered; nor is the launch environment (Xcode, devicectl, a shell).
#pragma once
#define DM_ENV_FILE_LIST 1   // the allowlist below (tests/t_env_file.c)
#include <stdlib.h>
#include <string.h>

// Sorted by strcmp (bsearch); t_env_file.c checks the order
static const char *const dm_env_player[] = {
    "DM_AB", "DM_ALIAS_SIZE", "DM_ALIAS_WINDOWS", "DM_ALLOW_OTHER_METAL", "DM_ANISO", "DM_AOC_OWNED", "DM_APP_VERSION", "DM_AUDIO", "DM_AUDIO_CHANNELS", "DM_AUDIO_DEVICE", "DM_AUDIO_MUTE",
    "DM_AUDREN_RT", "DM_AUDREN_TRACE", "DM_AV1_DAV1D", "DM_BOOTPROF", "DM_BUNDLE_ID", "DM_CHEATS_ANY_BUILD", "DM_CHEATS_DEBUG", "DM_CHEATS_ON", "DM_CHEATS_WINDOW", "DM_COPY_AOC",
    "DM_COPY_GAME_RESOURCES", "DM_COPY_ROMFS", "DM_CRASH_PEEK", "DM_CTRL_PROMPT_TEXT", "DM_DBG", "DM_DBG_AU_FRAMES", "DM_DETCLOCK", "DM_DETCLOCK_PACE", "DM_DISPLAY_NAME",
    "DM_DISPLAY_RES", "DM_DYNAMIC_RESOLUTION", "DM_EXL_TRACE", "DM_FD_LOG", "DM_FIXED_TIME", "DM_FOCUS_KEEP", "DM_FORCE_STRICT", "DM_FPS", "DM_FPS_HOLD", "DM_FPS_TARGET",
    "DM_FRAMEGEN", "DM_FRAMEGEN_SCALE", "DM_FS", "DM_FSLOG_HASH", "DM_FSTEP_PROBE_RAMP", "DM_FULLSCREEN", "DM_FX_DIRECT", "DM_FX_INPLACE", "DM_GAME", "DM_GAMES_FIRST",
    "DM_GAME_ENV", "DM_GFX_SCALE", "DM_GIP_LOG", "DM_GIP_PADS", "DM_GL_DRAWLOG", "DM_GL_FBLOG", "DM_GL_LOG", "DM_GL_MISSES", "DM_GL_STUBS", "DM_GPU_CAPTURE", "DM_GPU_CAPTURE_KEEP",
    "DM_GPU_KEEP", "DM_GUEST_FILE", "DM_GUEST_FILE_CHUNK", "DM_GUEST_FILE_HOST", "DM_GUEST_FILE_MIN_FREE", "DM_GUEST_FILE_PUNCH", "DM_GUEST_FILE_SCAN", "DM_GUEST_SPAWN_TEST",
    "DM_HDR", "DM_HID_LOG", "DM_HID_MAP", "DM_HID_PADS", "DM_HITCH_DUMP", "DM_HOME_QUIT", "DM_HOME_QUIT_TEXT", "DM_ICLOUD_CONTAINER", "DM_IMPORTS", "DM_IMU_ACC_SIGN",
    "DM_IMU_AXES", "DM_IMU_DELAY", "DM_IMU_GYRO_SIGN", "DM_IMU_LOG", "DM_IMU_NOISE", "DM_JC1", "DM_JC1_LOG", "DM_JC1_SIDE", "DM_JCMS_LOG", "DM_JIT_LOG", "DM_KBD", "DM_KBD_PLAYER",
    "DM_KEEP_ALIAS_CUTS", "DM_KEYMAP", "DM_LANG", "DM_LAN_PEERS", "DM_LAUNCHER", "DM_LDN", "DM_LINK_VTICK", "DM_LOADHASH", "DM_LONGFRAME", "DM_MAC_COMPOSITED", "DM_MEMSTAT_DUMP",
    "DM_MEMSTAT_WALK", "DM_MEM_CAP_GB", "DM_MENU_BUTTON", "DM_METAL_CAPTURE", "DM_METAL_HUD", "DM_MIC", "DM_MIC_DEVICE", "DM_MIC_GAIN", "DM_MOTION", "DM_MOTION_ACC_SIGN",
    "DM_MOTION_AXES", "DM_MOTION_GAIN", "DM_MOTION_HID", "DM_MOTION_LOG", "DM_MOVIE_TRACE", "DM_MSL_LIB_COPY", "DM_NDVE_ENGINE", "DM_NETWORK", "DM_NICK", "DM_NRO",
    "DM_NVN_ACQ_NEXT", "DM_NVN_ALIAS_SCOPE", "DM_NVN_ALLOCPROF", "DM_NVN_ANISO", "DM_NVN_API", "DM_NVN_ARENA_SHARE", "DM_NVN_ARENA_TRIM", "DM_NVN_B2T_SNAP", "DM_NVN_BARRIER", "DM_NVN_BC_ALIAS", "DM_NVN_BLEND_ZERO",
    "DM_NVN_BORDER_KEEP", "DM_NVN_CBDUMP_KEY", "DM_NVN_CBLOG", "DM_NVN_CLEARLOG", "DM_NVN_CMDSTAT", "DM_NVN_COPY_CUT", "DM_NVN_COUNT", "DM_NVN_CPUPROF", "DM_NVN_CSH_PRESCAN",
    "DM_NVN_CS_HOIST", "DM_NVN_CUT", "DM_NVN_CUT_BUSY", "DM_NVN_DEPTHOVR", "DM_NVN_DEPTH_BOUNDS", "DM_NVN_DIRECT_UPLOAD", "DM_NVN_DIRTYCHECK", "DM_NVN_DISPATCH_BARRIER",
    "DM_NVN_DISPATCH_RANGELESS", "DM_NVN_DLSS_BILINEAR", "DM_NVN_DLSS_QUEUE", "DM_NVN_ENC_LABEL", "DM_NVN_ENC_THREAD", "DM_NVN_END_ALIAS", "DM_NVN_FACE_MERGE", "DM_NVN_FACE_SPLIT",
    "DM_NVN_FAMILY_NOCOMPRESS", "DM_NVN_FAST_WAKE", "DM_NVN_FB_DEPTH", "DM_NVN_FB_DEPTH_RECT", "DM_NVN_FB_SNAP", "DM_NVN_FB_TILE", "DM_NVN_FB_TILED", "DM_NVN_FB_TILE_EARLY",
    "DM_NVN_FLUSH_FILL", "DM_NVN_FRAMES", "DM_NVN_GEOMETRY_COLOR", "DM_NVN_GEOMETRY_COMPUTE", "DM_NVN_GEOMETRY_CUT", "DM_NVN_GEOMETRY_INDEX_CACHE", "DM_NVN_GEOMETRY_PACK",
    "DM_NVN_GEOMETRY_QUERY_RUN", "DM_NVN_GEOMETRY_WAIT", "DM_NVN_GEO_HOIST", "DM_NVN_GEO_LEAN", "DM_NVN_GEO_MESH", "DM_NVN_GEO_MESH_RUN", "DM_NVN_GPUPROF", "DM_NVN_GPUPROF_MIN", "DM_NVN_GPU_STORAGE",
    "DM_NVN_GPU_TS", "DM_NVN_HILITE", "DM_NVN_INDLOG", "DM_NVN_IXCLOG", "DM_NVN_KEYDUMP", "DM_NVN_LAZY_CLEAR", "DM_NVN_LEVEL_GROUP", "DM_NVN_LINE_WIDTH", "DM_NVN_LOG",
    "DM_NVN_MAGSCAN", "DM_NVN_MDX_PRESCAN", "DM_NVN_MEM_PRESSURE", "DM_NVN_METALWA", "DM_NVN_MFX_DIRECT", "DM_NVN_OCC_EARLY", "DM_NVN_OCC_TRACE", "DM_NVN_PARTIAL_UPLOAD",
    "DM_NVN_PASSDUMP", "DM_NVN_PASSDUMP_ALL", "DM_NVN_PASS_SPLIT", "DM_NVN_PASS_SPLIT_MAX", "DM_NVN_POOL_CHUNKS", "DM_NVN_POOL_FIRST", "DM_NVN_POOL_MARK_SKIP",
    "DM_NVN_POOL_MARK_SPLIT", "DM_NVN_POOL_STANDIN", "DM_NVN_PREDICT", "DM_NVN_PREFETCH", "DM_NVN_PRESENT_FINISH", "DM_NVN_PROF", "DM_NVN_PROGTRACE", "DM_NVN_REPORT_EXACT",
    "DM_NVN_REUPLOADS", "DM_NVN_ROP_F16", "DM_NVN_ROP_ROUND", "DM_NVN_RP_AREA", "DM_NVN_RT_CONTINUE", "DM_NVN_RT_DEAD", "DM_NVN_RT_RECYCLE", "DM_NVN_RT_SUBSET",
    "DM_NVN_RUNTIME_SOURCE", "DM_NVN_SB_SNAP", "DM_NVN_SHOT_OUT", "DM_NVN_SKIP_FS", "DM_NVN_SKIP_MESH", "DM_NVN_SKIP_SMALL", "DM_NVN_SLICE_MERGE", "DM_NVN_SLICE_MRT", "DM_NVN_SNAPRAW",
    "DM_NVN_SPARSE_COPY", "DM_NVN_SPARSE_TILES", "DM_NVN_STALE_FLOAT", "DM_NVN_STORAGE_ALIAS", "DM_NVN_STORAGE_FIRST_USE", "DM_NVN_SUB_DRAIN", "DM_NVN_SUB_IDLE_FB",
    "DM_NVN_SUB_MERGE", "DM_NVN_SUB_STREAM", "DM_NVN_T2T_FROM", "DM_NVN_TESS_BUDGET", "DM_NVN_TESS_LEVEL", "DM_NVN_TESS_MAX", "DM_NVN_TESS_ONLY", "DM_NVN_TESS_STAGES",
    "DM_NVN_TEXCPU", "DM_NVN_TEXINFO", "DM_NVN_TEXRAW", "DM_NVN_TEXSNAP", "DM_NVN_TEX_EVICT_IDLE", "DM_NVN_TF_CPU", "DM_NVN_TREG_ID", "DM_NVN_TSV_CALLS", "DM_NVN_UB",
    "DM_NVN_UBD_MEMO", "DM_NVN_UBP_CHECK", "DM_NVN_UBP_RUNNING", "DM_NVN_UB_COPY_THREAD", "DM_NVN_UB_DEFER", "DM_NVN_UB_LAZY", "DM_NVN_UB_N", "DM_NVN_UB_PARTIAL", "DM_NVN_UB_SNAP",
    "DM_NVN_UNBIND_DEFER", "DM_NVN_UNWRITTEN_DC", "DM_NVN_UPLOAD_IDLE_MS", "DM_NVN_UPLOAD_REUSE", "DM_NVN_UPLOAD_SRC_MB", "DM_NVN_VBAR_PASS", "DM_NVN_VBUF_CACHE",
    "DM_NVN_VCONV_CHECK", "DM_NVN_VCONV_CPU", "DM_NVN_VCONV_KEEP", "DM_NVN_VCONV_RANGE", "DM_NVN_VIS_NEED", "DM_NVN_VLOG", "DM_NVN_VSDUMP_FROM", "DM_NVN_VSDUMP_KEY",
    "DM_NVN_VSDUMP_MAX", "DM_NVN_WAITS", "DM_NVN_WT_SUBREGION", "DM_OE_SCRIPT", "DM_OODLE_SERVE", "DM_OPMODE", "DM_PAD_BACKGROUND", "DM_PAD_BUTTONS", "DM_PAD_DEADZONE", "DM_PAD_IDENTICAL", "DM_PAD_LETTERS", "DM_PAD_MAP",
    "DM_PAD_MERGE", "DM_PAD_PLAYERS", "DM_PAD_PRESS_TO_JOIN", "DM_PATCH_FRONT", "DM_PAUSE_ON_FOCUS_LOSS", "DM_PHONE_MOTION", "DM_PREEMPT", "DM_PRELOAD", "DM_PRESENT_DEPTH", "DM_PRESENT_DRAIN",
    "DM_PRESENT_FIFO", "DM_PRESENT_FILTER", "DM_PRESENT_FIT", "DM_PRESENT_HZ", "DM_PRESENT_INTERVAL", "DM_PRESENT_LATCH", "DM_PRESENT_LATENCY", "DM_PRESENT_LINK",
    "DM_PRESENT_QUEUE", "DM_PRESENT_SCREEN", "DM_PRESENT_SHARPEN", "DM_PRESENT_SNAP", "DM_PRESENT_UPSCALE", "DM_PREV_PROGRAM", "DM_PREWARM_UPLOAD_URL", "DM_PROBE", "DM_PROBE_ALL",
    "DM_PROBE_EVERY", "DM_PROBE_FRAMES", "DM_PROBE_HEAP", "DM_PROBE_HEAPFRAME", "DM_PROBE_HEAPNAME", "DM_PROBE_HEAPRAW", "DM_PROBE_HEAPWORDS", "DM_PROBE_LIMIT", "DM_PROBE_POLL",
    "DM_PROBE_WATCH", "DM_PROBE_X2", "DM_PROGRAM_ID", "DM_PRO_STICKS", "DM_PSO_ARCH_WARM_FLUSH_MS", "DM_PSO_BASE_JOBS", "DM_PSO_DEFAULT_GPU", "DM_PSO_DEMAND_RECORD",
    "DM_PSO_DEPTH", "DM_PSO_GPUS", "DM_PSO_HYBRID", "DM_PSO_IOS_MIN", "DM_PSO_MTL4", "DM_PSO_PREBUILD", "DM_PSO_PREBUILD_DEPTH", "DM_PSO_PREBUILD_THREADS", "DM_PSO_PREBUILD_WARM",
    "DM_PSO_PREPARE", "DM_PSO_PREPARE_THREADS", "DM_PSO_PULL_ALL", "DM_PSO_WAITLOG", "DM_PSO_WARM_MAX", "DM_QOS_EDGES", "DM_QOS_MAP", "DM_RELAUNCH", "DM_RENDER_SCALE",
    "DM_RESOURCE_AOC_CHECKSUM", "DM_RESOURCE_BUILD", "DM_RESOURCE_TITLE", "DM_RESOURCE_VERSION", "DM_RES_CHECK", "DM_REWRITE_J", "DM_ROTATION", "DM_RT", "DM_RT_COMP",
    "DM_RT_FRAME", "DM_RUMBLE", "DM_RUMBLE_GAIN", "DM_RUMBLE_LOG", "DM_RUMBLE_MIN", "DM_SAVED_CHOICES", "DM_SAVE_BACKUPS", "DM_SAVE_FAILED_TEXT", "DM_SAVE_SYNC", "DM_SCHEME_NAME", "DM_SCREEN",
    "DM_SCREEN_ASPECT", "DM_SCREEN_ASPECT_SITES", "DM_SCREEN_FOV", "DM_SCREEN_HUD", "DM_SCREEN_MATCH", "DM_SF_TRACE", "DM_SHADER_FILES", "DM_SHAKE_G", "DM_SHOW_FPS",
    "DM_SIX_DELAY", "DM_SLOWFRAME", "DM_SPIN", "DM_SPIN_LIST", "DM_SPIN_POLL", "DM_STACK_SIZE", "DM_STALL_LOG", "DM_STEAM_OVERLAY_PRESENT", "DM_STEAM_PAD", "DM_STICK_DEADZONE_L", "DM_STICK_DEADZONE_R", "DM_STICK_MOTION",
    "DM_SVC", "DM_SW2", "DM_SW2_GYRO_DPS", "DM_SW2_HOST", "DM_SW2_MAP", "DM_SW2_MOTION", "DM_SW2_MOTION_SIDE", "DM_SW2_VERBOSE", "DM_SYMCHECK", "DM_TBUF_ALIGN", "DM_TEAM_ID",
    "DM_THERMAL_CAP", "DM_THR", "DM_TOUCH_HAPTICS", "DM_TOUCH_LOG", "DM_UDC_SELFTEST", "DM_UE_TEXTURE_POOL", "DM_UPSCALER", "DM_URL_SCHEME", "DM_USER", "DM_VARIABLE_STEP",
    "DM_VIEWPORT_CUSTOM", "DM_VIEWPORT_SCALE", "DM_VIEWPORT_X", "DM_VIEWPORT_Y", "DM_VK_LOG", "DM_VRR", "DM_VSYNC_HZ", "DM_WAKE_UNLOCKED", "DM_WEB_LOG", "DM_WINDOW",
    "DM_WINDOWLESS_ROLE", "DM_WINDOW_TOP", "DM_XUSB", "DM_XUSB_LOG", "DM_YAZ0_NATIVE", "DM_YIELD_BACKOFF", "DM_YIELD_CLOCK",
    "MTL_CAPTURE_ENABLED", "MTL_DEBUG_LAYER", "MTL_DEBUG_LAYER_ERROR_MODE", "MTL_DEBUG_LAYER_VALIDATE_LOAD_ACTIONS", "MTL_HUD_ENABLED", "MTL_HUD_HIDE_METALFX_METRICS", "MTL_SHADER_CACHE_SIZE", "MTL_SHADER_VALIDATION", "MTL_SHADER_VALIDATION_FAIL_MODE", "MTL_SHADER_VALIDATION_REPORT_TO_STDERR"
};
// Switches that are neither files nor tests but that only the apps set (the launcher's cloud-save check, a program hand-over, the front end that signs the player in to online
// play: docs/online.md keeps the sign-in out of env.txt, and a shared line naming another server would send it there), or that end the process at a time limit for a
// harness: a player's line would decide in the app's place, or end every session
static const char *const dm_env_app_only[] = {
    "DM_ENV_FILE_KEYS", "DM_ENV_LAUNCH_KEYS", "DM_NEXTENDO_NAME", "DM_NEXTENDO_NAT", "DM_NEXTENDO_NSA", "DM_NEXTENDO_PID", "DM_NEXTENDO_SERVER", "DM_NEXTENDO_TOKEN",
    "DM_NEXTENDO_VERSION", "DM_ONLINE", "DM_OPEN_USERS", "DM_PROGRAM", "DM_SAVE_SYNC_CHOICE", "DM_SAVE_SYNC_PAIRED", "DM_UPDATE_CHECK", "DM_WATCH", "DM_WATCH_STALL",
};

static inline int dm_env_name_cmp(const void *a, const void *b) { return strcmp(*(const char *const *)a, *(const char *const *)b); }
// NULL when a player's env.txt may set key to value, else why not (for the log's [RED] line)
static inline const char *dm_env_file_why(const char *key, const char *value) {
    if (!key || !value) return "no name or no value";
    if (!strncmp(key, "DM_TEST_", 8)) return "a test switch, which makes saves fail or ends the game";
    for (size_t i = 0; i < sizeof dm_env_app_only / sizeof *dm_env_app_only; i++) if (!strcmp(key, dm_env_app_only[i])) return "only the app sets it";
    if (!bsearch(&key, dm_env_player, sizeof dm_env_player / sizeof *dm_env_player, sizeof *dm_env_player, dm_env_name_cmp))
        return strncmp(key, "DM_", 3) && strncmp(key, "MTL_", 4) ? "not a HorizonNative or Metal switch"
             : "not a switch a player's env.txt may set: it names a file or folder, or it is a test switch (docs/settings.md, Settings in a file)";
    if (!strcmp(key, "DM_SAVE_SYNC")) return NULL;
    if (strchr(value, '/') || !strcmp(value, ".") || !strcmp(value, "..")) return "its value is a path";
    return NULL;
}
static inline int dm_env_file_ok(const char *key, const char *value) { return dm_env_file_why(key, value) == NULL; }
