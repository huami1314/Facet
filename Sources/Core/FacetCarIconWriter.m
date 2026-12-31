// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetCarIconWriter.m
//  见 FacetCarIconWriter.h。私有 CoreUI 接口声明来自 iOS 27.2.1 CoreUI 二进制逆向核对，
//  配方参考开源 AssetCatalogWrapper(BomberFish/PrivateKits，无 LICENSE，故此处独立实现)。

#import "FacetCarIconWriter.h"
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <math.h>

static void (^gLog)(NSString *) = nil;
static void WLog(NSString *fmt, ...) {
    if (!gLog) return;
    va_list a; va_start(a, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    gLog(s);
}
void FacetCarIconWriterSetLog(void (^_Nullable log)(NSString *)) { gLog = [log copy]; }

#pragma mark - 私有 CoreUI 接口（来自二进制核对）

@interface CUIRenditionKey : NSObject <NSCopying>
- (const void *)keyList;
- (instancetype)initWithKeyList:(const void *)keyList;
@property(nonatomic) long long themeElement;
@property(nonatomic) long long themePart;
@property(nonatomic) long long themeAppearance;
@property(nonatomic) long long themeScale;
@property(nonatomic) long long themeIdiom;
@end

@interface CUIThemeRendition : NSObject
- (NSString *)name;
- (CGImageRef)unslicedImage;
- (CGImageRef)uncroppedImage;
- (CGSize)unslicedSize;
- (unsigned long long)colorSpaceID;
- (double)scale;
- (long long)templateRenderingMode;
- (NSString *)utiType;
- (bool)isVectorBased;
- (bool)isInternalLink;
- (CUIRenditionKey *)linkingToRendition;
- (nullable instancetype)initWithCSIData:(NSData *)csiData forKey:(const void *)keyList;
- (nullable instancetype)initWithCSIData:(NSData *)csiData forKey:(const void *)keyList version:(unsigned int)version;
- (CGRect)_destinationFrame;
@property(nonatomic) long long type;
@property(nonatomic) unsigned int subtype;
@property(nonatomic) int blendMode;
@property(nonatomic) int exifOrientation;
@property(nonatomic) double opacity;
@end

@interface CUINamedLookup : NSObject
@property(copy, nonatomic) NSString *name;
@property(readonly, nonatomic) NSString *appearance;
@property(readonly, nonatomic, getter=_rendition) CUIThemeRendition *rendition;
@property(copy, nonatomic) CUIRenditionKey *key;
@end

@interface CUIStructuredThemeStore : NSObject
- (NSData *)convertRenditionKeyToKeyData:(const void *)keyList;
@end

@interface CUICatalog : NSObject
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (void)enumerateNamedLookupsUsingBlock:(void (^)(CUINamedLookup *namedAsset))block;
- (CUIStructuredThemeStore *)_themeStore;
@end

@interface CUICommonAssetStorage : NSObject
- (instancetype)initWithPath:(NSString *)path forWriting:(bool)writing;
- (NSData *)assetForKey:(NSData *)key;
- (NSArray<NSData *> *)allAssetKeys;
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(const void *keyList, NSData *csiData))block;
- (unsigned short)appearanceIdentifierForName:(NSString *)name;
@end

@interface CUIMutableCommonAssetStorage : CUICommonAssetStorage
- (bool)setAsset:(NSData *)asset forKey:(NSData *)key;
- (void)removeAssetForKey:(NSData *)key;
- (bool)writeToDiskAndCompact:(bool)compact;
- (void)setAppearanceIdentifier:(unsigned short)ident forName:(NSString *)name;
@end

@interface CSIBitmapWrapper : NSObject
- (instancetype)initWithPixelWidth:(unsigned int)width pixelHeight:(unsigned int)height;
- (CGContextRef)bitmapContext;
@end

@interface CSIGenerator : NSObject
- (instancetype)initWithCanvasSize:(CGSize)size sliceCount:(unsigned int)count layout:(short)layout;
- (void)addBitmap:(CSIBitmapWrapper *)wrapper;
- (void)addSliceRect:(CGRect)rect;
- (NSData *)CSIRepresentationWithCompression:(bool)compress;
@property(copy, nonatomic) NSString *name;
@property(nonatomic) short colorSpaceID;
@property(nonatomic) unsigned int scaleFactor;
@property(nonatomic) int exifOrientation;
@property(nonatomic) double opacity;
@property(nonatomic) int blendMode;
@property(nonatomic) long long templateRenderingMode;
@property(copy, nonatomic) NSString *utiType;
@property(nonatomic) bool isVectorBased;
@end

#pragma mark - 工具

static NSString *Fail(NSString **failure, NSString *msg) {
    if (failure) *failure = msg;
    WLog(@"FAIL: %@", msg);
    return nil;
}

static BOOL ClassesPresent(void) {
    return NSClassFromString(@"CUICatalog") && NSClassFromString(@"CUIMutableCommonAssetStorage")
        && NSClassFromString(@"CSIGenerator") && NSClassFromString(@"CSIBitmapWrapper");
}

/// icon rendition 判定：themeElement==85 && themePart==220（与 AssetCatalogWrapper 一致）。
static BOOL IsIconLookup(CUINamedLookup *lk) {
    CUIRenditionKey *k = lk.key;
    return k.themeElement == 85 && k.themePart == 220;
}

/// 按原 rendition 的尺寸/元数据，用新图重建一份 CSI blob。失败返回 nil。
static NSData *BuildCSI(CUIThemeRendition *rend, CGImageRef newImage) {
    CGSize size = [rend unslicedSize];
    if (size.width < 1 || size.height < 1) return nil;
    // CSIGenerator 的 layout 取原 rendition 的 type/subtype（AssetCatalogWrapper 同款）。
    short layout = (rend.type == 0) ? (short)rend.subtype : (short)rend.type;
    // 运行时拿类，避免链接期引用 CoreUI 私有符号（_OBJC_CLASS_$_CSIGenerator 等）。
    CSIGenerator *gen = [(CSIGenerator *)[NSClassFromString(@"CSIGenerator") alloc]
        initWithCanvasSize:size sliceCount:1 layout:layout];
    CSIBitmapWrapper *wrapper =
        [(CSIBitmapWrapper *)[NSClassFromString(@"CSIBitmapWrapper") alloc]
            initWithPixelWidth:(unsigned)size.width pixelHeight:(unsigned)size.height];
    if (!gen || !wrapper) return nil;
    CGContextRef ctx = [wrapper bitmapContext];
    if (!ctx) return nil;
    CGContextClearRect(ctx, CGRectMake(0, 0, size.width, size.height));
    CGContextDrawImage(ctx, CGRectMake(0, 0, size.width, size.height), newImage);
    [gen addBitmap:wrapper];
    @try { [gen addSliceRect:[rend _destinationFrame]]; } @catch (__unused NSException *e) {}
    // prepareToEdit：把原 rendition 的元数据抄到 generator（这步保证 scale!=0、外观属性正确）。
    gen.name = [rend name];
    gen.blendMode = rend.blendMode;
    gen.colorSpaceID = (short)[rend colorSpaceID];
    gen.exifOrientation = rend.exifOrientation;
    gen.opacity = rend.opacity;
    gen.scaleFactor = (unsigned)[rend scale];
    @try { gen.templateRenderingMode = [rend templateRenderingMode]; } @catch (__unused NSException *e) {}
    @try { gen.utiType = [rend utiType]; } @catch (__unused NSException *e) {}
    @try { gen.isVectorBased = [rend isVectorBased]; } @catch (__unused NSException *e) {}
    return [gen CSIRepresentationWithCompression:YES];
}

/// Reconstructs the target CUIThemeRendition from a rendition's CSI blob.
/// The available initializer differs between iOS versions: on iOS 27.0.1
/// `initWithCSIData:forKey:` no longer exists (sending it raises unrecognized
/// selector and aborts), while only `initWithCSIData:forKey:version:` is
/// implemented; older systems may have the reverse. Probe the method table
/// first and fall back to the versioned initializer.
static CUIThemeRendition *ReconstructRendition(Class rendClass, NSData *csi, const void *keyList) {
    if (!rendClass || csi.length == 0 || !keyList) return nil;
    BOOL has2 = [rendClass instancesRespondToSelector:@selector(initWithCSIData:forKey:)];
    BOOL has3 = [rendClass instancesRespondToSelector:@selector(initWithCSIData:forKey:version:)];
    if (!has2 && !has3) {
        WLog(@"CUIThemeRendition: no usable initWithCSIData initializer (2-arg=%d 3-arg=%d)", has2, has3);
        return nil;
    }
    CUIThemeRendition *real = nil;
    @try {
        if (has2) {
            real = [[rendClass alloc] initWithCSIData:csi forKey:keyList];
        } else {
            real = [[rendClass alloc] initWithCSIData:csi forKey:keyList version:0];
        }
    } @catch (NSException *ex) {
        WLog(@"CUIThemeRendition init exception: %@ %@", ex.name, ex.reason ?: @"");
        real = nil;
    }
    if (!real) WLog(@"CUIThemeRendition init nil (2-arg=%d 3-arg=%d)", has2, has3);
    return real;
}

/// Builds one updated CSI for an internal-link target rendition. An internal
/// link has no bitmap of its own; its real CSI lives at the key returned by
/// `linkingToRendition`. Several icon sizes often share the same target key
/// (e.g. Taobao's AppIcon 2x sheet is referenced by 58/80/114/120 and its 3x
/// sheet by 87/120/180), each selecting a different `_destinationFrame` inside
/// the sheet. Therefore all links targeting the same key must be composited
/// onto the original sheet before writing it back once; replacing only the
/// first link leaves the 180x180 home-screen slice untouched.
static NSData *BuildCSIForInternalLinks(CUIThemeRendition *primaryLink,
                                        CUIThemeRendition *real,
                                        NSArray<NSDictionary *> *edits) {
    CGSize size = [real unslicedSize];
    if (size.width < 1 || size.height < 1) return nil;
    short layout = (real.type == 0) ? (short)real.subtype : (short)real.type;
    CSIGenerator *gen = [(CSIGenerator *)[NSClassFromString(@"CSIGenerator") alloc]
        initWithCanvasSize:size sliceCount:1 layout:layout];
    CSIBitmapWrapper *wrapper =
        [(CSIBitmapWrapper *)[NSClassFromString(@"CSIBitmapWrapper") alloc]
            initWithPixelWidth:(unsigned)size.width pixelHeight:(unsigned)size.height];
    if (!gen || !wrapper) return nil;
    CGContextRef ctx = [wrapper bitmapContext];
    if (!ctx) return nil;

    CGRect full = CGRectMake(0, 0, size.width, size.height);
    CGImageRef base = [real unslicedImage];
    if (base) CGContextDrawImage(ctx, full, base);
    else CGContextClearRect(ctx, full);

    NSUInteger applied = 0;
    for (NSDictionary *edit in edits) {
        CUIThemeRendition *link = edit[@"link"];
        CGImageRef newImage = (CGImageRef)[edit[@"image"] pointerValue];
        if (!link || !newImage) continue;
        CGRect linkRect = [link _destinationFrame];
        BOOL rectFinite = isfinite(linkRect.origin.x) && isfinite(linkRect.origin.y)
            && isfinite(linkRect.size.width) && isfinite(linkRect.size.height);
        BOOL hasRect = rectFinite && !CGRectIsNull(linkRect) && !CGRectIsInfinite(linkRect)
            && linkRect.size.width >= 1 && linkRect.size.height >= 1;
        if (hasRect) {
            CGContextClearRect(ctx, CGRectInset(linkRect, -2, -2));
            CGContextDrawImage(ctx, linkRect, newImage);
        } else {
            CGContextClearRect(ctx, full);
            CGContextDrawImage(ctx, full, newImage);
        }
        applied++;
    }
    if (applied == 0) return nil;

    [gen addBitmap:wrapper];
    @try { [gen addSliceRect:[real _destinationFrame]]; } @catch (__unused NSException *e) {}
    // prepareToEdit：把真实 rendition 的元数据抄到 generator（保证 scale!=0 等）。
    gen.name = [real name] ?: [primaryLink name];
    gen.blendMode = real.blendMode;
    gen.colorSpaceID = (short)[real colorSpaceID];
    gen.exifOrientation = real.exifOrientation;
    gen.opacity = real.opacity;
    gen.scaleFactor = (unsigned)[real scale];
    @try { gen.templateRenderingMode = [real templateRenderingMode]; } @catch (__unused NSException *e) {}
    @try { gen.utiType = [real utiType]; } @catch (__unused NSException *e) {}
    @try { gen.isVectorBased = [real isVectorBased]; } @catch (__unused NSException *e) {}
    return [gen CSIRepresentationWithCompression:YES];
}

#pragma mark - 分层图标检测

BOOL FacetCarIconHasLayeredIcon(NSString *carPath) {
    if (!ClassesPresent()) return NO;
    CUICommonAssetStorage *ro =
        [[NSClassFromString(@"CUICommonAssetStorage") alloc] initWithPath:carPath forWriting:NO];
    if (!ro || ![ro respondsToSelector:@selector(enumerateKeysAndObjectsUsingBlock:)]) return NO;
    __block BOOL layered = NO;
    @try {
        [ro enumerateKeysAndObjectsUsingBlock:^(const void *keyList, NSData *csiData) {
            if (layered || csiData.length < 168) return;
            const uint8_t *b = (const uint8_t *)csiData.bytes;
            if (memcmp(b, "ISTC", 4) != 0) return;
            uint16_t layout = 0; memcpy(&layout, b + 36, 2);
            char nb[129] = {0}; memcpy(nb, b + 40, 128);
            NSString *nm = [[NSString alloc] initWithUTF8String:nb] ?: @"";
            // 1019 = icon stack;AppIcon_Assets/* = 其颜色/渐变/系统深色图层;AppIcon.iconstack 同族。
            if (((layout == 1019) && [nm hasPrefix:@"AppIcon"]) ||
                [nm hasPrefix:@"AppIcon_Assets/"] || [nm hasPrefix:@"AppIcon.iconstack"]) {
                layered = YES;
            }
        }];
    } @catch (__unused NSException *e) {}
    WLog(@"layered icon? %@ -> %d", carPath.lastPathComponent, layered);
    return layered;
}

#pragma mark - Inspect

NSArray<NSDictionary *> *FacetCarIconInspectIcons(NSString *carPath, NSString **failure) {
    if (!ClassesPresent()) { Fail(failure, @"CoreUI 不可用"); return @[]; }
    NSError *e = nil;
    CUICatalog *catalog =
        [[NSClassFromString(@"CUICatalog") alloc] initWithURL:[NSURL fileURLWithPath:carPath] error:&e];
    if (!catalog) { Fail(failure, [NSString stringWithFormat:@"打开 car 失败: %@", e.localizedDescription]); return @[]; }
    CUICommonAssetStorage *ro =
        [[NSClassFromString(@"CUICommonAssetStorage") alloc] initWithPath:carPath forWriting:NO];
    unsigned short darkID = ro ? [ro appearanceIdentifierForName:@"UIAppearanceDark"] : 0;
    NSMutableArray *out = [NSMutableArray array];
    [catalog enumerateNamedLookupsUsingBlock:^(CUINamedLookup *lk) {
        if (!IsIconLookup(lk)) return;
        CUIThemeRendition *r = lk.rendition;
        CGSize s = [r unslicedSize];
        BOOL dark = (darkID != 0 && lk.key.themeAppearance == darkID);
        [out addObject:@{ @"name": [r name] ?: (lk.name ?: @"AppIcon"),
                          @"w": @((NSInteger)s.width), @"h": @((NSInteger)s.height),
                          @"scale": @((NSInteger)[r scale]), @"dark": @(dark) }];
    }];
    WLog(@"inspect icons: %lu (darkID=%u)", (unsigned long)out.count, darkID);
    return out;
}

#pragma mark - 核心写入

NSString *FacetCarIconBuildPatched2(NSString *carPath, CGImageRef lightImage, CGImageRef darkImage,
                                    NSInteger *replacedOut, BOOL *createdDarkOut, NSString **failure) {
    if (replacedOut) *replacedOut = 0;
    if (createdDarkOut) *createdDarkOut = NO;
    if (!ClassesPresent()) return Fail(failure, @"CoreUI 不可用");
    if (!lightImage && !darkImage) return Fail(failure, @"未提供图标");

    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"facet-caricon-%@.car", NSUUID.UUID.UUIDString]];
    NSError *cpErr = nil;
    if (![fm copyItemAtPath:carPath toPath:tmp error:&cpErr])
        return Fail(failure, [NSString stringWithFormat:@"复制 car 失败: %@", cpErr.localizedDescription]);

    NSString *result = nil;
    @try {
        NSError *e = nil;
        CUICatalog *catalog =
            [[NSClassFromString(@"CUICatalog") alloc] initWithURL:[NSURL fileURLWithPath:tmp] error:&e];
        if (!catalog) { [fm removeItemAtPath:tmp error:nil];
            return Fail(failure, [NSString stringWithFormat:@"打开 car 失败: %@", e.localizedDescription]); }
        CUIStructuredThemeStore *themeStore = [catalog _themeStore];
        CUIMutableCommonAssetStorage *keyStore =
            [[NSClassFromString(@"CUIMutableCommonAssetStorage") alloc] initWithPath:tmp forWriting:YES];
        if (!themeStore || !keyStore) { [fm removeItemAtPath:tmp error:nil];
            return Fail(failure, @"打开可写 car 失败"); }

        unsigned short darkID = [keyStore appearanceIdentifierForName:@"UIAppearanceDark"];

        // 收集 icon rendition（深拷贝需要的信息），并分浅/深。
        NSMutableArray<CUINamedLookup *> *icons = [NSMutableArray array];
        [catalog enumerateNamedLookupsUsingBlock:^(CUINamedLookup *lk) {
            if (IsIconLookup(lk)) [icons addObject:lk];
        }];
        if (icons.count == 0) { [fm removeItemAtPath:tmp error:nil];
            return Fail(failure, @"car 内没有 AppIcon rendition（该 app 图标可能是散装 PNG，不在 car 里）"); }

        NSInteger replaced = 0;
        BOOL anyDarkExisting = NO;
        NSMutableArray<CUINamedLookup *> *lightLookups = [NSMutableArray array];
        NSMutableSet<NSData *> *writtenKeys = [NSMutableSet set];
        NSMutableDictionary<NSData *, NSMutableArray<NSDictionary *> *> *linkGroups = [NSMutableDictionary dictionary];
        NSInteger nInternal = 0, nCSIFail = 0, nKeyFail = 0, nSetFail = 0;
        Class rendClass = NSClassFromString(@"CUIThemeRendition");

        for (CUINamedLookup *lk in icons) {
            BOOL isDark = (darkID != 0 && lk.key.themeAppearance == darkID);
            if (isDark) anyDarkExisting = YES; else [lightLookups addObject:lk];
            CGImageRef img = isDark ? darkImage : lightImage;
            CUIThemeRendition *rend = lk.rendition;
            CGSize dsz = [rend unslicedSize];
            WLog(@"cand %@/%@ cls=%@ key=(e%lld,p%lld,app%lld,scale%lld,idiom%lld) size=%.0fx%.0f type=%lld sub=%u internal=%d",
                 lk.name, [rend name], NSStringFromClass([rend classForCoder]),
                 lk.key.themeElement, lk.key.themePart, lk.key.themeAppearance,
                 lk.key.themeScale, lk.key.themeIdiom, dsz.width, dsz.height,
                 rend.type, rend.subtype, [rend isInternalLink]);
            if (!img) continue;  // 只替换"给了图"的那个外观

            if ([rend isInternalLink]) {           // 内链图标：位图在 link 目标 key 上（可能多尺寸共用）
                // Only flat internal links (type 0, subtype 12) are deduplicated AppIcon
                // aliases; non-flat ones are iOS 26 layered/liquid-glass stacks and are
                // handled by the flatten pass below.
                BOOL flat = (rend.type == 0 && rend.subtype == 12);
                if (!flat) { WLog(@"skip non-flat internal-link icon rend %@", [rend name]); continue; }
                nInternal++;
                CUIRenditionKey *linked = [rend linkingToRendition];
                const void *linkedKeyList = linked ? [linked keyList] : NULL;
                NSData *linkedKeyData = linkedKeyList ? [themeStore convertRenditionKeyToKeyData:linkedKeyList] : nil;
                if (!linkedKeyData.length) { nKeyFail++; WLog(@"internal-link keyData nil: %@", [rend name]); continue; }
                NSData *linkedCSI = [keyStore assetForKey:linkedKeyData];
                CUIThemeRendition *real = ReconstructRendition(rendClass, linkedCSI, linkedKeyList);
                if (!real) { WLog(@"internal-link target missing: %@", [rend name]); continue; }
                CGSize rsz = [real unslicedSize];
                CGRect lr = [rend _destinationFrame];
                WLog(@"  link %@ -> target=%@ size=%.0fx%.0f dst=(%.0f,%.0f %.0fx%.0f)",
                     [rend name], [real name] ?: @"?", rsz.width, rsz.height,
                     lr.origin.x, lr.origin.y, lr.size.width, lr.size.height);
                NSMutableArray<NSDictionary *> *group = linkGroups[linkedKeyData];
                if (!group) { group = [NSMutableArray array]; linkGroups[linkedKeyData] = group; }
                [group addObject:@{ @"link": rend,
                                    @"image": [NSValue valueWithPointer:img],
                                    @"name": [rend name] ?: lk.name ?: @"AppIcon",
                                    @"real": real }];
                continue;
            }

            NSData *csi = BuildCSI(rend, img);
            if (!csi.length) { nCSIFail++; WLog(@"BuildCSI nil for %@", [rend name]); continue; }
            NSData *keyData = [themeStore convertRenditionKeyToKeyData:[lk.key keyList]];
            if (!keyData.length) { nKeyFail++; WLog(@"keyData nil for %@", [rend name]); continue; }
            if ([writtenKeys containsObject:keyData]) {   // 多个 lookup 共享同一目标位图，避免重复写/互相覆盖
                WLog(@"shared target key already written: %@", [rend name]); continue;
            }
            if ([keyStore setAsset:csi forKey:keyData]) {
                [writtenKeys addObject:keyData];
                replaced++;
                WLog(@"replaced %@ (%@) %.0fx%.0f", [rend name], isDark ? @"dark" : @"light",
                     [rend unslicedSize].width, [rend unslicedSize].height);
            } else {
                nSetFail++; WLog(@"setAsset NO for %@", [rend name]);
            }
        }

        // Multiple icon sizes share one internal-link target key (e.g. one 2x and
        // one 3x AppIcon sheet). Composite every link's _destinationFrame slice
        // into a single CSI and write it once, instead of only editing the first.
        for (NSData *keyData in linkGroups) {
            NSArray<NSDictionary *> *group = linkGroups[keyData];
            NSDictionary *first = group.firstObject;
            CUIThemeRendition *real = first[@"real"];
            CUIThemeRendition *primaryLink = first[@"link"];
            NSData *csi = BuildCSIForInternalLinks(primaryLink, real, group);
            if (!csi.length) {
                nCSIFail += (NSInteger)group.count;
                WLog(@"BuildCSI nil for internal-link sheet %@ (%lu links)", first[@"name"], (unsigned long)group.count);
                continue;
            }
            if ([keyStore setAsset:csi forKey:keyData]) {
                [writtenKeys addObject:keyData];
                replaced += (NSInteger)group.count;
                CGSize s = [real unslicedSize];
                WLog(@"replaced internal-link sheet %.0fx%.0f with %lu link(s): %@",
                     s.width, s.height, (unsigned long)group.count, [group valueForKey:@"name"]);
            } else {
                nSetFail += (NSInteger)group.count;
                WLog(@"setAsset NO for internal-link sheet (%lu links): %@",
                     (unsigned long)group.count, [group valueForKey:@"name"]);
            }
        }

        // 深色合成：给了深色图但原包没有深色 rendition → 克隆浅色 key、置 dark 外观、写入。
        if (darkImage && !anyDarkExisting && lightLookups.count > 0) {
            if (darkID == 0) {   // 原包无 dark 外观 → 注册一个
                darkID = 2;      // 约定：any=0，dark 用 2；注册后以 key 为准
                @try { [keyStore setAppearanceIdentifier:darkID forName:@"UIAppearanceDark"]; }
                @catch (__unused NSException *ex) {}
                WLog(@"registered UIAppearanceDark id=%u", darkID);
            }
            NSInteger created = 0;
            for (CUINamedLookup *lk in lightLookups) {
                CUIThemeRendition *rend = lk.rendition;
                BOOL flat = (rend.type == 0 && rend.subtype == 12);
                if ([rend isInternalLink] && !flat) continue;
                CUIRenditionKey *dk = [lk.key copy];
                dk.themeAppearance = darkID;
                NSData *csi = BuildCSI(rend, darkImage);
                if (!csi.length) continue;
                NSData *keyData = [themeStore convertRenditionKeyToKeyData:[dk keyList]];
                if (!keyData.length) continue;
                if ([keyStore setAsset:csi forKey:keyData]) { created++; }
            }
            if (created > 0) { if (createdDarkOut) *createdDarkOut = YES;
                WLog(@"synthesized %ld dark icon rendition(s)", (long)created); }
        }

        // iOS 26 分层「液态玻璃」图标:主屏渲染 AppIcon.iconstack(layout 1019)+
        // AppIcon_Assets/* 图层,而不是我们换掉的扁平 AppIcon1024。把这些分层 rendition
        // 删掉,系统就回落到扁平图标(= 我们换好的新图)。只在真替换了扁平图标时才拍平。
        NSInteger flattened = 0;
        if (replaced > 0 && [keyStore respondsToSelector:@selector(enumerateKeysAndObjectsUsingBlock:)])
        @try {
            // enumerateKeysAndObjectsUsingBlock gives the raw keytoken + CSI blob
            // directly (allAssetKeys returns CUIRenditionKey objects, not NSData,
            // so feeding those to assetForKey: crashes). Collect the keyData of the
            // layered renditions, then remove after enumerating (no mutate-in-loop).
            NSMutableArray<NSData *> *toRemove = [NSMutableArray array];
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            [keyStore enumerateKeysAndObjectsUsingBlock:^(const void *keyList, NSData *csiData) {
                if (csiData.length < 168) return;
                const uint8_t *b = (const uint8_t *)csiData.bytes;
                if (memcmp(b, "ISTC", 4) != 0) return;
                uint16_t layout = 0; memcpy(&layout, b + 36, 2);
                char nb[129] = {0}; memcpy(nb, b + 40, 128);
                NSString *nm = [[NSString alloc] initWithUTF8String:nb] ?: @"";
                BOOL stack = (layout == 1019) && [nm hasPrefix:@"AppIcon"];
                BOOL layer = [nm hasPrefix:@"AppIcon_Assets/"] || [nm hasPrefix:@"AppIcon.iconstack"];
                if (stack || layer) {
                    NSData *kd = [themeStore convertRenditionKeyToKeyData:keyList];
                    if (kd.length) { [toRemove addObject:kd]; [names addObject:nm]; }
                }
            }];
            for (NSUInteger i = 0; i < toRemove.count; i++) {
                [keyStore removeAssetForKey:toRemove[i]];
                flattened++;
                WLog(@"flatten: removed %@", names[i]);
            }
            if (flattened > 0) WLog(@"flattened %ld layered icon rendition(s) -> fall back to flat", (long)flattened);
        } @catch (NSException *ex) {
            WLog(@"flatten skipped (exception): %@ %@", ex.name, ex.reason ?: @"");
        }

        if (replacedOut) *replacedOut = replaced;
        if (replaced == 0 && !(createdDarkOut && *createdDarkOut)) {
            [fm removeItemAtPath:tmp error:nil];
            return Fail(failure, [NSString stringWithFormat:
                @"没有可替换的图标 rendition（候选 %lu：internalLink=%ld，buildCSI失败=%ld，keyData失败=%ld，setAsset失败=%ld）",
                (unsigned long)icons.count, (long)nInternal,
                (long)nCSIFail, (long)nKeyFail, (long)nSetFail]);
        }
        if (![keyStore writeToDiskAndCompact:YES]) { [fm removeItemAtPath:tmp error:nil];
            return Fail(failure, @"writeToDiskAndCompact 失败"); }
        WLog(@"car patched: replaced=%ld dark-created=%d", (long)replaced, createdDarkOut ? *createdDarkOut : 0);
        result = tmp;   // 上层 apfs 写回原 car
    } @catch (NSException *ex) {
        [fm removeItemAtPath:tmp error:nil];
        return Fail(failure, [NSString stringWithFormat:@"CoreUI 异常: %@ %@", ex.name, ex.reason ?: @""]);
    }
    return result;
}

#pragma mark - 让 iconservicesagent 刷新图标

void FacetCarIconInvalidateIconCache(NSString *bundleID) {
    if (!bundleID.length) return;
    void *h = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
    if (!h) { WLog(@"dlopen IconServices failed: %s", dlerror()); return; }

    // 守护进程缓存按 bundleID 失效（XPC 到 iconservicesagent）。
    // 符号在 IconServices 里是 _ISInvalidateCacheEntriesForBundleIdentifier，
    // dlsym 名字去掉一个前导下划线；两种写法都试。
    typedef void (*InvBundleFn)(CFStringRef);
    InvBundleFn invBundle = (InvBundleFn)dlsym(h, "_ISInvalidateCacheEntriesForBundleIdentifier");
    if (!invBundle) invBundle = (InvBundleFn)dlsym(h, "ISInvalidateCacheEntriesForBundleIdentifier");
    if (invBundle) {
        @try { invBundle((__bridge CFStringRef)bundleID);
            WLog(@"ISInvalidateCacheEntriesForBundleIdentifier(%@)", bundleID); }
        @catch (NSException *e) { WLog(@"invBundle threw: %@", e.reason); }
    } else {
        WLog(@"ISInvalidateCacheEntriesForBundleIdentifier not found");
    }

    // 兜底：全量失效（无参）。
    typedef void (*InvAllFn)(void);
    InvAllFn invAll = (InvAllFn)dlsym(h, "_ISInvalidateCacheEntries");
    if (!invAll) invAll = (InvAllFn)dlsym(h, "ISInvalidateCacheEntries");
    if (invAll) {
        @try { invAll(); WLog(@"ISInvalidateCacheEntries()"); }
        @catch (NSException *e) { WLog(@"invAll threw: %@", e.reason); }
    }
    // 不 dlclose：IconServices 是常驻框架，保持句柄开着更安全。
}
