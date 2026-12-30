// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetCarIconWriter.h
//  真·改应用图标：按 AssetCatalogWrapper(BomberFish/PrivateKits，Picasso/Cowabunga 同款)
//  的配方，用 CoreUI 私有写入器就地重编目标 app 的 Assets.car 里的 AppIcon rendition。
//
//  机制（已在 iOS 27.2.1 CoreUI 二进制逐一核对 + 真·微信 car 取证）：
//   • CUICatalog 枚举所有 namedLookup，icon rendition = key.themeElement==85 && themePart==220。
//   • 每个 icon rendition：复用它原本的 key（CUIStructuredThemeStore convertRenditionKeyToKeyData:，
//     走原 store 的名字表，所以图标仍能被查到），用 CSIGenerator+CSIBitmapWrapper 把新图按该
//     rendition 的像素尺寸重绘成 CSI（prepareToEdit 抄原 rendition 的 name/scale/colorSpace/opacity，
//     所以不会出现 scale=0 断言），setAsset:forKey: 覆盖。
//   • writeToDiskAndCompact:YES 就地重打包。大小会变，上层用 apfs chown 把整文件写回 bundle。
//   • 深色：key.themeAppearance 区分浅/深。原包有深色 rendition 就替换；没有就用
//     appearanceIdentifierForName:@"UIAppearanceDark"（缺失则 setAppearanceIdentifier:forName: 注册）
//     克隆一份浅色 key、置 themeAppearance=darkID、写入深色 CSI —— 从而"不管原包有没有深色图标"都能设。
//
//  只改 car、不碰 Info.plist（Info.plist 哈希是签名 special slot，一改 amfid 拦启动；
//  Assets.car 只是普通资源哈希，运行时 AMFI 不校验 → 改了不破签）。

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// 可选日志回调（真机排查用）。
FOUNDATION_EXPORT void FacetCarIconWriterSetLog(void (^_Nullable log)(NSString *));

/// 让 iconservicesagent 丢弃该 bundleID 的图标渲染缓存并从（已改的）bundle/CAR 重新渲染。
/// 走 IconServices 私有 C 函数 _ISInvalidateCacheEntriesForBundleIdentifier（XPC 到守护进程）。
/// 改完 car + 写回后调用它，再 respring，主屏才会显示新图标。
FOUNDATION_EXPORT void FacetCarIconInvalidateIconCache(NSString *bundleID);

/// 把 `carPath` 复制到临时目录，在临时副本里就地替换 AppIcon rendition：
///   • `lightImage` 非空 → 替换浅色/通用外观的图标 rendition。
///   • `darkImage`  非空 → 替换深色外观；原包没有深色时自动合成一份。
/// 至少要给一个。成功返回临时 .car 路径（上层 apfs 写回原文件）；失败返回 nil 并回填 failure。
/// `replacedOut`/`createdDarkOut` 可选，回填替换了几个 rendition、是否新建了深色。
FOUNDATION_EXPORT NSString *_Nullable
FacetCarIconBuildPatched2(NSString *carPath,
                          CGImageRef _Nullable lightImage,
                          CGImageRef _Nullable darkImage,
                          NSInteger *_Nullable replacedOut,
                          BOOL *_Nullable createdDarkOut,
                          NSString *_Nullable *_Nullable failure);

/// 该 car 的 AppIcon 是否为 iOS 26 分层「液态玻璃」图标（含 iconstack/layout 1019 或
/// AppIcon_Assets/* 图层）。分层图标即使替换扁平 rendition + 拍平也可能不完全生效，UI 据此提示。
FOUNDATION_EXPORT BOOL FacetCarIconHasLayeredIcon(NSString *carPath);

/// 读出该 car 里 AppIcon 相关 rendition 概况（名字/尺寸/scale/是否深色），供 UI 预览与判定
/// 该 app 的图标是否在 car 内（在 → 可改；不在 → 图标是散装 PNG，这条路对它无效）。
/// 每项 @{ @"name":, @"w":, @"h":, @"scale":, @"dark": @(BOOL) }。找不到 icon 返回空数组。
FOUNDATION_EXPORT NSArray<NSDictionary *> *_Nullable
FacetCarIconInspectIcons(NSString *carPath, NSString *_Nullable *_Nullable failure);

NS_ASSUME_NONNULL_END
