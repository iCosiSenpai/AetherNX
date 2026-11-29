// BSD descriptors: local UDP and EventFd share the service's small fd namespace with the host sockets of online play (hle_net_host.h).
#pragma once
#include <stdint.h>
int dm_sk_socket(int family, int type, int protocol);
int dm_sk_bind(int fd, const void *addr, unsigned size);
int dm_sk_connect(int fd, const void *addr, unsigned size);
int dm_sk_close(int fd);
int dm_sk_shutdown(int fd, int how);
int dm_sk_name(int fd, void *addr, unsigned *size, int peer);
int dm_sk_getopt(int fd, int level, int option, void *value, unsigned *size);
int dm_sk_setopt(int fd, int level, int option, const void *value, unsigned size);
int dm_sk_fcntl(int fd, int command, int value);
long dm_sk_recvfrom(int fd, void *data, unsigned long size, int flags, void *addr, unsigned *addr_size);
long dm_sk_sendto(int fd, const void *data, unsigned long size, int flags, const void *addr, unsigned addr_size);
long dm_sk_read(int fd, void *data, unsigned long size);
long dm_sk_write(int fd, const void *data, unsigned long size);
int dm_sk_poll(void *fds, uint64_t count, int milliseconds);
int dm_sk_select(int nfds, uint64_t *read, uint64_t *write, uint64_t *except, const int64_t *timeout);
int dm_sk_errno(void);
int dm_sk_listen(int fd, int backlog);
int dm_sk_accept(int fd, void *addr, unsigned *addr_size);
// The resolver: nn::socket::AddrInfo or the C addrinfo layout (hle_net_host.h). Offline every lookup fails (EAI_FAIL, a NULL hostent); online it follows Nextendo's rules (hle_online.h)
enum { DM_AI_NN = 0, DM_AI_BSD = 1 };
int dm_sk_getaddrinfo(const char *node, const char *service, const void *hints, void **res, int layout);
void dm_sk_freeaddrinfo(void *res);
void *dm_sk_gethostbyname(const char *name);
const char *dm_sk_gai_strerror(int error);
