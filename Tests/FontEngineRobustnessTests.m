// SPDX-License-Identifier: GPL-3.0-only
// Standalone macOS checks for the Objective-C font engines (subset / edit /
// overlay, patcher, clock graft/generate) on malformed and mutated fonts.
// Run scripts/test-font-engines.sh.
#import <Foundation/Foundation.h>
#import "FacetFontSubset.h"
#import "FontPatcher.h"
#import "FacetClockFontEngine.h"
#include <stdlib.h>

static void ap8(NSMutableData *d, uint8_t v) { [d appendBytes:&v length:1]; }
static void ap16(NSMutableData *d, uint16_t v) { uint8_t b[2] = {v >> 8, v & 0xff}; [d appendBytes:b length:2]; }
static void ap32(NSMutableData *d, uint32_t v) { uint8_t b[4] = {v >> 24, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff}; [d appendBytes:b length:4]; }

static void putPair(NSMutableData *d, uint16_t a, uint16_t b) { ap16(d, a); ap16(d, b); }

static NSMutableData *buildCmap(void) {
    uint32_t cps[] = {0x30,0x31,0x32,0x33,0x34,0x35,0x36,0x37,0x38,0x39,0x41};
    int ncps = 11, segs = ncps + 1;
    NSMutableData *m = [NSMutableData data];
    NSMutableData *f4 = [NSMutableData data];
    uint16_t segX2 = (uint16_t)(segs * 2);
    uint16_t pow2 = 1, es = 0; while (pow2 * 2 <= segs) { pow2 *= 2; es++; }
    uint16_t searchRange = pow2 * 2, rangeShift = (uint16_t)(segX2 - searchRange);
    uint16_t f4len = (uint16_t)(16 + segX2 * 4);
    ap16(f4, 4); ap16(f4, f4len); ap16(f4, 0); ap16(f4, segX2); ap16(f4, searchRange); ap16(f4, es); ap16(f4, rangeShift);
    for (int i = 0; i < ncps; i++) ap16(f4, (uint16_t)cps[i]);
    ap16(f4, 0xFFFF);
    ap16(f4, 0);
    for (int i = 0; i < ncps; i++) ap16(f4, (uint16_t)cps[i]);
    ap16(f4, 0xFFFF);
    for (int i = 0; i < ncps; i++) ap16(f4, (uint16_t)(1 - cps[i]));
    ap16(f4, 1);
    for (int i = 0; i < segs; i++) ap16(f4, 0);
    NSMutableData *f12 = [NSMutableData data];
    uint32_t f12len = 16 + ncps * 12;
    ap16(f12, 12); ap16(f12, 0); ap32(f12, f12len); ap32(f12, 0); ap32(f12, ncps);
    for (int i = 0; i < ncps; i++) { ap32(f12, cps[i]); ap32(f12, cps[i]); ap32(f12, 1); }
    ap16(m, 0); ap16(m, 2);
    ap16(m, 3); ap16(m, 1); ap32(m, 20);
    ap16(m, 3); ap16(m, 10); ap32(m, 20 + (uint32_t)f4.length);
    [m appendData:f4]; [m appendData:f12];
    return m;
}

static NSDictionary<NSString *, NSData *> *tables(void) {
    NSMutableDictionary *t = [NSMutableDictionary dictionary];
    NSMutableData *head = [NSMutableData data];
    [head increaseLengthBy:54]; ap16(head, 0); // placeholder
    uint8_t *h = head.mutableBytes; h[0] = 0; h[1] = 1; h[2] = 0; h[3] = 0;
    h[18] = 0x03; h[19] = 0xE8;   // upm 1000
    h[50] = 0; h[51] = 1;         // long loca
    t[@"head"] = head;
    NSMutableData *maxp = [NSMutableData data]; ap32(maxp, 0x00010000); ap16(maxp, 2); ap16(maxp, 0); ap16(maxp, 0);
    t[@"maxp"] = maxp;
    NSMutableData *hhea = [NSMutableData data]; [hhea increaseLengthBy:36];
    uint8_t *hh = hhea.mutableBytes; hh[4] = 0x03; hh[5] = 0x20; hh[6] = 0xff; hh[7] = 0x38; hh[34] = 0; hh[35] = 2;
    t[@"hhea"] = hhea;
    NSMutableData *hmtx = [NSMutableData data]; ap16(hmtx, 500); ap16(hmtx, 0); ap16(hmtx, 600); ap16(hmtx, 10);
    t[@"hmtx"] = hmtx;
    NSMutableData *loca = [NSMutableData data]; ap32(loca, 0); ap32(loca, 0); ap32(loca, 20);
    t[@"loca"] = loca;
    NSMutableData *glyf = [NSMutableData data];
    ap16(glyf, 1); ap16(glyf, 0); ap16(glyf, 0); ap16(glyf, 200); ap16(glyf, 200);
    ap16(glyf, 0); ap16(glyf, 0); ap8(glyf, 0x37); ap8(glyf, 200); ap8(glyf, 200);
    while (glyf.length < 20) ap8(glyf, 0);
    t[@"glyf"] = glyf;
    t[@"cmap"] = buildCmap();
    return t;
}

static NSData *buildSfnt(NSDictionary<NSString *, NSData *> *t, NSUInteger baseOffset) {
    NSArray *tags = [t.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableData *out = [NSMutableData data];
    NSUInteger n = tags.count, dirSize = 12 + n * 16;
    NSUInteger cursor = baseOffset + dirSize;
    if (baseOffset) [out increaseLengthBy:baseOffset];
    ap32(out, 0x00010000); ap16(out, (uint16_t)n); ap16(out, 16); ap16(out, 0); ap16(out, (uint16_t)(n * 16 - 16));
    NSMutableData *body = [NSMutableData data];
    for (NSString *tag in tags) {
        NSData *d = t[tag];
        ap32(out, 0); // placeholder tag
        uint8_t *p = (uint8_t *)out.mutableBytes + out.length - 4;
        memcpy(p, tag.UTF8String, 4);
        ap32(out, 0);
        ap32(out, (uint32_t)cursor); ap32(out, (uint32_t)d.length);
        [body appendData:d];
        while (body.length & 3) ap8(body, 0);
        cursor += d.length; cursor = (cursor + 3) & ~3u;
    }
    [out appendData:body];
    return out;
}

static NSData *buildTTC(NSDictionary<NSString *, NSData *> *t) {
    NSUInteger headerLen = 16; // 1 face
    NSData *sfnt = buildSfnt(t, 0);
    NSMutableData *out = [NSMutableData data];
    ap32(out, 0x74746366); ap32(out, 0x00010000); ap32(out, 1); ap32(out, (uint32_t)headerLen);
    [out appendData:sfnt];
    uint8_t *bytes = out.mutableBytes;
    uint16_t n = (uint16_t)(((uint8_t *)sfnt.bytes)[4] << 8 | ((uint8_t *)sfnt.bytes)[5]);
    for (uint16_t i = 0; i < n; i++) {
        size_t rec = headerLen + 12 + (size_t)i * 16;
        uint32_t off = ((uint32_t)bytes[rec + 8] << 24) | ((uint32_t)bytes[rec + 9] << 16) | ((uint32_t)bytes[rec + 10] << 8) | bytes[rec + 11];
        off += (uint32_t)headerLen;
        bytes[rec + 8] = off >> 24; bytes[rec + 9] = off >> 16; bytes[rec + 10] = off >> 8; bytes[rec + 11] = off;
    }
    return out;
}

static uint64_t gState = 0x123456789abcdefULL;
static uint64_t nextRand(void) { gState ^= gState << 13; gState ^= gState >> 7; gState ^= gState << 17; return gState; }

static void exerciseSource(NSData *src, NSData *dev) {
    NSError *err = nil;
    NSData *r;
    r = FacetClockFontGenerate(dev, src, 1.0, 1.0, &err); (void)r;
    err = nil; r = FacetSystemFontGraft(dev, src, &err); (void)r;
    err = nil; uint32_t cps[3] = {0x41, 0x30, 0x4e2d};
    r = FacetFontSubsetTTF(src, 0, cps, 3, &err); (void)r;
    err = nil; r = FacetFontEdit(src, 1.25, 1.0, &err); (void)r;
    err = nil; r = FacetFontEdit(src, 1.0, 1.5, &err); (void)r;
    err = nil; r = FacetFontOverlayGlyphs(src, src, &err); (void)r;
    size_t n = 0; uint32_t *all = FacetFontAllCodepoints(src, &n); free(all);
    (void)FacetFontScriptCoverage(src, @"latin");
    (void)FacetFontScriptCoverage(src, @"han");
    NSString *why = nil; NSString *note = nil;
    (void)fontpatch_adapt(dev, src, &why, &note);
    (void)fontpatch_adapt(src, src, &why, &note);
    (void)fontpatch_family_name(src);
    (void)fontpatch_is_adapted(src);
    (void)fontpatch_source_usable(dev, src, &why);
}

int main(void) {
    @autoreleasepool {
        NSDictionary *t = tables();
        NSData *sfnt = buildSfnt(t, 0);
        NSData *ttc = buildTTC(t);
        NSError *err = nil;
        NSData *ok1 = FacetClockFontGenerate(ttc, sfnt, 1.0, 1.0, &err);
        if (!ok1) { fprintf(stderr, "valid clock generation failed: %s\n", err.localizedDescription.UTF8String); return 2; }
        err = nil; NSData *ok2 = FacetSystemFontGraft(ttc, sfnt, &err);
        if (!ok2) { fprintf(stderr, "valid graft failed: %s\n", err.localizedDescription.UTF8String); return 2; }
        err = nil; uint32_t cps[2] = {0x41, 0x42};
        NSData *ok3 = FacetFontSubsetTTF(sfnt, 0, cps, 2, &err);
        if (!ok3) { fprintf(stderr, "valid subset failed: %s\n", err.localizedDescription.UTF8String); return 2; }
        err = nil; if (!FacetFontEdit(sfnt, 1.2, 1.0, &err)) { fprintf(stderr, "valid edit failed\n"); return 2; }
        err = nil; if (!FacetFontOverlayGlyphs(sfnt, sfnt, &err)) { fprintf(stderr, "valid overlay failed: %s\n", err.localizedDescription.UTF8String); return 2; }
        printf("valid synthetic fonts OK (clock=%lu graft=%lu subset=%lu)\n",
               (unsigned long)ok1.length, (unsigned long)ok2.length, (unsigned long)ok3.length);

        // Truncations of both fonts.
        for (NSUInteger cut = 0; cut < sfnt.length; cut++) exerciseSource([sfnt subdataWithRange:NSMakeRange(0, cut)], ttc);
        for (NSUInteger cut = 0; cut < ttc.length; cut += 3) exerciseSource(sfnt, [ttc subdataWithRange:NSMakeRange(0, cut)]);
        // Random byte mutations.
        for (int iter = 0; iter < 1500; iter++) {
            NSMutableData *m = [sfnt mutableCopy];
            int flips = 1 + (int)(nextRand() % 12);
            for (int k = 0; k < flips && m.length; k++) {
                NSUInteger pos = nextRand() % m.length;
                ((uint8_t *)m.mutableBytes)[pos] = (uint8_t)nextRand();
            }
            exerciseSource(m, ttc);
            NSMutableData *d = [ttc mutableCopy];
            int df = 1 + (int)(nextRand() % 8);
            for (int k = 0; k < df && d.length; k++) {
                NSUInteger pos = nextRand() % d.length;
                ((uint8_t *)d.mutableBytes)[pos] = (uint8_t)nextRand();
            }
            exerciseSource(sfnt, d);
        }
        // Pure random buffers.
        for (int iter = 0; iter < 400; iter++) {
            NSUInteger len = nextRand() % 1024;
            NSMutableData *r = [NSMutableData dataWithLength:len];
            for (NSUInteger i = 0; i < len; i++) ((uint8_t *)r.mutableBytes)[i] = (uint8_t)nextRand();
            exerciseSource(r, ttc);
            exerciseSource(sfnt, r);
        }
        printf("engine robustness fuzz passed\n");
    }
    return 0;
}
