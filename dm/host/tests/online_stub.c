// Online play off, for the tests of the engine's offline paths (hle_net.c, hle_offline.c, hle_misc.c, hle_account.c): the front end turned nothing on, so dm_online() is 0
// and none of the online modules (hle_online.c, hle_net_host.c, hle_tls.c) may run. Each of their calls here counts in dm_online_stub_calls, which a test can check is 0.
// t_online.c tests those modules themselves.
#include "../hle_net_host.h"
#include "../hle_online.h"
#include "../hle_tls.h"
int dm_online_stub_calls;
#define NOT_RUN(ret) do { dm_online_stub_calls++; return ret; } while (0)
int dm_online(void) { return 0; }
uint64_t dm_online_nsa(void) { NOT_RUN(0); }
const char *dm_online_name(void) { return NULL; }   // read for user 1's nickname whether online or not
size_t dm_online_id_token(char *out, size_t cap) { (void)out; (void)cap; NOT_RUN(0); }
int dm_online_ipv4(uint32_t *addr, uint32_t *mask) { (void)addr; (void)mask; NOT_RUN(-1); }
int dm_online_sni(uint32_t addr, char *host, size_t cap) { (void)addr; (void)host; (void)cap; NOT_RUN(0); }
uint32_t dm_online_builtin_size(const int32_t *ids, unsigned n) { (void)ids; (void)n; NOT_RUN(0); }
void *dm_online_builtin_certs(uint8_t *buf, uint32_t cap, const int32_t *ids, unsigned n) { (void)buf; (void)cap; (void)ids; (void)n; NOT_RUN((void *)0); }
int dm_hsk_socket(int type, int protocol) { (void)type; (void)protocol; NOT_RUN(-50); }
int dm_hsk_close(int host) { (void)host; NOT_RUN(-9); }
int dm_hsk_bind(const dm_hsk *s, const void *a, unsigned n) { (void)s; (void)a; (void)n; NOT_RUN(-50); }
int dm_hsk_connect(const dm_hsk *s, const void *a, unsigned n) { (void)s; (void)a; (void)n; NOT_RUN(-50); }
int dm_hsk_listen(const dm_hsk *s, int backlog) { (void)s; (void)backlog; NOT_RUN(-50); }
int dm_hsk_accept(const dm_hsk *s, void *a, unsigned *n) { (void)s; (void)a; (void)n; NOT_RUN(-50); }
int dm_hsk_name(const dm_hsk *s, void *a, unsigned *n, int peer) { (void)s; (void)a; (void)n; (void)peer; NOT_RUN(-50); }
int dm_hsk_shutdown(const dm_hsk *s, int how) { (void)s; (void)how; NOT_RUN(-50); }
int dm_hsk_setopt(const dm_hsk *s, int l, int o, const void *v, unsigned n) { (void)s; (void)l; (void)o; (void)v; (void)n; NOT_RUN(-50); }
int dm_hsk_getopt(const dm_hsk *s, int l, int o, void *v, unsigned *n) { (void)s; (void)l; (void)o; (void)v; (void)n; NOT_RUN(-50); }
long dm_hsk_send(const dm_hsk *s, const void *b, unsigned long n, int f, const void *a, unsigned al) { (void)s; (void)b; (void)n; (void)f; (void)a; (void)al; NOT_RUN(-50); }
long dm_hsk_recv(const dm_hsk *s, void *b, unsigned long n, int f, void *a, unsigned *al) { (void)s; (void)b; (void)n; (void)f; (void)a; (void)al; NOT_RUN(-50); }
short dm_hsk_events_in(int hz) { (void)hz; NOT_RUN(0); }
int dm_hsk_events_out(short h, int asked) { (void)h; (void)asked; NOT_RUN(0); }
int dm_hsk_poll(void *fds, int n, int ms) { (void)fds; (void)n; (void)ms; NOT_RUN(-50); }
int dm_hsk_getaddrinfo(const char *node, const char *service, const void *hints, void **res, int layout) { (void)node; (void)service; (void)hints; (void)res; (void)layout; NOT_RUN(4); }
void dm_hsk_freeaddrinfo(void *res) { (void)res; dm_online_stub_calls++; }
void *dm_hsk_gethostbyname(const char *name, int *herr) { (void)name; (void)herr; NOT_RUN((void *)0); }
#define TLS_STUB(name, ...) uint32_t name(__VA_ARGS__) { NOT_RUN(DM_TLS_INTERNAL); }
TLS_STUB(dm_tls_ctx_import, void *c, uint64_t *id, const void *cert, unsigned len, int f)
TLS_STUB(dm_tls_ctx_destroy, void *c)
TLS_STUB(dm_tls_create, void *c, void *ctx)
TLS_STUB(dm_tls_destroy, void *c)
TLS_STUB(dm_tls_set_socket, void *c, int fd)
TLS_STUB(dm_tls_get_socket, void *c, int *fd)
TLS_STUB(dm_tls_set_host, void *c, const char *n, unsigned len)
TLS_STUB(dm_tls_set_io_mode, void *c, int m)
TLS_STUB(dm_tls_set_option, void *c, int o, int on)
TLS_STUB(dm_tls_handshake, void *c, uint32_t *s, uint32_t *n, char *b, unsigned cap)
TLS_STUB(dm_tls_read, void *c, char *b, int *got, unsigned len, int peek)
TLS_STUB(dm_tls_write, void *c, const char *b, int *put, unsigned len)
TLS_STUB(dm_tls_pending, void *c, int *n)
TLS_STUB(dm_tls_poll, void *c, uint32_t *o, const uint32_t *i, unsigned ms)
TLS_STUB(dm_tls_last_error, void *c, uint32_t *r)
TLS_STUB(dm_tls_verify_error, void *c, uint32_t *r)
TLS_STUB(dm_tls_get_host, void *c, char *o, uint32_t *n, unsigned cap)
TLS_STUB(dm_tls_get_io_mode, void *c, int *m)
TLS_STUB(dm_tls_get_option, void *c, uint8_t *on, int o)
TLS_STUB(dm_tls_setting, void *c, int w, int set, int *v)
TLS_STUB(dm_tls_set_alpn, void *c, const uint8_t *l, unsigned len)
TLS_STUB(dm_tls_get_alpn, void *c, int *st, uint8_t *o, uint32_t *n, unsigned cap)
TLS_STUB(dm_tls_set_cert_buffer, void *c, char *b, unsigned cap)
TLS_STUB(dm_tls_cert_size, void *c, uint32_t *n)
