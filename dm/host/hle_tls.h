// nn::ssl while online play is on (hle_tls.c, docs/online.md): TLS over the host's own socket, verified against Nextendo's roots for a redirected name and against the
// system's (with the certificates the game imported) for any other. Contexts and connections are the game's objects, kept by their address; every call returns an nn::Result.
// Offline the hooks in hle_net.c and hle_offline.c never call these.
#pragma once
#include <stdint.h>

// nn::ssl results (module 123): what the host has an exact code for, and its internal error for the rest
enum {
    DM_TLS_WOULD_BLOCK = 123u | 204u << 9,   // 2123-0204: a non-blocking connection has nothing to read or cannot write yet
    DM_TLS_TIMEOUT = 123u | 205u << 9,       // 2123-0205: the wait ran out (the socket's SO_RCVTIMEO / SO_SNDTIMEO, Poll's timeout)
    DM_TLS_INTERNAL = 123u | 999u << 9,      // 2123-0999: anything else: the handshake, the certificate, the connection, a call out of order
};

uint32_t dm_tls_ctx_import(void *ctx, uint64_t *id, const void *cert, unsigned len, int format);   // ImportServerPki: format 1 PEM, 2 DER
uint32_t dm_tls_ctx_destroy(void *ctx);
uint32_t dm_tls_create(void *conn, void *ctx);
uint32_t dm_tls_destroy(void *conn);
uint32_t dm_tls_set_socket(void *conn, int fd);   // takes the game's socket over, as the ssl service does
uint32_t dm_tls_get_socket(void *conn, int *fd);
uint32_t dm_tls_set_host(void *conn, const char *name, unsigned len);
uint32_t dm_tls_set_io_mode(void *conn, int mode);   // 1 blocking, 2 non-blocking
uint32_t dm_tls_set_option(void *conn, int option, int on);   // 0 DoNotCloseSocket; the others are accepted and change nothing
uint32_t dm_tls_handshake(void *conn, uint32_t *cert_size, uint32_t *cert_count, char *cert_buf, unsigned cert_cap);
uint32_t dm_tls_read(void *conn, char *buf, int *got, unsigned len, int peek);
uint32_t dm_tls_write(void *conn, const char *buf, int *put, unsigned len);
uint32_t dm_tls_pending(void *conn, int *n);
uint32_t dm_tls_poll(void *conn, uint32_t *out, const uint32_t *in, unsigned ms);   // PollEvent: Read 1, Write 2, Except 4
uint32_t dm_tls_last_error(void *conn, uint32_t *result);
uint32_t dm_tls_get_host(void *conn, char *out, uint32_t *len, unsigned cap);
uint32_t dm_tls_get_io_mode(void *conn, int *mode);
uint32_t dm_tls_get_option(void *conn, uint8_t *on, int option);
uint32_t dm_tls_setting(void *conn, int which, int set, int *value);   // which: 0 VerifyOption, 1 SessionCacheMode, 2 RenegotiationMode; kept as set, changing nothing
uint32_t dm_tls_set_alpn(void *conn, const uint8_t *list, unsigned len);   // SetNextAlpnProto: the wire form
uint32_t dm_tls_get_alpn(void *conn, int *state, uint8_t *out, uint32_t *len, unsigned cap);   // AlpnProtoState 0 NoSupport, 1 Negotiated, 2 NoOverlap
uint32_t dm_tls_set_cert_buffer(void *conn, char *buf, unsigned cap);   // where DoHandshake(size, count) puts the server's certificate
uint32_t dm_tls_cert_size(void *conn, uint32_t *size);   // GetNeededServerCertBufferSize
uint32_t dm_tls_verify_error(void *conn, uint32_t *result);
