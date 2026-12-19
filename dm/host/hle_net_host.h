// The host descriptor of a TLS connection while online play is on (hle_net_host.c, hle_tls.c). Return values are the host call's result, or a negative Horizon (FreeBSD) errno.
#pragma once
#include <stdint.h>

typedef struct {
    int host;          // the host descriptor
    int nonblock;      // the guest set O_NONBLOCK (Fcntl): never wait
    int64_t rcv_ns;    // SO_RCVTIMEO; 0 waits without end
    int64_t snd_ns;    // SO_SNDTIMEO; 0 waits without end
} dm_hsk;

// nn::ssl takes a game's socket over (hle_net_backend.c, for hle_tls.c): its own duplicate with the socket's state; 0, or -1 if fd is no stream socket of the network mode
int dm_sk_host_take(int fd, int keep, dm_hsk *out);

int dm_hsk_errno(int host_errno);   // a host errno as Horizon's
int dm_hsk_poll(void *host_pollfds, int n, int ms);   // a host poll over struct pollfd, the thread counted as host work
int dm_hsk_wait(int host, short host_events, int64_t timeout_ns);   // 1 ready, 0 timed out (timeout_ns 0: no end), -errno; in slices of 100 ms as host work
