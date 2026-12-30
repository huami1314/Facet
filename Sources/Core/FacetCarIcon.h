// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetCarIcon.h
//  真·改应用图标：用 CoreUI 自己的写入器重编 Assets.car 的 AppIcon rendition。
//
//  为什么走这条路（结论来自真机取证，见 /Volumes/DATA 的 iOS 27.2.1 CoreUI 抽取）：
//   • assetutil 显示 app 图标 rendition 全是 lzfse / deepmap2 压缩，没有未压缩的，
//     所以「原地等长改字节」对真实图标不可行 —— 必须 recompact。
//   • 不手搓 BOM（那是 SuperIcons 不稳的根源）；改用 CoreUI 私有写入器
//     CUIMutableCommonAssetStorage + CSIGenerator 把新图编成 CSI 再写回，由 Apple
//     自己的代码产出 lzfse/deepmap2、layout 1010 等，稳定性最高。
//   • writeToDiskAndCompact: 产出的新 .car 大小与原文件不同，所以写回**需要**走
//     apfs chown（FacetKRWFileOwnPath，path B）把原 bundle 里的 Assets.car 换掉。
//   • 改完必须清 iconservices 缓存 + 注销桌面，主屏才会显示新图标。
//
//  本模块只负责「读 + 编码 + 产出补丁后的临时 .car」与缓存清理；真正把临时 .car
//  换进 root 拥有的 bundle 目录由上层用 Facet 的 apfs/KRW 原语完成。
//
//  ⚠️ 全部私有 CoreUI API。selector 已对 iOS 27.2.1 的 CoreUI 二进制逐个核对，但
//     行为（insertCGImage 是否按 name 替换、scale/idiom、key token 长度）只能在真机
//     上标定。标 [CALIBRATE] 的位置是需要真机验证的点。

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^FacetCarLogBlock)(NSString *line);
FOUNDATION_EXPORT void FacetCarIconSetLog(FacetCarLogBlock _Nullable log);

/// 当前主屏渲染的某 app 图标（私有 UIImage API），用于列表左侧展示。取不到返回 nil。
@class UIImage;
FOUNDATION_EXPORT UIImage *_Nullable FacetCarIconAppIcon(NSString *bundleID);

/// CoreUI 是否可用（dlopen + 关键类存在）。
FOUNDATION_EXPORT BOOL FacetCarIconCoreUIAvailable(void);

/// 枚举 /var/containers/Bundle/Application 下所有已安装 app（需 KRW 活跃才能读到别的
/// 容器）。每项为 @{ @"bundleID":, @"name":, @"hasCar": @(BOOL) }。
FOUNDATION_EXPORT NSArray<NSDictionary *> *FacetCarIconListApps(void);

/// 定位某 bundleID 的 .app 目录（任意 app，不要求有 Assets.car）。找不到返回 nil。
/// 散装 PNG + Info.plist 改图标方案用它拿 bundle 根目录。
FOUNDATION_EXPORT NSString *_Nullable FacetAppBundlePath(NSString *bundleID);

/// 定位某 bundleID 已安装 app 的主 Assets.car 路径，顺带读出主图标资源名
/// （Info.plist 的 CFBundleIcons→CFBundlePrimaryIcon→CFBundleIconName，默认 "AppIcon"）。
/// 返回 car 路径；`iconNameOut` 回填图标资源名。找不到返回 nil。
FOUNDATION_EXPORT NSString *_Nullable FacetCarIconLocate(NSString *bundleID,
                                                         NSString *_Nullable *_Nullable iconNameOut,
                                                         NSString *_Nullable *_Nullable failure);

/// 读出该 car 里名为 `iconName` 的所有图标 rendition 概况（尺寸/scale/压缩），
/// 供 UI 预览与可行性判断。返回每项为 @{ @"scale":, @"w":, @"h":, @"compression": }。
FOUNDATION_EXPORT NSArray<NSDictionary *> *_Nullable
FacetCarIconInspect(NSString *carPath, NSString *iconName, NSString *_Nullable *_Nullable failure);

/// 核心：把 `carPath` 复制一份到临时目录，用 CoreUI 写入器把名为 `iconName` 的每个
/// 图标 rendition 换成 `newIcon`（按各 rendition 的像素尺寸重绘），recompact 后返回
/// 临时 .car 的路径。**不触碰原文件**。失败返回 nil。
///
/// 上层拿到临时 car 后：apfs chown 原 car → 原子替换 → chown 回去 → 清缓存 → 注销。
/// `dark=YES` 时替换/新增该图标的暗色（UIAppearanceDark）外观，不影响浅色；`dark=NO`
/// 替换默认（浅色/通用）外观。暗色写入走 key 层，真机行为以日志为准。
FOUNDATION_EXPORT NSString *_Nullable
FacetCarIconBuildPatched(NSString *carPath, NSString *iconName, CGImageRef newIcon,
                         BOOL dark, NSString *_Nullable *_Nullable failure);

/// 清 iconservices 渲染缓存（让主屏重新从 bundle/CAR 取图）。返回清掉的条目数。
/// 走 Facet 的系统写入后端，需要 KRW 活跃。
FOUNDATION_EXPORT NSInteger FacetCarIconBustIconCache(NSString *_Nullable *_Nullable failure);

NS_ASSUME_NONNULL_END
