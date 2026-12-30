// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetClockFontEngine.m  (see header)
//  Validated on macOS against the real iOS 27.0.1 ADTNumeric.ttc before shipping.

#import "FacetClockFontEngine.h"

static uint16_t R16(const uint8_t *p) { return (p[0] << 8) | p[1]; }
static int16_t  S16(const uint8_t *p) { return (int16_t)((p[0] << 8) | p[1]); }
static uint32_t R32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }
static void W16(NSMutableData *d, int v) { uint8_t b[2] = {(v >> 8) & 0xff, v & 0xff}; [d appendBytes:b length:2]; }
static void W32(NSMutableData *d, uint32_t v) { uint8_t b[4] = {(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff}; [d appendBytes:b length:4]; }
static uint32_t CKSUM(NSData *t) {
    const uint8_t *p = t.bytes; NSUInteger n = t.length, i = 0; uint32_t s = 0;
    for (; i + 4 <= n; i += 4) s += R32(p + i);
    if (i < n) { uint8_t b[4] = {0,0,0,0}; for (NSUInteger k = 0; i + k < n; k++) b[k] = p[i + k]; s += R32(b); }
    return s;
}

static NSDictionary *sfntTables(NSData *d, NSUInteger base) {
    const uint8_t *p = d.bytes; NSMutableDictionary *m = [NSMutableDictionary dictionary];
    if (base + 6 > d.length) return m;
    int n = R16(p + base + 4);
    for (int i = 0; i < n; i++) {
        NSUInteger ro = base + 12 + (NSUInteger)i * 16; if (ro + 16 > d.length) break;
        const uint8_t *r = p + ro;
        NSString *tag = [[NSString alloc] initWithBytes:r length:4 encoding:NSASCIIStringEncoding];
        if (tag) m[tag] = @[@(R32(r + 8)), @(R32(r + 12))];
    }
    return m;
}

static NSDictionary *parseCmap(const uint8_t *t, NSUInteger len) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary]; if (len < 4) return m;
    int n = R16(t + 2); NSUInteger best = 0; int bs = -1;
    for (int i = 0; i < n; i++) {
        const uint8_t *r = t + 4 + i * 8; int pid = R16(r), eid = R16(r + 2); uint32_t off = R32(r + 4);
        int sc = (pid == 3 && eid == 10) ? 4 : (pid == 0 && eid >= 4) ? 4 : (pid == 3 && eid == 1) ? 3 : (pid == 0) ? 2 : 0;
        if (sc > bs) { bs = sc; best = off; }
    }
    if (!best || best >= len) return m;
    const uint8_t *s = t + best; int fmt = R16(s);
    if (fmt == 4) {
        int segX2 = R16(s + 6), seg = segX2 / 2;
        const uint8_t *endC = s + 14, *startC = endC + segX2 + 2, *idD = startC + segX2, *idR = idD + segX2;
        for (int i = 0; i < seg; i++) {
            int end = R16(endC + i * 2), st = R16(startC + i * 2); int16_t delta = S16(idD + i * 2); int ro = R16(idR + i * 2);
            for (int c = st; c <= end && c != 0xffff; c++) {
                int g; if (ro == 0) g = (c + delta) & 0xffff;
                else { const uint8_t *gp = idR + i * 2 + ro + (c - st) * 2; if (gp + 2 > s + len) continue; g = R16(gp); if (g) g = (g + delta) & 0xffff; }
                if (g) m[@(c)] = @(g);
            }
        }
    } else if (fmt == 12) {
        uint32_t ng = R32(s + 12);
        for (uint32_t i = 0; i < ng; i++) { const uint8_t *g = s + 16 + i * 12; uint32_t sc = R32(g), ec = R32(g + 4), sg = R32(g + 8);
            for (uint32_t c = sc; c <= ec; c++) m[@(c)] = @(sg + (c - sc)); }
    }
    return m;
}

typedef struct { NSData *data; uint32_t glyfOff, locaOff; int locFmt, numGlyphs, upm; const uint8_t *hmtx; int numHM; NSDictionary *cmap; } SrcFont;

static bool loadSrc(NSData *d, SrcFont *s) {
    if (d.length < 12) return false;
    const uint8_t *p = d.bytes; NSUInteger base = 0;
    if (R32(p) == 0x74746366) { if (d.length < 16) return false; base = R32(p + 12); }
    NSDictionary *t = sfntTables(d, base);
    NSArray *head = t[@"head"], *maxp = t[@"maxp"], *loca = t[@"loca"], *glyf = t[@"glyf"], *cmap = t[@"cmap"], *hhea = t[@"hhea"], *hmtx = t[@"hmtx"];
    if (!head || !glyf || !loca || !cmap || !maxp) return false;
    const uint8_t *hd = p + [head[0] unsignedIntValue];
    s->data = d; s->upm = R16(hd + 18); s->locFmt = S16(hd + 50);
    s->numGlyphs = R16(p + [maxp[0] unsignedIntValue] + 4);
    s->glyfOff = [glyf[0] unsignedIntValue]; s->locaOff = [loca[0] unsignedIntValue];
    s->numHM = hhea ? R16(p + [hhea[0] unsignedIntValue] + 34) : 0;
    s->hmtx = hmtx ? p + [hmtx[0] unsignedIntValue] : NULL;
    s->cmap = parseCmap(p + [cmap[0] unsignedIntValue], [cmap[1] unsignedIntValue]);
    return true;
}
static uint32_t srcLoca(SrcFont *s, int g) { const uint8_t *lo = (const uint8_t *)s->data.bytes + s->locaOff; return s->locFmt ? R32(lo + g * 4) : R16(lo + g * 2) * 2; }

static void bboxSrc(SrcFont *s, int gid, int *xmn, int *ymn, int *xmx, int *ymx) {
    uint32_t o = srcLoca(s, gid), e = srcLoca(s, gid + 1); *xmn = *ymn = *xmx = *ymx = 0; if (e <= o) return;
    const uint8_t *g = (const uint8_t *)s->data.bytes + s->glyfOff + o; *xmn = S16(g + 2); *ymn = S16(g + 4); *xmx = S16(g + 6); *ymx = S16(g + 8);
}

static double F2D14(const uint8_t *p) { return (double)(int16_t)((p[0] << 8) | p[1]) / 16384.0; }

// Growable accumulator of transformed contour points (absolute source-unit coords).
typedef struct { int *x, *y; uint8_t *on; int n, cap; int *ends; int nc, ecap; } Accum;
static void accPt(Accum *A, int x, int y, uint8_t on) {
    if (A->n >= A->cap) { A->cap = A->cap ? A->cap * 2 : 128;
        A->x = realloc(A->x, A->cap * sizeof(int)); A->y = realloc(A->y, A->cap * sizeof(int)); A->on = realloc(A->on, A->cap); }
    A->x[A->n] = x; A->y[A->n] = y; A->on[A->n] = on; A->n++;
}
static void accEnd(Accum *A, int e) {
    if (A->nc >= A->ecap) { A->ecap = A->ecap ? A->ecap * 2 : 32; A->ends = realloc(A->ends, A->ecap * sizeof(int)); }
    A->ends[A->nc++] = e;
}
static void accFree(Accum *A) { free(A->x); free(A->y); free(A->on); free(A->ends); }

// Flatten glyph `gid` into `A`, resolving composites recursively. Points are run
// through the affine (a,b,c,d,e,f): X = a*x + c*y + e, Y = b*x + d*y + f.
static void flatten(SrcFont *s, int gid, double a, double b, double c, double d, double e, double f, Accum *A, int depth) {
    if (depth > 6 || gid < 0 || gid >= s->numGlyphs) return;
    uint32_t o = srcLoca(s, gid), end = srcLoca(s, gid + 1); if (end <= o) return;
    const uint8_t *g = (const uint8_t *)s->data.bytes + s->glyfOff + o; int nc = S16(g);
    if (nc >= 0) {
        const uint8_t *p = g + 10; int *endPts = malloc(sizeof(int) * (nc > 0 ? nc : 1));
        for (int i = 0; i < nc; i++) endPts[i] = R16(p + i * 2); p += nc * 2;
        int numPts = nc ? endPts[nc - 1] + 1 : 0; int instr = R16(p); p += 2 + instr;
        uint8_t *fl = malloc(numPts > 0 ? numPts : 1); int fi = 0;
        while (fi < numPts) { uint8_t ff = *p++; fl[fi++] = ff; if (ff & 0x08) { int r = *p++; while (r-- > 0 && fi < numPts) fl[fi++] = ff; } }
        int *xs = malloc(sizeof(int) * (numPts > 0 ? numPts : 1)), *ys = malloc(sizeof(int) * (numPts > 0 ? numPts : 1)); int x = 0, y = 0;
        for (int i = 0; i < numPts; i++) { uint8_t ff = fl[i]; int dx = 0; if (ff & 0x02) { dx = *p++; if (!(ff & 0x10)) dx = -dx; } else if (!(ff & 0x10)) { dx = S16(p); p += 2; } x += dx; xs[i] = x; }
        for (int i = 0; i < numPts; i++) { uint8_t ff = fl[i]; int dy = 0; if (ff & 0x04) { dy = *p++; if (!(ff & 0x20)) dy = -dy; } else if (!(ff & 0x20)) { dy = S16(p); p += 2; } y += dy; ys[i] = y; }
        int base = 0;
        for (int ci = 0; ci < nc; ci++) {
            int stop = endPts[ci];
            for (int i = base; i <= stop; i++) {
                double X = a * xs[i] + c * ys[i] + e, Y = b * xs[i] + d * ys[i] + f;
                accPt(A, (int)llround(X), (int)llround(Y), fl[i] & 0x01);
            }
            accEnd(A, A->n - 1); base = stop + 1;
        }
        free(endPts); free(fl); free(xs); free(ys);
    } else {
        const uint8_t *p = g + 10;
        for (;;) {
            int flags = R16(p); int cgid = R16(p + 2); p += 4;
            int a1, a2;
            if (flags & 0x0001) { a1 = S16(p); a2 = S16(p + 2); p += 4; } else { a1 = (int8_t)p[0]; a2 = (int8_t)p[1]; p += 2; }
            double m00 = 1, m01 = 0, m10 = 0, m11 = 1;
            if (flags & 0x0008) { m00 = m11 = F2D14(p); p += 2; }
            else if (flags & 0x0040) { m00 = F2D14(p); m11 = F2D14(p + 2); p += 4; }
            else if (flags & 0x0080) { m00 = F2D14(p); m01 = F2D14(p + 2); m10 = F2D14(p + 4); m11 = F2D14(p + 6); p += 8; }
            double dx = 0, dy = 0; if (flags & 0x0002) { dx = a1; dy = a2; } // ARGS_ARE_XY_VALUES (ignore point-matching)
            // Compose child (m,dx,dy) under parent (a..f): point-matching components collapse to translation only.
            double na = a * m00 + c * m01, nb = b * m00 + d * m01;
            double nc2 = a * m10 + c * m11, nd = b * m10 + d * m11;
            double ne = a * dx + c * dy + e, nf = b * dx + d * dy + f;
            flatten(s, cgid, na, nb, nc2, nd, ne, nf, A, depth + 1);
            if (!(flags & 0x0020)) break; // MORE_COMPONENTS
        }
    }
}

// Emit a simple glyf for `gid` scaled by `sc` and translated by (tx,ty). Composite
// sources are flattened to contours first, so the output never references other glyphs.
static NSData *xformGlyph(SrcFont *s, int gid, double sc, double tx, double ty, bool *composite) {
    *composite = false;
    Accum A = {0}; flatten(s, gid, sc, 0, 0, sc, tx, ty, &A, 0);
    if (A.n == 0 || A.nc == 0) { accFree(&A); return [NSData data]; }
    int xmn = INT_MAX, ymn = INT_MAX, xmx = INT_MIN, ymx = INT_MIN;
    for (int i = 0; i < A.n; i++) { if (A.x[i] < xmn) xmn = A.x[i]; if (A.x[i] > xmx) xmx = A.x[i]; if (A.y[i] < ymn) ymn = A.y[i]; if (A.y[i] > ymx) ymx = A.y[i]; }
    NSMutableData *out = [NSMutableData data];
    W16(out, A.nc); W16(out, xmn); W16(out, ymn); W16(out, xmx); W16(out, ymx);
    for (int i = 0; i < A.nc; i++) W16(out, A.ends[i]); W16(out, 0);
    NSMutableData *flags = [NSMutableData data], *xd = [NSMutableData data], *yd = [NSMutableData data];
    int px = 0, py = 0;
    for (int i = 0; i < A.n; i++) { uint8_t f = A.on[i] & 0x01; int dx = A.x[i] - px, dy = A.y[i] - py;
        if (dx == 0) f |= 0x10; else if (dx >= -255 && dx <= 255) { f |= 0x02; if (dx > 0) f |= 0x10; uint8_t z = abs(dx); [xd appendBytes:&z length:1]; } else W16(xd, (uint16_t)(int16_t)dx);
        if (dy == 0) f |= 0x20; else if (dy >= -255 && dy <= 255) { f |= 0x04; if (dy > 0) f |= 0x20; uint8_t z = abs(dy); [yd appendBytes:&z length:1]; } else W16(yd, (uint16_t)(int16_t)dy);
        [flags appendBytes:&f length:1]; px = A.x[i]; py = A.y[i]; }
    [out appendData:flags]; [out appendData:xd]; [out appendData:yd];
    while (out.length & 1) { uint8_t z = 0; [out appendBytes:&z length:1]; }
    accFree(&A);
    return out;
}

// Build the char->gid map of a device face and, for every gid a source-covered
// code point points at, remember the source gid to graft in (first char wins).
static NSDictionary *graftSet(NSDictionary *devCmap, SrcFont *s) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSNumber *cp in devCmap) {
        NSNumber *sg = s->cmap[cp];
        if (!sg) continue;
        NSNumber *gid = devCmap[cp];
        if (!m[gid]) m[gid] = sg;   // keep original glyph when source lacks it
    }
    return m;
}

NSData *FacetSystemFontGraft(NSData *deviceCollection, NSData *sourceFont, NSError **error) {
    #define FAILG(msg) do { if (error) *error = [NSError errorWithDomain:@"FacetFontGraft" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; return nil; } while (0)
    SrcFont src;
    if (!loadSrc(sourceFont, &src)) FAILG(@"the chosen font has no TrueType outlines (use a .ttf, not a CFF/.otf)");
    if (deviceCollection.length < 12) FAILG(@"could not read the device font");
    const uint8_t *D = deviceCollection.bytes;
    if (R32(D) != 0x74746366) FAILG(@"the device font is not a collection");
    int nF = R32(D + 8); if (nF <= 0 || nF > 128) FAILG(@"unexpected font structure");

    NSArray *drop = @[@"GPOS", @"GSUB", @"GDEF", @"kern", @"morx", @"mort",
                      @"gvar", @"HVAR", @"MVAR", @"VVAR", @"avar", @"fvar",
                      @"STAT", @"cvar", @"DSIG"];
    NSMutableData *out = [NSMutableData data];
    W32(out, 0x74746366); W32(out, 0x00010000); W32(out, nF);
    NSUInteger dpos = out.length; for (int i = 0; i < nF; i++) W32(out, 0);
    NSMutableArray *faceDirs = [NSMutableArray array];
    // Shared tables (identical byte range reused by several faces) are emitted
    // once; later faces point at the same output. Keyed by "tag|off|len".
    NSMutableDictionary *emitted = [NSMutableDictionary dictionary];   // key -> @[pos,len,cksum]
    NSMutableDictionary *rebuilt = [NSMutableDictionary dictionary];   // "off|len" -> @{glyf,loca}
    int grafted = 0;

    // Emit a table body once (4-aligned), returning its [pos,len,cksum].
    NSArray *(^emit)(NSString *, NSData *) = ^NSArray *(NSString *key, NSData *td) {
        NSArray *cached = emitted[key];
        if (cached) return cached;
        uint32_t ck = CKSUM(td); NSUInteger ab = out.length;
        [out appendData:td];
        while (out.length & 3) { uint8_t z = 0; [out appendBytes:&z length:1]; }
        NSArray *rec = @[@(ab), @(td.length), @(ck)];
        emitted[key] = rec;
        return rec;
    };

    for (int fi = 0; fi < nF; fi++) {
        NSUInteger fo = R32(D + 12 + fi * 4); if (fo + 12 > deviceCollection.length) FAILG(@"corrupt font");
        int numT = R16(D + fo + 4);
        NSMutableDictionary *tab = [NSMutableDictionary dictionary];   // tag -> @[off,len]
        for (int t = 0; t < numT; t++) { const uint8_t *r = D + fo + 12 + t * 16;
            NSString *tg = [[NSString alloc] initWithBytes:r length:4 encoding:NSASCIIStringEncoding];
            if (tg) tab[tg] = @[@(R32(r + 8)), @(R32(r + 12))]; }
        #define TBG(x) ({ NSArray *a = tab[x]; a ? [NSData dataWithBytes:D + [a[0] unsignedIntValue] length:[a[1] unsignedIntValue]] : nil; })
        NSArray *glyfA = tab[@"glyf"], *locaA = tab[@"loca"], *headA = tab[@"head"], *maxpA = tab[@"maxp"];
        NSData *cmapD = TBG(@"cmap");

        // Rebuild (or reuse) this face's glyf+loca with the source outlines.
        NSData *nglyf = nil, *nloca = nil;
        if (glyfA && locaA && headA && maxpA && cmapD) {
            NSString *gkey = [NSString stringWithFormat:@"%@|%@", glyfA[0], glyfA[1]];
            NSDictionary *cached = rebuilt[gkey];
            if (cached) { nglyf = cached[@"glyf"]; nloca = cached[@"loca"]; }
            else {
                NSData *headD = TBG(@"head"), *maxpD = TBG(@"maxp"), *locaD = TBG(@"loca"), *glyfD = TBG(@"glyf");
                const uint8_t *hd = headD.bytes; int upm = R16(hd + 18), locFmt = S16(hd + 50);
                int numGlyphs = R16((const uint8_t *)maxpD.bytes + 4);
                NSDictionary *cmap = parseCmap(cmapD.bytes, cmapD.length);
                const uint8_t *lo = locaD.bytes;
                uint32_t *gOff = malloc(sizeof(uint32_t) * (numGlyphs + 1));
                for (int i = 0; i <= numGlyphs; i++) gOff[i] = locFmt ? R32(lo + i * 4) : R16(lo + i * 2) * 2;
                const uint8_t *gf = glyfD.bytes;
                double s = src.upm > 0 ? (double)upm / (double)src.upm : 1.0;
                NSDictionary *swap = graftSet(cmap, &src);
                NSMutableData *ng = [NSMutableData data], *nl = [NSMutableData data];
                for (int g = 0; g < numGlyphs; g++) {
                    W32(nl, (uint32_t)ng.length);
                    NSData *gb = nil;
                    NSNumber *sg = swap[@(g)];
                    if (sg) {
                        bool comp; NSData *x = xformGlyph(&src, sg.intValue, s, 0, 0, &comp);
                        if (x.length > 0) gb = x;   // empty flatten -> keep original
                    }
                    if (gb) { [ng appendData:gb]; grafted++; }
                    else { uint32_t a0 = gOff[g], a1 = gOff[g + 1]; if (a1 > a0 && a1 <= glyfD.length) [ng appendBytes:gf + a0 length:a1 - a0]; }
                    while (ng.length & 1) { uint8_t z = 0; [ng appendBytes:&z length:1]; }
                }
                W32(nl, (uint32_t)ng.length);
                free(gOff);
                nglyf = ng; nloca = nl;
                rebuilt[gkey] = @{@"glyf": ng, @"loca": nl};
            }
        }

        // Assemble this face's table directory, reusing shared output tables.
        NSMutableDictionary *faceTables = [NSMutableDictionary dictionary];  // tag -> key
        NSMutableArray *recs = [NSMutableArray array];   // @[tag,pos,len,cksum]
        for (NSString *tg in tab) {
            if ([drop containsObject:tg]) continue;
            NSArray *off = tab[tg];
            NSString *key; NSData *body;
            if ([tg isEqualToString:@"glyf"] && nglyf) { key = [NSString stringWithFormat:@"glyf|%@|%@", off[0], off[1]]; body = nglyf; }
            else if ([tg isEqualToString:@"loca"] && nloca) { key = [NSString stringWithFormat:@"loca|%@|%@", off[0], off[1]]; body = nloca; }
            else if ([tg isEqualToString:@"head"]) {
                NSMutableData *nh = [TBG(@"head") mutableCopy]; uint8_t *hp = nh.mutableBytes;
                hp[8] = hp[9] = hp[10] = hp[11] = 0;   // checkSumAdjustment
                if (nglyf) { hp[50] = 0; hp[51] = 1; }  // indexToLocFormat = long
                key = [NSString stringWithFormat:@"head|%@|%@", off[0], off[1]]; body = nh;
            } else { key = [NSString stringWithFormat:@"%@|%@|%@", tg, off[0], off[1]]; body = TBG(tg); }
            if (!body) continue;
            NSArray *rec = emit(key, body);
            [recs addObject:@[tg, rec[0], rec[1], rec[2]]];
            faceTables[tg] = key;
        }

        // Face directory: sorted table records.
        [recs sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
        int ntab = (int)recs.count;
        [faceDirs addObject:@(out.length)];
        int sr = 1, es = 0; while (sr * 2 <= ntab) { sr *= 2; es++; }
        W32(out, 0x00010000); W16(out, ntab); W16(out, sr * 16); W16(out, es); W16(out, ntab * 16 - sr * 16);
        for (NSArray *r in recs) {
            const char *tc = [r[0] UTF8String]; [out appendBytes:tc length:4];
            W32(out, [r[3] unsignedIntValue]); W32(out, [r[1] unsignedIntValue]); W32(out, [r[2] unsignedIntValue]);
        }
        #undef TBG
    }
    { uint8_t *ob = out.mutableBytes; for (int i = 0; i < nF; i++) { uint32_t v = [faceDirs[i] unsignedIntValue]; NSUInteger p = dpos + i * 4;
        ob[p] = v >> 24; ob[p + 1] = v >> 16; ob[p + 2] = v >> 8; ob[p + 3] = v; } }
    if (grafted == 0) FAILG(@"the chosen font covers none of this font's characters");
    return out;
    #undef FAILG
}

NSData *FacetClockFontGenerate(NSData *deviceCollection, NSData *sourceFont, double scaleP, double spacingP, NSError **error) {
    #define FAIL(msg) do { if (error) *error = [NSError errorWithDomain:@"FacetClockFont" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; return nil; } while (0)
    if (scaleP <= 0.05) scaleP = 1.0; if (spacingP <= 0.05) spacingP = 1.0;
    SrcFont src;
    if (!loadSrc(sourceFont, &src)) FAIL(@"the chosen font has no TrueType outlines (.otf/CFF fonts are not supported yet — use a .ttf)");
    if (deviceCollection.length < 12) FAIL(@"could not read the device clock font");
    const uint8_t *D = deviceCollection.bytes;
    if (R32(D) != 0x74746366) FAIL(@"the device clock font is not a font collection");
    int nF = R32(D + 8); if (nF <= 0 || nF > 64) FAIL(@"unexpected clock font structure");
    int targets[] = {0x30,0x31,0x32,0x33,0x34,0x35,0x36,0x37,0x38,0x39,0x3a,0x2e,0x2f}; int NT = 13;
    // Tallest ink among the glyphs we actually swap, in source units — used to
    // clamp the per-face scale so nothing overshoots the clock's line box.
    double maxSrcInk = 0;
    for (int k = 0; k < NT; k++) { NSNumber *sgn = src.cmap[@(targets[k])]; if (!sgn) continue;
        int a0, b0, c0, d0; bboxSrc(&src, sgn.intValue, &a0, &b0, &c0, &d0);
        double h = d0 - b0; if (h > maxSrcInk) maxSrcInk = h; }
    NSMutableData *out = [NSMutableData data];
    W32(out, 0x74746366); W32(out, 0x00010000); W32(out, nF);
    NSUInteger dpos = out.length; for (int i = 0; i < nF; i++) W32(out, 0);
    NSMutableArray *faceDirs = [NSMutableArray array];
    int swappedFaces = 0;

    for (int fi = 0; fi < nF; fi++) {
        NSUInteger fo = R32(D + 12 + fi * 4); if (fo + 12 > deviceCollection.length) FAIL(@"corrupt clock font");
        int numT = R16(D + fo + 4);
        NSMutableDictionary *tab = [NSMutableDictionary dictionary];
        for (int t = 0; t < numT; t++) { const uint8_t *r = D + fo + 12 + t * 16;
            NSString *tg = [[NSString alloc] initWithBytes:r length:4 encoding:NSASCIIStringEncoding];
            if (tg) tab[tg] = @[@(R32(r + 8)), @(R32(r + 12))]; }
        #define TB(x) ({ NSArray *a = tab[x]; a ? [NSData dataWithBytes:D + [a[0] unsignedIntValue] length:[a[1] unsignedIntValue]] : nil; })
        NSData *headD = TB(@"head"), *maxpD = TB(@"maxp"), *hheaD = TB(@"hhea"), *locaD = TB(@"loca"), *glyfD = TB(@"glyf"), *hmtxD = TB(@"hmtx"), *cmapD = TB(@"cmap");
        if (!headD || !maxpD || !hheaD || !locaD || !glyfD || !hmtxD || !cmapD) FAIL(@"a clock face is missing required tables");
        const uint8_t *hd = headD.bytes; int upm = R16(hd + 18), locFmt = S16(hd + 50);
        int numGlyphs = R16((const uint8_t *)maxpD.bytes + 4), numHM = R16((const uint8_t *)hheaD.bytes + 34);
        NSDictionary *cmap = parseCmap(cmapD.bytes, cmapD.length);
        const uint8_t *lo = locaD.bytes; uint32_t *gOff = malloc(sizeof(uint32_t) * (numGlyphs + 1));
        for (int i = 0; i <= numGlyphs; i++) gOff[i] = locFmt ? R32(lo + i * 4) : R16(lo + i * 2) * 2;
        const uint8_t *gf = glyfD.bytes; const uint8_t *hm = hmtxD.bytes;
        int (^advOf)(int) = ^int(int g) { int i = g < numHM ? g : numHM - 1; return R16(hm + i * 4); };
        int zeroGid = [cmap[@(0x30)] intValue];
        int zyMin = 0, zyMax = 0; if (zeroGid > 0 && gOff[zeroGid + 1] > gOff[zeroGid]) { const uint8_t *g = gf + gOff[zeroGid]; zyMin = S16(g + 4); zyMax = S16(g + 8); }
        double devH = zyMax - zyMin; if (devH < 1) devH = upm * 0.7;
        double devVC = (zyMin + zyMax) / 2.0;
        int sz = [src.cmap[@(0x30)] intValue]; int sa, sb, scx, sdy; bboxSrc(&src, sz, &sa, &sb, &scx, &sdy);
        double srcH = sdy - sb; if (srcH < 1) srcH = src.upm * 0.5;
        double s = (devH / srcH) * scaleP;
        // Line-box guard: keep the tallest swapped glyph inside the face's vertical
        // extent (hhea ascent − descent) so a tall font can't spill past the clock.
        int hAsc = S16((const uint8_t *)hheaD.bytes + 4), hDesc = S16((const uint8_t *)hheaD.bytes + 6);
        double lineBox = (double)hAsc - (double)hDesc;
        if (lineBox > 1 && maxSrcInk > 1 && maxSrcInk * s > lineBox * 0.96) s = (lineBox * 0.96) / maxSrcInk;

        NSMutableDictionary *newG = [NSMutableDictionary dictionary], *newA = [NSMutableDictionary dictionary];
        for (int k = 0; k < NT; k++) {
            int ch = targets[k]; NSNumber *gn = cmap[@(ch)]; if (!gn) continue; int gid = gn.intValue;
            NSNumber *sgn = src.cmap[@(ch)]; if (!sgn) continue; int sg = sgn.intValue;
            int bxmn, bymn, bxmx, bymx; bboxSrc(&src, sg, &bxmn, &bymn, &bxmx, &bymx);
            double inkW = (bxmx - bxmn) * s, inkVC = ((bymn + bymx) / 2.0) * s;
            int dadv = advOf(gid); int adv = (int)llround(fmax(dadv * spacingP, inkW + 0.12 * upm));
            double tx = (adv - inkW) / 2.0 - bxmn * s, ty = devVC - inkVC;
            bool comp; NSData *gb = xformGlyph(&src, sg, s, tx, ty, &comp);
            if (comp || !gb) continue; newG[@(gid)] = gb; newA[@(gid)] = @(adv);
        }
        if (newG.count) swappedFaces++;
        NSMutableData *nglyf = [NSMutableData data], *nloca = [NSMutableData data];
        for (int g = 0; g < numGlyphs; g++) { W32(nloca, (uint32_t)nglyf.length); NSData *gb = newG[@(g)];
            if (gb) [nglyf appendData:gb]; else { uint32_t a0 = gOff[g], a1 = gOff[g + 1]; if (a1 > a0) [nglyf appendBytes:gf + a0 length:a1 - a0]; }
            while (nglyf.length & 1) { uint8_t z = 0; [nglyf appendBytes:&z length:1]; } }
        W32(nloca, (uint32_t)nglyf.length);
        NSMutableData *nhmtx = [NSMutableData data]; const uint8_t *oh = hmtxD.bytes;
        for (int g = 0; g < numHM; g++) { int adv = newA[@(g)] ? [newA[@(g)] intValue] : R16(oh + g * 4); int lsb = S16(oh + g * 4 + 2); W16(nhmtx, adv); W16(nhmtx, lsb); }
        NSUInteger tailLen = hmtxD.length - (NSUInteger)numHM * 4; if ((NSInteger)tailLen > 0) [nhmtx appendBytes:oh + numHM * 4 length:tailLen];
        NSArray *drop = @[@"GPOS", @"GSUB", @"GDEF", @"kern", @"morx", @"mort", @"gvar", @"HVAR", @"MVAR", @"VVAR"];
        NSMutableDictionary *ot = [NSMutableDictionary dictionary];
        for (NSString *tg in tab) { if ([drop containsObject:tg]) continue; ot[tg] = TB(tg); }
        ot[@"glyf"] = nglyf; ot[@"loca"] = nloca; ot[@"hmtx"] = nhmtx;
        NSMutableData *nhead = [headD mutableCopy]; uint8_t *hp = nhead.mutableBytes; hp[8] = hp[9] = hp[10] = hp[11] = 0; hp[50] = 0; hp[51] = 1; ot[@"head"] = nhead;
        free(gOff);
        NSArray *tags = [ot.allKeys sortedArrayUsingSelector:@selector(compare:)]; int ntab = (int)tags.count;
        [faceDirs addObject:@(out.length)];
        int sr = 1, es = 0; while (sr * 2 <= ntab) { sr *= 2; es++; }
        W32(out, 0x00010000); W16(out, ntab); W16(out, sr * 16); W16(out, es); W16(out, ntab * 16 - sr * 16);
        NSUInteger recStart = out.length; for (int i = 0; i < ntab * 16; i++) { uint8_t z = 0; [out appendBytes:&z length:1]; }
        NSMutableArray *recs = [NSMutableArray array];
        for (NSString *tg in tags) { NSData *td = ot[tg]; NSUInteger ab = out.length; uint32_t ck = CKSUM(td); [out appendData:td];
            while (out.length & 3) { uint8_t z = 0; [out appendBytes:&z length:1]; } [recs addObject:@[tg, @(ck), @(ab), @(td.length)]]; }
        uint8_t *ob = out.mutableBytes; NSUInteger rp = recStart;
        for (NSArray *r in recs) { const char *tc = [r[0] UTF8String]; memcpy(ob + rp, tc, 4);
            uint32_t ck = [r[1] unsignedIntValue], of = [r[2] unsignedIntValue], ln = [r[3] unsignedIntValue];
            ob[rp + 4] = ck >> 24; ob[rp + 5] = ck >> 16; ob[rp + 6] = ck >> 8; ob[rp + 7] = ck;
            ob[rp + 8] = of >> 24; ob[rp + 9] = of >> 16; ob[rp + 10] = of >> 8; ob[rp + 11] = of;
            ob[rp + 12] = ln >> 24; ob[rp + 13] = ln >> 16; ob[rp + 14] = ln >> 8; ob[rp + 15] = ln; rp += 16; }
        #undef TB
    }
    { uint8_t *ob = out.mutableBytes; for (int i = 0; i < nF; i++) { uint32_t v = [faceDirs[i] unsignedIntValue]; NSUInteger p = dpos + i * 4;
        ob[p] = v >> 24; ob[p + 1] = v >> 16; ob[p + 2] = v >> 8; ob[p + 3] = v; } }
    if (swappedFaces == 0) FAIL(@"the chosen font has no digits (0-9) to use");
    return out;
    #undef FAIL
}
