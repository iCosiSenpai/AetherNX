// The BSD service on the host's own sockets while online play is on (hle_net_host.c). hle_net.c owns the descriptor table and calls these for its SK_HOST entries
// without holding its lock: each call gets a copy of the entry's state. Return values are the host call's result, or a negative Horizon (FreeBSD) errno.
#pragma once
#include <stdint.h>

typedef struct {
    int host;          // the host descriptor
    int nonblock;      // the guest set O_NONBLOCK (Fcntl): never wait
    int64_t rcv_ns;    // SO_RCVTIMEO; 0 waits without end
    int64_t snd_ns;    // SO_SNDTIMEO; 0 waits without end
} dm_hsk;

// nn::ssl takes a game's host socket over (hle_net.c, for hle_tls.c): its own duplicate with the socket's state; 0, or -1 if fd is no host socket
int dm_sk_host_take(int fd, int keep, dm_hsk *out);

int dm_hsk_errno(int host_errno);   // a host errno as Horizon's
int dm_hsk_socket(int type, int protocol);   // Horizon type 1 stream / 2 datagram: a non-blocking host descriptor
int dm_hsk_close(int host);
int dm_hsk_bind(const dm_hsk *s, const void *addr, unsigned len);
int dm_hsk_connect(const dm_hsk *s, const void *addr, unsigned len);
int dm_hsk_listen(const dm_hsk *s, int backlog);
int dm_hsk_accept(const dm_hsk *s, void *addr, unsigned *len);   // the new host descriptor
int dm_hsk_name(const dm_hsk *s, void *addr, unsigned *len, int peer);
int dm_hsk_shutdown(const dm_hsk *s, int how);
int dm_hsk_setopt(const dm_hsk *s, int level, int opt, const void *value, unsigned len);
int dm_hsk_getopt(const dm_hsk *s, int level, int opt, void *value, unsigned *len);
long dm_hsk_send(const dm_hsk *s, const void *buf, unsigned long len, int flags, const void *addr, unsigned addr_len);
long dm_hsk_recv(const dm_hsk *s, void *buf, unsigned long len, int flags, void *addr, unsigned *addr_len);
int dm_hsk_pending(const dm_hsk *s);   // bytes ready to read (FIONREAD)
short dm_hsk_events_in(int horizon_events);   // Horizon poll events as the host's
int dm_hsk_events_out(short host_events, int asked);   // and back
int dm_hsk_poll(void *host_pollfds, int n, int ms);   // a host poll over struct pollfd, the thread counted as host work
int dm_hsk_wait(int host, short host_events, int64_t timeout_ns);   // 1 ready, 0 timed out (timeout_ns 0: no end), -errno; in slices of 100 ms as host work
// The resolver with Nextendo's name rules (dm_online_resolve). The SDK has two layouts of one size (Tears of the Kingdom's and Skyward Sword HD's sdk, SDK 20.5 and 11.4:
// nn::socket::detail::CopyFromPlatform converts between them): nn::socket::AddrInfo puts ai_addr at 0x18 and ai_canonname at 0x20, musl's order, with the family a byte at 4;
// the C addrinfo puts ai_canonname at 0x18 and ai_addr at 0x20, FreeBSD's order, with a 32-bit family. ai_next is at 0x28 in both. layout is DM_AI_NN or DM_AI_BSD (hle_net.h).
// Returns 0 or a FreeBSD EAI_* code
int dm_hsk_getaddrinfo(const char *node, const char *service, const void *hints, void **res, int layout);
void dm_hsk_freeaddrinfo(void *res);
void *dm_hsk_gethostbyname(const char *name, int *h_errno_out);   // a per-thread hostent, or NULL with HOST_NOT_FOUND 1 / TRY_AGAIN 2
