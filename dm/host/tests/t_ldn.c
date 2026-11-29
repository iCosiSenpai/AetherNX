// Local wireless over the local network (hle_ldn.c, with the socket layer of hle_net.c): an access point in a child process and a station in this one, both links on loopback
// (DM_LDN_LINK) and DNS-SD off (DM_LDN_PEERS set), so nothing leaves the machine. Checks the scan and its filter, the refusals (passphrase, version), the join, the game's UDP between the two consoles' network
// addresses (unicast to one of two sockets sharing a port with SO_REUSEPORT, broadcast to both, a broadcast without SO_BROADCAST, a node that is not there), leaving, and that with DM_LDN unset
// every call answers as the offline host did.
#include "../hle_ldn.c"
#include "../hle_net.h"
__thread _Atomic int dm_host_work;
#include <stdio.h>
#include <sys/wait.h>

void dm_guest_sleep_ns(int64_t ns) { struct timespec ts = {ns / 1000000000, ns % 1000000000}; nanosleep(&ts, NULL); }
void dm_guest_cond_wait_ns(pthread_cond_t *c, pthread_mutex_t *m, int64_t ns) { struct timespec ts = {ns / 1000000000, ns % 1000000000}; pthread_cond_timedwait_relative_np(c, m, &ts); }
uint64_t guest_ns(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return (uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec; }
int dm_detclock_enabled(void) { return 0; }
static _Atomic int g_bound, g_signals;
void hle_bind_system_event(void *e, int autoclear) { (void)e; (void)autoclear; g_bound++; }
int hle_signal_bound_system_event(void *e) { (void)e; g_signals++; return 1; }

static int checks, failed;
#define CHECK(c, msg) do { checks++; if (!(c)) { failed++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, msg); } } while (0)

static const uint64_t k_lcid = 0x0100abcd00010000ull;
static void config(uint8_t cfg[CF_SIZE], uint16_t lcv) {
    memset(cfg, 0, CF_SIZE); wr64(cfg, k_lcid); wr16(cfg + 0xA, 7); cfg[CF_NODEMAX] = 4; wr16(cfg + CF_LCV, lcv);
}
static void security(uint8_t sec[0x44], const char *pass) {
    memset(sec, 0, 0x44); wr16(sec + SC_MODE, 1); wr16(sec + SC_PASSLEN, (uint16_t)strlen(pass)); memcpy(sec + SC_PASS, pass, strlen(pass) + 1);   // with its 0: the field is 0x40 bytes and the record was cleared
}
static void user(uint8_t u[0x30], const char *name) { memset(u, 0, 0x30); snprintf((char *)u, 0x21, "%s", name); }
static void sockaddr_v4(uint8_t a[16], uint32_t ip, uint16_t port) {
    uint8_t b[16] = {16, 2, (uint8_t)(port >> 8), (uint8_t)port, (uint8_t)(ip >> 24), (uint8_t)(ip >> 16), (uint8_t)(ip >> 8), (uint8_t)ip}; memcpy(a, b, 16);
}
static uint32_t sockaddr_ip(const uint8_t a[16]) { return be32(a + 4); }
static int udp(uint16_t port, int broadcast, int reuseport) {
    int s = dm_sk_socket(2, 2, 0), on = 1; uint8_t a[16]; sockaddr_v4(a, 0, port);
    if (s >= 0 && reuseport) dm_sk_setopt(s, 0xffff, 0x200, &on, sizeof on);
    if (s < 0 || dm_sk_bind(s, a, 16)) return -1;
    int64_t tv[2] = {5, 0}; dm_sk_setopt(s, 0xffff, 0x1006, tv, sizeof tv);
    if (broadcast) dm_sk_setopt(s, 0xffff, 0x20, &on, sizeof on);
    return s;
}

// The access point: two sockets share port 5000 (SO_REUSEPORT); each answers every datagram it gets with "re:" and its text, until the station has left
static int access_point(uint16_t link) {
    char at[32]; snprintf(at, sizeof at, "127.0.0.1:%u", link);
    setenv("DM_LDN", "lan", 1); setenv("DM_LDN_LINK", at, 1); setenv("DM_LDN_PEERS", "", 1);
    CHECK(h_ldn_Init() == RES_OK && h_ldn_State() == ST_INIT, "access point: initialized");
    uint8_t ev[0x40]; h_ldn_Attach(ev);
    CHECK(h_ldn_Create(NULL, NULL, NULL) != RES_OK, "a network needs a configuration");
    CHECK(h_ldn_OpenAp() == RES_OK && h_ldn_State() == ST_AP, "access point opened");
    CHECK(h_ldn_Adv("hello", 5) == RES_OK && h_ldn_Adv("x", ADV_MAX + 1) == LDN_RES(E_ARG), "advertise data up to 0x180 bytes");
    uint8_t cfg[CF_SIZE], sec[0x44], u[0x30]; config(cfg, 1); security(sec, "0123456789abcdef"); user(u, "Mac");
    CHECK(h_ldn_Create(cfg, sec, u) == RES_OK && h_ldn_State() == ST_AP_CREATED, "network created");
    uint32_t ip = 0, mask = 0;
    CHECK(h_ldn_Ip(&ip, &mask) == RES_OK && (ip >> 16) == 0xa9fe && (ip & 0xff) == 1 && mask == 0xffffff00u, "the access point is 169.254.X.1/24");
    int sk[2] = {udp(5000, 0, 1), udp(5000, 0, 1)}; CHECK(sk[0] >= 0 && sk[1] >= 0, "access point: two UDP sockets on port 5000");
    int64_t tv[2] = {0, 50000}; dm_sk_setopt(sk[0], 0xffff, 0x1006, tv, sizeof tv); dm_sk_setopt(sk[1], 0xffff, 0x1006, tv, sizeof tv);
    int pings = 0, bcasts[2] = {0}, answered = 0;
    for (int64_t until = mono_ms() + 15000; mono_ms() < until;) {
        for (int j = 0; j < 2; j++) {
            uint8_t from[16]; unsigned fl = 16; char b[64];
            long n = dm_sk_recvfrom(sk[j], b, sizeof b - 1, 0, from, &fl);
            if (n <= 0) continue;
            char r[80]; int k = snprintf(r, sizeof r, "re:%.*s", (int)n, b);
            CHECK((sockaddr_ip(from) & 0xffffff00u) == (ip & 0xffffff00u) && sockaddr_ip(from) != ip, "a datagram from the station's network address");
            CHECK(dm_sk_sendto(sk[j], r, (unsigned long)k, 0, from, 16) == k, "access point: answer sent");
            if (n == 4 && !memcmp(b, "ping", 4)) pings++;
            if (n == 5 && !memcmp(b, "bcast", 5)) bcasts[j]++;
            answered++;
        }
        uint8_t info[NI_SIZE], upd[8 * NODES];
        if (answered && h_ldn_NetInfoH(info, upd, NODES) == RES_OK && info[NI_NODECOUNT] == 1) break;
    }
    CHECK(pings == 1, "access point: the unicast datagram reached one of the two sockets");
    CHECK(bcasts[0] == 1 && bcasts[1] == 1 && answered == 3, "access point: the broadcast reached both sockets on its port");
    uint8_t info[NI_SIZE]; CHECK(h_ldn_NetInfo(info) == RES_OK && info[NI_NODECOUNT] == 1, "the station left the network");
    CHECK(h_ldn_Destroy() == RES_OK && h_ldn_State() == ST_AP && h_ldn_CloseAp() == RES_OK && h_ldn_State() == ST_INIT, "network destroyed, access point closed");
    dm_sk_close(sk[0]); dm_sk_close(sk[1]); h_ldn_Fini();
    CHECK(h_ldn_State() == ST_NONE && g_bound == 1 && g_signals > 0, "finalized; the state change event fired");
    return failed;
}

static void station(uint16_t link) {
    char peers[32]; snprintf(peers, sizeof peers, "127.0.0.1:%u", link);
    setenv("DM_LDN", "lan", 1); setenv("DM_LDN_PEERS", peers, 1); setenv("DM_LDN_LINK", "127.0.0.1:0", 1);
    CHECK(h_ldn_Init() == RES_OK, "station: initialized");
    uint8_t found[4 * NI_SIZE]; int n = 0; uint8_t filter[0x60] = {0};
    CHECK(h_ldn_Scan(found, &n, 4, filter, 0) == LDN_RES(E_STATE), "a scan needs a station");
    CHECK(h_ldn_OpenSta() == RES_OK && h_ldn_State() == ST_STATION, "station opened");
    wr64(filter + NI_LCID, k_lcid); wr16(filter + NI_SCENE, 7); wr32(filter + SF_FLAG, 0x21);
    for (int i = 0; i < 40 && !n; i++) h_ldn_Scan(found, &n, 4, filter, 0);
    CHECK(n == 1, "the scan finds the access point's network");
    const uint8_t *ni = found;
    CHECK(rd64(ni + NI_LCID) == k_lcid && rd16(ni + NI_ADVSIZE) == 5 && !memcmp(ni + NI_ADV, "hello", 5) && ni[NI_NODECOUNT] == 1 && ni[NI_NODEMAX] == 4 &&
          ni[NI_SSID] == 0x20 && ni[NI_TYPE] == NETWORK_TYPE_LDN && !strcmp((const char *)ni + NI_NODES + ND_NAME, "Mac"), "the network as the access point made it");
    uint8_t other[0x60]; memcpy(other, filter, sizeof other); wr16(other + NI_SCENE, 8); int m = 9;
    CHECK(h_ldn_Scan(found + NI_SIZE, &m, 3, other, 0) == RES_OK && m == 0, "another scene id finds nothing");
    uint8_t sec[0x44], u[0x30]; user(u, "iPhone");
    security(sec, "0123456789abcdeX");
    CHECK(h_ldn_Connect(ni, sec, u, 1, 0) == LDN_RES(E_CONNECT) && h_ldn_State() == ST_STATION, "a wrong passphrase is refused");
    security(sec, "0123456789abcdef");
    CHECK(h_ldn_Connect(ni, sec, u, 2, 0) == LDN_RES(E_TOO_HIGH), "a newer LocalCommunicationVersion is refused");
    CHECK(h_ldn_Connect(ni, sec, u, 1, 0) == RES_OK && h_ldn_State() == ST_STATION_CONNECTED, "joined");
    uint32_t ip = 0, mask = 0, ap = rd32(ni + NI_NODES + ND_IP);
    CHECK(h_ldn_Ip(&ip, &mask) == RES_OK && ip == (ap & 0xffffff00u) + 2, "the station is node 1 at .2");
    uint8_t info[NI_SIZE], upd[8 * NODES];
    CHECK(h_ldn_NetInfoH(info, upd, NODES) == RES_OK && info[NI_NODECOUNT] == 2 && upd[0] == UPD_CONNECT && upd[8] == UPD_CONNECT && upd[16] == 0, "two nodes, both new to this station");
    CHECK(h_ldn_NetInfoH(info, upd, NODES) == RES_OK && upd[0] == 0 && upd[8] == 0, "the changes are reported once");

    int s = udp(0, 0, 0); CHECK(s >= 0, "station: UDP socket");
    uint8_t to[16], from[16]; unsigned fl = 16; char b[64];
    sockaddr_v4(to, ap, 5000);
    CHECK(dm_sk_sendto(s, "ping", 4, 0, to, 16) == 4, "unicast to the access point's address");
    long k = dm_sk_recvfrom(s, b, sizeof b, 0, from, &fl);
    CHECK(k == 7 && !memcmp(b, "re:ping", 7) && sockaddr_ip(from) == ap && (from[2] << 8 | from[3]) == 5000, "the answer comes from the access point's address and port");
    sockaddr_v4(to, (ap & 0xffffff00u) | 0xff, 5000);
    CHECK(dm_sk_sendto(s, "bcast", 5, 0, to, 16) == -1 && dm_sk_errno() == 13, "a broadcast needs SO_BROADCAST (EACCES)");
    int on = 1; dm_sk_setopt(s, 0xffff, 0x20, &on, sizeof on);
    CHECK(dm_sk_sendto(s, "bcast", 5, 0, to, 16) == 5, "broadcast sent");
    for (int j = 0; j < 2; j++) {
        fl = 16; k = dm_sk_recvfrom(s, b, sizeof b, 0, from, &fl);
        CHECK(k == 8 && !memcmp(b, "re:bcast", 8) && sockaddr_ip(from) == ap && (from[2] << 8 | from[3]) == 5000, "both of the access point's sockets on the port got the broadcast");
    }
    sockaddr_v4(to, (ap & 0xffffff00u) | 9, 5000);
    CHECK(dm_sk_sendto(s, "x", 1, 0, to, 16) == -1 && dm_sk_errno() == 51, "no node at .9 (ENETUNREACH)");
    sockaddr_v4(to, 0x0a000001, 5000);
    CHECK(dm_sk_sendto(s, "x", 1, 0, to, 16) == -1 && dm_sk_errno() == 50, "an address outside the network stays unreachable (ENETDOWN)");
    dm_sk_close(s);

    CHECK(h_ldn_Disc() == RES_OK && h_ldn_State() == ST_STATION && h_ldn_DiscReason() == WHY_USER, "left the network");
    CHECK(h_ldn_Ip(&ip, &mask) == LDN_RES(E_STATE) && ip == 0 && !dm_ldn_route(ap), "no address once out of the network");
    CHECK(h_ldn_CloseSta() == RES_OK && h_ldn_State() == ST_INIT, "station closed");
    h_ldn_Fini();
}

static int offline(void) {
    unsetenv("DM_LDN");
    uint8_t out[NI_SIZE], f[0x60] = {0}; int n = 5; uint32_t a = 1, m = 1;
    CHECK(h_ldn_Init() == RES_FAIL && h_ldn_State() == 0 && h_ldn_OpenSta() == RES_FAIL, "off: initialization fails, the state stays none");
    CHECK(h_ldn_Scan(out, &n, 1, f, 0) == RES_FAIL && n == 0 && h_ldn_Ip(&a, &m) == RES_FAIL && a == 0 && m == 0, "off: a scan finds nothing, no address");
    CHECK(!dm_ldn_self() && !dm_ldn_route(0xa9fe0101u), "off: the socket layer has no network");
    return failed;
}

int main(void) {
    pid_t off = fork();
    if (!off) _exit(offline());
    int probe = socket(AF_INET, SOCK_DGRAM, 0); struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)}; socklen_t al = sizeof a;
    if (probe < 0 || bind(probe, (struct sockaddr *)&a, sizeof a) || getsockname(probe, (struct sockaddr *)&a, &al)) { fprintf(stderr, "FAIL: no loopback port for the link\n"); return 1; }
    close(probe);
    uint16_t link = ntohs(a.sin_port);
    pid_t ap = fork();
    if (!ap) _exit(access_point(link));
    station(link);
    int st = 0;
    CHECK(waitpid(ap, &st, 0) == ap && WIFEXITED(st) && WEXITSTATUS(st) == 0, "the access point's checks passed");
    CHECK(waitpid(off, &st, 0) == off && WIFEXITED(st) && WEXITSTATUS(st) == 0, "the offline checks passed");
    printf("t_ldn: %d checks in this process, %d failed\n", checks, failed);
    return failed != 0;
}
