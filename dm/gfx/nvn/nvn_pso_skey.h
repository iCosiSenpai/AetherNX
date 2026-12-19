#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "nvn_obj.h"
#include "nvn_pso_ds.h"

typedef struct {
    const void *vs, *fs; uint32_t cfmt[8], dfmt, sfmt, samples, blend_en, chmask, a2c; blend_st blend[8];
    va_st attr[16]; vs_st stream[16];
    uint8_t lmap[8]; const void *fsfn;
    uint32_t atest, logic;   // atest: 1 = drawn with the alpha test, the fragment from the shader's side library <key>_bx (nvn_mtl.m atest_key); last, so a prewarm row written before it reads as 0
                             // logic: 1 = drawn with a logic operation, the fragment from the side library <key>_bx (lop_key); in what was padding (0 in older rows)
    va_st attr_hi[16];       // NVN2's attributes 16 to 31 (pso_key_attr); last, so a prewarm row written before them reads as 0
    uint8_t border, sb_checked, pso_pad[2]; // border: a sampler has a twin (border_need). sb_checked: keep bounded c[0] storage-buffer length-table tests (omits FN_OFF_SB; 0 = common fast path where eligible c[0] bindings fit). Both plus pso_pad occupy the former uint32_t border slot (little-endian: byte 0 = border, bytes 1..3 were 0), keeping sizeof(pso_key) unchanged so older prewarm rows deserialize identically.
    uint8_t early_read_only, pool_mark_off, sparse, bias_clamp; // early_read_only: a fragment with discard can test read-only depth early. pool_mark_off: bindless pool read marks compiled out (FN_OFF_POOL_MARK).
                                                               // sparse: a bounded storage/uniform binding needs the sparse page-table fallback (omits FN_OFF_SPARSE; 0 = common non-sparse fast path).
                                                               // bias_clamp: software polygon-offset-before-clamp mode (0=off, 1=greater, 2=less, 3=any; DM_NVN_BIAS_CLAMP). Occupies former zero padding, keeping sizeof(pso_key) unchanged.
} pso_key;
static inline va_st pso_key_attr(const pso_key *k, int a) { return a < 16 ? k->attr[a] : k->attr_hi[a - 16]; }

typedef struct {
    uint8_t kind, fbmask;
    int8_t fx[32];
} pso_fz_desc;

typedef struct { char vs[24], fs[24]; uint8_t vs_stage, fs_stage, merged, fz; pso_fz_desc fz_desc; pso_key k; } pso_skey;

// Drop blend factors when blending is disabled, and blend / mask bits for absent normal-pass attachments. Merged passes index logical blend / mask state through lmap,
// so physical formats cannot decide which logical targets to drop. Depth / stencil formats stay for MTLDevice pipelines, paired for combined storage (nvn_pso_ds.h). Normalize both live keys and old prewarm rows.
// See docs/reference/shaders.md, Pipeline keys omit unused colour state; measurements belong to the linked game notes.
static inline void pso_key_norm(pso_key *k, int merged) {
    pso_ds_pair(&k->dfmt, &k->sfmt);
    for (int i = 0; i < 8; i++) {
        if (!merged && !k->cfmt[i]) { k->blend_en &= ~(1u << i); k->chmask &= ~(0xfu << (4 * i)); }
        if (!(k->blend_en >> i & 1)) memset(&k->blend[i], 0, sizeof k->blend[i]);
        else k->blend[i].pad = 0;
    }
}

static inline void pso_skey_from(const pso_key *k, NvShader *vs, NvShader *fs, int merged, const pso_fz_desc *fz, pso_skey *out) {
    memset(out, 0, sizeof *out);
    memcpy(&out->k, k, sizeof out->k);
    out->k.vs = out->k.fs = out->k.fsfn = NULL;
    if (vs) { memcpy(out->vs, vs->key, sizeof out->vs); out->vs_stage = (uint8_t)vs->stage; }
    if (fs && !k->bias_clamp) { memcpy(out->fs, fs->key, sizeof out->fs); out->fs_stage = (uint8_t)fs->stage; }
    out->merged = merged != 0;
    out->fz = k->fsfn != NULL;
    if (fz) memcpy(&out->fz_desc, fz, sizeof out->fz_desc);
}

static inline void pso_skey_hex(const pso_skey *key, char *out) {
    static const char hex[] = "0123456789abcdef";
    const uint8_t *p = (const uint8_t *)key;
    for (size_t i = 0; i < sizeof *key; i++) { out[i * 2] = hex[p[i] >> 4]; out[i * 2 + 1] = hex[p[i] & 15]; }
    out[sizeof *key * 2] = 0;
}

// A colour attachment's MTLPixelFormat in a key: 0 (none) or a colour-renderable format, which is every format a live draw's render target has. Each was checked by building a
// pipeline of it (blending on for the float and normalized ones) on an Apple GPU; a format that is not colour renderable (a depth one, an unknown value) fails Metal's pipeline
// descriptor validation with an assertion, which ends the process
static inline int pso_cfmt_valid(uint32_t f) {
    switch (f) {
        case 0:                                                    // none
        case 10: case 11: case 12: case 13: case 14:               // R8 Unorm, Unorm_sRGB, Snorm, Uint, Sint
        case 20: case 22: case 23: case 24: case 25:               // R16 Unorm, Snorm, Uint, Sint, Float
        case 30: case 31: case 32: case 33: case 34:               // RG8 Unorm, Unorm_sRGB, Snorm, Uint, Sint
        case 40: case 41: case 42: case 43:                        // B5G6R5Unorm, A1BGR5Unorm, ABGR4Unorm, BGR5A1Unorm
        case 53: case 54: case 55:                                 // R32 Uint, Sint, Float
        case 60: case 62: case 63: case 64: case 65:               // RG16 Unorm, Snorm, Uint, Sint, Float
        case 70: case 71: case 72: case 73: case 74: case 80: case 81:   // RGBA8 Unorm, Unorm_sRGB, Snorm, Uint, Sint; BGRA8 Unorm, Unorm_sRGB
        case 90: case 91: case 92: case 93: case 94:               // RGB10A2 Unorm, Uint; RG11B10Float; RGB9E5Float; BGR10A2Unorm
        case 103: case 104: case 105:                              // RG32 Uint, Sint, Float
        case 110: case 112: case 113: case 114: case 115:          // RGBA16 Unorm, Snorm, Uint, Sint, Float
        case 123: case 124: case 125:                              // RGBA32 Uint, Sint, Float
        case 552: case 553: case 554: case 555:                    // BGRA10_XR, BGRA10_XR_sRGB, BGR10_XR, BGR10_XR_sRGB
            return 1;
    }
    return 0;
}
// A shader key of a row (<16 hex digits>_b and the like): terminated inside its field, not empty when required, printable ASCII
static inline int pso_skey_name_ok(const char *s, size_t n, int required) {
    const char *z = memchr(s, 0, n);
    if (!z || (required && z == s)) return 0;
    for (const char *c = s; c < z; c++) if (*c <= ' ' || *c > '~') return 0;
    return 1;
}
// Whether a parsed row is a key a live draw can make (pso_key_fill, pso_skey_from). Every field a pipeline descriptor indexes with or passes to Metal is checked: a row in a
// prewarm list that a player can edit (iOS Documents/pso_user.tsv) or a shipped list merged from uploads (scripts/merge_prewarm_seeds.py, through dm/tools/prewarm_skey.c)
// is read before the first frame of every start, and pso_desc used an attribute's 5-bit stream to index the 16 streams and as a buffer slot (stream 31: Metal's assertion
// `buffer index (31) must be < 31`, every start ended there), a merged pass's lmap to index the 8 blend states, and the colour and depth formats as they were
static inline int pso_skey_valid(const pso_skey *s) {
    const pso_key *k = &s->k;
    if (!pso_skey_name_ok(s->vs, sizeof s->vs, 1) || !pso_skey_name_ok(s->fs, sizeof s->fs, 0)) return 0;
    if (s->vs_stage > 7 || s->fs_stage != (s->fs[0] ? 1 : 0)) return 0;   // a fragment shader is stage 1; a row without one has 0
    if (s->merged > 1 || s->fz > 1 || s->fz_desc.kind > 1) return 0;
    for (int i = 0; i < 32; i++) if (s->fz_desc.fx[i] < -1 || s->fz_desc.fx[i] > 7) return 0;   // the colour attachment a tile read takes, or -1
    if (k->vs || k->fs || k->fsfn) return 0;
    for (int i = 0; i < 8; i++) if (!pso_cfmt_valid(k->cfmt[i]) || (k->lmap[i] >= 8 && k->lmap[i] != 0xff)) return 0;
    if (!pso_ds_valid(k->dfmt, k->sfmt)) return 0;
    if (k->samples != 0 && k->samples != 1 && k->samples != 2 && k->samples != 4 && k->samples != 8) return 0;
    for (int i = 0; i < 16; i++) if (k->attr[i].stream >= 16 || k->attr_hi[i].stream >= 16) return 0;
    if (k->atest > 1 || k->logic > 1 || k->early_read_only > 1 || k->pool_mark_off > 1 || k->sparse > 1 || k->sb_checked > 1 || k->bias_clamp > 3 || k->pso_pad[0] || k->pso_pad[1]) return 0;
    return 1;
}
static inline int pso_skey_parse(const char *hex, pso_skey *out) {
    size_t n = sizeof *out * 2, old2 = n - 2 * (sizeof out->k.border + sizeof out->k.sb_checked + sizeof out->k.pso_pad + sizeof out->k.early_read_only + sizeof out->k.pool_mark_off + sizeof out->k.sparse + sizeof out->k.bias_clamp), old1 = old2 - 2 * sizeof out->k.attr_hi, old = old1 - 2 * (sizeof out->k.atest + sizeof out->k.logic);   // a row from before the border field, before the high attributes, or also before the alpha test field: the key without them
    if (!hex || (strlen(hex) != n && strlen(hex) != old2 && strlen(hex) != old1 && strlen(hex) != old)) return -1;
    if (strlen(hex) != n) { n = strlen(hex); memset(out, 0, sizeof *out); }
    uint8_t *p = (uint8_t *)out;
    for (size_t i = 0; i < n; i += 2) {
        int a = hex[i] >= '0' && hex[i] <= '9' ? hex[i] - '0' : hex[i] >= 'a' && hex[i] <= 'f' ? hex[i] - 'a' + 10 : hex[i] >= 'A' && hex[i] <= 'F' ? hex[i] - 'A' + 10 : -1;
        int b = hex[i + 1] >= '0' && hex[i + 1] <= '9' ? hex[i + 1] - '0' : hex[i + 1] >= 'a' && hex[i + 1] <= 'f' ? hex[i + 1] - 'a' + 10 : hex[i + 1] >= 'A' && hex[i + 1] <= 'F' ? hex[i + 1] - 'A' + 10 : -1;
        if (a < 0 || b < 0) return -1;
        p[i / 2] = (uint8_t)(a << 4 | b);
    }
    // Reject non-zero struct padding and unknown flag values:
    // keeping them would prewarm pipelines under keys live draws can never match.
    for (size_t i = offsetof(pso_skey, fz_desc) + sizeof out->fz_desc; i < offsetof(pso_skey, k); i++) if (p[i]) return -1;
    if (out->merged > 1 || out->fz > 1 || out->k.atest > 1 || out->k.logic > 1 || out->k.border > 1 ||
        out->k.sb_checked > 1 || out->k.pso_pad[0] || out->k.pso_pad[1] ||
        out->k.early_read_only > 1 || out->k.pool_mark_off > 1 || out->k.sparse > 1 || out->k.bias_clamp > 3) return -1;
    pso_key_norm(&out->k, out->merged);
    return pso_skey_valid(out) ? 0 : -1;
}
// A render pipeline row (R): its vertex slot holds a vertex shader (stage 0), a tessellated draw's domain shader (stage 4), or a compute-path geometry reader (<key>_bgv,
// stage 0). Any other stage would load the shader as another stage and keep it under the key draws look it up by (warm_shader_z), for the whole session
static inline int pso_render_skey_parse(const char *hex, pso_skey *out) {
    if (pso_skey_parse(hex, out)) return -1;
    return out->vs_stage == 0 || out->vs_stage == 4 ? 0 : -1;
}

// The readable-tile entry point (<key>_bf / main0_f) declares every framebuffer-fetch input as float4 [[color(q)]].
// Reading an integer attachment as float violates Metal's type-matching contract and crashes Apple's MTLCompilerService
// (unable to legalize instruction in agc.read_framebuffer.Uint32...v4f32, #3741).
static inline int pso_fz_valid(const pso_skey *sk) {
    if (!sk->fz || sk->fz_desc.kind != 1) return 1;
    for (int q = 0; q < 8; q++)
        if ((sk->fz_desc.fbmask >> q & 1) && pso_color_int_kind(sk->k.cfmt[q])) return 0;
    return 1;
}

// M rows carry their optional object shader separately. They never use a tile-specialized fragment or a vertex layout.
static inline int pso_mesh_skey_parse(const char *hex, pso_skey *out) {
    if (pso_skey_parse(hex, out) || !out->vs[0] || (out->vs_stage != 4 && out->vs_stage != 7) ||
        (out->fs[0] && out->fs_stage != 1) || out->merged || out->fz || out->k.bias_clamp ||
        out->k.vs || out->k.fs || out->k.fsfn || !pso_formats_valid(out->k.cfmt, out->k.dfmt, out->k.sfmt)) return -1;
    out->vs_stage = 4;   // An older prewarm S row could load this mesh with NVN2's stage 7; warm_parse also checks the shader map.
    memset(out->k.attr, 0, sizeof out->k.attr);
    memset(out->k.attr_hi, 0, sizeof out->k.attr_hi);
    memset(out->k.stream, 0, sizeof out->k.stream);
    return 0;
}
