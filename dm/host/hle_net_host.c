// The BSD service on the host's own sockets, while online play is on (hle_online.h, docs/online.md): TCP and UDP to the internet, and the resolver with Nextendo's name rules.
// hle_net.c keeps the descriptor table (one namespace of small numbers with the local UDP and EventFd descriptors) and calls these for its SK_HOST entries.
// The guest's constants are Horizon's, which are FreeBSD's (libnx's BSD service passes them unchanged): every one is translated by name, never assumed equal to the host's.
// A host socket is always non-blocking; a guest socket in blocking mode waits here in slices of 100 ms with the thread counted as host work, so it holds no guest core
// (dm.h, dm_host_work) and SO_RCVTIMEO / SO_SNDTIMEO are kept exactly.
#include "hle_net.h"
#include "hle_net_host.h"
#include "hle_online.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#ifndef DM_ONLINE_NO_HOST
#include "dm.h"
#else
#define LOG(...) do { fprintf(stderr, "[dm] " __VA_ARGS__); fputc('\n', stderr); } while (0)
static __thread _Atomic int dm_host_work;
#endif

// ---------- Horizon (FreeBSD) constants ----------
enum {
    HZ_EPERM = 1, HZ_ENOENT = 2, HZ_EINTR = 4, HZ_EIO = 5, HZ_EBADF = 9, HZ_ENOMEM = 12, HZ_EACCES = 13, HZ_EFAULT = 14, HZ_EINVAL = 22, HZ_EMFILE = 24, HZ_EPIPE = 32,
    HZ_EAGAIN = 35, HZ_EINPROGRESS = 36, HZ_EALREADY = 37, HZ_ENOTSOCK = 38, HZ_EDESTADDRREQ = 39, HZ_EMSGSIZE = 40, HZ_EPROTOTYPE = 41, HZ_ENOPROTOOPT = 42,
    HZ_EPROTONOSUPPORT = 43, HZ_EOPNOTSUPP = 45, HZ_EAFNOSUPPORT = 47, HZ_EADDRINUSE = 48, HZ_EADDRNOTAVAIL = 49, HZ_ENETDOWN = 50, HZ_ENETUNREACH = 51,
    HZ_ENETRESET = 52, HZ_ECONNABORTED = 53, HZ_ECONNRESET = 54, HZ_ENOBUFS = 55, HZ_EISCONN = 56, HZ_ENOTCONN = 57, HZ_ESHUTDOWN = 58, HZ_ETIMEDOUT = 60,
    HZ_ECONNREFUSED = 61, HZ_EHOSTDOWN = 64, HZ_EHOSTUNREACH = 65,
};
int dm_hsk_errno(int e) {
    switch (e) {
    case EPERM: return HZ_EPERM; case ENOENT: return HZ_ENOENT; case EINTR: return HZ_EINTR; case EIO: return HZ_EIO; case EBADF: return HZ_EBADF;
    case ENOMEM: return HZ_ENOMEM; case EACCES: return HZ_EACCES; case EFAULT: return HZ_EFAULT; case EINVAL: return HZ_EINVAL; case EMFILE: case ENFILE: return HZ_EMFILE;
    case EPIPE: return HZ_EPIPE; case EAGAIN: return HZ_EAGAIN; case EINPROGRESS: return HZ_EINPROGRESS; case EALREADY: return HZ_EALREADY;
    case ENOTSOCK: return HZ_ENOTSOCK; case EDESTADDRREQ: return HZ_EDESTADDRREQ; case EMSGSIZE: return HZ_EMSGSIZE; case EPROTOTYPE: return HZ_EPROTOTYPE;
    case ENOPROTOOPT: return HZ_ENOPROTOOPT; case EPROTONOSUPPORT: return HZ_EPROTONOSUPPORT; case EOPNOTSUPP: return HZ_EOPNOTSUPP;
#if defined(ENOTSUP) && ENOTSUP != EOPNOTSUPP
    case ENOTSUP: return HZ_EOPNOTSUPP;
#endif
    case EAFNOSUPPORT: return HZ_EAFNOSUPPORT; case EADDRINUSE: return HZ_EADDRINUSE; case EADDRNOTAVAIL: return HZ_EADDRNOTAVAIL; case ENETDOWN: return HZ_ENETDOWN;
    case ENETUNREACH: return HZ_ENETUNREACH; case ENETRESET: return HZ_ENETRESET; case ECONNABORTED: return HZ_ECONNABORTED; case ECONNRESET: return HZ_ECONNRESET;
    case ENOBUFS: return HZ_ENOBUFS; case EISCONN: return HZ_EISCONN; case ENOTCONN: return HZ_ENOTCONN; case ESHUTDOWN: return HZ_ESHUTDOWN;
    case ETIMEDOUT: return HZ_ETIMEDOUT; case ECONNREFUSED: return HZ_ECONNREFUSED; case EHOSTDOWN: return HZ_EHOSTDOWN; case EHOSTUNREACH: return HZ_EHOSTUNREACH;
    default: return HZ_EIO;
    }
}
static int fail(void) { return -dm_hsk_errno(errno); }

// sockaddr_in is {u8 length, u8 family, u16 port, u32 address, 8 bytes of zeros}, the same bytes as FreeBSD's; the host's is built field by field (Linux has no length byte)
static int addr_in(const void *a, unsigned n, struct sockaddr_in *out) {
    const uint8_t *b = a;
    if (!a || n < 8) return -HZ_EINVAL;
    if (b[1] != 2) return -HZ_EAFNOSUPPORT;   // only IPv4: Horizon's games use AF_INET
    memset(out, 0, sizeof *out);
#ifdef __APPLE__
    out->sin_len = sizeof *out;
#endif
    out->sin_family = AF_INET;
    memcpy(&out->sin_port, b + 2, 2);
    memcpy(&out->sin_addr, b + 4, 4);
    return 0;
}
static void addr_out(const struct sockaddr_in *in, void *a, unsigned *n) {
    if (!a || !n) return;
    uint8_t b[16] = {16, 2};
    memcpy(b + 2, &in->sin_port, 2);
    memcpy(b + 4, &in->sin_addr, 4);
    memcpy(a, b, *n < sizeof b ? *n : sizeof b);
    *n = sizeof b;
}

static int64_t mono_ns(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec; }
// Waits for events on a host descriptor: 1 ready, 0 timed out, -errno. timeout_ns 0 waits until ready. The thread counts as host work while it waits
int dm_hsk_wait(int host, short events, int64_t timeout_ns) {
    int64_t start = mono_ns();
    for (;;) {
        int slice = 100;
        if (timeout_ns > 0) {
            int64_t left = timeout_ns - (mono_ns() - start);
            if (left <= 0) return 0;
            if (left < 100000000) slice = (int)((left + 999999) / 1000000);
        }
        struct pollfd p = {host, events, 0};
        dm_host_work++;
        int r = poll(&p, 1, slice);
        dm_host_work--;
        if (r > 0) return 1;
        if (r < 0 && errno != EINTR) return fail();
    }
}

int dm_hsk_socket(int type, int protocol) {
    int t = type == 1 ? SOCK_STREAM : type == 2 ? SOCK_DGRAM : -1;
    if (t < 0) return -HZ_EPROTONOSUPPORT;
    if (protocol && protocol != (t == SOCK_STREAM ? 6 : 17)) return -HZ_EPROTONOSUPPORT;
    int h = socket(AF_INET, t, t == SOCK_STREAM ? IPPROTO_TCP : IPPROTO_UDP);
    if (h < 0) return fail();
    int fl = fcntl(h, F_GETFL);
    if (fl < 0 || fcntl(h, F_SETFL, fl | O_NONBLOCK) < 0) { int e = fail(); close(h); return e; }
    fcntl(h, F_SETFD, FD_CLOEXEC);
#ifdef SO_NOSIGPIPE
    int one = 1; setsockopt(h, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);   // a write to a closed peer fails with EPIPE, as on Horizon, instead of killing the process
#endif
    return h;
}
int dm_hsk_close(int host) { return close(host) < 0 ? fail() : 0; }
int dm_hsk_bind(const dm_hsk *s, const void *a, unsigned n) {
    struct sockaddr_in in; int e = addr_in(a, n, &in); if (e) return e;
    return bind(s->host, (struct sockaddr *)&in, sizeof in) < 0 ? fail() : 0;
}
int dm_hsk_connect(const dm_hsk *s, const void *a, unsigned n) {
    struct sockaddr_in in; int e = addr_in(a, n, &in); if (e) return e;
    if (!connect(s->host, (struct sockaddr *)&in, sizeof in)) return 0;
    if (errno != EINPROGRESS || s->nonblock) return fail();
    // A blocking connect: wait for the handshake (send timeout, as FreeBSD's connect does), then its outcome
    int w = dm_hsk_wait(s->host, POLLOUT, s->snd_ns);
    if (w <= 0) return w ? w : -HZ_ETIMEDOUT;
    int err = 0; socklen_t len = sizeof err;
    if (getsockopt(s->host, SOL_SOCKET, SO_ERROR, &err, &len) < 0) return fail();
    return err ? -dm_hsk_errno(err) : 0;
}
int dm_hsk_listen(const dm_hsk *s, int backlog) { return listen(s->host, backlog) < 0 ? fail() : 0; }
int dm_hsk_accept(const dm_hsk *s, void *a, unsigned *n) {
    for (;;) {
        struct sockaddr_in in; socklen_t len = sizeof in;
        int h = accept(s->host, (struct sockaddr *)&in, &len);
        if (h >= 0) {
            int fl = fcntl(h, F_GETFL); fcntl(h, F_SETFL, fl | O_NONBLOCK); fcntl(h, F_SETFD, FD_CLOEXEC);
#ifdef SO_NOSIGPIPE
            int one = 1; setsockopt(h, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
            addr_out(&in, a, n);
            return h;
        }
        if ((errno != EAGAIN && errno != EWOULDBLOCK) || s->nonblock) return fail();
        int w = dm_hsk_wait(s->host, POLLIN, s->rcv_ns);
        if (w <= 0) return w ? w : -HZ_EAGAIN;
    }
}
int dm_hsk_name(const dm_hsk *s, void *a, unsigned *n, int peer) {
    if (!a || !n) return -HZ_EINVAL;
    struct sockaddr_in in; socklen_t len = sizeof in;
    if ((peer ? getpeername : getsockname)(s->host, (struct sockaddr *)&in, &len) < 0) return fail();
    addr_out(&in, a, n);
    return 0;
}
int dm_hsk_shutdown(const dm_hsk *s, int how) {
    if (how < 0 || how > 2) return -HZ_EINVAL;
    return shutdown(s->host, how == 0 ? SHUT_RD : how == 1 ? SHUT_WR : SHUT_RDWR) < 0 ? fail() : 0;
}

// Options. Levels: SOL_SOCKET 0xffff, IPPROTO_IP 0, IPPROTO_TCP 6. Horizon's own option 0x10000 (nn::socket's So_Nn_Shutdown_Exempt: the socket stays open over the
// console's sleep) has no host meaning and is accepted as is. The timeouts are kept in the descriptor table (hle_net.c), which the blocking waits above read
typedef struct { int level, opt, hlevel, hopt; } opt_map;
static const opt_map k_opts[] = {
    {0xffff, 0x0004, SOL_SOCKET, SO_REUSEADDR}, {0xffff, 0x0008, SOL_SOCKET, SO_KEEPALIVE}, {0xffff, 0x0010, SOL_SOCKET, SO_DONTROUTE},
    {0xffff, 0x0020, SOL_SOCKET, SO_BROADCAST}, {0xffff, 0x0080, SOL_SOCKET, SO_LINGER}, {0xffff, 0x0100, SOL_SOCKET, SO_OOBINLINE},
    {0xffff, 0x0200, SOL_SOCKET, SO_REUSEPORT}, {0xffff, 0x1001, SOL_SOCKET, SO_SNDBUF}, {0xffff, 0x1002, SOL_SOCKET, SO_RCVBUF},
    {0xffff, 0x1003, SOL_SOCKET, SO_SNDLOWAT}, {0xffff, 0x1004, SOL_SOCKET, SO_RCVLOWAT}, {0xffff, 0x1007, SOL_SOCKET, SO_ERROR}, {0xffff, 0x1008, SOL_SOCKET, SO_TYPE},
    {0, 3, IPPROTO_IP, IP_TOS}, {0, 4, IPPROTO_IP, IP_TTL}, {0, 9, IPPROTO_IP, IP_MULTICAST_IF}, {0, 10, IPPROTO_IP, IP_MULTICAST_TTL},
    {0, 11, IPPROTO_IP, IP_MULTICAST_LOOP}, {0, 12, IPPROTO_IP, IP_ADD_MEMBERSHIP}, {0, 13, IPPROTO_IP, IP_DROP_MEMBERSHIP},
    {6, 1, IPPROTO_TCP, TCP_NODELAY}, {6, 2, IPPROTO_TCP, TCP_MAXSEG},
#ifdef TCP_KEEPALIVE
    {6, 0x100, IPPROTO_TCP, TCP_KEEPALIVE},   // FreeBSD's TCP_KEEPIDLE; macOS names it TCP_KEEPALIVE
#else
    {6, 0x100, IPPROTO_TCP, TCP_KEEPIDLE},
#endif
    {6, 0x200, IPPROTO_TCP, TCP_KEEPINTVL}, {6, 0x400, IPPROTO_TCP, TCP_KEEPCNT},
};
static const opt_map *find_opt(int level, int opt) {
    for (size_t i = 0; i < sizeof k_opts / sizeof *k_opts; i++) if (k_opts[i].level == level && k_opts[i].opt == opt) return &k_opts[i];
    return NULL;
}
int dm_hsk_setopt(const dm_hsk *s, int level, int opt, const void *v, unsigned n) {
    if (!v) return -HZ_EINVAL;
    if (level == 0xffff && opt == 0x10000) return 0;
    const opt_map *m = find_opt(level, opt);
    if (!m) { LOG("[RED] net: socket option %#x of level %#x has no host meaning; refused (ENOPROTOOPT)", opt, level); return -HZ_ENOPROTOOPT; }
    if (m->hopt == SO_ERROR || m->hopt == SO_TYPE) return -HZ_ENOPROTOOPT;
    if (m->hopt == SO_LINGER && m->hlevel == SOL_SOCKET) {   // {int on, int seconds} on both
        if (n < 8) return -HZ_EINVAL;
        struct linger l; int32_t w[2]; memcpy(w, v, sizeof w); l.l_onoff = w[0]; l.l_linger = w[1];
        return setsockopt(s->host, SOL_SOCKET, SO_LINGER, &l, sizeof l) < 0 ? fail() : 0;
    }
    if (m->hopt == IP_ADD_MEMBERSHIP || m->hopt == IP_DROP_MEMBERSHIP) {   // ip_mreq {u32 group, u32 interface}: the same bytes
        if (n < 8) return -HZ_EINVAL;
        struct ip_mreq r; memcpy(&r.imr_multiaddr, v, 4); memcpy(&r.imr_interface, (const uint8_t *)v + 4, 4);
        return setsockopt(s->host, IPPROTO_IP, m->hopt, &r, sizeof r) < 0 ? fail() : 0;
    }
    if (m->hopt == IP_MULTICAST_IF) {
        if (n < 4) return -HZ_EINVAL;
        struct in_addr a; memcpy(&a, v, 4);
        return setsockopt(s->host, IPPROTO_IP, IP_MULTICAST_IF, &a, sizeof a) < 0 ? fail() : 0;
    }
    if (n < 1) return -HZ_EINVAL;
    int x = 0;
    if (n >= 4) memcpy(&x, v, 4); else x = *(const uint8_t *)v;   // IP_MULTICAST_TTL / _LOOP may come as one byte
    if (m->hopt == IP_MULTICAST_TTL || m->hopt == IP_MULTICAST_LOOP) { unsigned char c = (unsigned char)x; return setsockopt(s->host, IPPROTO_IP, m->hopt, &c, sizeof c) < 0 ? fail() : 0; }
    return setsockopt(s->host, m->hlevel, m->hopt, &x, sizeof x) < 0 ? fail() : 0;
}
int dm_hsk_getopt(const dm_hsk *s, int level, int opt, void *v, unsigned *n) {
    if (!v || !n || *n < 4) return -HZ_EINVAL;
    const opt_map *m = find_opt(level, opt);
    if (!m) { LOG("[RED] net: socket option %#x of level %#x has no host meaning; refused (ENOPROTOOPT)", opt, level); return -HZ_ENOPROTOOPT; }
    if (m->hopt == SO_LINGER && m->hlevel == SOL_SOCKET) {
        if (*n < 8) return -HZ_EINVAL;
        struct linger l; socklen_t len = sizeof l;
        if (getsockopt(s->host, SOL_SOCKET, SO_LINGER, &l, &len) < 0) return fail();
        int32_t w[2] = {l.l_onoff, l.l_linger}; memcpy(v, w, sizeof w); *n = sizeof w; return 0;
    }
    int x = 0; socklen_t len = sizeof x;
    if (m->hopt == IP_MULTICAST_TTL || m->hopt == IP_MULTICAST_LOOP) { unsigned char c = 0; len = sizeof c; if (getsockopt(s->host, IPPROTO_IP, m->hopt, &c, &len) < 0) return fail(); x = c; }
    else if (getsockopt(s->host, m->hlevel, m->hopt, &x, &len) < 0) return fail();
    if (m->hopt == SO_ERROR && x) x = dm_hsk_errno(x);
    if (m->hopt == SO_TYPE) x = x == SOCK_STREAM ? 1 : x == SOCK_DGRAM ? 2 : x;
    memcpy(v, &x, 4); *n = 4;
    return 0;
}

// Message flags: MSG_OOB 1, MSG_PEEK 2, MSG_DONTROUTE 4, MSG_EOR 8, MSG_TRUNC 0x10, MSG_CTRUNC 0x20, MSG_WAITALL 0x40, MSG_DONTWAIT 0x80, MSG_NOSIGNAL 0x20000
static int msg_flags(int f, int *dontwait) {
    int h = 0;
    if (f & 1) h |= MSG_OOB;
    if (f & 2) h |= MSG_PEEK;
    if (f & 4) h |= MSG_DONTROUTE;
    if (f & 0x40) h |= MSG_WAITALL;
#ifdef MSG_NOSIGNAL
    if (f & 0x20000) h |= MSG_NOSIGNAL;   // on Apple SO_NOSIGPIPE, set on every socket, does this
#endif
    *dontwait = !!(f & 0x80);
    return h;
}
long dm_hsk_send(const dm_hsk *s, const void *b, unsigned long n, int flags, const void *a, unsigned al) {
    int dontwait; int hf = msg_flags(flags, &dontwait);
    struct sockaddr_in in; int e = a ? addr_in(a, al, &in) : 0; if (e) return e;
    for (;;) {
        ssize_t r = a ? sendto(s->host, b, n, hf, (struct sockaddr *)&in, sizeof in) : send(s->host, b, n, hf);
        if (r >= 0) return (long)r;
        if ((errno != EAGAIN && errno != EWOULDBLOCK) || s->nonblock || dontwait) return fail();
        int w = dm_hsk_wait(s->host, POLLOUT, s->snd_ns);
        if (w <= 0) return w ? w : -HZ_EAGAIN;
    }
}
long dm_hsk_recv(const dm_hsk *s, void *b, unsigned long n, int flags, void *a, unsigned *al) {
    int dontwait; int hf = msg_flags(flags, &dontwait);
    for (;;) {
        struct sockaddr_in in; socklen_t len = sizeof in;
        ssize_t r = a ? recvfrom(s->host, b, n, hf, (struct sockaddr *)&in, &len) : recv(s->host, b, n, hf);
        if (r >= 0) { if (a) addr_out(&in, a, al); return (long)r; }
        if ((errno != EAGAIN && errno != EWOULDBLOCK) || s->nonblock || dontwait) return fail();
        int w = dm_hsk_wait(s->host, POLLIN, s->rcv_ns);
        if (w <= 0) return w ? w : -HZ_EAGAIN;   // SO_RCVTIMEO ran out: EAGAIN, as FreeBSD answers
    }
}
int dm_hsk_pending(const dm_hsk *s) {   // bytes ready to read, for FIONREAD
    int v = 0;
#ifdef FIONREAD
    if (ioctl(s->host, FIONREAD, &v) < 0) return fail();
#endif
    return v;
}

// Poll events: POLLIN 1, POLLPRI 2, POLLOUT 4, POLLERR 8, POLLHUP 0x10, POLLNVAL 0x20, POLLRDNORM 0x40, POLLRDBAND 0x80, POLLWRNORM 4 (POLLOUT), POLLWRBAND 0x100
short dm_hsk_events_in(int hz) {
    short h = 0;
    if (hz & 1) h |= POLLIN;
    if (hz & 2) h |= POLLPRI;
    if (hz & 4) h |= POLLOUT;
    if (hz & 0x40) h |= POLLRDNORM;
    if (hz & 0x80) h |= POLLRDBAND;
    if (hz & 0x100) h |= POLLWRBAND;
    return h;
}
int dm_hsk_events_out(short h, int asked) {
    int hz = 0;
    if (h & POLLIN) hz |= 1;
    if (h & POLLPRI) hz |= 2;
    if (h & POLLOUT) hz |= 4;
    if (h & POLLERR) hz |= 8;
    if (h & POLLHUP) hz |= 0x10;
    if (h & POLLNVAL) hz |= 0x20;
    if (h & POLLRDNORM) hz |= 0x40;
    if (h & POLLRDBAND) hz |= 0x80;
    if (h & POLLWRBAND) hz |= 0x100;
    return hz & (asked | 0x38);   // POLLERR, POLLHUP and POLLNVAL are reported whether asked or not
}
int dm_hsk_poll(void *fds, int n, int ms) {   // struct pollfd of the host, with the guest thread counted as host work
    dm_host_work++;
    int r = poll((struct pollfd *)fds, (nfds_t)n, ms);
    dm_host_work--;
    return r < 0 ? fail() : r;
}

// ---------- Resolver ----------
// Both layouts are {int flags; family; int socktype, protocol; u32 addrlen; two pointers; ai_next} (hle_net_host.h): the caller says which. One allocation holds an entry and its
// sockaddr; ai_canonname is filled only for AI_CANONNAME (2), on the first entry
typedef struct hz_ai { int32_t flags, family, socktype, protocol; uint32_t addrlen, pad; void *p0, *p1; struct hz_ai *next; uint8_t sa[16]; char canon[]; } hz_ai;
int dm_hsk_getaddrinfo(const char *node, const char *service, const void *hints, void **res, int layout) {
    if (res) *res = NULL;
    if (!res || (!node && !service)) return 8;   // EAI_NONAME
    int32_t hf = 0, hfam = 0, htype = 0, hproto = 0;
    if (hints) {   // nn::socket::AddrInfo's family is one byte, the three after it padding the game may leave unset
        const int32_t *h = hints; hf = h[0]; hfam = layout == DM_AI_NN ? ((const uint8_t *)hints)[4] : h[1]; htype = h[2]; hproto = h[3];
    }
    if (hfam && hfam != 2) return 5;   // EAI_FAMILY (5 in FreeBSD's numbering); the guest asks AF_INET or AF_UNSPEC
    uint16_t port = 0;
    if (service && *service) {
        char *end; unsigned long p = strtoul(service, &end, 10);
        if (*end || p > 65535) { struct servent *se = getservbyname(service, htype == 2 ? "udp" : "tcp"); if (!se) return 9; port = (uint16_t)se->s_port; }   // EAI_SERVICE 9
        else port = htons((uint16_t)p);
    }
    uint32_t addrs[8]; int na;
    if (!node || !*node) { addrs[0] = (hf & 1) ? 0 : htonl(INADDR_LOOPBACK); na = 1; }   // AI_PASSIVE 1: the wildcard address
    else na = dm_online_resolve(node, addrs, 8);
    if (na < 0) return -na;
    int types[2] = {htype ? htype : 1, htype ? 0 : 2}, ntypes = htype ? 1 : 2;   // no socket type asked: one entry for stream, one for datagram, as getaddrinfo answers
    hz_ai *head = NULL, **tail = &head;
    size_t canon_len = (hf & 2) && node ? strlen(node) + 1 : 0;
    for (int i = 0; i < na; i++) for (int t = 0; t < ntypes; t++) {
        hz_ai *e = calloc(1, sizeof *e + canon_len);
        if (!e) { dm_hsk_freeaddrinfo(head); return 6; }   // EAI_MEMORY
        e->family = 2; e->socktype = types[t]; e->protocol = hproto ? hproto : types[t] == 1 ? 6 : 17; e->addrlen = 16;
        e->sa[0] = 16; e->sa[1] = 2; memcpy(e->sa + 2, &port, 2); memcpy(e->sa + 4, &addrs[i], 4);
        char *canon = NULL;
        if (canon_len && !i && !t) { memcpy(e->canon, node, canon_len); canon = e->canon; }
        if (layout == DM_AI_BSD) { e->p0 = canon; e->p1 = e->sa; } else { e->p0 = e->sa; e->p1 = canon; }
        *tail = e; tail = &e->next;
    }
    *res = head;
    return 0;
}
void dm_hsk_freeaddrinfo(void *ai) { for (hz_ai *e = ai; e;) { hz_ai *next = e->next; free(e); e = next; } }
// hostent {char *h_name; char **h_aliases; int h_addrtype; int h_length; char **h_addr_list}: the same layout as FreeBSD's. One per thread, as gethostbyname's static result
static __thread struct { void *name, *aliases; int32_t type, length; void *list; char *alist[1]; char *addrp[9]; uint32_t addr[8]; char nm[256]; } t_he;
void *dm_hsk_gethostbyname(const char *name, int *herr) {
    int n = dm_online_resolve(name, t_he.addr, 8);
    if (n <= 0) { if (herr) *herr = n == -2 ? 2 : 1; return NULL; }   // TRY_AGAIN 2, HOST_NOT_FOUND 1
    snprintf(t_he.nm, sizeof t_he.nm, "%s", name);
    t_he.name = t_he.nm; t_he.alist[0] = NULL; t_he.aliases = t_he.alist; t_he.type = 2; t_he.length = 4;
    for (int i = 0; i < n; i++) t_he.addrp[i] = (char *)&t_he.addr[i];
    t_he.addrp[n] = NULL; t_he.list = t_he.addrp;
    return &t_he;
}
