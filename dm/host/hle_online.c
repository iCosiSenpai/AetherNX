// Online play through Nextendo Network: the run's settings, the name rules inside the emulated system and the account's id token (hle_online.h, docs/online.md).
// Nextendo's guide for emulators and apps (wiki.nextendo.network/developers, "Integrating Nextendo Network into an emulator or app", read 2026-11-28) is the source of every rule
// here; none of Nextendo's code is used. Nothing here talks to Nextendo's account API: the front end signs the player in and hands the game token over at launch.
#include "hle_online.h"
#include <ctype.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <Security/Security.h>
#endif
#ifndef DM_ONLINE_NO_HOST
#include "dm.h"
#else
#define LOG(...) do { fprintf(stderr, "[dm] " __VA_ARGS__); fputc('\n', stderr); } while (0)
#endif

// The display version the game's control data gives (hle_sdk16.c); weak so a unit test links without it
__attribute__((weak)) void dm_display_version(char v[16]) { v[0] = 0; }

static struct {
    int on;
    uint64_t pid, nsa;
    char token[2048], name[64], server[256], nat[256], ca[1024], version[32];
} g_on;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;   // the address caches, the SNI memo, the key
static int64_t g_test_now;   // dm_online_test_clock: a fixed clock and a seeded generator instead of the system's
static uint64_t g_test_rng;

static void set_from(const char *(*get)(const char *, void *), void *ctx) {
    memset(&g_on, 0, sizeof g_on);
    const char *mode = get("DM_ONLINE", ctx), *token = get("DM_NEXTENDO_TOKEN", ctx);
    if (!mode || strcmp(mode, "nextendo")) return;
    // An nx2 token is opaque and signed by the server: only its prefix is checked, so a token from somewhere else is not sent to a game server under Nextendo's names
    if (!token || strncmp(token, "nx2.", 4) || strlen(token) >= sizeof g_on.token) { LOG("[RED] online: DM_ONLINE=nextendo without a Nextendo game token (nx2.…): online play stays off"); return; }
    const char *pid = get("DM_NEXTENDO_PID", ctx);
    char *end = NULL;
    unsigned long long p = pid ? strtoull(pid, &end, 10) : 0;
    if (!p || !end || *end) { LOG("[RED] online: DM_NEXTENDO_PID is not an account's PID: online play stays off"); return; }
    strcpy(g_on.token, token);
    g_on.pid = g_on.nsa = p;
    const char *nsa = get("DM_NEXTENDO_NSA", ctx);
    if (nsa && *nsa) {
        unsigned long long v = strtoull(nsa, &end, 16);
        if (strlen(nsa) == 16 && end && !*end && v) g_on.nsa = v;
        else LOG("[RED] online: DM_NEXTENDO_NSA is not 16 hex digits; the PID is the network service account id");
    }
    const char *v;
    if ((v = get("DM_NEXTENDO_NAME", ctx))) snprintf(g_on.name, sizeof g_on.name, "%s", v);
    snprintf(g_on.server, sizeof g_on.server, "%s", (v = get("DM_NEXTENDO_SERVER", ctx)) && *v ? v : "nex.nextendo.network");
    snprintf(g_on.nat, sizeof g_on.nat, "%s", (v = get("DM_NEXTENDO_NAT", ctx)) && *v ? v : "nat.nextendo.network");
    if ((v = get("DM_NEXTENDO_CA", ctx))) snprintf(g_on.ca, sizeof g_on.ca, "%s", v);
    if ((v = get("DM_NEXTENDO_VERSION", ctx))) snprintf(g_on.version, sizeof g_on.version, "%s", v);
    g_on.on = 1;
    // The token itself is never logged, nor is any part of it
    LOG("online: Nextendo Network on for this run (PID %llu%s, servers %s and %s%s)", (unsigned long long)g_on.pid, g_on.nsa != g_on.pid ? ", BAAS user id as NSA" : "",
        g_on.server, g_on.nat, g_on.ca[0] ? "" : "; [RED] no root certificates (DM_NEXTENDO_CA): TLS to a redirected name fails");
}
static const char *env_get(const char *k, void *ctx) { (void)ctx; return getenv(k); }
static void init_env(void) { set_from(env_get, NULL); }
void dm_online_init(void) { pthread_once(&g_once, init_env); }
int dm_online(void) { dm_online_init(); return g_on.on; }
uint64_t dm_online_pid(void) { return dm_online() ? g_on.pid : 0; }
uint64_t dm_online_nsa(void) { return dm_online() ? g_on.nsa : 0; }
const char *dm_online_name(void) { return dm_online() && g_on.name[0] ? g_on.name : NULL; }
const char *dm_online_ca_path(void) { return dm_online() && g_on.ca[0] ? g_on.ca : NULL; }

typedef struct { const char *const *env; int count; } list_env;
static const char *list_get(const char *k, void *ctx) {
    const list_env *l = ctx; size_t n = strlen(k);
    for (int i = 0; i < l->count; i++) if (!strncmp(l->env[i], k, n) && l->env[i][n] == '=') return l->env[i] + n + 1;
    return NULL;
}
void dm_online_init_from(const char *const *env, int count) {
    pthread_once(&g_once, init_env);   // the environment's settings never come back over the test's
    list_env l = {env, count};
    set_from(list_get, &l);
}
void dm_online_test_clock(int64_t unix_seconds, uint64_t seed) { g_test_now = unix_seconds; g_test_rng = seed ? seed : 1; }
static int64_t now_unix(void) { return g_test_now ? g_test_now : (int64_t)time(NULL); }
static void random_bytes(uint8_t *out, size_t n) {
    if (!g_test_now) { arc4random_buf(out, n); return; }
    for (size_t i = 0; i < n; i++) { g_test_rng ^= g_test_rng << 13; g_test_rng ^= g_test_rng >> 7; g_test_rng ^= g_test_rng << 17; out[i] = (uint8_t)g_test_rng; }
}

// ---------- Name rules ----------
// "Redirect the whole Nintendo namespace: *.nintendo.net, *.nintendo.com, *.nintendowifi.net, *.nintendo.co.jp": nothing reaches Nintendo because everything is redirected.
// A rule's wildcard covers any number of labels (a.b.nintendo.net). nat_host takes nncs2-* (the NAT test's second address: the two must differ, or the test fails silently with
// 2618-0201), Mario Kart 8 Deluxe's NEX server and Splatoon 2's Pia host; every other redirected name goes to server_host. Third-party titles' publisher hosts are not redirected
// yet: they go to the real DNS
static const char *const k_namespace[] = {"nintendo.net", "nintendo.com", "nintendowifi.net", "nintendo.co.jp"};
static const char *const k_nat_hosts[] = {"g2b309e01-lp1.s.n.srv.nintendo.net", "g2df33d01-lp1.p.srv.nintendo.net"};
static size_t lower_name(const char *host, char *out, size_t cap) {   // lower case, without a trailing dot: its length, 0 if empty or too long
    size_t n = host ? strlen(host) : 0;
    while (n && host[n - 1] == '.') n--;
    if (!n || n >= cap) return 0;
    for (size_t i = 0; i < n; i++) out[i] = (char)tolower((unsigned char)host[i]);
    out[n] = 0;
    return n;
}
static int in_domain(const char *h, size_t n, const char *domain) {   // h (n characters) is domain or one of its subdomains
    size_t d = strlen(domain);
    return n == d ? !strcmp(h, domain) : n > d && h[n - d - 1] == '.' && !strcmp(h + n - d, domain);
}
int dm_online_route(const char *host) {
    char h[256];
    size_t n = dm_online() ? lower_name(host, h, sizeof h) : 0;
    if (!n) return DM_ONLINE_DIRECT;
    for (size_t i = 0; i < sizeof k_nat_hosts / sizeof *k_nat_hosts; i++) if (!strcmp(h, k_nat_hosts[i])) return DM_ONLINE_NAT;
    if (!strncmp(h, "nncs2", 5) && in_domain(h, n, "n.n.srv.nintendo.net")) return DM_ONLINE_NAT;
    for (size_t i = 0; i < sizeof k_namespace / sizeof *k_namespace; i++) if (in_domain(h, n, k_namespace[i])) return DM_ONLINE_SERVER;
    return DM_ONLINE_DIRECT;
}
int dm_online_nextendo_tls(const char *host) { return dm_online_route(host) != DM_ONLINE_DIRECT; }

// The two server addresses are DNS names, resolved at run time and cached ("the servers can move"); 10 minutes, then again
enum { ADDR_MAX = 8, MEMO_MAX = 64 };
static struct { uint32_t addr[ADDR_MAX]; int n; int64_t until; } g_target[3];
static struct { uint32_t addr; char name[256]; } g_memo[MEMO_MAX];
static unsigned g_memo_next;
static int host_lookup(const char *host, uint32_t *addrs, int max) {
    struct addrinfo hints = {0}, *res = NULL;
    hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM;
    int e = getaddrinfo(host, NULL, &hints, &res);
    if (e) return e == EAI_NONAME
#ifdef EAI_NODATA
                   || e == EAI_NODATA
#endif
               ? -8 : e == EAI_AGAIN ? -2 : -4;   // Horizon's resolver codes are FreeBSD's: EAI_AGAIN 2, EAI_FAIL 4, EAI_NONAME 8
    int n = 0;
    for (struct addrinfo *a = res; a && n < max; a = a->ai_next) {
        uint32_t v = ((struct sockaddr_in *)a->ai_addr)->sin_addr.s_addr;
        int dup = 0; for (int i = 0; i < n; i++) dup |= addrs[i] == v;
        if (!dup) addrs[n++] = v;
    }
    freeaddrinfo(res);
    return n ? n : -8;
}
static void memo(uint32_t addr, const char *name) {   // g_lock held
    for (unsigned i = 0; i < MEMO_MAX; i++) if (g_memo[i].addr == addr) { snprintf(g_memo[i].name, sizeof g_memo[i].name, "%s", name); return; }
    g_memo[g_memo_next].addr = addr; snprintf(g_memo[g_memo_next].name, sizeof g_memo[g_memo_next].name, "%s", name);
    g_memo_next = (g_memo_next + 1) % MEMO_MAX;
}
int dm_online_resolve(const char *host, uint32_t *addrs, int max) {
    if (!host || !*host || max <= 0) return -8;
    struct in_addr lit;
    if (inet_pton(AF_INET, host, &lit) == 1) { addrs[0] = lit.s_addr; return 1; }
    int route = dm_online_route(host), n;
    if (route == DM_ONLINE_DIRECT) n = host_lookup(host, addrs, max);
    else {
        pthread_mutex_lock(&g_lock);
        int64_t now = now_unix();
        if (g_target[route].n <= 0 || now >= g_target[route].until) {
            uint32_t got[ADDR_MAX]; int k = host_lookup(route == DM_ONLINE_NAT ? g_on.nat : g_on.server, got, ADDR_MAX);
            if (k > 0) { memcpy(g_target[route].addr, got, (size_t)k * sizeof *got); g_target[route].n = k; g_target[route].until = now + 600; }
            else if (g_target[route].n <= 0) { pthread_mutex_unlock(&g_lock); LOG("[RED] online: %s does not resolve (EAI %d); %s gets no address", route == DM_ONLINE_NAT ? g_on.nat : g_on.server, -k, host); return k; }
        }
        n = g_target[route].n < max ? g_target[route].n : max;
        memcpy(addrs, g_target[route].addr, (size_t)n * sizeof *addrs);
        pthread_mutex_unlock(&g_lock);
    }
    dm_online_remember(host, addrs, n);
    return n;
}
void dm_online_remember(const char *host, const uint32_t *addrs, int n) {
    char h[256];
    if (n <= 0 || !lower_name(host, h, sizeof h)) return;
    pthread_mutex_lock(&g_lock); for (int i = 0; i < n; i++) memo(addrs[i], h); pthread_mutex_unlock(&g_lock);
}
int dm_online_sni(uint32_t addr, char *host, size_t cap) {
    pthread_mutex_lock(&g_lock);
    int found = 0;
    for (unsigned i = 0; i < MEMO_MAX && !found; i++) if (g_memo[i].addr == addr && g_memo[i].name[0]) { snprintf(host, cap, "%s", g_memo[i].name); found = 1; }
    pthread_mutex_unlock(&g_lock);
    return found;
}
size_t dm_online_alpn(const char *host, const uint8_t *in, size_t in_len, uint8_t *out, size_t cap) {
    char h[256];
    size_t hn = dm_online_nextendo_tls(host) ? lower_name(host, h, sizeof h) : 0;
    // the game's own list off Nextendo's names, and on npln and gs.nintendo.net hosts (gRPC over HTTP/2)
    if (!hn || strstr(h, "npln") || in_domain(h, hn, "gs.nintendo.net")) { size_t n = in_len <= cap ? in_len : 0; if (n) memcpy(out, in, n); return n; }
    static const uint8_t http11[] = {8, 'h', 't', 't', 'p', '/', '1', '.', '1'};
    if (cap < sizeof http11) return 0;
    memcpy(out, http11, sizeof http11);
    return sizeof http11;
}

// ---------- The host's own address (nifm) ----------
// The route to the internet decides the interface: a UDP socket connected to an address of the documentation range (198.51.100.1, RFC 5737) picks the default route and sends
// nothing; getsockname then gives the source address, and getifaddrs that interface's mask
int dm_online_rules(void) {
    if (!dm_online()) return 0;
    const char *overlay = getenv("DM_ROMFS_OVERLAY");
    if (overlay && *overlay) { LOG("online: mods are off while online play is on (DM_ROMFS_OVERLAY left out)"); unsetenv("DM_ROMFS_OVERLAY"); }
    return 1;
}

int dm_online_ipv4(uint32_t *addr, uint32_t *mask) {
    int s = socket(AF_INET, SOCK_DGRAM, 0);
    if (s < 0) return -1;
    struct sockaddr_in to = {0}, me = {0}; socklen_t len = sizeof me;
    to.sin_family = AF_INET; to.sin_port = htons(443); to.sin_addr.s_addr = htonl(0xc6336401);
    int ok = !connect(s, (struct sockaddr *)&to, sizeof to) && !getsockname(s, (struct sockaddr *)&me, &len) && me.sin_addr.s_addr;
    close(s);
    if (!ok) return -1;
    if (addr) *addr = me.sin_addr.s_addr;
    if (mask) {
        *mask = htonl(0xffffff00);   // a /24 when the interface list does not have the address
        struct ifaddrs *list = NULL;
        if (!getifaddrs(&list)) {
            for (struct ifaddrs *i = list; i; i = i->ifa_next)
                if (i->ifa_addr && i->ifa_netmask && i->ifa_addr->sa_family == AF_INET && ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == me.sin_addr.s_addr) {
                    *mask = ((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr; break;
                }
            freeifaddrs(list);
        }
    }
    return 0;
}

// ---------- The id token ----------
// "Header: alg RS256, typ id_token. Claims: iss, aud, sub, jti, di, bs:did, sn, hm, app_id, tv, nnex; exp is iat plus 3 hours." The values are the ones Nextendo's guide gives:
// iss is the BAAS application host, aud ed9e2f05d286f7b8, sub / di / bs:did random 16 hex digits, sn XAW10000000000, hm true (Splatoon 2 reads it as the online membership).
// app_id is left out: it is only for the Nintendo Switch Online classics and two titles sharing another's NPLN tenant. Only nnex proves who the player is: "the rest of that
// token is never trusted", so the key is one made for this run, in memory only
static const char k_b64url[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
static size_t b64url(const uint8_t *in, size_t n, char *out, size_t cap) {   // without padding; 0 if it does not fit
    size_t need = n / 3 * 4 + (n % 3 ? n % 3 + 1 : 0);
    if (need >= cap) return 0;
    size_t o = 0;
    for (size_t i = 0; i < n; i += 3) {
        uint32_t v = (uint32_t)in[i] << 16 | (i + 1 < n ? (uint32_t)in[i + 1] << 8 : 0) | (i + 2 < n ? in[i + 2] : 0);
        out[o++] = k_b64url[v >> 18 & 63]; out[o++] = k_b64url[v >> 12 & 63];
        if (i + 1 < n) out[o++] = k_b64url[v >> 6 & 63];
        if (i + 2 < n) out[o++] = k_b64url[v & 63];
    }
    out[o] = 0;
    return o;
}
static size_t json_str(char *out, size_t cap, const char *s) {   // a JSON string literal; 0 if it does not fit
    size_t o = 0;
    if (cap < 3) return 0;
    out[o++] = '"';
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        char esc[8]; size_t k;
        if (c == '"' || c == '\\') { esc[0] = '\\'; esc[1] = (char)c; k = 2; }
        else if (c < 0x20) k = (size_t)snprintf(esc, sizeof esc, "\\u%04x", c);
        else { esc[0] = (char)c; k = 1; }
        if (o + k + 2 > cap) return 0;
        memcpy(out + o, esc, k); o += k;
    }
    out[o++] = '"'; out[o] = 0;
    return o;
}
static void hex16(char out[17]) { uint8_t b[8]; random_bytes(b, sizeof b); for (int i = 0; i < 8; i++) snprintf(out + 2 * i, 3, "%02x", b[i]); }

#ifdef __APPLE__
static SecKeyRef g_key;
static size_t sign_rs256(const char *msg, size_t n, uint8_t *sig, size_t cap) {   // g_lock held
    if (!g_key) {
        int bits = 2048;
        CFNumberRef nb = CFNumberCreate(NULL, kCFNumberIntType, &bits);
        const void *k[] = {kSecAttrKeyType, kSecAttrKeySizeInBits, kSecAttrIsPermanent}, *v[] = {kSecAttrKeyTypeRSA, nb, kCFBooleanFalse};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFErrorRef err = NULL;
        g_key = SecKeyCreateRandomKey(attrs, &err);   // in memory only (not permanent): no Keychain item, no prompt
        CFRelease(attrs); CFRelease(nb);
        if (!g_key) { LOG("[RED] online: no RSA key for the id token (Security error %ld)", err ? (long)CFErrorGetCode(err) : 0L); if (err) CFRelease(err); return 0; }
    }
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)msg, (CFIndex)n);
    CFErrorRef err = NULL;
    CFDataRef s = SecKeyCreateSignature(g_key, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256, data, &err);
    CFRelease(data);
    if (!s) { LOG("[RED] online: the id token's signature failed (Security error %ld)", err ? (long)CFErrorGetCode(err) : 0L); if (err) CFRelease(err); return 0; }
    size_t len = (size_t)CFDataGetLength(s);
    if (len > cap) len = 0; else memcpy(sig, CFDataGetBytePtr(s), len);
    CFRelease(s);
    return len;
}
#else
// A unit test on another system: a signature of the right size (RS256 with 2048 bits), which the test does not check; Nextendo's server does not trust it either
static size_t sign_rs256(const char *msg, size_t n, uint8_t *sig, size_t cap) { (void)msg; (void)n; if (cap < 256) return 0; random_bytes(sig, 256); return 256; }
#endif

size_t dm_online_id_token(char *out, size_t cap) {
    if (!dm_online() || !out || !cap) return 0;
    char version[32];
    {
        char v[16] = {0};
        dm_display_version(v);
        snprintf(version, sizeof version, "%s", v[0] ? v : g_on.version[0] ? g_on.version : "1.0.0");
        if (!v[0] && !g_on.version[0]) LOG("[RED] online: no display version for the id token's tv claim; 1.0.0 is sent and Nextendo refuses another version");
    }
    char sub[17], di[17], jti[37];
    uint8_t u[16];
    pthread_mutex_lock(&g_lock);
    hex16(sub); hex16(di); random_bytes(u, sizeof u);
    u[6] = (uint8_t)((u[6] & 0x0f) | 0x40); u[8] = (uint8_t)((u[8] & 0x3f) | 0x80);   // a version 4 UUID
    snprintf(jti, sizeof jti, "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x", u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]);
    int64_t iat = now_unix();
    char tv[96], nnex[2100];
    if (!json_str(tv, sizeof tv, version) || !json_str(nnex, sizeof nnex, g_on.token)) { pthread_mutex_unlock(&g_lock); return 0; }
    char payload[2600];
    int pn = snprintf(payload, sizeof payload,
                      "{\"iss\":\"https://e0d67c509fb203858ebcb2fe3f88c2aa.baas.nintendo.com\",\"aud\":\"ed9e2f05d286f7b8\",\"typ\":\"id_token\",\"sub\":\"%s\",\"jti\":\"%s\","
                      "\"di\":\"%s\",\"bs:did\":\"%s\",\"sn\":\"XAW10000000000\",\"hm\":true,\"tv\":%s,\"nnex\":%s,\"iat\":%lld,\"exp\":%lld}",
                      sub, jti, di, di, tv, nnex, (long long)iat, (long long)(iat + 3 * 3600));
    static const char header[] = "{\"alg\":\"RS256\",\"typ\":\"id_token\"}";
    char signing[4096];
    size_t h = b64url((const uint8_t *)header, sizeof header - 1, signing, sizeof signing);
    size_t p = pn > 0 && (size_t)pn < sizeof payload && h ? b64url((const uint8_t *)payload, (size_t)pn, signing + h + 1, sizeof signing - h - 1) : 0;
    if (!p) { pthread_mutex_unlock(&g_lock); return 0; }
    signing[h] = '.';
    size_t n = h + 1 + p;
    uint8_t sig[512];
    size_t sl = sign_rs256(signing, n, sig, sizeof sig);
    pthread_mutex_unlock(&g_lock);
    if (!sl || n + 1 >= cap) return 0;
    memcpy(out, signing, n);
    out[n] = '.';
    size_t s = b64url(sig, sl, out + n + 1, cap - n - 1);
    if (!s) return 0;
    return n + 1 + s;
}

// ---------- The built-in authorities ----------
// Nextendo's roots as DER, read from DM_NEXTENDO_CA (a PEM bundle the front end wrote from network-config's ca_pem) the first time a game asks, and again if the path changes
enum { ROOTS_MAX = 16, ROOTS_FILE_MAX = 1 << 20, BUILTIN_ENTRY = 0x18 };
static struct { char path[1024]; int loaded, n; uint8_t *der[ROOTS_MAX]; uint32_t len[ROOTS_MAX]; } g_roots;   // g_lock held
static atomic_int g_roots_said;
static size_t b64_decode(const char *in, size_t n, uint8_t *out) {   // skips whitespace and padding
    uint32_t acc = 0; int bits = 0; size_t o = 0;
    for (size_t i = 0; i < n; i++) {
        int c = (unsigned char)in[i], v = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '+' ? 62 : c == '/' ? 63 : -1;
        if (v < 0) continue;
        acc = acc << 6 | (uint32_t)v; bits += 6;
        if (bits >= 8) { bits -= 8; out[o++] = (uint8_t)(acc >> bits); }
    }
    return o;
}
static void roots_load_locked(void) {
    const char *path = dm_online_ca_path();
    if (!path) path = "";
    if (g_roots.loaded && !strcmp(path, g_roots.path)) return;
    for (int i = 0; i < g_roots.n; i++) free(g_roots.der[i]);
    memset(&g_roots, 0, sizeof g_roots);
    g_roots.loaded = 1; snprintf(g_roots.path, sizeof g_roots.path, "%s", path);
    FILE *f = path[0] ? fopen(path, "rb") : NULL;
    char *text = f ? malloc(ROOTS_FILE_MAX) : NULL;
    size_t len = text ? fread(text, 1, ROOTS_FILE_MAX - 1, f) : 0;
    if (f) fclose(f);
    if (!text) return;
    text[len] = 0;
    static const char begin[] = "-----BEGIN CERTIFICATE-----", end[] = "-----END CERTIFICATE-----";
    for (const char *p = text; g_roots.n < ROOTS_MAX && (p = strstr(p, begin));) {
        const char *b = p + sizeof begin - 1, *e = strstr(b, end);
        if (!e) break;
        uint8_t *der = malloc((size_t)(e - b) * 3 / 4 + 3);
        size_t n = der ? b64_decode(b, (size_t)(e - b), der) : 0;
        if (n) { g_roots.der[g_roots.n] = der; g_roots.len[g_roots.n++] = (uint32_t)n; } else free(der);
        p = e + sizeof end - 1;
    }
    free(text);
}
static unsigned builtin_count(const int32_t *ids, unsigned n, int *all) {   // g_lock held, roots loaded
    *all = 0;
    for (unsigned i = 0; i < n; i++) if (ids[i] == -1) *all = 1;
    return *all ? (unsigned)g_roots.n : n;
}
static uint64_t builtin_size_locked(const int32_t *ids, unsigned n, int *all, unsigned *count) {
    roots_load_locked();
    if (!g_roots.n) {
        if (!atomic_exchange(&g_roots_said, 1)) LOG("[RED] ssl: the game asks for its built-in certificates, but no Nextendo root certificate was given (DM_NEXTENDO_CA): none answered");
        return 0;
    }
    *count = builtin_count(ids, n, all);
    uint64_t size = (uint64_t)(*count + 1) * BUILTIN_ENTRY;
    for (unsigned k = 0; k < *count; k++) size += g_roots.len[k % (unsigned)g_roots.n];
    return size;
}
int dm_online_root(int i, const uint8_t **der, uint32_t *len) {
    if (!dm_online() || i < 0 || !der || !len) return 0;
    pthread_mutex_lock(&g_lock);
    roots_load_locked();
    int ok = i < g_roots.n;
    if (ok) { *der = g_roots.der[i]; *len = g_roots.len[i]; }
    pthread_mutex_unlock(&g_lock);
    return ok;
}
uint32_t dm_online_builtin_size(const int32_t *ids, unsigned n) {
    if (!dm_online() || (n && !ids)) return 0;
    int all; unsigned count = 0;
    pthread_mutex_lock(&g_lock);
    uint64_t size = builtin_size_locked(ids, n, &all, &count);
    pthread_mutex_unlock(&g_lock);
    return size <= UINT32_MAX ? (uint32_t)size : 0;
}
void *dm_online_builtin_certs(uint8_t *buf, uint32_t cap, const int32_t *ids, unsigned n) {
    if (!dm_online() || !buf || (n && !ids)) return NULL;
    int all; unsigned count = 0;
    pthread_mutex_lock(&g_lock);
    uint64_t size = builtin_size_locked(ids, n, &all, &count);
    if (!size || size > cap) { pthread_mutex_unlock(&g_lock); return NULL; }
    uint64_t data = (uint64_t)(count + 1) * BUILTIN_ENTRY;
    for (unsigned k = 0; k <= count; k++) {
        uint8_t *e = buf + (size_t)k * BUILTIN_ENTRY;
        int32_t id = -1, status = -1;   // the end entry: All, Invalid
        uint64_t len = 0, at = 0;
        if (k < count) {
            unsigned r = k % (unsigned)g_roots.n;
            id = all ? 1 + (int32_t)k : ids[k]; status = 1;   // TrustedCertStatus EnabledTrusted; with All the roots take Nintendo's ids from 1 (NintendoCAG3) on
            len = g_roots.len[r]; at = (uint64_t)(uintptr_t)(buf + data);
            memcpy(buf + data, g_roots.der[r], g_roots.len[r]); data += len;
        }
        memcpy(e, &id, 4); memcpy(e + 4, &status, 4); memcpy(e + 8, &len, 8); memcpy(e + 16, &at, 8);
    }
    int roots = g_roots.n;
    pthread_mutex_unlock(&g_lock);
    if (!atomic_exchange(&g_roots_said, 1)) LOG("ssl: the game's built-in certificates are Nextendo's %d root certificate%s", roots, roots == 1 ? "" : "s");
    return buf;
}
