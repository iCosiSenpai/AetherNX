// Shader reflection json (B: produced by translating the original Switch shaders, output of tools/dmsh_build.py) → fixed-length C arrays (nvn_refl.h)
#import "nvn_refl.h"
#include "dmsh_abi.h"   // the binding kinds the build writes (DMSH_KIND_*)
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

// Dummy texture type: same prefix rules as the original dummy_tex (an unbound texture slot reads 0 per D3D semantics)
static void dummy_kind(NSString *t, uint8_t *tt, uint8_t *pf) {
    MTLTextureType y = MTLTextureType2D;
    // A multisample slot (texelFetch of a multisample texture: URP's CopyDepth reads its MSAA depth through texture2d_ms) is its own type; read as 2D, the multisample
    // texture bound there was reported as a type mismatch, and the slot's dummy and handle pools took 2D textures, which Metal does not accept in it
    if ([t hasPrefix:@"texture2d_ms_array"] || [t hasPrefix:@"depth2d_ms_array"]) y = MTLTextureType2DMultisampleArray;
    else if ([t hasPrefix:@"texture2d_ms"] || [t hasPrefix:@"depth2d_ms"]) y = MTLTextureType2DMultisample;
    else if ([t hasPrefix:@"texture2d_array"] || [t hasPrefix:@"depth2d_array"]) y = MTLTextureType2DArray;
    else if ([t hasPrefix:@"texturecube_array"] || [t hasPrefix:@"depthcube_array"]) y = MTLTextureTypeCubeArray;
    else if ([t hasPrefix:@"texturecube"] || [t hasPrefix:@"depthcube"]) y = MTLTextureTypeCube;
    else if ([t hasPrefix:@"texture3d"]) y = MTLTextureType3D;
    else if ([t hasPrefix:@"texture1d_array"]) y = MTLTextureType1DArray;
    else if ([t hasPrefix:@"texture1d"]) y = MTLTextureType1D;
    else if ([t hasPrefix:@"texture_buffer"]) y = MTLTextureTypeTextureBuffer;
    *tt = (uint8_t)y;
    *pf = [t hasPrefix:@"depth"] ? NVN_DPF_DEPTH : [t containsString:@"<uint"] || [t containsString:@"<ulong"] ? NVN_DPF_UINT : [t containsString:@"<int"] ? NVN_DPF_SINT : NVN_DPF_FLOAT;
}

// array<element, n> → n and the element type (0 and the type itself for anything else)
static int arr_len(NSString *ty, NSString **el) {
    *el = ty;
    if (![ty isKindOfClass:[NSString class]] || ![ty hasPrefix:@"array<"] || ![ty hasSuffix:@">"]) return 0;
    NSRange c = [ty rangeOfString:@", " options:NSBackwardsSearch];
    if (c.location == NSNotFound) return 0;
    *el = [ty substringWithRange:NSMakeRange(6, c.location - 6)];
    return [[ty substringWithRange:NSMakeRange(NSMaxRange(c), ty.length - 1 - NSMaxRange(c))] intValue];
}

// A reflection file is data the host reads at a shader's first use (a library's image carries it): each field is read as the JSON type it must have, so one of another type (an
// array where a number goes, a number where a name goes) fails the shader's load with a red line, never an uncaught exception from an object that does not answer the message.
// A missing field reads as its default; one of another type reads as the default too and counts in *bad, which the parser turns into a failure.
static int jint(id v, int dflt, int *bad) { if (!v) return dflt; if ([v isKindOfClass:[NSNumber class]]) return [v intValue]; ++*bad; return dflt; }
static unsigned long long jull(id v, int *bad) { if (!v) return 0; if ([v isKindOfClass:[NSNumber class]]) return [v unsignedLongLongValue]; ++*bad; return 0; }
static int jbool(id v, int *bad) { if (!v) return 0; if ([v isKindOfClass:[NSNumber class]]) return [v boolValue]; ++*bad; return 0; }
static NSString *jstr(id v, int *bad) { if (!v) return nil; if ([v isKindOfClass:[NSString class]]) return v; ++*bad; return nil; }
static NSArray *jarr(id v, int *bad) { if (!v) return nil; if ([v isKindOfClass:[NSArray class]]) return v; ++*bad; return nil; }
static NSDictionary *jdict(id v, int *bad) { if (!v) return nil; if ([v isKindOfClass:[NSDictionary class]]) return v; ++*bad; return nil; }
#define JI(v, d) jint((v), (d), &bad)
#define JU(v) jull((v), &bad)
#define JB(v) jbool((v), &bad)
#define JS(v) jstr((v), &bad)
#define JA(v) jarr((v), &bad)
#define JD(v) jdict((v), &bad)

// Whether a storage buffer binding may be written: current B reflection carries the translator's write flag ("rw"); old samples without it fall back to SPIRV-Cross's const device qualifier.
static int sbuf_rw(NSDictionary *b, int *bad) { id rw = b[@"rw"]; if (rw) return jbool(rw, bad); id ty = b[@"msl_type"]; return !([ty isKindOfClass:[NSString class]] && [ty hasPrefix:@"const "]); }
int nvn_refl_loc_comp(id v, int *loc, char *comp) {
    if (![v isKindOfClass:[NSDictionary class]]) return 0;
    id l = v[@"loc"], c = v[@"comp"];
    if (![l isKindOfClass:[NSNumber class]] || ![c isKindOfClass:[NSString class]] || [c length] != 1 || [l intValue] < 0) return 0;
    unichar u = [c characterAtIndex:0];
    if (u != 'x' && u != 'y' && u != 'z' && u != 'w') return 0;
    *loc = [l intValue]; *comp = (char)u; return 1;
}
int nvn_refl_from_json(NSDictionary *j, nvn_refl *o, char *err, int errlen) {
    memset(o, 0, sizeof *o);
    #define FAIL(...) do { free(o->c1); o->c1 = NULL; snprintf(err, errlen, __VA_ARGS__); return 1; } while (0)
    int bad = 0;   // fields of another type than theirs (JI, JS, ...): any fails the load
    if (![j isKindOfClass:[NSDictionary class]]) FAIL("the reflection is not an object");
    if (![j[@"route"] isEqual:@"B"]) FAIL("not a B reflection (route ≠ B; route A / PC-chain reflection is retired)");
    {   // Translated original Switch shaders: kind and NVN slot number are already parsed from the MSL member names by dmsh_build.py
        NSArray *bs = j[@"bindings"];
        if (![bs isKindOfClass:[NSArray class]]) FAIL("missing bindings");
        if (bs.count > NVN_REFL_MAXB) FAIL("%lu bindings, over the limit %d", (unsigned long)bs.count, NVN_REFL_MAXB);
        o->route_b = 1; o->abi = 0;   // spirv-cross set 0 → [[buffer(0)]]
        int sbx_sized = 0, sbx_unsized = 0;
        for (NSDictionary *b in bs) {
            if (![b isKindOfClass:[NSDictionary class]]) FAIL("B binding %d is not an object", o->nb);   // a field of another type: a damaged file, never an uncaught exception
            NSString *k = JS(b[@"kind"]); nvn_rbind *r = &o->b[o->nb];
            id rg = b[@"reg"]; int reg = [rg isKindOfClass:[NSNumber class]] ? [rg intValue] : -1, aid = JI(b[@"arg_id"], 0);   // a reg that is no number: no resolved slot ('?')
            r->aid = (uint16_t)aid; r->reg = reg < 0 ? 0 : (uint16_t)reg; r->raw_id = JB(b[@"raw_id"]);
            NSString *nm = JS(b[@"msl_name"]), *ty = JS(b[@"msl_type"]);
            const char *name = nm ? nm.UTF8String : "(no name)";
            if (bad) FAIL("B binding %d: kind, name or type of another type than a string", o->nb);
            NSString *el; int n = arr_len(ty, &el);
            if ([k isEqualToString:@DMSH_KIND_CBUF]) { int fx = JI(b[@"fixed"], 0); if (fx < 0 || fx > 65536 || fx % 4) FAIL("B binding %s: %d bytes read at fixed offsets", name, fx);
                r->kind = NVN_RB_CBUF; r->fixw = (uint16_t)(fx / 4); }
            else if ([k isEqualToString:@DMSH_KIND_SAMP]) r->kind = NVN_RB_SAMP;
            else if ([k isEqualToString:@DMSH_KIND_SAMP_TEX]) r->kind = NVN_RB_SAMPT;
            else if ([k isEqualToString:@DMSH_KIND_TEX]) { r->kind = NVN_RB_TEX; dummy_kind(ty, &r->dtt, &r->dpf); r->f1d = JB(b[@"fetch1d"]); }
            // An array of them (array<element, n>): the handles of a uniform buffer the shader indexes at run time (Ryujinx's texture array from a buffer, handle 0: the index is the handle's
            // byte offset ÷ 8, an NVN handle being 64-bit). Paper Mario: The Thousand-Year Door's reflection shaders: array<texture2d<float>, 32> fp_t2d_cb14_0, the handles of uniform slot 11
            else if ([k isEqualToString:@DMSH_KIND_TEX_UBO]) { r->kind = NVN_RB_TEXU; dummy_kind(el, &r->dtt, &r->dpf); r->off = (uint16_t)JI(b[@"off"], 0); o->bindless = 1;
                if (b[@"soff"]) { r->soff = (uint16_t)(JI(b[@"soff"], 0) + 1); r->sreg = (uint8_t)JI(b[@"sreg"], 0); }
                if (n < 0 || n > 32) FAIL("B binding %s: array of %d", name, n);   // array<..., -5> was 251 elements as a uint8_t
                if (n) r->n = (uint8_t)n; }
            else if ([k isEqualToString:@DMSH_KIND_SAMP_UBO]) { r->kind = NVN_RB_SAMPU; r->off = (uint16_t)JI(b[@"off"], 0); o->bindless = 1;
                if (b[@"soff"]) { r->soff = (uint16_t)(JI(b[@"soff"], 0) + 1); r->sreg = (uint8_t)JI(b[@"sreg"], 0); }
                if (n < 0 || n > 32) FAIL("B binding %s: array of %d", name, n);   // array<..., -5> was 251 elements as a uint8_t
                if (n) r->n = (uint8_t)n; }
            else if ([k isEqualToString:@DMSH_KIND_SAMP_ID]) r->kind = NVN_RB_SAMPI;
            // The pools, indexed by the handle's IDs (nvn_refl.h TEXP / SAMPP): which texture is read is known only when the GPU runs the draw
            else if ([k isEqualToString:@DMSH_KIND_TEX_POOL]) { r->kind = NVN_RB_TEXP; dummy_kind(JS(b[@"elem"]), &r->dtt, &r->dpf); r->f1d = JB(b[@"fetch1d"]); o->bindless = o->pool = o->tex_pool = 1; }
            else if ([k isEqualToString:@DMSH_KIND_TEX_QUERY]) r->kind = NVN_RB_TEXQUERY;
            else if ([k isEqualToString:@DMSH_KIND_TEX_META]) { if (reg < 0 || reg >= DMSH_SEPTEX_SLOT0 + DMSH_C2_SEP_SLOTS) FAIL("B binding %s: texture metadata slot %d out of range", name, reg); r->kind = NVN_RB_TEXMETA; }
            else if ([k isEqualToString:@DMSH_KIND_SAMP_POOL]) { r->kind = NVN_RB_SAMPP; o->bindless = o->pool = 1; }
            else if ([k isEqualToString:@DMSH_KIND_IMG_POOL]) { NSString *el_p = JS(b[@"elem"]); r->kind = NVN_RB_IMGP; dummy_kind(el_p, &r->dtt, &r->dpf);
                r->img_rd = [el_p isKindOfClass:[NSString class]] && [el_p containsString:@"access::read_write"];
                r->atom = JB(b[@"atomic"]) ? ([el_p containsString:@"<ulong"] ? 2 : 1) : 0;
                r->rw = r->atom || r->img_rd || ([el_p isKindOfClass:[NSString class]] && [el_p containsString:@"access::write"]);
                if (r->rw && r->dtt != MTLTextureTypeTextureBuffer) o->img_pool_rw = 1;
                o->bindless = o->pool = 1; }   // images indexed by the IDs the shader loads (img_pool_gpu)
            // A table of the handles in a uniform buffer (nvn_refl.h TEXH / SAMPH)
            else if ([k isEqualToString:@DMSH_KIND_TEX_HTAB] || [k isEqualToString:@DMSH_KIND_SAMP_HTAB]) { int samp = [k isEqualToString:@DMSH_KIND_SAMP_HTAB];
                r->kind = samp ? NVN_RB_SAMPH : NVN_RB_TEXH; if (!samp) dummy_kind(JS(b[@"elem"]), &r->dtt, &r->dpf); r->off = (uint16_t)JI(b[@"off"], 0); o->bindless = o->htab = 1;
                if (b[@"soff"]) { r->soff = (uint16_t)(JI(b[@"soff"], 0) + 1); r->sreg = (uint8_t)JI(b[@"sreg"], 0); } }
            else if ([k isEqualToString:@DMSH_KIND_TEX_C2D] || [k isEqualToString:@DMSH_KIND_SAMP_C2D]) {   // proven c2-only dynamic slot array (BindlessElimination.IsC2SlotHandle)
                int samp = [k isEqualToString:@DMSH_KIND_SAMP_C2D];
                if (n < 1 || n > 32) FAIL("B binding %s: array of %d", name, n);
                if (samp) {
                    if (![el hasPrefix:@"sampler"]) FAIL("B binding %s: dynamic slot sampler array of %s", name, el.UTF8String);
                    r->kind = NVN_RB_SAMPD;
                } else if ([el hasPrefix:@"texture_buffer"]) {
                    r->kind = NVN_RB_TEXD; r->dtt = (uint8_t)MTLTextureTypeTextureBuffer; uint8_t tt; dummy_kind(el, &tt, &r->dpf);
                } else if ([el hasPrefix:@"texture"] || [el hasPrefix:@"depth"]) {
                    r->kind = NVN_RB_TEXD; dummy_kind(el, &r->dtt, &r->dpf);
                } else FAIL("B binding %s: dynamic slot texture array of %s", name, el.UTF8String);
                r->f1d = JB(b[@"fetch1d"]);
                if (bad) FAIL("B binding %s: a field of another type than its own", name);
                r->n = (uint16_t)n; o->dyn = 1;
            }
            else if ([k isEqualToString:@DMSH_KIND_TEX_C2A] || [k isEqualToString:@DMSH_KIND_SAMP_C2A]) {   // driver-table handles (nvn_refl.h TEXA / SAMPA)
                int words = (DMSH_C2_SAMP + DMSH_C2_ROW * DMSH_C2_SEP_SLOTS) / DMSH_C2_ROW, soff = JI(b[@"soff"], 0);   // one element per c2 handle word (Program.cs C2HandleWords); no soff: no separate sampler word (dmsh_reflect.py writes it only when there is one)
                int off = JI(b[@"off"], 0);
                if (!n && [k isEqualToString:@DMSH_KIND_TEX_C2A] && ty && ([ty hasPrefix:@"texture"] || [ty hasPrefix:@"depth"]) &&   // a single handle in the separate slots: one element
                    off >= DMSH_C2_SAMP && off < DMSH_C2_SAMP + DMSH_C2_ROW * DMSH_C2_SEP_SLOTS && off % DMSH_C2_ROW == 0) n = 1;
                if (n < 1 || n > words) FAIL("B binding %s: array of %d", name, n);
                if (soff < 0 || soff % DMSH_C2_ROW || soff >= DMSH_C2_SAMP + DMSH_C2_ROW * DMSH_C2_SEP_SLOTS) FAIL("B binding %s: sampler word at c2 byte %#x", name, soff);
                r->kind = [k isEqualToString:@DMSH_KIND_TEX_C2A] ? NVN_RB_TEXA : NVN_RB_SAMPA; r->n = (uint16_t)n; r->off = (uint16_t)off; r->soff = (uint16_t)soff;
                if (r->kind == NVN_RB_TEXA) dummy_kind(el, &r->dtt, &r->dpf);
            }
            else if ([k isEqualToString:@DMSH_KIND_IMG]) { r->kind = NVN_RB_IMG; dummy_kind(ty, &r->dtt, &r->dpf);   // rw: the shader writes it (access::write / read_write; a load-only view of the slot is not)
                r->img_rd = [ty isKindOfClass:[NSString class]] && [ty containsString:@"access::read_write"];
                r->rw = r->img_rd || ([ty isKindOfClass:[NSString class]] && [ty containsString:@"access::write"]); r->atom = JB(b[@"atomic"]) ? ([ty isKindOfClass:[NSString class]] && [ty containsString:@"<ulong"] ? 2 : 1) : 0; }   // 2: 64-bit atomics (texture2d<ulong>)
            else if ([k isEqualToString:@DMSH_KIND_TBUF]) { r->kind = NVN_RB_TBUF; uint8_t tt; dummy_kind(ty, &tt, &r->dpf); }
            else if ([k isEqualToString:@DMSH_KIND_IMG_UBO]) { r->kind = NVN_RB_IMGU; dummy_kind(ty, &r->dtt, &r->dpf); r->off = (uint16_t)JI(b[@"off"], 0); o->bindless = 1;
                r->img_rd = [ty isKindOfClass:[NSString class]] && [ty containsString:@"access::read_write"];
                r->rw = r->img_rd || ([ty isKindOfClass:[NSString class]] && [ty containsString:@"access::write"]); r->atom = JB(b[@"atomic"]) ? ([ty isKindOfClass:[NSString class]] && [ty containsString:@"<ulong"] ? 2 : 1) : 0; }   // 2: 64-bit atomics (texture2d<ulong>)
            else if ([k isEqualToString:@DMSH_KIND_IMG_PUSH]) {
                int off = JI(b[@"off"], -1);
                if (off < 0 || off + 4 > DMSH_PUSH_BLOCKS * DMSH_PUSH_SIZE) FAIL("B binding %s: push constant image offset %#x out of range", name, off);
                r->kind = NVN_RB_IMGQ; dummy_kind(ty, &r->dtt, &r->dpf); r->off = (uint16_t)off; o->bindless = 1;
                r->img_rd = [ty isKindOfClass:[NSString class]] && [ty containsString:@"access::read_write"];
                r->rw = r->img_rd || ([ty isKindOfClass:[NSString class]] && [ty containsString:@"access::write"]); r->atom = JB(b[@"atomic"]) ? ([ty isKindOfClass:[NSString class]] && [ty containsString:@"<ulong"] ? 2 : 1) : 0; }
            else if ([k isEqualToString:@DMSH_KIND_TBUF_UBO]) { r->kind = NVN_RB_TBUFU; uint8_t tt; dummy_kind(ty, &tt, &r->dpf); r->off = (uint16_t)JI(b[@"off"], 0); o->bindless = 1;
                if (b[@"soff"]) { r->soff = (uint16_t)(JI(b[@"soff"], 0) + 1); r->sreg = (uint8_t)JI(b[@"sreg"], 0); } }
            else if ([k isEqualToString:@DMSH_KIND_SBUF]) { r->kind = NVN_RB_SBUFP; r->rw = sbuf_rw(b, &bad); }
            else if ([k isEqualToString:@DMSH_KIND_UBO_PTR]) r->kind = NVN_RB_UBOP;
            else if ([k isEqualToString:@DMSH_KIND_SBUF_UBO]) { r->kind = NVN_RB_SBUFU; r->rw = sbuf_rw(b, &bad); r->off = (uint16_t)JI(b[@"off"], 0); }
            else if ([k isEqualToString:@DMSH_KIND_SBUF_PUSH]) { r->kind = NVN_RB_SBUFQ; r->rw = sbuf_rw(b, &bad); r->off = (uint16_t)JI(b[@"off"], 0); }
            else if ([k isEqualToString:@DMSH_KIND_GEOMETRY]) { if (reg < 0 || reg > 4) FAIL("invalid geometry helper slot"); r->kind = NVN_RB_GEOMETRY; }
            else if ([k isEqualToString:@DMSH_KIND_SUPPORT]) r->kind = NVN_RB_SUPPORT;
            else if ([k isEqualToString:@DMSH_KIND_GMEM_MAP]) {
                r->kind = NVN_RB_GMEM; r->rw = JB(b[@"rw"]);
                _Static_assert(DMSH_GPTR_MAX == sizeof o->gptr / sizeof o->gptr[0], "nvn_refl.gptr must hold DMSH_GPTR_MAX sources");
                id sources = b[@"pointers"];
                if (sources && (![sources isKindOfClass:[NSArray class]] || [sources count] > DMSH_GPTR_MAX || o->ngptr)) FAIL("B binding %s: invalid or duplicate raw pointer sources", name);
                for (id e in sources) {
                    if (![e isKindOfClass:[NSArray class]] || [e count] != 2 || ![e[0] isKindOfClass:[NSNumber class]] || ![e[1] isKindOfClass:[NSNumber class]]) FAIL("B binding %s: a raw pointer source is not [slot, byte]", name);
                    int sreg = [e[0] intValue], soff = [e[1] intValue];
                    if (sreg < 0 || sreg >= 16 || soff < 0 || soff > 0xfff8) FAIL("B binding %s: raw pointer slot %d byte %d out of range", name, sreg, soff);
                    o->gptr[o->ngptr].reg = (uint8_t)sreg; o->gptr[o->ngptr].off = (uint16_t)soff; o->ngptr++;
                }
            }
            else if ([k isEqualToString:@DMSH_KIND_RT_SCENE]) r->kind = NVN_RB_RT_SCENE;
            else if ([k isEqualToString:@DMSH_KIND_AS]) { if (reg < 0 || reg >= DMSH_C0_AS_SLOTS) FAIL("B binding %s: acceleration structure slot %d out of range", nm.UTF8String, reg); r->kind = NVN_RB_AS; o->has_as = 1; }
            else if ([k isEqualToString:@DMSH_KIND_RT_PARAMETERS]) r->kind = NVN_RB_RT_PARAMETERS;
            else if ([k isEqualToString:@DMSH_KIND_RT_ERRORS]) r->kind = NVN_RB_RT_ERRORS;
            else if ([k isEqualToString:@DMSH_KIND_RT_INSTANCE_SBT]) r->kind = NVN_RB_RT_INSTANCE_SBT;
            else if ([k isEqualToString:@DMSH_KIND_RT_BANK0]) r->kind = NVN_RB_RT_BANK0;
            else if ([k isEqualToString:@DMSH_KIND_RT_BANK3]) r->kind = NVN_RB_RT_BANK3;
            else if ([k isEqualToString:@DMSH_KIND_GMEM_LOG]) { r->kind = NVN_RB_GMEML; r->rw = 1; }
            else if ([k isEqualToString:@DMSH_KIND_C1]) r->kind = NVN_RB_C1;
            else if ([k isEqualToString:@DMSH_KIND_CBSIZE]) r->kind = NVN_RB_CBSIZE;
            else if ([k isEqualToString:@DMSH_KIND_SBLEN]) { if (o->sblen) FAIL("B binding %s: a second length table", name); r->kind = NVN_RB_SBLEN; o->sblen = 1; }
            else if ([k isEqualToString:@DMSH_KIND_TBIAS]) { int tn = JI(b[@"n"], 0);   // the offset table: its length in entries, as the shader declares it
                if (tn < 4 || tn > DMSH_TBIAS_SLOTS || tn % 4 || o->tbias_n) FAIL("B binding %s: offset table of %d entries", name, tn);
                r->kind = NVN_RB_TBIAS; o->tbias_n = (uint16_t)tn; }
            else if ([k isEqualToString:@DMSH_KIND_DRVCB]) r->kind = JI(b[@"bank"], 0) == DMSH_PUSH_BANK ? NVN_RB_PUSH : JI(b[@"bank"], 0) == 2 ? NVN_RB_DRV2 : NVN_RB_DRV0;
            else if ([k isEqualToString:@DMSH_KIND_BORDER]) { if (o->border) FAIL("two border colour blocks"); r->kind = NVN_RB_BORDER; o->border = (uint8_t)(o->nb + 1); }
            else FAIL("B binding kind %s not implemented (%s)", k ? k.UTF8String : "(none)", name);
            if (r->kind == NVN_RB_TEXU || r->kind == NVN_RB_TEXA) r->f1d = JB(b[@"fetch1d"]);
            id tx = b[@"tbx"];   // a buffer image's or buffer texture's index; rows also take a logical-width group after their leads
            if (tx) { int x = JI(tx, -1), arr = r->kind == NVN_RB_TEXA || r->kind == NVN_RB_TEXD, rows = r->f1d && r->dtt == MTLTextureType2D;
                int count = (r->n ? r->n : 1) * (rows ? 2 : 1);
                if (x < 0 || x + count > DMSH_TBIAS_SLOTS || (r->kind != NVN_RB_IMG && r->kind != NVN_RB_IMGU && r->kind != NVN_RB_IMGQ && r->kind != NVN_RB_TBUF && r->kind != NVN_RB_TBUFU &&
                                                                            !(arr && r->dtt == (uint8_t)MTLTextureTypeTextureBuffer) && !rows))
                    FAIL("B binding %s: offset table index %d of a binding that is not an image or buffer texture, nor buffer rows", name, x);
                r->tbx = (uint16_t)(x + 1); }
            id sx = b[@"sbx"];   // a bounded storage buffer's slot in the length table (dmsh_reflect.py; Ryujinx TranslationFlags.MetalStorageBounds)
            if (sx) { int x = JI(sx, -1);
                if (x < 0 || x >= DMSH_SBLEN_SLOTS || (r->kind != NVN_RB_SBUFP && r->kind != NVN_RB_UBOP && r->kind != NVN_RB_SBUFU && r->kind != NVN_RB_SBUFQ)) FAIL("B binding %s: length table slot %d of a binding that is not a storage buffer", name, x);
                r->sbx = (uint8_t)(x + 1);
                if (r->kind == NVN_RB_SBUFP || r->kind == NVN_RB_UBOP) sbx_sized = 1; else sbx_unsized = 1; }
            id bb = b[@"border_bit"];   // a twin sampler (dmsh_rewrite.py border_emu)
            if (bb) { int bit = JI(bb, -1); if (bit < 0 || bit >= DMSH_BORDER_SAMPLERS || (r->kind != NVN_RB_SAMP && r->kind != NVN_RB_SAMPT && r->kind != NVN_RB_SAMPU && r->kind != NVN_RB_SAMPI) || r->n)
                    FAIL("B binding %s: border colour twin %d of a binding that is not one sampler", name, bit);
                r->bw = (uint8_t)(bit + 1); }
            if ((r->kind == NVN_RB_CBUF || r->kind == NVN_RB_SAMP || r->kind == NVN_RB_SAMPT || r->kind == NVN_RB_TEX || r->kind == NVN_RB_IMG || r->kind == NVN_RB_TBUF || r->kind == NVN_RB_SBUFP || r->kind == NVN_RB_UBOP || r->kind == NVN_RB_SBUFU || r->kind == NVN_RB_TEXU || r->kind == NVN_RB_SAMPU || r->kind == NVN_RB_SAMPI || r->kind == NVN_RB_IMGU || r->kind == NVN_RB_TBUFU || r->kind == NVN_RB_TEXH || r->kind == NVN_RB_SAMPH || r->kind == NVN_RB_TEXMETA) && reg < 0)
                FAIL("B binding %s has no resolved slot number", name);
            if (bad) FAIL("B binding %s: a field of another type than its own", name);
            o->nb++;
        }
        o->sblen_fits = (o->sblen && (sbx_sized || sbx_unsized)) ? 1 : 0;
        // Each sampler binding's paired texture: SPIRV-Cross splits a combined image sampler into <texture> and <texture>Smplr (and border_emu adds <texture>Smplr_w).
        // Every binding above took one entry of o->b, in order.
        for (int i = 0; i < o->nb && i < (int)bs.count; i++) {
            nvn_rbind *r = &o->b[i]; NSString *nm = bs[i][@"msl_name"];
            if ((r->kind != NVN_RB_SAMP && r->kind != NVN_RB_SAMPU && r->kind != NVN_RB_SAMPI) || ![nm isKindOfClass:[NSString class]]) continue;
            if (r->bw && [nm hasSuffix:@DMSH_BORDER_TWIN]) nm = [nm substringToIndex:nm.length - (sizeof DMSH_BORDER_TWIN - 1)];
            if (![nm hasSuffix:@"Smplr"]) continue;
            NSString *tn = [nm substringToIndex:nm.length - 5];
            for (int k = 0; k < o->nb && k < (int)bs.count; k++) {
                const nvn_rbind *t = &o->b[k];
                int ok = (t->kind == NVN_RB_TEX && !r->n) || (t->kind == NVN_RB_TEXU && t->n == r->n) || (t->kind == NVN_RB_TEXA && !r->n && t->n == 1);
                if (ok && [bs[k][@"msl_name"] isEqual:tn]) { r->ptex = (uint8_t)(k + 1); break; }
            }
        }
        for (int i = 0; i < o->nb; i++) {   // every offset table entry a binding takes lies in the table the shader declares
            const nvn_rbind *r = &o->b[i]; int count = (r->n ? r->n : 1) * (r->f1d && r->dtt == MTLTextureType2D ? 2 : 1);
            if (r->tbx && r->tbx - 1 + count > o->tbias_n) FAIL("B binding %d: offset table entries %d + %d past the table's %d", i, r->tbx - 1, count, o->tbias_n);
            if (r->sbx && !o->sblen) FAIL("B binding %d: a bounded storage buffer in a shader with no length table", i);
        }
        if (o->dyn) {   // DRV2 fills c2's texture/sampler tables with slot indices for TEXD/SAMPD, which would corrupt pooled texture/sampler handles read from c2
            for (int i = 0; i < o->nb; i++)
                if (o->b[i].kind == NVN_RB_TEXP || o->b[i].kind == NVN_RB_SAMPP)
                    FAIL("dynamic c2 slot array conflicts with pooled texture/sampler handles in the same shader");
        }
        NSDictionary *dr = j[@"drv_reads"];
        if ([dr isKindOfClass:[NSDictionary class]]) { o->drv_read[0] = dr[@"0"] != nil; o->drv_read[2] = dr[@"2"] != nil; }
        // A declared driver-segment binding means the shader reads it: the build's drv_reads scan (dmsh_build.py) matches only fragment-shader names (fp_c0 / fp_c2), so vertex and compute
        // shaders reading c0 got an all-zero segment (Link's Awakening's light culling multiplied the tile row by a zero workgroup count: every row's lights landed in row 0)
        for (int i = 0; i < o->nb; i++) { if (o->b[i].kind == NVN_RB_DRV0) o->drv_read[0] = 1; else if (o->b[i].kind == NVN_RB_DRV2) o->drv_read[2] = 1; }
        NSArray *uf = j[@"drv_unfillable"];
        if ([uf isKindOfClass:[NSArray class]] && uf.count) FAIL("reads driver-bank locations at run time that the replay layer cannot fill: %s", [[uf componentsJoinedByString:@" "] UTF8String]);
        NSString *c1 = JS(j[@"c1"]);
        if (c1.length % 2 || c1.length / 2 > 0xffff) FAIL("c1 is %lu bytes: over the limit or an odd hex length", (unsigned long)c1.length / 2);
        if (c1.length && !(o->c1 = malloc(c1.length / 2))) FAIL("c1 allocation of %lu bytes failed", (unsigned long)c1.length / 2);
        if (c1.length) { o->has_c1 = 1; o->c1_len = (uint16_t)(c1.length / 2); for (unsigned i = 0; i < o->c1_len; i++) o->c1[i] = (uint8_t)strtoul([[c1 substringWithRange:NSMakeRange(2 * i, 2)] UTF8String], NULL, 16); }
        for (NSDictionary *v in JA(j[@"vertex_inputs"])) {   // [[attribute(n)]]: n is the NVN vertex attribute number
            if (![v isKindOfClass:[NSDictionary class]]) FAIL("B vertex input %d is not an object", o->nv);
            int loc = JI(v[@"location"], -1); NSString *t = JS(v[@"msl_type"]);
            // Metal's vertex attributes end at 30: [[attribute(31)]] does not compile, and a vertex descriptor's attributes[31] is an assertion that ends the process
            if (loc < 0 || loc > 30 || o->nv >= NVN_REFL_MAXV) FAIL("B vertex input %d out of range", loc);
            o->v[o->nv].loc = o->v[o->nv].nvn = (uint8_t)loc;
            o->v[o->nv].ct = [t hasPrefix:@"uint"] ? NVN_CT_UINT : [t hasPrefix:@"int"] ? NVN_CT_INT : NVN_CT_FLOAT;
            memset(o->v[o->nv].sh, 0xff, sizeof o->v[o->nv].sh);
            o->nv++;
        }
        NSDictionary *vin = JD(j[@"vin"]);   // shadow inputs of the <key>_bv library (dmsh_vin.py): per input, the Metal attribute index of its float / other-sign declaration
        if ([vin isKindOfClass:[NSDictionary class]]) {
            uint32_t used = 0, sh_used = 0;
            for (int i = 0; i < o->nv; i++) if (o->v[i].loc < 31) used |= 1u << o->v[i].loc;
            for (NSDictionary *e in JA(vin[@"shadow"])) {
                if (![e isKindOfClass:[NSDictionary class]]) FAIL("a shadow input is not an object");
                int loc = JI(e[@"location"], -1), v = 0;
                while (v < o->nv && o->v[v].loc != loc) v++;
                if (v == o->nv || loc >= 31) FAIL("shadow input for location %d, which is not a 0-30 input", loc);
                const struct { NSString *k; int ct; } T[3] = { { @"float", NVN_CT_FLOAT }, { @"sint", NVN_CT_INT }, { @"uint", NVN_CT_UINT } };
                for (int q = 0; q < 3; q++) { id x = e[T[q].k]; if (!x) continue; int idx = JI(x, -1);
                    if (idx < 0 || idx > 30 || used >> idx & 1 || T[q].ct == o->v[v].ct) FAIL("shadow input %s of location %d at attribute %d: out of 0-30, collides or of the input's own type", T[q].k.UTF8String, loc, idx);
                    used |= 1u << idx; sh_used |= 1u << idx; o->v[v].sh[T[q].ct] = (uint8_t)idx; }
            }
            o->has_vin = sh_used != 0;
        }
        NSDictionary *ra = JD(j[@"raster"]);
        o->pos_attr = -1; o->may_discard = 1; o->writes_smask = 1;
        if ([ra isKindOfClass:[NSDictionary class]]) {
            if (ra[@"pos_attr"]) { int pa = JI(ra[@"pos_attr"], -1); o->pos_attr = (int8_t)(pa >= 0 && pa < 16 ? pa : -1); o->pos_w1 = [ra[@"pos_w"] isEqual:@"one"]; }
            if (ra[@"discard"]) o->may_discard = JI(ra[@"discard"], 1) != 0;
            if (ra[@"sample_mask"]) o->writes_smask = JI(ra[@"sample_mask"], 1) != 0;
            o->reads_prim_id = JI(ra[@"primitive_id"], 0) != 0;
            o->early_z = JI(ra[@"early_z"], 0) != 0;
            o->writes_depth = JI(ra[@"writes_depth"], 0) != 0;
            o->pos_far = JI(ra[@"far"], 0) != 0;
            for (NSNumber *c in JA(ra[@"colors"])) { int cl = JI(c, -1); if (cl >= 0 && cl < 8) o->color_mask |= (uint8_t)(1u << cl); }
            o->color_known = [ra[@"colors"] isKindOfClass:[NSArray class]];
            if ([ra[@"float_colors"] isKindOfClass:[NSNumber class]]) { o->fcols = (uint8_t)JU(ra[@"float_colors"]); o->fcols_known = 1;
                o->ucols = (uint8_t)JU(ra[@"uint_colors"]); o->scols = (uint8_t)JU(ra[@"sint_colors"]); }
            if ([ra[@"omap"] isKindOfClass:[NSNumber class]]) { o->omap = (uint32_t)[ra[@"omap"] unsignedLongLongValue]; o->omap_known = 1; }
        }
        memset(o->uv_attr, -1, sizeof o->uv_attr); memset(o->uv_aff_attr, -1, sizeof o->uv_aff_attr);
        NSDictionary *ua = [ra isKindOfClass:[NSDictionary class]] ? ra[@"uv_affine"] : nil;
        if ([ua isKindOfClass:[NSDictionary class]]) for (NSString *k in ua) { int l = k.intValue; NSDictionary *e = JD(ua[k]); int a = JI(e[@"attr"], -1);
            if (l < 0 || l >= 32 || a < 0 || a >= 16) continue;
            NSArray *refs[4] = {e[@"sx"], e[@"ox"], e[@"sy"], e[@"oy"]}; int ok = 1;
            for (int q = 0; q < 4; q++) { NSArray *r = refs[q]; if (![r isKindOfClass:[NSArray class]] || r.count != 3) { ok = 0; break; }
                int sl = JI(r[0], -1), vec = JI(r[1], -1), cmp = JI(r[2], -1); if (sl < 0 || sl > 15 || vec < 0 || vec > 4095 || cmp < 0 || cmp > 3) { ok = 0; break; }
                o->uv_aff[l][q] = (uint32_t)(sl << 16 | vec << 2 | cmp); }
            if (ok) o->uv_aff_attr[l] = (int8_t)a; }
        NSDictionary *uv = [ra isKindOfClass:[NSDictionary class]] ? ra[@"uv_from_attr"] : nil;
        if ([uv isKindOfClass:[NSDictionary class]]) for (NSString *k in uv) { int l = k.intValue, a = JI(uv[k], -1); if (l >= 0 && l < 32 && a >= 0 && a < 16) o->uv_attr[l] = (int8_t)a; }
        NSArray *scr = [ra isKindOfClass:[NSDictionary class]] ? ra[@"screen"] : nil;
        if ([scr isKindOfClass:[NSArray class]]) for (NSNumber *k in scr) { int sl = JI(k, -1); if (sl >= 0 && sl < 32) o->scr_locn |= 1u << sl; }
        NSDictionary *fe = JD(j[@"fetch"]);
        if ([fe isKindOfClass:[NSDictionary class]]) {
            for (NSDictionary *c in JA(fe[@"calls"])) { if (![c isKindOfClass:[NSDictionary class]]) FAIL("fetch call %d is not an object", o->nfc);
                int i = JI(c[@"fc"], -1), r = JI(c[@"tex_reg"], -1), l = JI(c[@"varying_locn"], -1); NSArray *fp = c[@"frag_pos"];
                if (i < 0 || i >= 32) FAIL("fetch call %d out of range", i);   // its bit and its fc_scale row are indexed by it before the table's order is checked
                if ([fp isKindOfClass:[NSArray class]]) {   // a pixel-position sample: two uniform references, no interpolated output
                    if (fp.count != 2) FAIL("fetch call %d: frag_pos is not two uniform references", i);
                    for (int q = 0; q < 2; q++) { NSArray *x = fp[q]; int sl = [x isKindOfClass:[NSArray class]] && x.count == 3 ? JI(x[0], -1) : -1, vec = sl >= 0 ? JI(x[1], -1) : -1, cmp = sl >= 0 ? JI(x[2], -1) : -1;
                        if (sl < 0 || sl > 15 || vec < 0 || vec > 4095 || cmp < 0 || cmp > 3) FAIL("fetch call %d: frag_pos uniform reference out of range", i);
                        o->fc_scale[i][q] = (uint32_t)(sl << 16 | vec << 2 | cmp); }
                    o->fc_fpos |= 1u << i; l = 0xff; }
                else if (JI(c[@"tiled"], 0)) { o->fc_tiled |= 1u << i; l = 0xfe; }
                else if (l < 0 || l >= 32) l = -1;
                if (i != o->nfc || r < 0 || r >= 256 || l < 0) FAIL("fetch call table not contiguous or out of range (entry %d)", i);
                if (JI(c[@"proj"], 0)) o->fc_proj |= 1u << i;
                o->fc_reg[o->nfc] = (uint8_t)r; o->fc_locn[o->nfc] = (uint8_t)l; o->nfc++; }
            for (NSNumber *r in JA(fe[@"mixed_regs"])) { int mr = JI(r, -1); if (mr >= 0 && mr < 256) o->fc_mixed[mr >> 6] |= 1ull << (mr & 63); }
            for (NSDictionary *u in JA(fe[@"outputs"])) { if (o->nfo >= 8) FAIL("more than 8 fetch outputs"); o->fo_color[o->nfo++] = (uint8_t)JI(JD(u)[@"color"], 0); }
        }
        NSArray *tg = j[@"threadgroup_size"];
        if ([tg isKindOfClass:[NSArray class]] && tg.count == 3) for (int i = 0; i < 3; i++) o->tg[i] = (uint16_t)JI(tg[i], 0);
        id spill = j[@"tg_spill"], sites = j[@"loop_sites"];
        if (spill && ![spill isKindOfClass:[NSNumber class]]) FAIL("tg_spill is not a number");
        if (sites && ![sites isKindOfClass:[NSArray class]]) FAIL("loop_sites is not a list");
        o->tg_spill = (uint32_t)[spill unsignedIntValue];
        o->loop_sites = (uint32_t)[sites count];
        o->mesh_spill = JB(j[@"mesh_spill"]);
        NSArray *pv = j[@"per_vertex"];
        if ([pv isKindOfClass:[NSArray class]]) for (NSNumber *l in pv) if ([l isKindOfClass:[NSNumber class]] && l.intValue >= 0 && l.intValue < 32) o->pv_mask |= 1u << l.intValue;
        o->pv_lib = JB(j[@"per_vertex_lib"]);
        NSDictionary *pvm = j[@"pvm"];
        if ([pvm isKindOfClass:[NSDictionary class]]) {
            NSArray *locs = pvm[@"locs"];
            if ([locs isKindOfClass:[NSArray class]]) for (NSNumber *l in locs) if ([l isKindOfClass:[NSNumber class]] && l.intValue >= 0 && l.intValue < 32) o->pvm_mask |= 1u << l.intValue;
            int pr = JI(pvm[@"prims"], 0);
            o->pvm_prims = (uint8_t)(pr > 0 && pr <= 32 ? pr : 0);
            o->pvm_pull = JB(pvm[@"pull"]) ? 1 : 0;
        }
        for (NSDictionary *u in JA(j[@"first_store"])) { if (o->nfirst >= 4) FAIL("more than 4 first-invocation stores");
            if (![u isKindOfClass:[NSDictionary class]]) FAIL("a first-invocation store is not an object");
            int reg = JI(u[@"reg"], -1), word = JI(u[@"word"], -1); if (reg < 0 || reg >= 16) FAIL("first-invocation store to storage slot %d", reg);
            if (word < 0 || word > 0xffff) FAIL("first-invocation store to word %d", word);   // a word past the bound buffer is refused where it is made (nvn_first_store_fits)
            o->first[o->nfirst].reg = (uint8_t)reg; o->first[o->nfirst].word = (uint16_t)word; o->first[o->nfirst++].value = (uint32_t)JU(u[@"value"]); }
        if (bad) FAIL("%d field(s) of another type than their own", bad);
        return 0;
    }
    #undef FAIL
}
#undef JI
#undef JU
#undef JB
#undef JS
#undef JA
#undef JD
