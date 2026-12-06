// Online play (docs/online.md): the run's settings, Nextendo's name rules, the BAAS id token (hle_online.c), and the BSD service on the host's own sockets (hle_net.c with
// hle_net_host.c). Every socket is on loopback and the redirected names resolve to test servers on this machine (DM_NEXTENDO_SERVER=localhost, DM_NEXTENDO_NAT=127.0.0.1),
// so nothing leaves it. TLS (hle_tls.c) is checked only for its refusals: a handshake needs a server. The built-in certificates online are Nextendo's roots.
#include "../hle_net.c"
__thread _Atomic int dm_host_work;
#include <arpa/inet.h>
#include <assert.h>
#include <stdio.h>
#include <time.h>

void dm_guest_sleep_ns(int64_t ns) { struct timespec ts = {ns / 1000000000, ns % 1000000000}; nanosleep(&ts, NULL); }
void dm_guest_cond_wait_ns(pthread_cond_t *c, pthread_mutex_t *m, int64_t ns) { struct timespec ts = {ns / 1000000000, ns % 1000000000}; pthread_cond_timedwait_relative_np(c, m, &ts); }
uint64_t guest_ns(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return (uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec; }
int dm_detclock_enabled(void) { return 0; }

static int checks, failed;
#define CHECK(c, msg) do { checks++; if (!(c)) { failed++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, msg); } } while (0)

static const char *const k_env[] = {
    "DM_ONLINE=nextendo", "DM_NEXTENDO_TOKEN=nx2.test-token.signature", "DM_NEXTENDO_PID=1798126483", "DM_NEXTENDO_NAME=Senpai\xc3\xa9",
    "DM_NEXTENDO_SERVER=localhost", "DM_NEXTENDO_NAT=127.0.0.1", "DM_NEXTENDO_VERSION=4.0.1",
};

static size_t b64url_decode(const char *in, size_t n, char *out) {
    uint32_t acc = 0; int bits = 0; size_t o = 0;
    for (size_t i = 0; i < n; i++) {
        int c = (unsigned char)in[i], v = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '-' ? 62 : c == '_' ? 63 : -1;
        if (v < 0) return 0;
        acc = acc << 6 | (uint32_t)v; bits += 6;
        if (bits >= 8) { bits -= 8; out[o++] = (char)(acc >> bits); }
    }
    out[o] = 0;
    return o;
}

static void settings(void) {
    dm_online_init_from(k_env, 1);   // the mode without a token: off
    CHECK(!dm_online() && !dm_online_name() && !dm_online_nsa(), "DM_ONLINE alone leaves online play off");
    setenv("DM_ROMFS_OVERLAY", "/m/a/romfs", 1);
    CHECK(!dm_online_rules() && getenv("DM_ROMFS_OVERLAY"), "offline, the mods stay");
    const char *bad_pid[] = {"DM_ONLINE=nextendo", "DM_NEXTENDO_TOKEN=nx2.a.b", "DM_NEXTENDO_PID=12x"};
    dm_online_init_from(bad_pid, 3);
    CHECK(!dm_online(), "a PID that is not a number leaves online play off");
    const char *other_token[] = {"DM_ONLINE=nextendo", "DM_NEXTENDO_TOKEN=eyJhbGciOi", "DM_NEXTENDO_PID=5"};
    dm_online_init_from(other_token, 3);
    CHECK(!dm_online(), "a token that is not Nextendo's game token is not sent");
    const char *nsa[] = {"DM_ONLINE=nextendo", "DM_NEXTENDO_TOKEN=nx2.a.b", "DM_NEXTENDO_PID=5", "DM_NEXTENDO_NSA=0123456789abcdef"};
    dm_online_init_from(nsa, 4);
    CHECK(dm_online() && dm_online_pid() == 5 && dm_online_nsa() == 0x0123456789abcdefull, "DM_NEXTENDO_NSA is the network service account id");
    dm_online_init_from(k_env, (int)(sizeof k_env / sizeof *k_env));
    CHECK(dm_online() && dm_online_pid() == 1798126483 && dm_online_nsa() == 1798126483, "the PID is the network service account id");
    CHECK(dm_online_name() && !strcmp(dm_online_name(), "Senpai\xc3\xa9"), "the Nextendo user name");
    CHECK(!dm_online_ca_path(), "no CA file given");
    CHECK(dm_online_rules() && !getenv("DM_ROMFS_OVERLAY"), "online play takes no mod");
}

static void names(void) {
    CHECK(dm_online_route("nncs2-lp1.n.n.srv.nintendo.net") == DM_ONLINE_NAT, "the NAT test's second address goes to nat_host");
    CHECK(dm_online_route("g2b309e01-lp1.s.n.srv.nintendo.net") == DM_ONLINE_NAT, "Mario Kart 8 Deluxe's NEX host goes to nat_host");
    CHECK(dm_online_route("nncs1-lp1.n.n.srv.nintendo.net") == DM_ONLINE_SERVER, "the first NAT test address goes to server_host");
    CHECK(dm_online_route("Accounts.Nintendo.COM.") == DM_ONLINE_SERVER, "names are matched without case and without the final dot");
    CHECK(dm_online_route("a.b.c.nintendowifi.net") == DM_ONLINE_SERVER && dm_online_route("x.nintendo.co.jp") == DM_ONLINE_SERVER, "the whole namespace, any depth");
    CHECK(dm_online_route("nintendo.net") == DM_ONLINE_SERVER, "the domain itself");
    CHECK(dm_online_route("notnintendo.net") == DM_ONLINE_DIRECT && dm_online_route("example.org") == DM_ONLINE_DIRECT, "other names use the real DNS");
    CHECK(dm_online_nextendo_tls("api.nintendo.net") && !dm_online_nextendo_tls("example.org"), "TLS to a redirected name uses Nextendo's roots");

    uint32_t a[8];
    int n = dm_online_resolve("dauth-lp1.ndas.srv.nintendo.net", a, 8);
    CHECK(n >= 1 && a[0] == htonl(0x7f000001), "a redirected name resolves to server_host (localhost here)");
    char sni[256] = "";
    CHECK(dm_online_sni(htonl(0x7f000001), sni, sizeof sni) && !strcmp(sni, "dauth-lp1.ndas.srv.nintendo.net"), "the address remembers the name for SNI");
    n = dm_online_resolve("NNCS2-lp1.n.n.srv.nintendo.net", a, 8);
    CHECK(n == 1 && a[0] == htonl(0x7f000001), "a NAT name resolves to nat_host (127.0.0.1 here)");
    CHECK(dm_online_sni(htonl(0x7f000001), sni, sizeof sni) && !strcmp(sni, "nncs2-lp1.n.n.srv.nintendo.net"), "the last name resolved to an address is its SNI");
    CHECK(dm_online_resolve("10.1.2.3", a, 8) == 1 && a[0] == htonl(0x0a010203), "a literal address is used as it is");
    CHECK(dm_online_resolve("", a, 8) == -8, "an empty name is EAI_NONAME");

    static const uint8_t game[] = {2, 'h', '2', 8, 'h', 't', 't', 'p', '/', '1', '.', '1'};
    uint8_t out[64];
    size_t k = dm_online_alpn("g2b309e01-lp1.s.n.srv.nintendo.net", game, sizeof game, out, sizeof out);
    CHECK(k == 9 && !memcmp(out, game + 3, 9), "NEX's WebSocket gets http/1.1 only");
    k = dm_online_alpn("api-lp1.npln.srv.nintendo.net", game, sizeof game, out, sizeof out);
    CHECK(k == sizeof game && !memcmp(out, game, k), "NPLN keeps h2");
    k = dm_online_alpn("example.org", game, sizeof game, out, sizeof out);
    CHECK(k == sizeof game && !memcmp(out, game, k), "a name that is not redirected keeps the game's list");
}

static void id_token(void) {
    dm_online_test_clock(1700000000, 42);
    char tok[4096];
    size_t n = dm_online_id_token(tok, sizeof tok);
    CHECK(n && n == strlen(tok), "the id token is made");
    CHECK(dm_online_id_token(tok, 64) == 0, "a buffer too small gets nothing");
    n = dm_online_id_token(tok, sizeof tok);
    char *dot1 = strchr(tok, '.'), *dot2 = dot1 ? strchr(dot1 + 1, '.') : NULL;
    CHECK(dot1 && dot2 && !strchr(dot2 + 1, '.'), "three parts");
    if (!dot1 || !dot2) return;
    char header[256], payload[4096];
    CHECK(b64url_decode(tok, (size_t)(dot1 - tok), header) && !strcmp(header, "{\"alg\":\"RS256\",\"typ\":\"id_token\"}"), "RS256, typ id_token");
    CHECK(b64url_decode(dot1 + 1, (size_t)(dot2 - dot1 - 1), payload), "the payload is base64url");
    CHECK(strstr(payload, "\"nnex\":\"nx2.test-token.signature\""), "the game token is the nnex claim");
    CHECK(strstr(payload, "\"tv\":\"4.0.1\""), "tv is the game's version");
    CHECK(strstr(payload, "\"iat\":1700000000") && strstr(payload, "\"exp\":1700010800"), "exp is iat plus 3 hours");
    CHECK(strstr(payload, "\"iss\":\"https://e0d67c509fb203858ebcb2fe3f88c2aa.baas.nintendo.com\"") && strstr(payload, "\"aud\":\"ed9e2f05d286f7b8\""), "iss and aud as the guide gives them");
    CHECK(strstr(payload, "\"typ\":\"id_token\"") && strstr(payload, "\"sn\":\"XAW10000000000\"") && strstr(payload, "\"hm\":true"), "typ, sn and hm");
    CHECK(!strstr(payload, "app_id"), "no app_id");
    CHECK(strlen(dot2 + 1) == 342, "a 2048-bit signature");
}

static void addr_of(uint8_t out[16], uint32_t ip, unsigned port) {
    uint8_t b[16] = {16, 2, (uint8_t)(port >> 8), (uint8_t)port, (uint8_t)(ip >> 24), (uint8_t)(ip >> 16), (uint8_t)(ip >> 8), (uint8_t)ip}; memcpy(out, b, sizeof b);
}
static unsigned port_of(const uint8_t a[16]) { return (unsigned)a[2] << 8 | a[3]; }
static void *poke(void *fd) { dm_guest_sleep_ns(30000000); h_sk_EventFdWrite((int)(intptr_t)fd, 1); return NULL; }

static void sockets(void) {
    uint8_t a[16]; unsigned n;
    // TCP over loopback: a listener, a non-blocking client (FreeBSD's SOCK_NONBLOCK on the type), an accepted peer
    int ls = h_sk_Socket(2, 1, 0);
    CHECK(ls >= 0, "a TCP socket online");
    addr_of(a, 0x7f000001, 0);
    CHECK(h_sk_Bind(ls, a, 16) == 0 && h_sk_Listen(ls, 4) == 0, "bind and listen");
    n = 16; CHECK(h_sk_GetSockName(ls, a, &n) == 0 && n == 16 && a[0] == 16 && a[1] == 2 && port_of(a), "the bound address in Horizon's layout");
    int c = h_sk_Socket(2, 1 | SK_TYPE_NONBLOCK, 6);
    CHECK(c >= 0 && (h_sk_Fcntl(c, 3, 0) & SK_NONBLOCK), "SOCK_NONBLOCK makes a non-blocking socket");
    int r = h_sk_Connect(c, a, 16);
    CHECK(r == 0 || (r == -1 && h_sk_GetLastError() == 36), "a non-blocking connect is in progress (EINPROGRESS 36) or done");
    sk_pollfd w = {c, SK_POLLOUT, 0};
    CHECK(h_sk_Poll(&w, 1, 2000) == 1 && (w.revents & SK_POLLOUT), "the connection completes");
    uint8_t from[16]; n = 16;
    int p = h_sk_Accept(ls, from, &n);
    CHECK(p >= 0 && n == 16 && from[4] == 127, "accept gives a descriptor and the peer's address");
    if (p < 0) { h_sk_Close(c); h_sk_Close(ls); return; }   // the rest of the section needs the accepted connection
    int err = -1; unsigned el = 4;
    CHECK(h_sk_GetSockOpt(c, 0xffff, 0x1007, &err, &el) == 0 && err == 0, "SO_ERROR 0 after the connect");
    int one = 1;
    CHECK(h_sk_SetSockOpt(c, 6, 1, &one, 4) == 0, "TCP_NODELAY");
    CHECK(h_sk_SetSockOpt(c, 0xffff, 0x10000, &one, 4) == 0, "nn::socket's own option is accepted");

    char buf[64] = {0};
    CHECK(h_sk_Send(c, "hello", 5, 0) == 5, "send");
    CHECK(h_sk_Recv(p, buf, sizeof buf, 0) == 5 && !memcmp(buf, "hello", 5), "a blocking recv gets it");
    CHECK(h_sk_Recv(c, buf, sizeof buf, 0) == -1 && h_sk_GetLastError() == SK_EAGAIN, "a non-blocking recv with nothing: EAGAIN");

    // A poll over a host socket and an EventFd: a write to the EventFd from another thread ends the host wait at once (the wake pipe)
    int e = h_sk_EventFd(0, 0);
    sk_pollfd two[2] = {{e, SK_POLLIN, 0}, {p, SK_POLLIN, 0}};
    pthread_t th; pthread_create(&th, NULL, poke, (void *)(intptr_t)e);
    uint64_t t0 = guest_ns();
    r = h_sk_Poll(two, 2, 5000);
    uint64_t dt = guest_ns() - t0;
    pthread_join(th, NULL);
    CHECK(r == 1 && two[0].revents == SK_POLLIN && !two[1].revents, "the EventFd wakes a poll that also waits on a host socket");
    CHECK(dt >= 20000000 && dt < 1000000000, "woken by the write, not by the timeout");
    unsigned long v = 0; h_sk_EventFdRead(e, &v);
    CHECK(h_sk_Send(c, "x", 1, 0) == 1, "send again");
    r = h_sk_Poll(two, 2, 2000);
    CHECK(r == 1 && !two[0].revents && (two[1].revents & SK_POLLIN), "and the host socket's data wakes it too");
    CHECK(h_sk_Recv(p, buf, sizeof buf, 0) == 1, "read it");
    uint64_t rs[16] = {0}; int64_t tv[2] = {1, 0};
    CHECK(h_sk_Send(c, "y", 1, 0) == 1, "and once more");
    rs[p >> 6] |= 1ull << (p & 63);
    CHECK(h_sk_Select(p + 1, rs, NULL, NULL, tv) == 1 && (rs[p >> 6] >> (p & 63) & 1), "select sees the host socket");
    CHECK(h_sk_Recv(p, buf, sizeof buf, 0) == 1, "read it");

    // SO_RCVTIMEO is kept: a blocking recv gives up with EAGAIN
    int64_t to[2] = {0, 60000};
    CHECK(h_sk_SetSockOpt(p, 0xffff, 0x1006, to, 16) == 0, "SO_RCVTIMEO");
    int64_t back[2] = {0}; unsigned bl = 16;
    CHECK(h_sk_GetSockOpt(p, 0xffff, 0x1006, back, &bl) == 0 && back[1] == 60000, "read back");
    t0 = guest_ns();
    CHECK(h_sk_Recv(p, buf, sizeof buf, 0) == -1 && h_sk_GetLastError() == SK_EAGAIN && guest_ns() - t0 >= 50000000, "the timeout ends the wait with EAGAIN");

    CHECK(h_sk_Close(c) == 0, "close the client");
    CHECK(h_sk_Recv(p, buf, sizeof buf, 0) == 0, "the peer reads the end of the stream");
    CHECK(h_sk_Close(c) == -1, "a closed descriptor is gone");
    CHECK(h_sk_Close(p) == 0 && h_sk_Close(ls) == 0 && h_sk_Close(e) == 0, "close the rest");

    // UDP over loopback, with the sender's address
    int u1 = h_sk_Socket(2, 2, 0), u2 = h_nsk_Socket(2, 2, 17);
    CHECK(u1 >= 0 && u2 >= 0, "UDP sockets online");
    addr_of(a, 0x7f000001, 0);
    CHECK(h_sk_Bind(u1, a, 16) == 0, "bind");
    n = 16; h_sk_GetSockName(u1, a, &n);
    CHECK(h_nsk_SendTo(u2, "ping", 4, 0, a, 16) == 4, "sendto");
    n = 16;
    CHECK(h_sk_RecvFrom(u1, buf, sizeof buf, 0, from, &n) == 4 && !memcmp(buf, "ping", 4) && from[4] == 127 && port_of(from), "recvfrom with the sender");
    CHECK(h_sk_Close(u1) == 0 && h_sk_Close(u2) == 0, "close");
}

static void resolver(void) {
    // nn::socket::AddrInfo: ai_addr at 0x18, ai_canonname at 0x20, ai_next at 0x28; the hints' family is one byte, the padding after it may be anything
    uint8_t hints[48]; memset(hints, 0, sizeof hints);
    hints[4] = 2; hints[5] = hints[6] = hints[7] = 0xff;
    int32_t type = 1; memcpy(hints + 8, &type, 4);
    void *res = NULL;
    CHECK(h_sk_GetAddrInfo("localhost", "443", hints, &res) == 0 && res, "GetAddrInfo for a name the host resolves");
    if (res) {
        const uint8_t *e = res, *sa; memcpy(&sa, e + 0x18, sizeof sa);
        void *canon, *next; memcpy(&canon, e + 0x20, sizeof canon); memcpy(&next, e + 0x28, sizeof next);
        CHECK(sa && sa[1] == 2 && port_of(sa) == 443 && sa[4] == 127 && !canon, "the address at 0x18, no canonical name unasked");
        int32_t st; memcpy(&st, e + 8, 4);
        CHECK(st == 1, "the socket type asked");
        h_sk_FreeAddrInfo(res);
    }
    // The C addrinfo: ai_canonname at 0x18, ai_addr at 0x20; no socket type asked: a stream and a datagram entry
    res = NULL;
    int32_t bsd[12] = {2, 2};   // AI_CANONNAME, AF_INET
    CHECK(dm_sk_getaddrinfo("api.nintendo.net", "80", bsd, &res, DM_AI_BSD) == 0 && res, "the C layout");
    if (res) {
        const uint8_t *e = res, *sa; char *canon; void *next;
        memcpy(&canon, e + 0x18, sizeof canon); memcpy(&sa, e + 0x20, sizeof sa); memcpy(&next, e + 0x28, sizeof next);
        CHECK(canon && !strcmp(canon, "api.nintendo.net"), "the canonical name at 0x18");
        CHECK(sa && port_of(sa) == 80 && sa[4] == 127, "the address at 0x20 (the redirected name's server, localhost here)");
        CHECK(next, "a second entry, the other socket type");
        dm_sk_freeaddrinfo(res);
    }
    // EAI_NONAME with a working resolver; without a network the host may answer EAI_AGAIN or EAI_FAIL instead
    CHECK(dm_sk_getaddrinfo("example.invalid", NULL, NULL, &res, DM_AI_NN) != 0 && !res, "a name no one has fails");
    const struct { void *name, *aliases; int32_t type, length; char **list; } *he = h_sk_GetHostEnt21("localhost");
    CHECK(he && he->type == 2 && he->length == 4 && he->list && he->list[0] && (uint8_t)he->list[0][0] == 127, "GetHostEntByName");
    CHECK(!strcmp(dm_sk_gai_strerror(8), "host name not known"), "the resolver's error text");
}

static void tls_refusals(void) {
    char conn[0x40], ctx[8];
    CHECK(dm_tls_create(conn, ctx) == 0, "a connection is made");
    CHECK(dm_tls_handshake(conn, NULL, NULL, NULL, 0) == DM_TLS_INTERNAL, "no handshake without a socket");
    CHECK(dm_tls_set_socket(conn, 63) == DM_TLS_INTERNAL, "a descriptor that is no host socket is refused");
    uint32_t last = 0;
    CHECK(dm_tls_last_error(conn, &last) == 0 && last == DM_TLS_INTERNAL, "the failure is the last error");
    int got = 7;
    CHECK(dm_tls_read(conn, (char *)ctx, &got, 4, 0) == DM_TLS_INTERNAL && got == -1, "no read before the handshake: -1");
    CHECK(dm_tls_set_io_mode(conn, 2) == 0 && dm_tls_set_io_mode(conn, 3) == DM_TLS_INTERNAL, "IoMode 1 or 2 only");
    int s = h_sk_Socket(2, 1, 0);
    CHECK(dm_tls_set_socket(conn, s) == 0, "a host socket is taken over");
    CHECK(h_sk_Close(s) == -1, "and the game's descriptor is closed, as the ssl service does");
    CHECK(dm_tls_destroy(conn) == 0 && dm_tls_set_host(conn, "x", 1) == DM_TLS_INTERNAL, "a destroyed connection is gone");
    CHECK(dm_tls_ctx_import(ctx, NULL, "not a certificate", 17, 2) == DM_TLS_INTERNAL, "a certificate that does not parse is refused");
}

// The built-in certificates online: Nextendo's roots in the ssl service's layout, through both hooks of hle_net.c
static void builtin_certs(void) {
    static const uint8_t r1[] = {0x30, 0x03, 0x02, 0x01, 0x07}, r2[] = {0x30, 0x06, 0x04, 0x04, 'n', 'x', 't', 'o'};
    char path[] = "/tmp/t_online_roots_XXXXXX";
    int fd = mkstemp(path);
    FILE *f = fd >= 0 ? fdopen(fd, "w") : NULL;
    CHECK(f != NULL, "a PEM file for the roots");
    if (!f) return;
    fputs("junk before\n-----BEGIN CERTIFICATE-----\nMAMCAQc=\n-----END CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\nMAYE\nBG54dG8=\n-----END CERTIFICATE-----\n", f);
    fclose(f);
    const int32_t two[] = {1, 1000}, three[] = {3, 1001, 1002}, all[] = {-1};
    uint8_t buf[512];
    uint32_t size = 7;
    dm_online_init_from(k_env, (int)(sizeof k_env / sizeof *k_env));   // online, no CA file
    CHECK(dm_online_builtin_size(two, 2) == 0 && !dm_online_builtin_certs(buf, sizeof buf, two, 2), "without Nextendo's roots there is none");
    char ca[96]; snprintf(ca, sizeof ca, "DM_NEXTENDO_CA=%s", path);
    const char *env[sizeof k_env / sizeof *k_env + 1];
    memcpy(env, k_env, sizeof k_env); env[sizeof k_env / sizeof *k_env] = ca;
    dm_online_init_from(env, (int)(sizeof env / sizeof *env));
    CHECK(h_ssl_BiBufSize(&size, two, 2) == RES_OK && size == 3 * 0x18 + 5 + 8, "the size: two entries, the end entry and both roots");
    CHECK(h_ssl_BiCerts(NULL, buf, size - 1, two, 2) == RES_FAIL, "a buffer one byte short is refused");
    void *out = NULL;
    memset(buf, 0xee, sizeof buf);
    CHECK(h_ssl_BiCerts(&out, buf, size, two, 2) == RES_OK && out == buf, "the entries start the buffer");
    int32_t id, st; uint64_t len, at;
    memcpy(&id, buf, 4); memcpy(&st, buf + 4, 4); memcpy(&len, buf + 8, 8); memcpy(&at, buf + 16, 8);
    CHECK(id == 1 && st == 1 && len == 5 && at == (uint64_t)(uintptr_t)(buf + 3 * 0x18) && !memcmp(buf + 3 * 0x18, r1, 5), "entry 0: the id asked, trusted, the first root as DER");
    memcpy(&id, buf + 0x18, 4); memcpy(&st, buf + 0x1c, 4); memcpy(&len, buf + 0x20, 8); memcpy(&at, buf + 0x28, 8);
    CHECK(id == 1000 && st == 1 && len == 8 && at == (uint64_t)(uintptr_t)(buf + 3 * 0x18 + 5) && !memcmp(buf + 3 * 0x18 + 5, r2, 8), "entry 1: the next id, the second root");
    memcpy(&id, buf + 0x30, 4); memcpy(&st, buf + 0x34, 4); memcpy(&len, buf + 0x38, 8); memcpy(&at, buf + 0x40, 8);
    CHECK(id == -1 && st == -1 && len == 0 && at == 0, "the end entry: All, Invalid, nothing");
    CHECK(dm_online_builtin_size(three, 3) == 4 * 0x18 + 5 + 8 + 5 && dm_online_builtin_certs(buf, sizeof buf, three, 3) == buf, "three ids take the roots in turn");
    memcpy(&id, buf + 0x30, 4); memcpy(&len, buf + 0x38, 8);
    CHECK(id == 1002 && len == 5, "the third id has the first root again");
    CHECK(dm_online_builtin_size(all, 1) == 3 * 0x18 + 5 + 8 && dm_online_builtin_certs(buf, sizeof buf, all, 1) == buf, "All: one entry per root");
    memcpy(&id, buf, 4); int32_t id2; memcpy(&id2, buf + 0x18, 4);
    CHECK(id == 1 && id2 == 2, "with All the roots take Nintendo's ids from 1");
    dm_online_init_from(k_env, 1);   // offline
    size = 7; out = buf;
    CHECK(h_ssl_BiBufSize(&size, two, 2) == RES_FAIL && size == 0 && h_ssl_BiCerts(&out, buf, sizeof buf, two, 2) == RES_FAIL && out == buf, "offline: no built-in certificate, as before");
    unlink(path);
}

int main(void) {
    settings();
    names();
    id_token();
    sockets();
    resolver();
    tls_refusals();
    builtin_certs();
    if (failed) { fprintf(stderr, "t_online: %d of %d checks failed\n", failed, checks); return 1; }
    printf("t_online: %d checks pass\n", checks);
    return 0;
}
