// nn::ldn, local wireless, over the local network (docs/online.md, Local wireless). On a Switch the ldn service makes a Wi-Fi network of its own between nearby consoles;
// here, with DM_LDN=lan, the network is carried over the LAN the Mac or iPhone is on. Without it every entry point keeps the offline answer: initialization fails and the
// state stays "none", as hle_offline.c had it.
//
// One run is one console. Its link is one UDP socket of the host (DM_LDN_LINK=<address>:<port>, else any address and port) that carries this file's own messages (magic "ANXL", version 1):
//   SCAN -> SCAN_INFO    a station asks every place an access point may be for its NetworkInfo: what DNS-SD finds of _aethernx-ldn._udp, or only the addresses of
//                        DM_LDN_PEERS=host:port,... when it is set (DNS-SD then stays off, the access point's announcement too: tests, networks DNS-SD does not cross)
//   JOIN -> JOIN_OK/NO   a station asks the access point for a node; the passphrase is never sent: JOIN carries HMAC-SHA256(passphrase, server random || station nonce)
//   INFO, PING           the access point sends the NetworkInfo and every node's link address to each station each second and on every change; stations answer PING
//   LEAVE, BYE           a station leaves; the access point ends the network or rejects one node
//   DATA                 one UDP datagram of the game: source and destination address and port on the network, sent straight to the node that has the destination
//                        (to every node for a broadcast); the socket layer (hle_net.c) hands it to the socket that would receive it on a real network
// A node unheard for 5 s is gone (the station's reason SignalLost). Addresses are the network's own, 169.254.X.0/24 with X random per network; the access point is node 0
// at .1, node k is at .k+1. The data is not encrypted: it stays on the local network. Only UDP rides the network; TCP over it is not carried yet ([RED] in hle_net.c).
// DNS-SD needs no multicast entitlement on iOS: the app declares the service in NSBonjourServices and asks for the local network (NSLocalNetworkUsageDescription).
// Result codes are the ldn module's (203) with the descriptions Ryujinx's ldn service uses; the SDK shows its "update the software" error for 112..127 (VersionTooLow/High).
#include "hle.h"
#include "hle_ldn.h"
#include "hle_online.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#include <CommonCrypto/CommonHMAC.h>
#if __has_include(<dns_sd.h>)
#include <dns_sd.h>
#define LDN_DNSSD 1
#endif

void dm_guest_cond_wait_ns(pthread_cond_t *c, pthread_mutex_t *m, int64_t ns);

// ---------- Layouts (switchbrew.org, LDN services) ----------
enum {
    NODES = 8, NI_SIZE = 0x480, ADV_MAX = 0x180, SCAN_MAX = 0x18, EP_MAX = 16,
    NI_LCID = 0x00, NI_SCENE = 0x0A, NI_SESSION = 0x10, NI_BSSID = 0x20, NI_SSID = 0x26, NI_CHANNEL = 0x48, NI_LINK = 0x4A, NI_TYPE = 0x4B,
    NI_RANDOM = 0x50, NI_SECMODE = 0x60, NI_POLICY = 0x62, NI_NODEMAX = 0x66, NI_NODECOUNT = 0x67, NI_NODES = 0x68, NI_ADVSIZE = 0x26A, NI_ADV = 0x26C,
    ND_SIZE = 0x40, ND_IP = 0x0, ND_MAC = 0x4, ND_ID = 0xA, ND_CONNECTED = 0xB, ND_NAME = 0xC, ND_LCV = 0x2E,
    CF_CHANNEL = 0x10, CF_NODEMAX = 0x12, CF_LCV = 0x14, CF_SIZE = 0x20,
    SC_MODE = 0, SC_PASSLEN = 2, SC_PASS = 4, SP_RANDOM = 0, SP_SESSION = 0x10, SP_SIZE = 0x20,
    SF_TYPE = 0x20, SF_BSSID = 0x24, SF_SSID = 0x2A, SF_FLAG = 0x5C,
    NETWORK_TYPE_LDN = 2,
};
enum { ST_NONE, ST_INIT, ST_AP, ST_AP_CREATED, ST_STATION, ST_STATION_CONNECTED, ST_ERROR };
enum { WHY_NONE = 0, WHY_USER = 1, WHY_SYSTEM = 2, WHY_DESTROYED_USER = 3, WHY_DESTROYED_SYSTEM = 4, WHY_REJECTED = 5, WHY_SIGNAL_LOST = 6 };
enum { UPD_CONNECT = 1, UPD_DISCONNECT = 2 };
#define LDN_RES(desc) ((Result)(desc) << 9 | 203u)
enum { E_NOT_AVAILABLE = 16, E_STATE = 32, E_NODE = 48, E_CONNECT = 64, E_NOT_FOUND = 65, E_TIMEOUT = 66, E_REJECTED = 67, E_ARG = 96, E_TOO_LOW = 113, E_TOO_HIGH = 114, E_FULL = 144 };

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t rd64(const uint8_t *p) { return rd32(p) | (uint64_t)rd32(p + 4) << 32; }
static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void wr32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> 8 * i); }
static void wr64(uint8_t *p, uint64_t v) { wr32(p, (uint32_t)v); wr32(p + 4, (uint32_t)(v >> 32)); }
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static void wbe32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static int64_t mono_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000; }

// ---------- The run's state ----------
static struct {
    int on, dnssd, state, reason;
    struct sockaddr_in link;               // DM_LDN_LINK
    uint8_t info[NI_SIZE];                 // the network: made here (access point) or the access point's latest (station)
    uint8_t adv[ADV_MAX]; uint16_t adv_n;  // advertise data given before the network existed
    uint8_t mac[6], node, policy, filter[8][6], nfilter;
    char pass[0x40]; uint16_t pass_n;      // the access point's passphrase
    uint16_t lcv;                          // the access point's LocalCommunicationVersion
    uint8_t pending[NODES];                // NodeLatestUpdate since the last GetNetworkInfo with history
    void *event;                           // the game's state change event
    struct sockaddr_in peer[NODES]; int64_t seen[NODES];   // each node's link address and when it was last heard
    struct { uint8_t info[NI_SIZE]; struct sockaddr_in from; } found[SCAN_MAX]; int nfound, scanning;
    int join_wait; Result join_result; uint8_t join_nonce[16];
    struct sockaddr_in ep[EP_MAX]; int nep, nstatic;   // where access points may answer a scan: DM_LDN_PEERS first, then what DNS-SD found
    int fd, wake[2], stop, want_register, want_browse; pthread_t thread; int64_t tick;
} g = {.fd = -1, .wake = {-1, -1}};
static pthread_mutex_t g_m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_c = PTHREAD_COND_INITIALIZER;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

static void settings(void) {
    const char *v = getenv("DM_LDN");
    g.on = v && !strcmp(v, "lan");
    if (!g.on) return;
    if (dm_online()) {   // online play moves the game's sockets to the host's own (hle_net_host.c), which the link does not reach: the player chose online play for this start
        g.on = 0; LOG("[RED] ldn: online play is on for this run, so local wireless stays off (docs/online.md, Local wireless)"); return;
    }
    g.link = (struct sockaddr_in){.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_ANY)};
    char link[64]; char *colon;
    if ((v = getenv("DM_LDN_LINK")) && *v && snprintf(link, sizeof link, "%s", v) < (int)sizeof link && (colon = strrchr(link, ':'))) {
        *colon = 0;
        if (*link && inet_pton(AF_INET, link, &g.link.sin_addr) != 1) LOG("[RED] ldn: DM_LDN_LINK's address %s is not IPv4; any address is used", link);
        g.link.sin_port = htons((uint16_t)atoi(colon + 1));
    } else if (v && *v) LOG("[RED] ldn: DM_LDN_LINK is <address>:<port>; any address and port are used");
    v = getenv("DM_LDN_PEERS"); g.dnssd = !v;
    char list[512]; snprintf(list, sizeof list, "%s", v ? v : "");
    for (char *save = NULL, *t = strtok_r(list, ",", &save); t && g.nep < EP_MAX; t = strtok_r(NULL, ",", &save)) {
        char *colon = strrchr(t, ':');
        if (!colon) { LOG("[RED] ldn: DM_LDN_PEERS entry without a port left out"); continue; }
        *colon = 0;
        struct addrinfo hints = {.ai_family = AF_INET, .ai_socktype = SOCK_DGRAM}, *res = NULL;
        if (getaddrinfo(t, colon + 1, &hints, &res) || !res) { LOG("[RED] ldn: DM_LDN_PEERS entry %s does not resolve", t); continue; }
        memcpy(&g.ep[g.nep++], res->ai_addr, sizeof(struct sockaddr_in));
        freeaddrinfo(res);
    }
    g.nstatic = g.nep;
    LOG("ldn: local wireless over the local network is on (%s)", g.dnssd ? "DNS-SD finds the networks" : "only the DM_LDN_PEERS addresses are asked");
}
int dm_ldn(void) { pthread_once(&g_once, settings); return g.on; }
static int in_network(void) { return g.state == ST_AP_CREATED || g.state == ST_STATION_CONNECTED; }
static uint8_t *node_at(int i) { return g.info + NI_NODES + i * ND_SIZE; }
static uint32_t self_locked(void) { return in_network() ? rd32(node_at(g.node) + ND_IP) : 0; }
uint32_t dm_ldn_self(void) {
    if (!dm_ldn()) return 0;
    dm_host_mutex_lock(&g_m); uint32_t a = self_locked(); pthread_mutex_unlock(&g_m); return a;
}
int dm_ldn_route(uint32_t a) {
    if (!dm_ldn()) return 0;
    dm_host_mutex_lock(&g_m); uint32_t self = self_locked(); pthread_mutex_unlock(&g_m);
    return self && (a == 0xffffffffu || (a & 0xffffff00u) == (self & 0xffffff00u));
}
static void signal_locked(void) {
    if (g.event) hle_signal_bound_system_event(g.event);
    pthread_cond_broadcast(&g_c);
}
static void wake_link(void) { if (g.wake[1] >= 0) { char c = 1; if (write(g.wake[1], &c, 1) < 0) {} } }

// ---------- Messages ----------
enum { M_SCAN = 1, M_SCAN_INFO, M_JOIN, M_JOIN_OK, M_JOIN_NO, M_INFO, M_PING, M_LEAVE, M_BYE, M_DATA };
enum { HDR = 24, JOIN_SIZE = 0x21 + 2 + 6 + 16 + 32, PEER_SIZE = 8, MSG_MAX = 65507, DATA_MAX = MSG_MAX - HDR - 12 };
static size_t msg_head(uint8_t *b, int type, const uint8_t *session, size_t len) {
    static const uint8_t magic[4] = {'A', 'N', 'X', 'L'};
    memcpy(b, magic, sizeof magic); b[4] = 1; b[5] = (uint8_t)type; wr16(b + 6, (uint16_t)len);
    if (session) memcpy(b + 8, session, 16); else memset(b + 8, 0, 16);
    return HDR + len;
}
static void link_send(const struct sockaddr_in *to, const uint8_t *b, size_t n) {
    if (g.fd < 0 || !to->sin_port) return;
    if (sendto(g.fd, b, n, 0, (const struct sockaddr *)to, sizeof *to) < 0 && errno != EAGAIN && errno != ENOBUFS && errno != EHOSTUNREACH && errno != ENETUNREACH)
        LOG("[RED] ldn: link send to %s:%u failed: %s", inet_ntoa(to->sin_addr), ntohs(to->sin_port), strerror(errno));
}
static const uint8_t *session_locked(void) { return g.info + NI_SESSION; }
static void send_simple_locked(int node, int type, const uint8_t *payload, size_t n) {
    uint8_t b[HDR + 8]; if (n > 8) return;
    if (n) memcpy(b + HDR, payload, n);
    link_send(&g.peer[node], b, msg_head(b, type, session_locked(), n));
}
// INFO / JOIN_OK body: the NetworkInfo, then each other node's link address as the access point sees it
static size_t info_body_locked(uint8_t *b) {
    memcpy(b, g.info, NI_SIZE); size_t o = NI_SIZE + 1; int k = 0;
    for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED] && g.peer[i].sin_port) {
        uint8_t *e = b + o; e[0] = (uint8_t)i; e[1] = 0; memcpy(e + 2, &g.peer[i].sin_port, 2); memcpy(e + 4, &g.peer[i].sin_addr, 4); o += PEER_SIZE; k++;
    }
    b[NI_SIZE] = (uint8_t)k; return o;
}
static void send_info_locked(int node, int type) {
    uint8_t b[HDR + 1 + NI_SIZE + 1 + NODES * PEER_SIZE]; size_t o = HDR;
    if (type == M_JOIN_OK) b[o++] = (uint8_t)node;
    o += info_body_locked(b + o);
    link_send(&g.peer[node], b, msg_head(b, type, session_locked(), o - HDR));
}
static void info_all_locked(void) { for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED]) send_info_locked(i, M_INFO); }

// ---------- Access point ----------
static void proof(const char *pass, size_t n, const uint8_t random[16], const uint8_t nonce[16], uint8_t out[32]) {
    uint8_t m[32]; memcpy(m, random, 16); memcpy(m + 16, nonce, 16);
    CCHmac(kCCHmacAlgSHA256, pass, n, m, sizeof m, out);
}
static void drop_node_locked(int i, int why) {
    if (why >= 0) { uint8_t r = (uint8_t)why; send_simple_locked(i, M_BYE, &r, 1); }
    memset(node_at(i), 0, ND_SIZE);
    memset(&g.peer[i], 0, sizeof g.peer[i]);
    g.info[NI_NODECOUNT]--; g.pending[i] |= UPD_DISCONNECT;
    info_all_locked(); signal_locked();
}
static int accepted_locked(const uint8_t mac[6]) {
    int listed = 0;
    for (int i = 0; i < g.nfilter; i++) if (!memcmp(g.filter[i], mac, 6)) listed = 1;
    return g.policy == 0 || (g.policy == 2 && !listed) || (g.policy == 3 && listed);
}
static void ap_join_locked(const struct sockaddr_in *from, const uint8_t *p) {
    uint16_t lcv = rd16(p + 0x21); const uint8_t *mac = p + 0x23, *nonce = p + 0x29, *got = p + 0x39;
    uint8_t want[32]; proof(g.pass, g.pass_n, g.info + NI_RANDOM, nonce, want);
    int diff = 0; for (int i = 0; i < 32; i++) diff |= want[i] ^ got[i];
    int slot = -1;
    for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED] && g.peer[i].sin_addr.s_addr == from->sin_addr.s_addr && g.peer[i].sin_port == from->sin_port) slot = i;   // a JOIN sent again
    if (slot < 0) for (int i = 1; i < NODES && i < g.info[NI_NODEMAX]; i++) if (!node_at(i)[ND_CONNECTED]) { slot = i; break; }
    int e = diff ? E_CONNECT : lcv < g.lcv ? E_TOO_LOW : lcv > g.lcv ? E_TOO_HIGH : !accepted_locked(mac) ? E_REJECTED : slot < 0 ? E_FULL : 0;
    if (e) {
        uint8_t b[HDR + 2]; wr16(b + HDR, (uint16_t)e);
        link_send(from, b, msg_head(b, M_JOIN_NO, session_locked(), 2));
        LOG("ldn: a station was refused (result 2203-%04d)", e);
        return;
    }
    uint8_t *n = node_at(slot);
    if (!n[ND_CONNECTED]) {
        memset(n, 0, ND_SIZE);
        wr32(n + ND_IP, (rd32(node_at(0) + ND_IP) & 0xffffff00u) | (uint32_t)(slot + 1)); memcpy(n + ND_MAC, mac, 6); n[ND_ID] = (uint8_t)slot; n[ND_CONNECTED] = 1;
        memcpy(n + ND_NAME, p, 0x20); wr16(n + ND_LCV, lcv);
        g.info[NI_NODECOUNT]++; g.pending[slot] |= UPD_CONNECT;
        LOG("ldn: node %d joined (%u of %u)", slot, g.info[NI_NODECOUNT], g.info[NI_NODEMAX]);
    }
    g.peer[slot] = *from; g.seen[slot] = mono_ms();
    send_info_locked(slot, M_JOIN_OK);
    for (int i = 1; i < NODES; i++) if (i != slot && node_at(i)[ND_CONNECTED]) send_info_locked(i, M_INFO);
    signal_locked();
}
static int node_of_locked(const struct sockaddr_in *from) {
    for (int i = 0; i < NODES; i++) if (i != g.node && g.peer[i].sin_port == from->sin_port && g.peer[i].sin_addr.s_addr == from->sin_addr.s_addr) return i;
    return -1;
}

// ---------- Station ----------
static void station_lost_locked(int why) {
    g.state = ST_STATION; g.reason = why;
    for (int i = 0; i < NODES; i++) if (node_at(i)[ND_CONNECTED]) g.pending[i] |= UPD_DISCONNECT;
    memset(g.peer, 0, sizeof g.peer);
    LOG("ldn: left the network (reason %d)", why);
    signal_locked();
}
static void station_info_locked(const struct sockaddr_in *from, const uint8_t *b, size_t n, int joined) {
    if (n < NI_SIZE + 1 || n < NI_SIZE + 1 + (size_t)b[NI_SIZE] * PEER_SIZE) return;
    int changed = joined;
    for (int i = 0; i < NODES; i++) {
        int was = !joined && node_at(i)[ND_CONNECTED], is = b[NI_NODES + i * ND_SIZE + ND_CONNECTED];
        if (was != is) { g.pending[i] |= is ? UPD_CONNECT : UPD_DISCONNECT; changed = 1; }
    }
    if (memcmp(g.info, b, NI_SIZE)) changed = 1;
    memcpy(g.info, b, NI_SIZE);
    memset(g.peer, 0, sizeof g.peer);
    g.peer[0] = *from; g.seen[0] = mono_ms();
    for (int k = 0; k < b[NI_SIZE]; k++) {
        const uint8_t *e = b + NI_SIZE + 1 + k * PEER_SIZE;
        if (e[0] && e[0] < NODES) { g.peer[e[0]].sin_family = AF_INET; memcpy(&g.peer[e[0]].sin_port, e + 2, 2); memcpy(&g.peer[e[0]].sin_addr, e + 4, 4); }
    }
    if (!node_at(g.node)[ND_CONNECTED]) { station_lost_locked(WHY_SYSTEM); return; }
    if (changed) signal_locked();
}

// ---------- The link thread ----------
static void on_message(const struct sockaddr_in *from, const uint8_t *b, size_t n) {
    if (n < HDR || memcmp(b, "ANXL", 4) || b[4] != 1 || rd16(b + 6) != n - HDR) return;
    int type = b[5]; const uint8_t *p = b + HDR, *session = b + 8; size_t len = n - HDR;
    if (type == M_DATA) {   // the socket layer takes its own lock: called without this file's
        if (len < 12) return;
        dm_host_mutex_lock(&g_m);
        int ok = in_network() && !memcmp(session, session_locked(), 16) && node_of_locked(from) >= 0;
        uint32_t self = self_locked(), src = be32(p), dst = be32(p + 4);
        if (ok) g.seen[node_of_locked(from)] = mono_ms();
        pthread_mutex_unlock(&g_m);
        if (ok && (src & 0xffffff00u) == (self & 0xffffff00u) && (dst == self || dst == 0xffffffffu || dst == (self | 0xff)))
            dm_sk_ldn_deliver(src, (uint16_t)(p[8] << 8 | p[9]), dst, (uint16_t)(p[10] << 8 | p[11]), p + 12, len - 12);
        return;
    }
    dm_host_mutex_lock(&g_m);
    int mine = in_network() && !memcmp(session, session_locked(), 16);
    if (type == M_SCAN && g.state == ST_AP_CREATED) {
        uint8_t r[HDR + NI_SIZE]; memcpy(r + HDR, g.info, NI_SIZE);
        link_send(from, r, msg_head(r, M_SCAN_INFO, session_locked(), NI_SIZE));
    } else if (type == M_SCAN_INFO && g.scanning && len == NI_SIZE) {
        int i = 0; while (i < g.nfound && memcmp(g.found[i].info + NI_SESSION, p + NI_SESSION, 16)) i++;
        if (i < SCAN_MAX) { memcpy(g.found[i].info, p, NI_SIZE); g.found[i].from = *from; if (i == g.nfound) g.nfound++; pthread_cond_broadcast(&g_c); }
    } else if (type == M_JOIN && g.state == ST_AP_CREATED && !memcmp(session, session_locked(), 16) && len == JOIN_SIZE) {
        ap_join_locked(from, p);
    } else if ((type == M_JOIN_OK || type == M_JOIN_NO) && g.join_wait && g.state == ST_STATION) {
        if (type == M_JOIN_NO && len == 2) g.join_result = LDN_RES(rd16(p));
        else if (type == M_JOIN_OK && len >= 2 + NI_SIZE && len >= 2 + NI_SIZE + (size_t)p[1 + NI_SIZE] * PEER_SIZE && p[0] && p[0] < NODES) {
            g.node = p[0]; g.state = ST_STATION_CONNECTED; g.reason = WHY_NONE; memset(g.pending, 0, sizeof g.pending);
            station_info_locked(from, p + 1, len - 1, 1);
            g.join_result = RES_OK;
            LOG("ldn: joined the network as node %d", g.node);
        }
        if (g.join_result != (Result)-1) { g.join_wait = 0; pthread_cond_broadcast(&g_c); }
    } else if (mine && g.state == ST_STATION_CONNECTED && node_of_locked(from) == 0) {
        if (type == M_INFO) station_info_locked(from, p, len, 0);
        else if (type == M_BYE && len == 1) station_lost_locked(p[0]);
    } else if (mine && g.state == ST_AP_CREATED) {
        int i = node_of_locked(from);
        if (i > 0 && type == M_PING) g.seen[i] = mono_ms();
        else if (i > 0 && type == M_LEAVE) { LOG("ldn: node %d left", i); drop_node_locked(i, -1); }
    }
    pthread_mutex_unlock(&g_m);
}
static void tick_locked(void) {
    int64_t now = mono_ms();
    if (now - g.tick < 1000) return;
    g.tick = now;
    if (g.state == ST_AP_CREATED) {
        for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED] && now - g.seen[i] > 5000) { LOG("ldn: node %d is gone (unheard for 5 s)", i); drop_node_locked(i, -1); }
        info_all_locked();
    } else if (g.state == ST_STATION_CONNECTED) {
        if (now - g.seen[0] > 5000) station_lost_locked(WHY_SIGNAL_LOST);
        else send_simple_locked(0, M_PING, NULL, 0);
    }
}

#if LDN_DNSSD
// Every DNS-SD call happens on the link thread; the guest only asks for a registration or a browse (want_register, want_browse)
enum { REFS = 12 };
static DNSServiceRef g_reg, g_browse, g_refs[REFS];
static int g_done[REFS];   // a lookup that answered: deallocated once DNSServiceProcessResult returns
static void add_endpoint_locked(const struct sockaddr_in *a) {
    for (int i = 0; i < g.nep; i++) if (g.ep[i].sin_addr.s_addr == a->sin_addr.s_addr && g.ep[i].sin_port == a->sin_port) return;
    if (g.nep < EP_MAX) g.ep[g.nep++] = *a;
    else { memmove(g.ep + g.nstatic, g.ep + g.nstatic + 1, (size_t)(EP_MAX - g.nstatic - 1) * sizeof *g.ep); g.ep[EP_MAX - 1] = *a; }
}
static int ref_slot(void) { for (int i = 0; i < REFS; i++) if (!g_refs[i]) { g_done[i] = 0; return i; } return -1; }
static void addr_cb(DNSServiceRef r, DNSServiceFlags f, uint32_t ifi, DNSServiceErrorType e, const char *host, const struct sockaddr *a, uint32_t ttl, void *ctx) {
    (void)r; (void)f; (void)ifi; (void)host; (void)ttl;
    uintptr_t c = (uintptr_t)ctx; g_done[c >> 16] = 1;   // ctx: the port (network order) and the slot
    if (e || !a || a->sa_family != AF_INET) return;
    struct sockaddr_in s; memcpy(&s, a, sizeof s); s.sin_port = (in_port_t)(c & 0xffff);
    dm_host_mutex_lock(&g_m); add_endpoint_locked(&s); pthread_mutex_unlock(&g_m);
}
static void resolve_cb(DNSServiceRef r, DNSServiceFlags f, uint32_t ifi, DNSServiceErrorType e, const char *full, const char *host, uint16_t port, uint16_t tl, const unsigned char *t, void *ctx) {
    (void)r; (void)f; (void)full; (void)tl; (void)t;
    g_done[(uintptr_t)ctx] = 1;
    int k = ref_slot();
    if (!e && k >= 0 && DNSServiceGetAddrInfo(&g_refs[k], 0, ifi, kDNSServiceProtocol_IPv4, host, addr_cb, (void *)((uintptr_t)k << 16 | port))) g_refs[k] = NULL;
}
static void browse_cb(DNSServiceRef r, DNSServiceFlags f, uint32_t ifi, DNSServiceErrorType e, const char *name, const char *type, const char *domain, void *ctx) {
    (void)r; (void)ctx;
    int k = ref_slot();
    if (!e && (f & kDNSServiceFlagsAdd) && k >= 0 && DNSServiceResolve(&g_refs[k], 0, ifi, name, type, domain, resolve_cb, (void *)(uintptr_t)k)) g_refs[k] = NULL;
}
static void reg_cb(DNSServiceRef r, DNSServiceFlags f, DNSServiceErrorType e, const char *name, const char *type, const char *domain, void *ctx) {
    (void)r; (void)f; (void)name; (void)type; (void)domain; (void)ctx;
    if (e) LOG("[RED] ldn: the network could not be announced on the local network (DNS-SD error %d): stations find it only through DM_LDN_PEERS", (int)e);
}
static void dnssd_apply(int reg, int browse, uint16_t port, uint64_t lcid, unsigned scene, const uint8_t *session) {
    if (reg && !g_reg) {
        char name[48], lc[24], sc[8]; snprintf(name, sizeof name, "AetherNX %02x%02x%02x%02x", session[0], session[1], session[2], session[3]);
        TXTRecordRef txt; TXTRecordCreate(&txt, 0, NULL);
        snprintf(lc, sizeof lc, "%016llx", (unsigned long long)lcid); snprintf(sc, sizeof sc, "%04x", scene);
        TXTRecordSetValue(&txt, "lc", (uint8_t)strlen(lc), lc); TXTRecordSetValue(&txt, "sc", (uint8_t)strlen(sc), sc);
        if (DNSServiceRegister(&g_reg, 0, 0, name, "_aethernx-ldn._udp", NULL, NULL, htons(port), TXTRecordGetLength(&txt), TXTRecordGetBytesPtr(&txt), reg_cb, NULL)) {
            g_reg = NULL; LOG("[RED] ldn: DNS-SD is unavailable: stations find this network only through DM_LDN_PEERS");
        }
        TXTRecordDeallocate(&txt);
    } else if (!reg && g_reg) { DNSServiceRefDeallocate(g_reg); g_reg = NULL; }
    if (browse && !g_browse) { if (DNSServiceBrowse(&g_browse, 0, 0, "_aethernx-ldn._udp", NULL, browse_cb, NULL)) g_browse = NULL; }
    else if (!browse && g_browse) {
        DNSServiceRefDeallocate(g_browse); g_browse = NULL;
        for (int i = 0; i < REFS; i++) if (g_refs[i]) { DNSServiceRefDeallocate(g_refs[i]); g_refs[i] = NULL; }
    }
}
#endif

static void *link_main(void *arg) {
    (void)arg;
    pthread_setname_np("dm ldn link");
    uint8_t *buf = malloc(MSG_MAX + 1);
    struct sockaddr_in me = {0}; socklen_t ml = sizeof me; uint16_t port = getsockname(g.fd, (struct sockaddr *)&me, &ml) ? 0 : ntohs(me.sin_port);
    LOG("ldn: link on UDP port %u", port);
    for (;;) {
        struct pollfd p[2 + 2 + 12]; int np = 0;
        dm_host_mutex_lock(&g_m);
        int stop = g.stop, reg = g.dnssd && g.want_register, browse = g.dnssd && g.want_browse;
        uint64_t lcid = rd64(g.info + NI_LCID); unsigned scene = rd16(g.info + NI_SCENE); uint8_t session[16]; memcpy(session, g.info + NI_SESSION, 16);
        pthread_mutex_unlock(&g_m);
#if LDN_DNSSD
        dnssd_apply(!stop && reg, !stop && browse, port, lcid, scene, session);
        DNSServiceRef refs[2 + REFS]; int nref = 0;
        if (g_reg) refs[nref++] = g_reg;
        if (g_browse) refs[nref++] = g_browse;
        for (int i = 0; i < REFS; i++) if (g_refs[i]) refs[nref++] = g_refs[i];
#else
        (void)reg; (void)browse; (void)lcid; (void)scene; (void)port;
#endif
        if (stop) break;
        p[np++] = (struct pollfd){g.fd, POLLIN, 0}; p[np++] = (struct pollfd){g.wake[0], POLLIN, 0};
#if LDN_DNSSD
        for (int i = 0; i < nref; i++) p[np++] = (struct pollfd){DNSServiceRefSockFD(refs[i]), POLLIN, 0};
#endif
        poll(p, (nfds_t)np, 250);
        if (p[1].revents) { char c[64]; while (read(g.wake[0], c, sizeof c) > 0) {} }
        if (p[0].revents && buf) for (;;) {
            struct sockaddr_in from = {0}; socklen_t fl = sizeof from;
            ssize_t n = recvfrom(g.fd, buf, MSG_MAX + 1, 0, (struct sockaddr *)&from, &fl);
            if (n < 0) break;
            if (fl >= sizeof from && from.sin_family == AF_INET) on_message(&from, buf, (size_t)n);
        }
#if LDN_DNSSD
        for (int i = 0; i < nref; i++) if (p[2 + i].revents && DNSServiceProcessResult(refs[i])) {
            for (int k = 0; k < REFS; k++) if (g_refs[k] == refs[i]) g_done[k] = 1;
        }
        for (int k = 0; k < REFS; k++) if (g_refs[k] && g_done[k]) { DNSServiceRefDeallocate(g_refs[k]); g_refs[k] = NULL; }
#endif
        dm_host_mutex_lock(&g_m); tick_locked(); pthread_mutex_unlock(&g_m);
    }
    free(buf);
    return NULL;
}
static Result link_open_locked(void) {
    if (g.fd >= 0) return RES_OK;
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0 || bind(fd, (struct sockaddr *)&g.link, sizeof g.link) || pipe(g.wake)) {
        LOG("[RED] ldn: the link socket could not be opened (%s:%u): %s", inet_ntoa(g.link.sin_addr), ntohs(g.link.sin_port), strerror(errno));
        if (fd >= 0) close(fd);
        return LDN_RES(E_NOT_AVAILABLE);
    }
    int opt = 1; setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &opt, sizeof opt);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK); fcntl(fd, F_SETFD, FD_CLOEXEC);
    for (int i = 0; i < 2; i++) { fcntl(g.wake[i], F_SETFL, fcntl(g.wake[i], F_GETFL) | O_NONBLOCK); fcntl(g.wake[i], F_SETFD, FD_CLOEXEC); }
    g.fd = fd; g.stop = 0;
    if (pthread_create(&g.thread, NULL, link_main, NULL)) {
        LOG("[RED] ldn: the link thread could not start"); close(fd); g.fd = -1; return LDN_RES(E_NOT_AVAILABLE);
    }
    return RES_OK;
}

// ---------- The SDK's calls ----------
#define LOCKED(expr) do { dm_host_mutex_lock(&g_m); Result r_ = (expr); pthread_mutex_unlock(&g_m); return r_; } while (0)
static uint64_t own_lcid(uint64_t id) {   // -1: the application's first LocalCommunicationId (control.nacp +0x30B0)
    if (id != UINT64_MAX) return id;
    uint8_t v[8]; return dm_control_read(0x30B0, v, sizeof v, NULL, 0) ? 0 : rd64(v);
}
static Result create_locked(const uint8_t *cfg, const uint8_t *sec, const uint8_t *param, const uint8_t *user) {
    if (g.state != ST_AP) return LDN_RES(E_STATE);
    uint16_t pn = rd16(sec + SC_PASSLEN);
    if (pn < 0x10 || pn > 0x40 || (user[0x20] != 0)) return LDN_RES(E_ARG);
    memset(g.info, 0, sizeof g.info);
    wr64(g.info + NI_LCID, own_lcid(rd64(cfg))); memcpy(g.info + NI_SCENE, cfg + 0xA, 2);
    if (param) { memcpy(g.info + NI_SESSION, param + SP_SESSION, 16); memcpy(g.info + NI_RANDOM, param + SP_RANDOM, 16); }
    else { arc4random_buf(g.info + NI_SESSION, 16); arc4random_buf(g.info + NI_RANDOM, 16); }
    memcpy(g.info + NI_BSSID, g.mac, 6);
    static const char hex[] = "0123456789abcdef";
    g.info[NI_SSID] = 0x20; for (int i = 0; i < 16; i++) { g.info[NI_SSID + 1 + 2 * i] = (uint8_t)hex[g.info[NI_SESSION + i] >> 4]; g.info[NI_SSID + 2 + 2 * i] = (uint8_t)hex[g.info[NI_SESSION + i] & 15]; }
    uint16_t ch = rd16(cfg + CF_CHANNEL); wr16(g.info + NI_CHANNEL, ch ? ch : 6);   // 0 asks for automatic: channel 6, one of the three the Switch picks from
    g.info[NI_LINK] = 3; g.info[NI_TYPE] = NETWORK_TYPE_LDN;
    uint16_t mode = rd16(sec + SC_MODE); wr16(g.info + NI_SECMODE, mode ? mode : 1);   // Any becomes Product
    g.info[NI_POLICY] = g.policy;
    uint8_t max = cfg[CF_NODEMAX]; g.info[NI_NODEMAX] = max && max <= NODES ? max : NODES; g.info[NI_NODECOUNT] = 1;
    wr16(g.info + NI_ADVSIZE, g.adv_n); memcpy(g.info + NI_ADV, g.adv, g.adv_n);
    uint8_t *n = node_at(0); uint32_t x = 1 + arc4random_uniform(254);
    wr32(n + ND_IP, 0xa9fe0000u | x << 8 | 1); memcpy(n + ND_MAC, g.mac, 6); n[ND_CONNECTED] = 1; memcpy(n + ND_NAME, user, 0x20);
    g.lcv = rd16(cfg + CF_LCV); wr16(n + ND_LCV, g.lcv);
    memcpy(g.pass, sec + SC_PASS, pn); g.pass_n = pn;
    g.node = 0; memset(g.pending, 0, sizeof g.pending); memset(g.peer, 0, sizeof g.peer); g.pending[0] = UPD_CONNECT;
    g.state = ST_AP_CREATED; g.reason = WHY_NONE; g.want_register = 1; wake_link();
    LOG("ldn: network created (169.254.%u.0/24, %u nodes at most)", x, g.info[NI_NODEMAX]);
    signal_locked();
    return RES_OK;
}
static Result destroy_locked(int why) {
    if (g.state != ST_AP_CREATED) return LDN_RES(E_STATE);
    uint8_t r = WHY_DESTROYED_USER;
    for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED]) send_simple_locked(i, M_BYE, &r, 1);
    g.state = ST_AP; g.reason = why; g.want_register = 0; memset(g.pending, 0, sizeof g.pending); wake_link();
    LOG("ldn: network destroyed");
    signal_locked();
    return RES_OK;
}
static Result disconnect_locked(int why) {
    if (g.state != ST_STATION_CONNECTED) return LDN_RES(E_STATE);
    send_simple_locked(0, M_LEAVE, NULL, 0);
    station_lost_locked(why);
    return RES_OK;
}
static int filter_match(const uint8_t *ni, const uint8_t *f) {
    uint32_t flag = rd32(f + SF_FLAG);
    if ((flag & 1) && rd64(ni + NI_LCID) != own_lcid(rd64(f + NI_LCID))) return 0;
    if ((flag & 2) && memcmp(ni + NI_SESSION, f + NI_SESSION, 16)) return 0;
    if ((flag & 4) && !(rd32(f + SF_TYPE) & ni[NI_TYPE])) return 0;
    if ((flag & 8) && memcmp(ni + NI_BSSID, f + SF_BSSID, 6)) return 0;
    if ((flag & 0x10) && (ni[NI_SSID] != f[SF_SSID] || memcmp(ni + NI_SSID + 1, f + SF_SSID + 1, ni[NI_SSID]))) return 0;
    if ((flag & 0x20) && memcmp(ni + NI_SCENE, f + NI_SCENE, 2)) return 0;
    return 1;
}
// Asks every place an access point may be and collects the answers for about 300 ms (a Switch's scan of its channels takes longer; games scan again in a loop)
static void scan_locked(void) {
    g.nfound = 0; g.scanning = 1;
    uint8_t b[HDR]; msg_head(b, M_SCAN, NULL, 0);
    for (int i = 0; i < g.nep; i++) link_send(&g.ep[i], b, HDR);
    int64_t until = mono_ms() + 300;
    for (int64_t left; (left = until - mono_ms()) > 0;) dm_guest_cond_wait_ns(&g_c, &g_m, left * 1000000);
    g.scanning = 0;
}
static Result scan(uint8_t *out, int *count, int max, const uint8_t *filter, int private) {
    if (count) *count = 0;
    if (!out || !count || max < 1 || !filter) return LDN_RES(E_ARG);
    if (max > SCAN_MAX) max = SCAN_MAX;
    uint8_t f[0x60]; memcpy(f, filter, sizeof f);
    if (!private) wr32(f + SF_FLAG, rd32(f + SF_FLAG) & ~8u);   // Scan masks out the BSSID
    dm_host_mutex_lock(&g_m);
    if (g.state != ST_AP_CREATED && g.state != ST_STATION && g.state != ST_STATION_CONNECTED) { pthread_mutex_unlock(&g_m); return LDN_RES(E_STATE); }
    scan_locked();
    int k = 0;
    for (int i = 0; i < g.nfound && k < max; i++) if (filter_match(g.found[i].info, f)) memcpy(out + (size_t)k++ * NI_SIZE, g.found[i].info, NI_SIZE);
    *count = k;
    pthread_mutex_unlock(&g_m);
    return RES_OK;
}
static Result join_locked(const uint8_t *session, const uint8_t *sec, const uint8_t *user, int version) {
    if (g.state != ST_STATION) return LDN_RES(E_STATE);
    uint16_t pn = rd16(sec + SC_PASSLEN);
    if (pn < 0x10 || pn > 0x40 || user[0x20]) return LDN_RES(E_ARG);
    int i = 0; while (i < g.nfound && memcmp(g.found[i].info + NI_SESSION, session, 16)) i++;
    if (i == g.nfound) { scan_locked(); i = 0; while (i < g.nfound && memcmp(g.found[i].info + NI_SESSION, session, 16)) i++; }
    if (i == g.nfound) return LDN_RES(E_NOT_FOUND);
    uint8_t b[HDR + JOIN_SIZE], *p = b + HDR;
    memset(p, 0, JOIN_SIZE); memcpy(p, user, 0x20); wr16(p + 0x21, (uint16_t)version); memcpy(p + 0x23, g.mac, 6);
    arc4random_buf(g.join_nonce, 16); memcpy(p + 0x29, g.join_nonce, 16);
    proof((const char *)sec + SC_PASS, pn, g.found[i].info + NI_RANDOM, g.join_nonce, p + 0x39);
    msg_head(b, M_JOIN, session, JOIN_SIZE);
    memcpy(g.info, g.found[i].info, NI_SIZE);   // its session, so the answer is recognized
    struct sockaddr_in to = g.found[i].from;
    g.join_wait = 1; g.join_result = (Result)-1;
    int64_t until = mono_ms() + 3000, next = 0;
    while (g.join_wait) {
        int64_t now = mono_ms();
        if (now >= until) break;
        if (now >= next) { link_send(&to, b, sizeof b); next = now + 500; }   // UDP: sent again until answered
        dm_guest_cond_wait_ns(&g_c, &g_m, ((next < until ? next : until) - now) * 1000000);
    }
    g.join_wait = 0;
    if (g.join_result == (Result)-1) { LOG("ldn: no answer from the access point"); return LDN_RES(E_TIMEOUT); }
    if (g.join_result) LOG("ldn: the access point refused (result 2203-%04u)", g.join_result >> 9);
    return g.join_result;
}

// Off (DM_LDN unset), each call answers as the offline host always did
#define OFF if (!dm_ldn())
HLE_FORCE("_ZN2nn3ldn10InitializeEv", "local wireless over the local network with DM_LDN=lan; else initialization fails", Result, h_ldn_Init, void) {
    OFF return RES_FAIL;
    dm_host_mutex_lock(&g_m);
    Result r = link_open_locked();
    if (!r && g.state == ST_NONE) { arc4random_buf(g.mac, 6); g.mac[0] = (uint8_t)((g.mac[0] & 0xfe) | 2); g.state = ST_INIT; g.reason = WHY_NONE; }
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn8FinalizeEv", "ends local wireless and its link", void, h_ldn_Fini, void) {
    OFF return;
    dm_host_mutex_lock(&g_m);
    if (g.state == ST_AP_CREATED) destroy_locked(WHY_DESTROYED_USER);
    if (g.state == ST_STATION_CONNECTED) disconnect_locked(WHY_USER);
    g.state = ST_NONE; g.want_register = g.want_browse = 0; g.stop = 1; wake_link();
    int fd = g.fd; pthread_t t = g.thread;
    pthread_mutex_unlock(&g_m);
    if (fd >= 0) {
        dm_host_work++; pthread_join(t, NULL); dm_host_work--;
        dm_host_mutex_lock(&g_m); close(g.fd); close(g.wake[0]); close(g.wake[1]); g.fd = g.wake[0] = g.wake[1] = -1; pthread_mutex_unlock(&g_m);
    }
}
HLE_FORCE("_ZN2nn3ldn8GetStateEv", "the local wireless state (0, none, while it is off)", int, h_ldn_State, void) { OFF return 0; LOCKED((Result)g.state); }
HLE_FORCE("_ZN2nn3ldn22AttachStateChangeEventEPNS_2os15SystemEventTypeE", "local wireless state event: fires on every change of the state or the network", void, h_ldn_Attach, void *ev) {
    OFF { hle_bind_system_event(ev, 0); return; }
    hle_bind_system_event(ev, 1);
    dm_host_mutex_lock(&g_m); g.event = ev; pthread_mutex_unlock(&g_m);
}
HLE_FORCE("_ZN2nn3ldn15OpenAccessPointEv", "local wireless: becomes an access point", Result, h_ldn_OpenAp, void) {
    OFF return RES_FAIL;
    LOCKED(g.state != ST_INIT ? LDN_RES(E_STATE) : (g.state = ST_AP, signal_locked(), RES_OK));
}
HLE_FORCE("_ZN2nn3ldn16CloseAccessPointEv", "local wireless: stops being an access point", Result, h_ldn_CloseAp, void) {
    OFF return RES_FAIL;
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (g.state == ST_AP_CREATED) destroy_locked(WHY_DESTROYED_USER);
    if (g.state == ST_AP) { g.state = ST_INIT; signal_locked(); } else r = LDN_RES(E_STATE);
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn13CreateNetworkERKNS0_13NetworkConfigERKNS0_14SecurityConfigERKNS0_10UserConfigE", "local wireless: creates a network on the local network", Result, h_ldn_Create,
          const uint8_t *cfg, const uint8_t *sec, const uint8_t *user) {
    OFF return RES_FAIL;
    if (!cfg || !sec || !user) return LDN_RES(E_ARG);
    LOCKED(create_locked(cfg, sec, NULL, user));
}
// The address entries (fixed node addresses) are not kept: nodes get the next free one
HLE_FORCE("_ZN2nn3ldn20CreateNetworkPrivateERKNS0_13NetworkConfigERKNS0_14SecurityConfigERKNS0_17SecurityParameterERKNS0_10UserConfigEiPKNS0_12AddressEntryE",
          "local wireless: creates a network with the given session and server random", Result, h_ldn_CreateP,
          const uint8_t *cfg, const uint8_t *sec, const uint8_t *param, const uint8_t *user, int n, const void *entries) {
    OFF return RES_FAIL;
    (void)entries;
    if (!cfg || !sec || !param || !user || n < 0 || n > NODES) return LDN_RES(E_ARG);
    if (n) LOG("[RED] ldn: CreateNetworkPrivate's %d address entries are not kept; nodes get the next free address", n);
    LOCKED(create_locked(cfg, sec, param, user));
}
HLE_FORCE("_ZN2nn3ldn14DestroyNetworkEv", "local wireless: ends the network", Result, h_ldn_Destroy, void) { OFF return RES_FAIL; LOCKED(destroy_locked(WHY_DESTROYED_USER)); }
HLE_FORCE("_ZN2nn3ldn6RejectENS0_11Ipv4AddressE", "local wireless: removes one station", Result, h_ldn_Reject, uint32_t a) {
    OFF return RES_FAIL;
    dm_host_mutex_lock(&g_m); Result r = LDN_RES(E_NODE);
    if (g.state != ST_AP_CREATED) r = LDN_RES(E_STATE);
    else for (int i = 1; i < NODES; i++) if (node_at(i)[ND_CONNECTED] && rd32(node_at(i) + ND_IP) == a) { LOG("ldn: node %d rejected", i); drop_node_locked(i, WHY_REJECTED); r = RES_OK; break; }
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn16SetAdvertiseDataEPKvm", "local wireless: the data every scan shows", Result, h_ldn_Adv, const void *d, uint64_t n) {
    OFF return RES_FAIL;
    if (n > ADV_MAX || (n && !d)) return LDN_RES(E_ARG);
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (g.state != ST_AP && g.state != ST_AP_CREATED) r = LDN_RES(E_STATE);
    else {
        g.adv_n = (uint16_t)n; if (n) memcpy(g.adv, d, n);
        if (g.state == ST_AP_CREATED) { wr16(g.info + NI_ADVSIZE, g.adv_n); memset(g.info + NI_ADV, 0, ADV_MAX); memcpy(g.info + NI_ADV, g.adv, n); info_all_locked(); }
    }
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn22SetStationAcceptPolicyENS0_12AcceptPolicyE", "local wireless: which stations may join", Result, h_ldn_Policy, int p) {
    OFF return RES_FAIL;
    if (p < 0 || p > 3) return LDN_RES(E_ARG);
    LOCKED(g.state != ST_AP && g.state != ST_AP_CREATED ? LDN_RES(E_STATE) : (g.policy = (uint8_t)p, g.info[NI_POLICY] = g.state == ST_AP_CREATED ? (uint8_t)p : g.info[NI_POLICY], RES_OK));
}
HLE_FORCE("_ZN2nn3ldn20AddAcceptFilterEntryENS0_10MacAddressE", "local wireless: a station address for the accept policy", Result, h_ldn_Filter, uint64_t mac) {
    OFF return RES_FAIL;
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (g.state != ST_AP && g.state != ST_AP_CREATED) r = LDN_RES(E_STATE);
    else if (g.nfilter >= 8) r = LDN_RES(E_ARG);
    else for (int i = 0; i < 6; i++) g.filter[g.nfilter][i] = (uint8_t)(mac >> 8 * i);
    if (!r) g.nfilter++;
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn17ClearAcceptFilterEv", "local wireless: empties the accept policy's list", Result, h_ldn_FilterClr, void) {
    OFF return RES_FAIL;
    LOCKED(g.state != ST_AP && g.state != ST_AP_CREATED ? LDN_RES(E_STATE) : (g.nfilter = 0, RES_OK));
}
HLE_FORCE("_ZN2nn3ldn11OpenStationEv", "local wireless: becomes a station, which looks for networks on the local network", Result, h_ldn_OpenSta, void) {
    OFF return RES_FAIL;
    LOCKED(g.state != ST_INIT ? LDN_RES(E_STATE) : (g.state = ST_STATION, g.want_browse = 1, wake_link(), signal_locked(), RES_OK));
}
HLE_FORCE("_ZN2nn3ldn12CloseStationEv", "local wireless: stops being a station", Result, h_ldn_CloseSta, void) {
    OFF return RES_FAIL;
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (g.state == ST_STATION_CONNECTED) disconnect_locked(WHY_USER);
    if (g.state == ST_STATION) { g.state = ST_INIT; g.want_browse = 0; wake_link(); signal_locked(); } else r = LDN_RES(E_STATE);
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn4ScanEPNS0_11NetworkInfoEPiiRKNS0_10ScanFilterEi", "local wireless scan: the networks on the local network", Result, h_ldn_Scan,
          uint8_t *out, int *n, int max, const uint8_t *f, int ch) {
    OFF { (void)out; (void)max; (void)f; (void)ch; if (n) *n = 0; return RES_FAIL; }
    (void)ch;   // one local network: every channel is the same
    return scan(out, n, max, f, 0);
}
HLE_FORCE("_ZN2nn3ldn11ScanPrivateEPNS0_11NetworkInfoEPiiRKNS0_10ScanFilterEi", "local wireless scan, the BSSID filter included", Result, h_ldn_ScanP,
          uint8_t *out, int *n, int max, const uint8_t *f, int ch) {
    OFF { (void)out; (void)max; (void)f; (void)ch; if (n) *n = 0; return RES_FAIL; }
    (void)ch;
    return scan(out, n, max, f, 1);
}
HLE_FORCE("_ZN2nn3ldn7ConnectERKNS0_11NetworkInfoERKNS0_14SecurityConfigERKNS0_10UserConfigEiNS0_13ConnectOptionE", "local wireless: joins a network a scan found", Result,
          h_ldn_Connect, const uint8_t *info, const uint8_t *sec, const uint8_t *user, int v, int o) {
    OFF { (void)info; (void)sec; (void)user; (void)v; (void)o; return RES_FAIL; }
    (void)o;
    if (!info || !sec || !user) return LDN_RES(E_ARG);
    LOCKED(join_locked(info + NI_SESSION, sec, user, v));
}
HLE_FORCE("_ZN2nn3ldn14ConnectPrivateERKNS0_13NetworkConfigERKNS0_14SecurityConfigERKNS0_17SecurityParameterERKNS0_10UserConfigEiNS0_13ConnectOptionE",
          "local wireless: joins the network with this session", Result, h_ldn_ConnectP, const uint8_t *cfg, const uint8_t *sec, const uint8_t *param, const uint8_t *user, int v, int o) {
    OFF { (void)cfg; (void)sec; (void)param; (void)user; (void)v; (void)o; return RES_FAIL; }
    (void)cfg; (void)o;
    if (!sec || !param || !user) return LDN_RES(E_ARG);
    LOCKED(join_locked(param + SP_SESSION, sec, user, v));
}
HLE_FORCE("_ZN2nn3ldn10DisconnectEv", "local wireless: leaves the network", Result, h_ldn_Disc, void) { OFF return RES_FAIL; LOCKED(disconnect_locked(WHY_USER)); }
HLE_FORCE("_ZN2nn3ldn14GetNetworkInfoEPNS0_11NetworkInfoE", "local wireless: the network this console is in", Result, h_ldn_NetInfo, uint8_t *o) {
    OFF { (void)o; return RES_FAIL; }
    if (!o) return LDN_RES(E_ARG);
    LOCKED(!in_network() ? LDN_RES(E_STATE) : (memcpy(o, g.info, NI_SIZE), RES_OK));
}
HLE_FORCE("_ZN2nn3ldn14GetNetworkInfoEPNS0_11NetworkInfoEPNS0_16NodeLatestUpdateEi", "local wireless: the network and each node's change since the last call", Result, h_ldn_NetInfoH,
          uint8_t *o, uint8_t *upd, int n) {
    OFF { (void)o; (void)upd; (void)n; return RES_FAIL; }
    if (!o || !upd || n < 1) return LDN_RES(E_ARG);
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (!in_network()) r = LDN_RES(E_STATE);
    else {
        memcpy(o, g.info, NI_SIZE);
        for (int i = 0; i < n && i < NODES; i++) { memset(upd + 8 * i, 0, 8); upd[8 * i] = g.pending[i] == (UPD_CONNECT | UPD_DISCONNECT) ? 3 : g.pending[i]; }
        memset(g.pending, 0, sizeof g.pending);
    }
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn14GetIpv4AddressEPNS0_11Ipv4AddressEPNS0_10SubnetMaskE", "local wireless: this console's address on the network", Result, h_ldn_Ip, uint32_t *a, uint32_t *m) {
    OFF { if (a) *a = 0; if (m) *m = 0; return RES_FAIL; }
    dm_host_mutex_lock(&g_m); uint32_t self = self_locked(); pthread_mutex_unlock(&g_m);
    if (a) *a = self;
    if (m) *m = self ? 0xffffff00u : 0;
    return self ? RES_OK : LDN_RES(E_STATE);
}
HLE_FORCE("_ZN2nn3ldn20GetSecurityParameterEPNS0_17SecurityParameterE", "local wireless: the network's server random and session", Result, h_ldn_SecPrm, uint8_t *o) {
    OFF { (void)o; return RES_FAIL; }
    if (!o) return LDN_RES(E_ARG);
    LOCKED(!in_network() ? LDN_RES(E_STATE) : (memcpy(o + SP_RANDOM, g.info + NI_RANDOM, 16), memcpy(o + SP_SESSION, g.info + NI_SESSION, 16), RES_OK));
}
HLE_FORCE("_ZN2nn3ldn16GetNetworkConfigEPNS0_13NetworkConfigE", "local wireless: the network's configuration", Result, h_ldn_NetCfg, uint8_t *o) {
    OFF { (void)o; return RES_FAIL; }
    if (!o) return LDN_RES(E_ARG);
    dm_host_mutex_lock(&g_m); Result r = RES_OK;
    if (!in_network()) r = LDN_RES(E_STATE);
    else {
        memset(o, 0, CF_SIZE); memcpy(o, g.info, 0x10); memcpy(o + CF_CHANNEL, g.info + NI_CHANNEL, 2); o[CF_NODEMAX] = g.info[NI_NODEMAX];
        memcpy(o + CF_LCV, node_at(0) + ND_LCV, 2);
    }
    pthread_mutex_unlock(&g_m); return r;
}
HLE_FORCE("_ZN2nn3ldn19GetDisconnectReasonEv", "local wireless: why this console last left a network (0 while it is off)", int, h_ldn_DiscReason, void) { OFF return 0; LOCKED((Result)g.reason); }

// ---------- The network's datagrams (hle_net.c) ----------
int dm_ldn_send(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport, const void *data, size_t n) {
    if (n > DATA_MAX) return -40;   // EMSGSIZE
    uint8_t *b = malloc(HDR + 12 + n);
    if (!b) return -55;   // ENOBUFS
    wbe32(b + HDR, src); wbe32(b + HDR + 4, dst); b[HDR + 8] = (uint8_t)(sport >> 8); b[HDR + 9] = (uint8_t)sport; b[HDR + 10] = (uint8_t)(dport >> 8); b[HDR + 11] = (uint8_t)dport;
    if (n) memcpy(b + HDR + 12, data, n);
    dm_host_mutex_lock(&g_m);
    int r = -51;   // ENETUNREACH
    uint32_t self = self_locked();
    if (self) {
        msg_head(b, M_DATA, session_locked(), 12 + n);
        int all = dst == 0xffffffffu || dst == (self | 0xff);
        for (int i = 0; i < NODES; i++) if (i != g.node && node_at(i)[ND_CONNECTED] && g.peer[i].sin_port && (all || rd32(node_at(i) + ND_IP) == dst)) { link_send(&g.peer[i], b, HDR + 12 + n); r = 0; }
        if (all) r = 0;
    }
    pthread_mutex_unlock(&g_m);
    free(b);
    return r;
}
