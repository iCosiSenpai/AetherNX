// The host descriptor of a TLS connection while online play is on (hle_tls.c, docs/online.md): the waits on it, in Horizon's (FreeBSD's) error numbers. The descriptor comes
// from the network-mode socket transport (hle_net_backend.c dm_sk_host_take), which owns the game's sockets since the sync of 2026-12-19; nn::ssl moves onto upstream's
// TLS in a later block, and this file with it.
// A waiting thread waits in slices of 100 ms counted as host work, so it holds no guest core (dm.h, dm_host_work), and SO_RCVTIMEO / SO_SNDTIMEO are kept exactly.
#include "hle_net_host.h"
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <time.h>
#ifndef DM_ONLINE_NO_HOST
#include "dm.h"
#else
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
int dm_hsk_poll(void *fds, int n, int ms) {   // struct pollfd of the host, with the guest thread counted as host work
    dm_host_work++;
    int r = poll((struct pollfd *)fds, (nfds_t)n, ms);
    dm_host_work--;
    return r < 0 ? fail() : r;
}
