// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetClockFontEngine.h
//  Generates an iOS 27 Lock Screen clock collection (ADTNumeric.ttc) by swapping
//  the digit/colon outlines of the device's real clock font with a user font's,
//  keeping every face's PostScript name + variable axes so the clock still
//  resolves the selected style. Pure sfnt surgery (no approximation): copies the
//  source font's real glyf outlines, drops the layout/variation tables that
//  mangle swapped glyphs, rebuilds glyf/loca/hmtx per face.
//
//  Composite source glyphs are flattened to contours (resolved recursively), so
//  fonts whose digits are built from components render too. The per-face scale is
//  clamped to the clock's line box (hhea ascent/descent) so tall fonts can't spill.
//
//  scale:   outline size vs the device's own digit height (1.0 = match).
//  spacing: advance width / gap between characters (1.0 = device tabular width).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns a new ADTNumeric.ttc built from `deviceCollection` (the real on-device
/// clock font) with digits taken from `sourceFont` (.ttf/.ttc with a `glyf`
/// table). Returns nil and sets `error` on failure (e.g. a CFF/.otf source,
/// which has no `glyf`).
NSData *_Nullable FacetClockFontGenerate(NSData *deviceCollection,
                                         NSData *sourceFont,
                                         double scale,
                                         double spacing,
                                         NSError *_Nullable *_Nullable error);

/// Grafts `sourceFont`'s outlines into the device's real `deviceCollection`
/// (a system TTC such as HiraginoKakuGothic.ttc or AppleSDGothicNeo.ttc),
/// keeping every face name, the cmap, the glyph numbering and the overall
/// structure, and swapping only the outlines of glyphs whose code points the
/// source font covers (every other glyph keeps the device original, so nothing
/// the source lacks goes blank). Variable/layout tables are dropped. Shared
/// glyph tables across faces are rebuilt once, so the result does not balloon.
/// This preserves what the system font cache expects, which a freshly rebuilt
/// collection does not — the latter renders blank after an in-place overwrite.
NSData *_Nullable FacetSystemFontGraft(NSData *deviceCollection,
                                       NSData *sourceFont,
                                       NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
