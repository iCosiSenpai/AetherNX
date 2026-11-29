// Local wireless (nn::ldn) over the local network, when the front end turned it on for the run (DM_LDN=lan; hle_ldn.c, docs/online.md).
// The socket layer (hle_net.c) carries the game's UDP on the network's own addresses (169.254.X.0/24) through it. Addresses are IPv4 in host order.
#pragma once
#include <stddef.h>
#include <stdint.h>
int dm_ldn(void);                  // 1 when local wireless is on for the run
uint32_t dm_ldn_self(void);        // this console's address on the network it created or joined; 0 when it is in none
int dm_ldn_route(uint32_t addr);   // 1 when a datagram to addr goes through the network: its subnet, its broadcast or 255.255.255.255, while this console is in one
// Sends one datagram to the node with address dst, or to every other node for a broadcast; 0, or a negative FreeBSD errno (ENETUNREACH when no node has that address)
int dm_ldn_send(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport, const void *data, size_t n);
// hle_net.c: a datagram from another node, for the local UDP socket that would receive it on a real network (dropped when none does or its queue is full)
void dm_sk_ldn_deliver(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport, const void *data, size_t n);
