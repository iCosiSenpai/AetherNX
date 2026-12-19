// Online play through Nextendo Network (docs/online.md): what the front end hands the engine for one run, the name rules inside the emulated system and the account's
// id token. Off unless the front end turned it on for this run: then every caller keeps the offline behaviour it had (hle_net.c, hle_account.c, hle_offline.c, hle_misc.c).
#pragma once
#include <stddef.h>
#include <stdint.h>

// The run's settings, read once from the launch environment (dm_online_init): DM_ONLINE=nextendo with the game token turns online play on.
// DM_NEXTENDO_TOKEN    the nx2 game token (24 hours) Studio got with the player's sign-in; never logged. It stays in the environment for the next program of a
//                      multi-program application (oe::ExecuteProgram starts it with this environment)
// DM_NEXTENDO_PID      the account's PID: the network service account id the game sees
// DM_NEXTENDO_NSA      optional, 16 hex digits: the BAAS user id to present instead (Animal Crossing: New Horizons, which Nextendo matches with real consoles by it)
// DM_NEXTENDO_NAME     the Nextendo user name, the nickname the game shows
// DM_NEXTENDO_SERVER   the host every redirected name goes to (network-config's server_host; default nex.nextendo.network)
// DM_NEXTENDO_NAT      the second address, for nncs2 and the hosts listed with it (network-config's nat_host; default nat.nextendo.network)
// DM_NEXTENDO_CA       a PEM file with Nextendo's root certificates (network-config's ca_pem), the only roots TLS to a redirected name is verified against
// DM_NEXTENDO_VERSION  the game's display version for the id token's tv claim, when the game's own control data has none
void dm_online_init(void);
int dm_online(void);   // 1: online play is on for this run
uint64_t dm_online_pid(void);
uint64_t dm_online_nsa(void);   // what GetNetworkServiceAccountId answers: DM_NEXTENDO_NSA when set, else the PID
const char *dm_online_name(void);   // the Nextendo user name; NULL when online play is off or none was given
const char *dm_online_ca_path(void);   // DM_NEXTENDO_CA; NULL when none was given

// Where a host name of the emulated system goes. The order is the Nextendo emulators': a literal address as is, Nextendo's rules for the Nintendo namespace, then the real DNS
enum { DM_ONLINE_DIRECT = 0, DM_ONLINE_SERVER = 1, DM_ONLINE_NAT = 2 };
int dm_online_route(const char *host);
// IPv4 addresses (in network byte order) for a host name inside the emulated system, at most max: the count, or a negative EAI_* code of the Horizon resolver
// (EAI_NONAME -8 → 8, returned as -8). A redirected name is remembered against the address it went to (dm_online_sni), as the SNI of a connection made by address
int dm_online_resolve(const char *host, uint32_t *addrs, int max);
// Remembers a name the host's DNS resolved (hle_net_resolve.c, a name outside Nextendo's rules) against its addresses, as dm_online_resolve does, for dm_online_sni
void dm_online_remember(const char *host, const uint32_t *addrs, int n);
// The host name to send as SNI for a TLS connection to addr (network byte order) when the game named none: the last name resolved to that address; 0 if none
int dm_online_sni(uint32_t addr, char *host, size_t cap);
// Nextendo's root certificate number i as DER (DM_NEXTENDO_CA, loaded once and kept for the run): 1 with *der and *len set, 0 past the last one or with online play off
int dm_online_root(int i, const uint8_t **der, uint32_t *len);
// Whether TLS to this host name is verified against Nextendo's roots (a redirected name) instead of the system's
int dm_online_nextendo_tls(const char *host);
// The ALPN list for a redirected TLS connection: what the game offers, but h2 only on hosts with npln or gs.nintendo.net (NPLN is gRPC over HTTP/2) and http/1.1 otherwise
// (NEX carries PRUDP in a WebSocket, which needs HTTP/1.1's upgrade). in / out are the wire form (length-prefixed names); returns out's length
size_t dm_online_alpn(const char *host, const uint8_t *in, size_t in_len, uint8_t *out, size_t cap);

// The host's IPv4 address on the interface its route to the internet takes, and that interface's mask (NULL to skip): 0, or -1 when the host has no IPv4 route
int dm_online_ipv4(uint32_t *addr, uint32_t *mask);
// Online play keeps to the servers' rules: with it on, no mod (code or RomFS) and no cheat runs, since Nextendo bans altered play (docs/online.md). Called first thing in
// main, before the loading reads DM_ROMFS_OVERLAY for code mods; main also leaves dm_cheats_init out. Returns dm_online().
int dm_online_rules(void);
// The application's display version (hle_sdk16.c; empty when control data and profile have none), for the id token's tv claim
void dm_display_version(char v[16]);

// The BAAS id_token the game hands its server (NEX LoginEx extra data, NPLN's IssueToken / CreateUser): a JWT signed RS256 with a key made for this run, carrying the nx2
// token in its nnex claim and the game's version in tv. Writes the token and a NUL; returns its length, 0 when online play is off or it did not fit
size_t dm_online_id_token(char *out, size_t cap);

// nn::ssl::BuiltInManager while online play is on. Nextendo's guide: a game that runs its gRPC TLS in its own OpenSSL, as Mario Kart World does, reads its authorities from
// its built-in certificates (GetBuiltInCertificates), "so serve ca_pem there too". The built-in store is then Nextendo's roots (DM_NEXTENDO_CA, as DER), all trusted:
// with CaCertificateId All (-1) in ids, one entry per root; otherwise one entry per id asked, in order, each with the next root in turn.
// The answer is the ssl service's layout with its offsets made addresses, as the SDK hands it over: 0x18-byte entries (s32 id, s32 status, u64 size, data address), an end
// entry (id All, status Invalid, size 0, no data), then the certificates. The service gives the count apart; the end entry is this engine's, for a caller that asked for All,
// and was not checked against a game (docs/online.md)
uint32_t dm_online_builtin_size(const int32_t *ids, unsigned n);   // the buffer GetBuiltInCertificates needs; 0 when online play is off or no root was given
void *dm_online_builtin_certs(uint8_t *buf, uint32_t cap, const int32_t *ids, unsigned n);   // fills buf: its first entry, or NULL (off, no root, buf too small)

// For the unit tests (dm/host/tests/t_online.c): settings from a list of KEY=VALUE strings instead of the environment, and a fixed clock and randomness
void dm_online_init_from(const char *const *env, int count);
void dm_online_test_clock(int64_t unix_seconds, uint64_t seed);
