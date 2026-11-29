// nn::ssl while online play is on (hle_tls.h, docs/online.md). The ssl service of Horizon runs TLS over a socket the game hands it; here SecureTransport does, over the host
// socket behind the game's descriptor, with its I/O callbacks on that socket. It is Apple's only TLS that runs over a socket the caller already holds (Network.framework makes
// its own connections), and its ceiling, TLS 1.2, is the ssl service's in these SDKs. Deprecated by Apple, it is still in every macOS and iOS SDK the engine builds with.
// Certificates: a name redirected to Nextendo (dm_online_nextendo_tls) is verified against Nextendo's roots only (DM_NEXTENDO_CA), any other name against the system's roots
// plus the CAs the game imported (Context::ImportServerPki); the host name is always checked and verification is never turned off, whatever the game's VerifyOption says.
// The socket stays non-blocking: a blocking connection waits on it here, with the thread counted as host work (dm.h) and the socket's SO_RCVTIMEO / SO_SNDTIMEO kept.
#include "hle.h"
#include "hle_net.h"
#include "hle_net_host.h"
#include "hle_online.h"
#include "hle_tls.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <Security/Security.h>
#include <Security/SecureTransport.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"   // SecureTransport (see above)

static int64_t mono_ns(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec; }

// ---------- Certificates ----------
static size_t b64_decode(const char *in, size_t n, uint8_t *out) {   // skips whitespace and padding
    uint32_t acc = 0; int bits = 0; size_t o = 0;
    for (size_t i = 0; i < n; i++) {
        int c = (unsigned char)in[i], v;
        if (c >= 'A' && c <= 'Z') v = c - 'A';
        else if (c >= 'a' && c <= 'z') v = c - 'a' + 26;
        else if (c >= '0' && c <= '9') v = c - '0' + 52;
        else if (c == '+') v = 62;
        else if (c == '/') v = 63;
        else continue;
        acc = acc << 6 | (uint32_t)v; bits += 6;
        if (bits >= 8) { bits -= 8; out[o++] = (uint8_t)(acc >> bits); }
    }
    return o;
}
static void add_der(CFMutableArrayRef to, const uint8_t *der, size_t n) {
    CFDataRef d = CFDataCreate(NULL, der, (CFIndex)n);
    SecCertificateRef c = d ? SecCertificateCreateWithData(NULL, d) : NULL;
    if (c) { CFArrayAppendValue(to, c); CFRelease(c); }
    else LOG("[RED] ssl: a certificate of %zu bytes does not parse; left out", n);
    if (d) CFRelease(d);
}
static void add_pem(CFMutableArrayRef to, const char *text, size_t n) {   // every CERTIFICATE block
    static const char begin[] = "-----BEGIN CERTIFICATE-----", end[] = "-----END CERTIFICATE-----";
    const char *p = text, *stop = text + n;
    for (;;) {
        const char *b = memmem(p, (size_t)(stop - p), begin, sizeof begin - 1);
        if (!b) break;
        b += sizeof begin - 1;
        const char *e = memmem(b, (size_t)(stop - b), end, sizeof end - 1);
        if (!e) break;
        uint8_t *der = malloc((size_t)(e - b));
        if (der) { size_t k = b64_decode(b, (size_t)(e - b), der); if (k) add_der(to, der, k); free(der); }
        p = e + sizeof end - 1;
    }
}
// Nextendo's roots, read once from the PEM file the front end wrote (network-config's ca_pem)
static CFMutableArrayRef g_roots;
static pthread_once_t g_roots_once = PTHREAD_ONCE_INIT;
static void load_roots(void) {
    const char *path = dm_online_ca_path();
    if (!path) return;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) { LOG("[RED] ssl: Nextendo's root certificates (DM_NEXTENDO_CA) cannot be read: %s", strerror(errno)); return; }
    char *text = NULL; size_t n = 0, cap = 0;
    for (;;) {   // a PEM bundle of a few roots; 1 MiB or more is not one
        if (n == cap) {
            char *t = cap < (1u << 20) ? realloc(text, cap ? cap * 2 : 16384) : NULL;
            if (!t) { LOG("[RED] ssl: Nextendo's root certificates (DM_NEXTENDO_CA) are too large or out of memory"); free(text); close(fd); return; }
            text = t; cap = cap ? cap * 2 : 16384;
        }
        ssize_t k = read(fd, text + n, cap - n);
        if (k < 0 && errno == EINTR) continue;
        if (k < 0) { LOG("[RED] ssl: Nextendo's root certificates (DM_NEXTENDO_CA) cannot be read: %s", strerror(errno)); free(text); close(fd); return; }
        if (!k) break;
        n += (size_t)k;
    }
    close(fd);
    g_roots = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    if (g_roots && text) add_pem(g_roots, text, n);
    free(text);
    LOG("ssl: %ld of Nextendo's root certificates loaded", g_roots ? (long)CFArrayGetCount(g_roots) : 0L);
    if (g_roots && !CFArrayGetCount(g_roots)) { CFRelease(g_roots); g_roots = NULL; }
}
static CFArrayRef nextendo_roots(void) { pthread_once(&g_roots_once, load_roots); return g_roots; }

// ---------- Contexts and connections, kept by the game object's address ----------
typedef struct tls_ctx { struct tls_ctx *next; void *self; CFMutableArrayRef certs; uint64_t ids; } tls_ctx;
typedef struct tls_conn {
    struct tls_conn *next;
    void *self, *ctx;
    int refs;                   // the list's reference and each call's (g_tls_m)
    pthread_mutex_t m;          // everything below
    int host, guest_fd, nonblock, keep, sock_err;
    int64_t rcv_ns, snd_ns;
    char name[256];
    uint8_t alpn[256]; size_t nalpn;   // the game's ALPN list (wire form)
    int verify_option, session_cache, renegotiation, options;
    char *cert_buf; unsigned cert_cap;   // SetServerCertBuffer
    SSLContextRef ssl;
    int done;
    uint32_t last, verify;
    uint8_t *peek; size_t npeek, peek_off;   // what Peek read ahead
    CFDataRef leaf;             // the server's certificate, once verified
} tls_conn;
static pthread_mutex_t g_tls_m = PTHREAD_MUTEX_INITIALIZER;
static tls_ctx *g_ctxs;
static tls_conn *g_conns;

static tls_ctx *ctx_find_locked(void *self, int make) {
    for (tls_ctx *c = g_ctxs; c; c = c->next) if (c->self == self) return c;
    if (!make) return NULL;
    tls_ctx *c = calloc(1, sizeof *c);
    if (!c) return NULL;
    c->self = self; c->next = g_ctxs; g_ctxs = c;
    return c;
}
uint32_t dm_tls_ctx_import(void *ctx, uint64_t *id, const void *cert, unsigned len, int format) {
    if (id) *id = 0;
    if (!cert || !len) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&g_tls_m);
    tls_ctx *c = ctx_find_locked(ctx, 1);
    if (c && !c->certs) c->certs = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    uint32_t r = DM_TLS_INTERNAL;
    if (c && c->certs) {
        CFIndex before = CFArrayGetCount(c->certs);
        if (format == 1) add_pem(c->certs, cert, len); else add_der(c->certs, cert, len);
        if (CFArrayGetCount(c->certs) > before) { if (id) *id = ++c->ids; r = 0; }
    }
    pthread_mutex_unlock(&g_tls_m);
    return r;
}
uint32_t dm_tls_ctx_destroy(void *ctx) {
    pthread_mutex_lock(&g_tls_m);
    for (tls_ctx **p = &g_ctxs; *p; p = &(*p)->next) if ((*p)->self == ctx) {
        tls_ctx *c = *p; *p = c->next;
        if (c->certs) CFRelease(c->certs);
        free(c); break;
    }
    pthread_mutex_unlock(&g_tls_m);
    return 0;
}
static CFArrayRef ctx_certs(void *ctx) {   // a retained copy of the context's imported CAs, or NULL
    pthread_mutex_lock(&g_tls_m);
    tls_ctx *c = ctx_find_locked(ctx, 0);
    CFArrayRef a = c && c->certs && CFArrayGetCount(c->certs) ? CFArrayCreateCopy(NULL, c->certs) : NULL;
    pthread_mutex_unlock(&g_tls_m);
    return a;
}

static void conn_free(tls_conn *t) {
    if (t->ssl) { if (t->done) SSLClose(t->ssl); CFRelease(t->ssl); }
    if (t->host >= 0) close(t->host);
    if (t->leaf) CFRelease(t->leaf);
    free(t->peek);
    pthread_mutex_destroy(&t->m);
    free(t);
}
static tls_conn *conn_get(void *self) {
    pthread_mutex_lock(&g_tls_m);
    tls_conn *t = g_conns;
    while (t && t->self != self) t = t->next;
    if (t) t->refs++;
    pthread_mutex_unlock(&g_tls_m);
    return t;
}
static void conn_put(tls_conn *t) {
    pthread_mutex_lock(&g_tls_m);
    int last = !--t->refs;
    pthread_mutex_unlock(&g_tls_m);
    if (last) conn_free(t);
}
static void conn_unlink(void *self) {   // drops the list's reference: freed once no call holds it
    pthread_mutex_lock(&g_tls_m);
    tls_conn *t = NULL;
    for (tls_conn **p = &g_conns; *p; p = &(*p)->next) if ((*p)->self == self) { t = *p; *p = t->next; break; }
    int last = t && !--t->refs;
    pthread_mutex_unlock(&g_tls_m);
    if (last) conn_free(t);
}
uint32_t dm_tls_create(void *self, void *ctx) {
    conn_unlink(self);   // a second Create on the same object starts over
    tls_conn *t = calloc(1, sizeof *t);
    if (!t) return DM_TLS_INTERNAL;
    t->self = self; t->ctx = ctx; t->refs = 1; t->host = -1; t->guest_fd = -1; t->verify_option = 1;
    pthread_mutex_init(&t->m, NULL);
    pthread_mutex_lock(&g_tls_m); t->next = g_conns; g_conns = t; pthread_mutex_unlock(&g_tls_m);
    return 0;
}
uint32_t dm_tls_destroy(void *self) { conn_unlink(self); return 0; }

// ---------- Settings ----------
uint32_t dm_tls_set_socket(void *self, int fd) {
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m);
    dm_hsk h;
    uint32_t r = 0;
    if (t->ssl) r = DM_TLS_INTERNAL;   // after the handshake started, as the service refuses it
    else if (dm_sk_host_take(fd, t->keep, &h)) { LOG("[RED] ssl: descriptor %d handed to a TLS connection is not a host socket", fd); r = DM_TLS_INTERNAL; }
    else {
        if (t->host >= 0) close(t->host);
        t->host = h.host; t->guest_fd = fd; t->rcv_ns = h.rcv_ns; t->snd_ns = h.snd_ns;
    }
    if (r) t->last = r;
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return r;
}
uint32_t dm_tls_get_socket(void *self, int *fd) {
    tls_conn *t = conn_get(self);
    if (fd) *fd = -1;
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); if (fd) *fd = t->keep ? t->guest_fd : -1; pthread_mutex_unlock(&t->m);   // without DoNotCloseSocket the game's descriptor is gone
    conn_put(t);
    return 0;
}
uint32_t dm_tls_set_host(void *self, const char *name, unsigned len) {
    tls_conn *t = conn_get(self);
    if (!t || !name) { if (t) conn_put(t); return DM_TLS_INTERNAL; }
    pthread_mutex_lock(&t->m);
    size_t n = strnlen(name, len < sizeof t->name ? len : sizeof t->name - 1);
    memcpy(t->name, name, n); t->name[n] = 0;
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_get_host(void *self, char *out, uint32_t *n, unsigned cap) {
    tls_conn *t = conn_get(self);
    if (n) *n = 0;
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m);
    size_t k = strlen(t->name);
    uint32_t r = out && k < cap ? 0 : DM_TLS_INTERNAL;
    if (!r) { memcpy(out, t->name, k + 1); if (n) *n = (uint32_t)k; }
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return r;
}
uint32_t dm_tls_set_io_mode(void *self, int mode) {
    tls_conn *t = conn_get(self);
    if (!t || (mode != 1 && mode != 2)) { if (t) conn_put(t); return DM_TLS_INTERNAL; }
    pthread_mutex_lock(&t->m); t->nonblock = mode == 2; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_get_io_mode(void *self, int *mode) {
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); if (mode) *mode = t->nonblock ? 2 : 1; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
// OptionType: 0 DoNotCloseSocket, 1 GetServerCertChain, 2 SkipDefaultVerify, 3 EnableAlpn. Only the first changes anything here: the leaf is the only certificate handed out,
// default verification is never skipped, and ALPN follows the game's list (SetNextAlpnProto)
uint32_t dm_tls_set_option(void *self, int option, int on) {
    tls_conn *t = conn_get(self);
    if (!t || option < 0 || option > 31) { if (t) conn_put(t); return DM_TLS_INTERNAL; }
    pthread_mutex_lock(&t->m);
    t->options = on ? t->options | 1 << option : t->options & ~(1 << option);
    if (option == 0) t->keep = !!on;
    pthread_mutex_unlock(&t->m);
    if (option == 2 && on) LOG("ssl: the game asks to skip the default certificate verification; the host verifies all the same");
    conn_put(t);
    return 0;
}
uint32_t dm_tls_get_option(void *self, uint8_t *on, int option) {
    tls_conn *t = conn_get(self);
    if (!t || option < 0 || option > 31) { if (t) conn_put(t); return DM_TLS_INTERNAL; }
    pthread_mutex_lock(&t->m); if (on) *on = (uint8_t)(t->options >> option & 1); pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
// The setting a game reads back is the one it set: VerifyOption, SessionCacheMode, RenegotiationMode (which = 0, 1, 2)
uint32_t dm_tls_setting(void *self, int which, int set, int *value) {
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m);
    int *f = which == 0 ? &t->verify_option : which == 1 ? &t->session_cache : &t->renegotiation;
    if (set) *f = *value; else if (value) *value = *f;
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_set_alpn(void *self, const uint8_t *list, unsigned len) {
    tls_conn *t = conn_get(self);
    if (!t || len > sizeof t->alpn || (len && !list)) { if (t) conn_put(t); return DM_TLS_INTERNAL; }
    pthread_mutex_lock(&t->m); if (len) memcpy(t->alpn, list, len); t->nalpn = len; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
// AlpnProtoState: 0 NoSupport, 1 Negotiated, 2 NoOverlap
uint32_t dm_tls_get_alpn(void *self, int *state, uint8_t *out, uint32_t *n, unsigned cap) {
    if (state) *state = 0;
    if (n) *n = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m);
    if (t->ssl && t->done) {
        CFArrayRef got = NULL;
        if (!SSLCopyALPNProtocols(t->ssl, &got) && got && CFArrayGetCount(got)) {
            char p[256];
            if (CFStringGetCString(CFArrayGetValueAtIndex(got, 0), p, sizeof p, kCFStringEncodingUTF8) && strlen(p) <= cap && out) {
                memcpy(out, p, strlen(p)); if (n) *n = (uint32_t)strlen(p); if (state) *state = 1;
            }
        } else if (state) *state = t->nalpn ? 2 : 0;
        if (got) CFRelease(got);
    }
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_set_cert_buffer(void *self, char *buf, unsigned cap) {
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); t->cert_buf = buf; t->cert_cap = cap; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_cert_size(void *self, uint32_t *n) {
    tls_conn *t = conn_get(self);
    if (n) *n = 0;
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); if (n && t->leaf) *n = (uint32_t)CFDataGetLength(t->leaf); pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}

// ---------- The socket under the TLS records ----------
// Reads never wait (a blocking Read waits outside the context's lock, so a Write of another thread is not held up); writes of a blocking connection wait for room up to
// SO_SNDTIMEO, those of a nonblocking one never (SSLWrite keeps what the socket did not take and sends it at the next call)
static OSStatus io_read(SSLConnectionRef c, void *data, size_t *len) {
    tls_conn *t = (tls_conn *)c; size_t want = *len, got = 0;
    while (got < want) {
        ssize_t r = recv(t->host, (char *)data + got, want - got, 0);
        if (r > 0) { got += (size_t)r; continue; }
        *len = got;
        if (!r) return errSSLClosedGraceful;
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return errSSLWouldBlock;
        t->sock_err = errno;
        return errSSLClosedAbort;
    }
    *len = got;
    return noErr;
}
static OSStatus io_write(SSLConnectionRef c, const void *data, size_t *len) {
    tls_conn *t = (tls_conn *)c; size_t want = *len, put = 0;
    while (put < want) {
        ssize_t r = send(t->host, (const char *)data + put, want - put, 0);
        if (r >= 0) { put += (size_t)r; continue; }
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            if (t->nonblock) { *len = put; return errSSLWouldBlock; }   // the game's nonblocking connection never waits here, with the connection's lock held
            int w = dm_hsk_wait(t->host, POLLOUT, t->snd_ns);
            if (w > 0) continue;
            *len = put;
            return w ? errSSLClosedAbort : errSSLWouldBlock;
        }
        t->sock_err = errno;
        *len = put;
        return errSSLClosedAbort;
    }
    *len = put;
    return noErr;
}

// ---------- Handshake ----------
static int verify_peer(tls_conn *t) {   // t->m held
    SecTrustRef trust = NULL;
    if (SSLCopyPeerTrust(t->ssl, &trust) || !trust) { LOG("[RED] ssl: %s sent no certificate to verify", t->name); return 0; }
    int nextendo = dm_online_nextendo_tls(t->name), ok = 0;
    CFStringRef host = CFStringCreateWithCString(NULL, t->name, kCFStringEncodingUTF8);
    SecPolicyRef policy = SecPolicyCreateSSL(true, host);
    if (policy) SecTrustSetPolicies(trust, policy);
    CFArrayRef anchors = nextendo ? nextendo_roots() : ctx_certs(t->ctx);
    if (nextendo && !anchors) LOG("[RED] ssl: %s goes to Nextendo, but none of its root certificates were given (DM_NEXTENDO_CA): not trusted", t->name);
    else if (policy) {
        if (anchors) { SecTrustSetAnchorCertificates(trust, anchors); SecTrustSetAnchorCertificatesOnly(trust, nextendo); }
        CFErrorRef err = NULL;
        dm_host_work++;   // may fetch an intermediate certificate
        ok = SecTrustEvaluateWithError(trust, &err);
        dm_host_work--;
        if (!ok) {
            char why[256] = "";
            if (err) { CFStringRef d = CFErrorCopyDescription(err); if (d) { CFStringGetCString(d, why, sizeof why, kCFStringEncodingUTF8); CFRelease(d); } }
            LOG("ssl: %s's certificate is not trusted by %s: %s", t->name, nextendo ? "Nextendo's roots" : "the system's roots", why);
        } else {
            CFArrayRef chain = SecTrustCopyCertificateChain(trust);
            if (chain && CFArrayGetCount(chain)) t->leaf = SecCertificateCopyData((SecCertificateRef)CFArrayGetValueAtIndex(chain, 0));
            if (chain) CFRelease(chain);
        }
        if (err) CFRelease(err);
    }
    if (anchors && !nextendo) CFRelease(anchors);
    if (policy) CFRelease(policy);
    if (host) CFRelease(host);
    CFRelease(trust);
    return ok;
}
static uint32_t handshake_step(tls_conn *t) {   // t->m held
    if (t->verify) return t->verify;   // a refused certificate ends the connection: another SSLHandshake would resume past the check and finish it unverified
    if (t->done) return 0;
    if (t->host < 0) { LOG("[RED] ssl: a handshake without a socket (SetSocketDescriptor)"); return DM_TLS_INTERNAL; }
    if (!t->ssl) {
        if (!t->name[0]) {   // no SetHostName: the name the game last resolved to the peer's address (hle_online.c)
            struct sockaddr_in peer; socklen_t len = sizeof peer;
            if (!getpeername(t->host, (struct sockaddr *)&peer, &len)) dm_online_sni(peer.sin_addr.s_addr, t->name, sizeof t->name);
        }
        if (!t->name[0]) { LOG("[RED] ssl: a connection with no host name and an address no name resolved to: its certificate cannot be verified"); return DM_TLS_INTERNAL; }
        t->ssl = SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
        if (!t->ssl) return DM_TLS_INTERNAL;
        SSLSetIOFuncs(t->ssl, io_read, io_write);
        SSLSetConnection(t->ssl, t);
        SSLSetProtocolVersionMin(t->ssl, kTLSProtocol12);
        SSLSetPeerDomainName(t->ssl, t->name, strlen(t->name));
        SSLSetSessionOption(t->ssl, kSSLSessionOptionBreakOnServerAuth, true);
        uint8_t alpn[256]; size_t na = dm_online_alpn(t->name, t->alpn, t->nalpn, alpn, sizeof alpn);
        if (na) {
            CFMutableArrayRef list = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
            for (size_t i = 0; list && i < na && i + 1 + alpn[i] <= na; i += 1 + alpn[i]) {
                CFStringRef p = CFStringCreateWithBytes(NULL, alpn + i + 1, alpn[i], kCFStringEncodingASCII, false);
                if (p) { CFArrayAppendValue(list, p); CFRelease(p); }
            }
            if (list) { SSLSetALPNProtocols(t->ssl, list); CFRelease(list); }
        }
    }
    for (;;) {
        OSStatus st = SSLHandshake(t->ssl);
        if (st == errSSLPeerAuthCompleted) {
            if (!verify_peer(t)) { t->verify = DM_TLS_INTERNAL; return DM_TLS_INTERNAL; }
            continue;
        }
        if (st == noErr) { t->done = 1; LOG("ssl: TLS with %s (%s)", t->name, dm_online_nextendo_tls(t->name) ? "Nextendo" : "direct"); return 0; }
        if (st == errSSLWouldBlock) return DM_TLS_WOULD_BLOCK;
        LOG("ssl: the handshake with %s failed (OSStatus %d%s%s)", t->name, (int)st, t->sock_err ? ", " : "", t->sock_err ? strerror(t->sock_err) : "");
        return DM_TLS_INTERNAL;
    }
}
// Waits for the socket after a would-block step of a blocking connection: 0 ready, else the result to return. *start is when the call began, for the timeout
static uint32_t wait_more(int host, short ev, int64_t timeout_ns, int64_t start) {
    int64_t left = 0;
    if (timeout_ns) { left = timeout_ns - (mono_ns() - start); if (left <= 0) return DM_TLS_TIMEOUT; }
    int w = dm_hsk_wait(host, ev, left);
    return w > 0 ? 0 : w ? DM_TLS_INTERNAL : DM_TLS_TIMEOUT;
}
static void set_last(tls_conn *t, uint32_t r) { if (r) { pthread_mutex_lock(&t->m); t->last = r; pthread_mutex_unlock(&t->m); } }

uint32_t dm_tls_handshake(void *self, uint32_t *cert_size, uint32_t *cert_count, char *cert_buf, unsigned cert_cap) {
    if (cert_size) *cert_size = 0;
    if (cert_count) *cert_count = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    int64_t start = mono_ns();
    uint32_t r;
    for (;;) {
        pthread_mutex_lock(&t->m);
        r = handshake_step(t);
        int host = t->host, nb = t->nonblock; int64_t to = t->rcv_ns;
        if (!r && (cert_size || cert_count) && t->leaf) {   // the server's certificate into the game's buffer (this call's or SetServerCertBuffer's)
            char *buf = cert_buf ? cert_buf : t->cert_buf; unsigned cap = cert_buf ? cert_cap : t->cert_cap;
            CFIndex n = CFDataGetLength(t->leaf);
            if (buf && (CFIndex)cap >= n) { memcpy(buf, CFDataGetBytePtr(t->leaf), (size_t)n); if (cert_size) *cert_size = (uint32_t)n; if (cert_count) *cert_count = 1; }
            else if (buf) LOG("ssl: the server certificate of %s (%ld bytes) does not fit the game's %u-byte buffer", t->name, (long)n, cap);
        }
        pthread_mutex_unlock(&t->m);
        if (r != DM_TLS_WOULD_BLOCK || nb) break;
        if ((r = wait_more(host, POLLIN, to, start))) break;
    }
    set_last(t, r);
    conn_put(t);
    return r;
}

// ---------- Data ----------
uint32_t dm_tls_read(void *self, char *buf, int *got, unsigned len, int peek) {
    if (got) *got = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    int64_t start = mono_ns();
    uint32_t r = 0; size_t n = 0;
    for (;;) {
        pthread_mutex_lock(&t->m);
        if (!t->done) { pthread_mutex_unlock(&t->m); r = DM_TLS_INTERNAL; break; }
        if (t->npeek) {
            n = len < t->npeek ? len : t->npeek;
            if (n) memcpy(buf, t->peek + t->peek_off, n);
            if (!peek) { t->peek_off += n; t->npeek -= n; if (!t->npeek) { free(t->peek); t->peek = NULL; t->peek_off = 0; } }
            pthread_mutex_unlock(&t->m); break;
        }
        size_t done = 0;
        OSStatus st = len ? SSLRead(t->ssl, buf, len, &done) : noErr;
        if (peek && done) { t->peek = malloc(done); if (t->peek) { memcpy(t->peek, buf, done); t->npeek = done; t->peek_off = 0; } }
        int host = t->host, nb = t->nonblock, err = t->sock_err; int64_t to = t->rcv_ns;
        pthread_mutex_unlock(&t->m);
        if (done || st == noErr) { n = done; break; }
        if (st == errSSLClosedGraceful || st == errSSLClosedNoNotify) { n = 0; break; }   // the peer closed: the end of the stream
        if (st != errSSLWouldBlock) { LOG("ssl: reading from %s failed (OSStatus %d%s%s)", t->name, (int)st, err ? ", " : "", err ? strerror(err) : ""); r = DM_TLS_INTERNAL; break; }
        if (nb) { r = DM_TLS_WOULD_BLOCK; break; }
        if ((r = wait_more(host, POLLIN, to, start))) break;
    }
    if (got) *got = r ? (peek ? 0 : -1) : (int)n;   // the SDK's Read / Write answer -1 with a failure, its Peek leaves 0
    set_last(t, r);
    conn_put(t);
    return r;
}
uint32_t dm_tls_write(void *self, const char *buf, int *put, unsigned len) {
    if (put) *put = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    int64_t start = mono_ns();
    uint32_t r = 0; size_t sent = 0;
    while (sent < len || !len) {
        pthread_mutex_lock(&t->m);
        if (!t->done) { pthread_mutex_unlock(&t->m); r = DM_TLS_INTERNAL; break; }
        size_t done = 0;
        OSStatus st = SSLWrite(t->ssl, buf + sent, len - sent, &done);
        sent += done;
        int host = t->host, nb = t->nonblock, err = t->sock_err; int64_t to = t->snd_ns;
        pthread_mutex_unlock(&t->m);
        if (st == noErr) { if (!len) break; continue; }
        if (st != errSSLWouldBlock) { LOG("ssl: writing to %s failed (OSStatus %d%s%s)", t->name, (int)st, err ? ", " : "", err ? strerror(err) : ""); r = DM_TLS_INTERNAL; break; }
        if (sent) break;   // part of it went: the game sends the rest
        if (nb) { r = DM_TLS_WOULD_BLOCK; break; }
        if ((r = wait_more(host, POLLOUT, to, start))) break;
    }
    if (put) *put = r ? -1 : (int)sent;
    set_last(t, r);
    conn_put(t);
    return r;
}
uint32_t dm_tls_pending(void *self, int *n) {
    if (n) *n = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m);
    size_t b = 0;
    if (t->ssl && t->done) SSLGetBufferedReadSize(t->ssl, &b);
    if (n) *n = (int)(b + t->npeek);
    pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_poll(void *self, uint32_t *out, const uint32_t *in, unsigned ms) {
    if (out) *out = 0;
    tls_conn *t = conn_get(self);
    if (!t) return DM_TLS_INTERNAL;
    uint32_t want = in ? *in : 0, got = 0;
    pthread_mutex_lock(&t->m);
    size_t b = t->npeek;
    if (t->ssl && t->done) { size_t k = 0; SSLGetBufferedReadSize(t->ssl, &k); b += k; }
    int host = t->host;
    pthread_mutex_unlock(&t->m);
    if (want & 1 && b) got |= 1;   // records already decrypted are readable whatever the socket says
    uint32_t r = 0;
    if (host >= 0) {
        int64_t start = mono_ns(), limit = (int64_t)ms * 1000000;
        for (;;) {
            int64_t left = limit - (mono_ns() - start);
            struct pollfd p = {host, (short)((want & 1 ? POLLIN : 0) | (want & 2 ? POLLOUT : 0)), 0};
            int k = dm_hsk_poll(&p, 1, got || left <= 0 ? 0 : left > 100000000 ? 100 : (int)((left + 999999) / 1000000));
            if (k < 0) { r = DM_TLS_INTERNAL; break; }
            if (p.revents & POLLIN) got |= want & 1;
            if (p.revents & POLLOUT) got |= want & 2;
            if (p.revents & (POLLERR | POLLHUP | POLLNVAL)) got |= (want & 4) | (want & 1);   // a closed peer reads as the end of the stream
            if (got || left <= 0) break;
        }
    }
    if (out) *out = got;
    if (!r && !got) r = DM_TLS_TIMEOUT;
    set_last(t, r);
    conn_put(t);
    return r;
}
uint32_t dm_tls_last_error(void *self, uint32_t *result) {
    tls_conn *t = conn_get(self);
    if (result) *result = 0;
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); if (result) *result = t->last; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
uint32_t dm_tls_verify_error(void *self, uint32_t *result) {
    tls_conn *t = conn_get(self);
    if (result) *result = 0;
    if (!t) return DM_TLS_INTERNAL;
    pthread_mutex_lock(&t->m); if (result) *result = t->verify; pthread_mutex_unlock(&t->m);
    conn_put(t);
    return 0;
}
