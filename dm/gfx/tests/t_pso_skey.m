// Serializable pipeline key unit tests: the pso_skey hex round trip is byte-identical; tampering / wrong length / illegal characters are detected (expectations given directly by construction).
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stddef.h>
#include <stdlib.h>
#include "../nvn/nvn_obj.h"
@interface NvShader : NSObject { @public int stage; char key[24]; } @end
@implementation NvShader @end
#include "../nvn/nvn_pso_skey.h"

// A key with arbitrary bytes everywhere a live draw can have any value, and in-range values where pso_skey_valid allows only those (formats, streams, lmap, flags)
static void fill(pso_key *k, unsigned seed) {
    memset(k, 0, sizeof *k);
    for (size_t i = 0; i < sizeof *k; i++) ((unsigned char *)k)[i] = (unsigned char)(seed + i * 13);
    static const uint32_t cf[] = {0, 70, 80, 92, 115, 13, 25, 553}, ds[][2] = {{0, 0}, {252, 0}, {250, 253}, {260, 260}, {0, 253}};
    for (int i = 0; i < 8; i++) { k->cfmt[i] = cf[(seed + (unsigned)i) % 8]; k->lmap[i] = (seed + (unsigned)i) % 3 ? (uint8_t)((seed + (unsigned)i) % 8) : 0xff; }
    k->dfmt = ds[seed % 5][0]; k->sfmt = ds[seed % 5][1]; k->samples = (uint32_t[]){1, 2, 4}[seed % 3];
    for (int i = 0; i < 16; i++) { k->attr[i].stream = (seed + (unsigned)i) % 16; k->attr_hi[i].stream = (seed * 3 + (unsigned)i) % 16; }
    k->atest = seed & 1; k->logic = seed >> 1 & 1; k->early_read_only = 0; k->pool_mark_off = 0; k->sparse = 0;
    k->vs = (void *)1; k->fs = (void *)2; k->fsfn = (void *)3;
    k->atest = seed & 1; k->logic = (seed >> 1) & 1; k->border = seed & 1;
    k->early_read_only = 0; k->pool_mark_off = 0; k->sparse = 0;
    k->bias_clamp = 0; k->sb_checked = 0; k->pso_pad[0] = 0; k->pso_pad[1] = 0;
}

int main(void) {
    for (unsigned seed = 1; seed <= 3; seed++) {
        pso_key k; fill(&k, seed); k.early_read_only = seed == 2; k.pool_mark_off = seed == 3; k.sparse = seed == 1; k.sb_checked = seed == 2; pso_key_norm(&k, seed & 1);   // keys are made normalized (pso_key_fill), and a parse normalizes
        NvShader *vs = [NvShader new], *fs = [NvShader new];
        vs->stage = seed & 1 ? 0 : 4; fs->stage = 1;   // a vertex or a tessellated draw's domain shader, and a fragment shader
        snprintf(vs->key, sizeof vs->key, "vs-%u", seed); snprintf(fs->key, sizeof fs->key, "fs-%u", seed);
        pso_fz_desc fz = {.kind = 1, .fbmask = 0xa5};
        for (int i = 0; i < 32; i++) fz.fx[i] = (int8_t)(i % 9 - 1);
        pso_skey a, b; char hex[sizeof a * 2 + 1];
        pso_skey_from(&k, vs, fs, seed & 1, &fz, &a); pso_skey_hex(&a, hex);
        assert(pso_skey_parse(hex, &b) == 0); assert(memcmp(&a, &b, sizeof a) == 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
        size_t cm = 2 * (offsetof(pso_skey, k) + offsetof(pso_key, chmask));   // a digit of the channel mask, which takes any value
        hex[cm] = hex[cm] == '0' ? '1' : '0'; assert(pso_skey_parse(hex, &b) == 0); assert(memcmp(&a, &b, sizeof a) != 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
        assert(pso_skey_parse(hex + 1, &b) == -1); hex[0] = 'g'; assert(pso_skey_parse(hex, &b) == -1);
    }
    // A prewarm row written before pso_key.atest: the key without its last fields parses with the alpha test and the logic operation off
    {
        pso_key k; fill(&k, 9); k.atest = 1; k.logic = 1; pso_key_norm(&k, 0);
        NvShader *vs = [NvShader new]; snprintf(vs->key, sizeof vs->key, "vs-a");
        pso_skey a, b; char hex[sizeof a * 2 + 1];
        pso_skey_from(&k, vs, nil, 0, NULL, &a); pso_skey_hex(&a, hex);
        size_t old = offsetof(pso_skey, k) + offsetof(pso_key, atest); hex[2 * old] = 0;
        assert(pso_skey_parse(hex, &b) == 0); assert(b.k.atest == 0 && b.k.logic == 0);
        memset((uint8_t *)&a + old, 0, sizeof a - old); assert(memcmp(&a, &b, sizeof a) == 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
    }
    // A row written before pso_key.attr_hi (NVN2's vertex attributes 16 to 31): they read as 0, the fields before them stay
    {
        pso_key k; fill(&k, 11); k.atest = 1; k.logic = 1; pso_key_norm(&k, 0);
        NvShader *vs = [NvShader new]; snprintf(vs->key, sizeof vs->key, "vs-h");
        pso_skey a, b; char hex[sizeof a * 2 + 1];
        pso_skey_from(&k, vs, nil, 0, NULL, &a); pso_skey_hex(&a, hex);
        size_t old = offsetof(pso_skey, k) + offsetof(pso_key, attr_hi); hex[2 * old] = 0;
        assert(pso_skey_parse(hex, &b) == 0); assert(b.k.atest == 1 && b.k.logic == 1);
        memset((uint8_t *)&a + old, 0, sizeof a - old); assert(memcmp(&a, &b, sizeof a) == 0);   // NOLINT(bugprone-suspicious-memory-comparison): the key is defined byte by byte, padding included: pso_skey_from clears it and its hex form is every byte
    }
    // A row written before the border specialization keeps its high attributes and prewarms the no-correction pipeline. Live draws needing corrections have a different key.
    {
        pso_key k; fill(&k, 13); pso_key_norm(&k, 0);
        NvShader *vs = [NvShader new]; snprintf(vs->key, sizeof vs->key, "vs-b");
        pso_skey a, b; char hex[sizeof a * 2 + 1];
        pso_skey_from(&k, vs, nil, 0, NULL, &a); pso_skey_hex(&a, hex);
        size_t old = offsetof(pso_skey, k) + offsetof(pso_key, border); hex[2 * old] = 0;
        assert(pso_skey_parse(hex, &b) == 0 && b.k.border == 0 && b.k.early_read_only == 0);
        memset((uint8_t *)&a + old, 0, sizeof a - old); assert(memcmp(&a, &b, sizeof a) == 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
        a.k.border = 1; assert(memcmp(&a, &b, sizeof a) != 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
    }
    // pso_key_attr: attribute 16 is the first of the high table
    {
        pso_key k; memset(&k, 0, sizeof k); k.attr[3].fmt = 7; k.attr_hi[0].fmt = 9;
        assert(pso_key_attr(&k, 3).fmt == 7 && pso_key_attr(&k, 16).fmt == 9 && pso_key_attr(&k, 17).fmt == 0);
    }
    // pso_key_norm: blend factors of a target that does not blend, and the mask / blend bit of a target a normal pass lacks, are not part of the key; a merged pass keeps
    // the mask and blend bits (they index logical targets through lmap)
    {
        NvShader *vs = [NvShader new]; snprintf(vs->key, sizeof vs->key, "vs-n");
        pso_key k1; memset(&k1, 0, sizeof k1); k1.cfmt[0] = 80; k1.cfmt[1] = 80; k1.blend_en = 1; k1.chmask = 0xff;
        k1.blend[0].src_rgb = 1; k1.blend[0].dst_rgb = 2;
        pso_key k2 = k1; k2.blend[1].src_rgb = 7; k2.blend[3].dst_a = 5; k2.blend_en |= 1u << 5; k2.chmask |= 0xfu << 20;
        pso_skey a, b; char ha[sizeof a * 2 + 1], hb[sizeof b * 2 + 1];
        pso_skey_from(&k1, vs, nil, 0, NULL, &a); pso_skey_from(&k2, vs, nil, 0, NULL, &b); assert(memcmp(&a, &b, sizeof a) != 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
        pso_skey_hex(&a, ha); pso_skey_hex(&b, hb); assert(pso_skey_parse(ha, &a) == 0 && pso_skey_parse(hb, &b) == 0);
        assert(memcmp(&a, &b, sizeof a) == 0 && a.k.blend[0].src_rgb == 1 && a.k.blend[0].dst_rgb == 2 && a.k.chmask == 0xff && a.k.blend_en == 1);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
        pso_skey_from(&k2, vs, nil, 1, NULL, &b); pso_skey_hex(&b, hb); assert(pso_skey_parse(hb, &b) == 0);
        assert(b.k.chmask == (0xffu | 0xfu << 20) && b.k.blend_en == (1u | 1u << 5) && b.k.blend[1].src_rgb == 0 && b.k.blend[3].dst_a == 0);
    }
    // Native meshes preserve their render state without serializing function pointers.
    {
        NvShader *ms = [NvShader new], *fs = [NvShader new];
        ms->stage = 4; fs->stage = 1; memcpy(ms->key, "mesh", 5); memcpy(fs->key, "frag", 5);
        pso_key k = {.cfmt = {80, 0, 92}, .dfmt = 252, .samples = 4, .blend_en = 1, .chmask = 0xf0f, .a2c = 1};
        k.blend[0].src_rgb = 1; k.blend[0].dst_rgb = 2;
        pso_key_norm(&k, 0);
        pso_skey stable, parsed; char hex[sizeof stable * 2 + 1], roundtrip[sizeof parsed * 2 + 1];
        pso_skey_from(&k, ms, fs, 0, NULL, &stable); pso_skey_hex(&stable, hex);
        assert(pso_mesh_skey_parse(hex, &parsed) == 0);
        pso_skey_hex(&parsed, roundtrip);
        assert(!strcmp(hex, roundtrip));
        stable.vs_stage = 7; pso_skey_hex(&stable, hex);
        assert(pso_mesh_skey_parse(hex, &parsed) == 0 && parsed.vs_stage == 4);
        stable.vs_stage = 4;
        stable.k.attr_hi[0].fmt = 7; pso_skey_hex(&stable, hex);
        assert(pso_mesh_skey_parse(hex, &parsed) == 0 && !parsed.k.attr_hi[0].fmt);
        stable.k.attr_hi[0].fmt = 0;
        stable.vs_stage = 0; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.vs_stage = 4;
        stable.fs_stage = 3; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.fs_stage = 1;
        stable.fz = 1; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.fz = 0;
        stable.k.vs = (void *)1; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.vs = NULL;
        stable.k.dfmt = 80; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.dfmt = 252;
        stable.k.cfmt[0] = PSO_D32; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.cfmt[0] = 130; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.cfmt[0] = 80;
        pso_skey_from(&k, ms, nil, 0, NULL, &stable); pso_skey_hex(&stable, hex);
        assert(pso_mesh_skey_parse(hex, &parsed) == 0 && !parsed.fs[0]);
        assert(pso_mesh_skey_parse(hex + 1, &parsed) < 0);
        stable.k.bias_clamp = 1; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.bias_clamp = 0;
        stable.k.sb_checked = 2; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.sb_checked = 0;
        stable.k.pso_pad[0] = 1; pso_skey_hex(&stable, hex); assert(pso_mesh_skey_parse(hex, &parsed) < 0);
        stable.k.pso_pad[0] = 0;
    }
    // Non-zero struct padding and unknown flag values are rejected; dirty blend_st upper padding bits are cleared by normalization.
    {
        NvShader *vs = [NvShader new]; snprintf(vs->key, sizeof vs->key, "vs-p");
        pso_key k; memset(&k, 0, sizeof k); k.cfmt[0] = 80; k.blend_en = 1; k.chmask = 0xf;
        k.blend[0].src_rgb = 1; k.blend[0].dst_rgb = 2;
        pso_skey base, bad, parsed; char hex[sizeof base * 2 + 1];
        pso_skey_from(&k, vs, nil, 0, NULL, &base);
        for (uint8_t bc = 1; bc <= 3; bc++) {
            pso_skey ok = base; ok.k.bias_clamp = bc; pso_skey_hex(&ok, hex);
            assert(pso_skey_parse(hex, &parsed) == 0 && parsed.k.bias_clamp == bc);
        }
        {
            NvShader *fs = [NvShader new]; snprintf(fs->key, sizeof fs->key, "fs-noop"); fs->stage = 1;
            pso_key kb = k; kb.bias_clamp = 1;
            pso_skey skb; pso_skey_from(&kb, vs, fs, 0, NULL, &skb);
            assert(skb.fs[0] == 0 && skb.fs_stage == 0 && skb.k.bias_clamp == 1);
        }
        bad = base; bad.k.bias_clamp = 4; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.sb_checked = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.pso_pad[0] = 1; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.pso_pad[1] = 1; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.sparse = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.early_read_only = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.pool_mark_off = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.border = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.atest = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.k.logic = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.merged = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        bad = base; bad.fz = 2; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        for (size_t i = offsetof(pso_skey, fz_desc) + sizeof bad.fz_desc; i < offsetof(pso_skey, k); i++) {
            bad = base; ((uint8_t *)&bad)[i] = 1; pso_skey_hex(&bad, hex); assert(pso_skey_parse(hex, &parsed) < 0);
        }
        bad = base; bad.k.blend[0].pad = 0x91a5; pso_skey_hex(&bad, hex);
        assert(pso_skey_parse(hex, &parsed) == 0 && parsed.k.blend[0].pad == 0);
        assert(memcmp(&base, &parsed, sizeof base) == 0);  // NOLINT(bugprone-suspicious-memory-comparison): a pso_skey is its bytes (pso_skey_from zeroes it, pso_skey_hex writes them, the maps key on them)
    }
    // A row a live draw cannot make is refused, whatever field is out of range (pso_skey_valid), by the host's lists and by the import tool (dm/tools/prewarm_skey.c) alike:
    // before, an attribute stream of 31 reached pso_desc's vertex descriptor (Metal's assertion `buffer index (31) must be < 31`, every start), an lmap of 8 or more indexed
    // the 8 blend states, and a depth format in a colour attachment failed Metal's descriptor validation
    {
        NvShader *vs = [NvShader new], *fs = [NvShader new]; vs->stage = 0; fs->stage = 1;
        memcpy(vs->key, "0123456789abcdef_b", 19); memcpy(fs->key, "fedcba9876543210_b", 19);
        pso_key base = {.cfmt = {70}, .samples = 1, .chmask = 0xf}; base.attr[0].fmt = 0x2e;
        pso_skey good, t, parsed; char hex[sizeof good * 2 + 1];
        pso_skey_from(&base, vs, fs, 0, NULL, &good); pso_skey_hex(&good, hex);
        assert(pso_skey_parse(hex, &parsed) == 0 && pso_render_skey_parse(hex, &parsed) == 0);
        int refused = 0;
#define BAD(...) do { t = good; __VA_ARGS__; pso_skey_hex(&t, hex); assert(pso_skey_parse(hex, &parsed) < 0); assert(pso_render_skey_parse(hex, &parsed) < 0); refused++; } while (0)
        BAD(t.k.attr[0].stream = 31); BAD(t.k.attr[5].stream = 16); BAD(t.k.attr_hi[2].stream = 20);
        BAD(t.merged = 1; t.k.lmap[3] = 8); BAD(t.k.lmap[0] = 64);
        BAD(t.k.cfmt[1] = 252); BAD(t.k.cfmt[0] = 9999); BAD(t.k.cfmt[7] = 1);
        BAD(t.k.dfmt = 70); BAD(t.k.dfmt = 252; t.k.sfmt = 260); BAD(t.k.sfmt = 252);
        BAD(t.k.samples = 3); BAD(t.k.samples = 16);
        BAD(t.fs_stage = 2); BAD(t.fs_stage = 0); BAD(memset(t.fs, 0, sizeof t.fs)); BAD(t.vs_stage = 9);
        BAD(t.k.vs = (void *)1); BAD(t.k.fsfn = (void *)1);
        BAD(t.merged = 2); BAD(t.fz = 2); BAD(t.fz = 1; t.fz_desc.kind = 1; t.fz_desc.fx[4] = 8); BAD(t.fz_desc.fx[0] = -2); BAD(t.fz_desc.kind = 3);
        BAD(t.k.atest = 2); BAD(t.k.logic = 7); BAD(t.k.early_read_only = 2); BAD(t.k.pool_mark_off = 9); BAD(t.k.sparse = 2); BAD(t.k.sb_checked = 2); BAD(t.k.bias_clamp = 4); BAD(t.k.pso_pad[0] = 1); BAD(t.k.pso_pad[1] = 1);
        BAD(memset(t.vs, 'a', sizeof t.vs)); BAD(t.vs[2] = '\n'); BAD(memset(t.vs, 0, sizeof t.vs)); BAD(memset(t.fs, 'b', sizeof t.fs));
#undef BAD
        // the edges a live draw can reach are taken
        t = good; t.merged = 1; t.k.attr[0].stream = 15; t.k.attr_hi[15].stream = 15; t.k.lmap[0] = 7; t.k.lmap[1] = 0xff; t.k.cfmt[2] = 555; t.k.samples = 8;
        t.k.dfmt = t.k.sfmt = 260; t.fz = 1; t.fz_desc.kind = 1; t.fz_desc.fx[0] = -1; t.fz_desc.fx[1] = 7; t.k.atest = t.k.logic = t.k.early_read_only = t.k.pool_mark_off = 1;
        pso_skey_hex(&t, hex); assert(pso_skey_parse(hex, &parsed) == 0 && pso_render_skey_parse(hex, &parsed) == 0);
        // a render row's vertex slot: a vertex shader (stage 0) or a tessellated draw's domain shader (stage 4), not another stage
        t = good; t.vs_stage = 4; pso_skey_hex(&t, hex); assert(pso_render_skey_parse(hex, &parsed) == 0);
        t.vs_stage = 2; pso_skey_hex(&t, hex); assert(pso_skey_parse(hex, &parsed) == 0 && pso_render_skey_parse(hex, &parsed) < 0);
        t.vs_stage = 1; pso_skey_hex(&t, hex); assert(pso_render_skey_parse(hex, &parsed) < 0);
        printf("PSO_SKEY refused %d rows with a field out of range\n", refused);
    }
    // pso_color_valid / pso_formats_valid: accept uncompressed color-renderable formats and reject depth/stencil, compressed, or unknown formats
    {
        const uint32_t ok[] = {0, 10, 13, 25, 40, 55, 70, 80, 90, 92, 93, 113, 115, 125};
        const uint32_t bad[] = {1, 130, 140, 152, 186, 204, PSO_D16, PSO_D32, PSO_S8, PSO_D32S8, PSO_X32S8, 0xffffffffu};
        for (unsigned i = 0; i < sizeof ok / sizeof *ok; i++) assert(pso_color_valid(ok[i]));
        for (unsigned i = 0; i < sizeof bad / sizeof *bad; i++) assert(!pso_color_valid(bad[i]));
        uint32_t cf[8] = {55, 0, 70};
        assert(pso_formats_valid(cf, PSO_D32, 0));
        cf[3] = PSO_D32; assert(!pso_formats_valid(cf, 0, 0));
    }
    // pso_color_int_kind / pso_fz_valid: reject readable-tile rows that read an integer attachment as float (#3741)
    {
        const uint32_t flt[] = {0, 10, 25, 55, 70, 80, 90, 92, 115, 125};
        const uint32_t ui[] = {13, 23, 33, 53, 63, 73, 91, 103, 113, 123};
        const uint32_t si[] = {14, 24, 34, 54, 64, 74, 104, 114, 124};
        for (unsigned i = 0; i < sizeof flt / sizeof *flt; i++) assert(pso_color_int_kind(flt[i]) == 0);
        for (unsigned i = 0; i < sizeof ui / sizeof *ui; i++) assert(pso_color_int_kind(ui[i]) == 1);
        for (unsigned i = 0; i < sizeof si / sizeof *si; i++) assert(pso_color_int_kind(si[i]) == 2);
        NvShader *vs = [NvShader new], *fs = [NvShader new];
        snprintf(vs->key, sizeof vs->key, "vs-fz"); snprintf(fs->key, sizeof fs->key, "fs-fz");
        pso_key k; memset(&k, 0, sizeof k); k.cfmt[0] = 92; k.cfmt[1] = 92; k.cfmt[2] = 10; k.cfmt[3] = 53; k.fsfn = (void *)1;
        pso_fz_desc fz = {.kind = 1, .fbmask = 0xc};
        pso_skey sk; pso_skey_from(&k, vs, fs, 1, &fz, &sk);
        assert(!pso_fz_valid(&sk));
        sk.fz_desc.fbmask = 0x4; assert(pso_fz_valid(&sk));
        sk.fz_desc.fbmask = 0x8; sk.k.cfmt[3] = 54; assert(!pso_fz_valid(&sk));
        sk.fz = 0; assert(pso_fz_valid(&sk));
    }
    puts("PSO_SKEY OK render and native mesh keys round-trip; malformed and incompatible rows rejected");
    return 0;
}
