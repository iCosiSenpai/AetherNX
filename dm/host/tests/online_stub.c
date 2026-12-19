// Online play off, for the tests of the engine's offline paths (hle_net.c, hle_offline.c, hle_misc.c, hle_account.c): the front end turned nothing on, so dm_online() is 0
// and none of the online module (hle_online.c) may run. Each of their calls here counts in dm_online_stub_calls, which a test can check is 0.
// t_online.c tests those modules themselves.
#include "../hle_online.h"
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
