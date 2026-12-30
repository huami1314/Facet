# Helium → Facet 合并说明

本文记录把 [Helium](https://github.com/AsakuraFuuko/Helium)（状态栏小组件 / HUD 叠加层）并入 Facet 的方式、改动点与验证方法。

- 上游：Helium 3.2.6（`AsakuraFuuko/Helium`，源自 `leminlimez/Helium`，HUD 托管逻辑源自 `Lessica/TrollSpeed`）
- 合并分支：`merge/helium`
- 版本：Facet 0.5.0

---

## 1. 为什么要改结构

Helium 是一个独立的 Theos 工程，靠「同一个可执行文件被自己以 `-hud` 参数再次拉起」来实现叠加层：

```
Helium.app/Helium  -hud    → 以 root persona 启动，HUDMainApplication + HUDMainWindow 常驻
Helium.app/Helium  -check  → 探测 HUD 是否存活（退出码非 0 即在跑）
Helium.app/Helium  -exit   → 杀掉 HUD
Helium.app/Helium          → 正常 App 界面
```

Facet 是 XcodeGen + SwiftUI 工程，入口是 `@main struct FacetApp`，而且工程同时包含主 App 与 Widget 扩展。要把 Helium 整体搬进来，必须解决三件事：

1. **入口只能有一个**：HUD 需要真正的 `main()` 才能拦下 `-hud`，SwiftUI 的 `@main` 不允许自定义 `main`。
2. **编译环境不同**：Helium 用 Theos + 私有 SDK（直接链接 BackBoardServices / GraphicsServices / SpringBoardServices），Facet 用公开 iPhoneOS SDK。
3. **UI 归属不同**：Helium 的界面自带 `NavigationView` / `TabView`，直接塞进 Facet 会出现双层导航。

---

## 2. 现在的做法

### 2.1 单一可执行文件，`main()` 先分派 HUD

```
Sources/main.mm
   ├─ argv[1] ∈ {-hud, -check, -exit} → HeliumRunHUDInvocationIfNeeded()  (Sources/Helium/HeliumHUDLauncher.mm)
   └─ 其它                            → FacetRunMain()                   (Sources/App/FacetEntry.swift → FacetApp.main())
```

- `@main` 已从 `FacetApp` 移除，但 **SwiftUI 生命周期完全没变**：`FacetApp.main()` 是 SwiftUI `App` 协议自带的静态入口，等价于原来的 `@main`。
- HUD 三个参数的处理与上游逐行对应（进程组、persona 99 / uid 0、`waitpid`、`hud.pid`、SBSpringBoardDidLaunchNotification 重新拉起）。
- `-check` / `-exit` 的退出码语义保持不变，所以 `HeliumIsHUDEnabled()` 的判断逻辑无需改动。

### 2.2 私有符号改为运行时解析

上游直接调用：

| 符号 | 来源 |
| --- | --- |
| `BKSDisplayServicesStart`、`BKSHIDEventRegisterEventCallback` | BackBoardServices |
| `GSInitialize`、`GSEventInitialize`、`GSEventPushRunLoopMode` | GraphicsServices |
| `SBSSpringBoardServerPort`、`SBGetScreenLockStatus` | SpringBoardServices |
| `UIApplicationInitialize`、`UIApplicationInstantiateSingleton` | UIKitCore |

公开 SDK 里没有这些 `.tbd`，所以 `Sources/Helium/HeliumPrivateLink.m` 用 `dlopen`/`dlsym` 在运行时解析，并包成 `HeliumXxx()` 函数。调用点只改了这两处：

- `HeliumHUDLauncher.mm`（HUD 启动流程）
- `hud/HUDRootViewController.mm`（锁屏状态查询）

解析失败时打 `os_log` 并且 HUD 直接 `EXIT_FAILURE`，不会再出现「一动不动但也不报错」的情况。

### 2.3 去掉 Theos 的全局 pch

上游依赖 `hud-prefix.pch`（`USER_DEFAULTS_PATH`、三个 Darwin 通知名、`NSUserDefaults+Private`）。Facet 没有全局 pch，也不适合给整个 target 加一个，因此：

- `Sources/Helium/HeliumPrefix.h` 保存同样的宏，被所有 Helium 的 `.m/.mm` 显式 `#import`。
- Swift 侧对应 `Sources/Helium/HeliumPrefs.swift`（同名常量 + `HeliumHUD` 封装）。

### 2.4 UI 并入 Facet 导航

- 新增 `HeliumToolView`（工具箱 → 状态栏小组件）：HUD 开关、小组件组入口、设置入口。
- `WidgetCustomizationView` / `HeliumSettingsView` 去掉自带的 `NavigationView`，改为被 Facet 的 `NavigationStack` push。
- 其余编辑界面（`EditWidgetSetView`、`WidgetPreferencesView`、`WidgetPreviewsView`）保持原样。
- 预览用的壁纸原来在 Helium 的 `Assets.car` 里（`wallpaper`），现改为 `Assets.xcassets/HeliumWallpaper`，并用 `HeliumPreviewWallpaper` 兜底渐变，去掉了 `UIImage(named:)!` 的强解包。
- 上游的 TabView 主页（`RootView`）没有搬：Facet 用工具页替代，避免和 Facet 自己的导航冲突。

### 2.5 资源与本地化

- 本地化：Helium 的 155 条 en / 158 条 zh-Hans 文案已并入 `Sources/Resources/*.lproj/Localizable.strings`，并补了 zh-Hant（机器转换 + 人工校对重点条目）。文件重新按 key 排序。
- 新增文案共 40 条左右（工具页、设置页、确认弹窗），三语齐全。
- 图标/插画：只补了壁纸；上游的 credits 图片没有搬，鸣谢页改成纯文字链接（`HeliumSettingsView` 里的 `Credits`）。

---

## 3. 目录对应关系

| Facet 路径 | 上游 Helium |
| --- | --- |
| `Sources/main.mm` | `src/app/main.mm` 的 `main()` |
| `Sources/App/FacetEntry.swift` | （新增）SwiftUI 入口桥 |
| `Sources/Helium/HeliumHUDLauncher.{h,mm}` | `src/hud/HUDHelper.mm` + `src/hud/HUDApp.mm` |
| `Sources/Helium/HeliumPrivateLink.{h,m}` | （新增）私有符号运行时解析 |
| `Sources/Helium/HeliumPrefix.h` | `hud-prefix.pch` |
| `Sources/Helium/HeliumPrefs.swift` | `views/navigation/SettingsView.swift` 顶部常量 + `bridging/SwiftObjCPPBridger` 的封装 |
| `Sources/Helium/hud/*` | `src/hud/*`（HUDMainApplication / Delegate / Window / RootViewController / AnyBackdropView） |
| `Sources/Helium/widgets/*` | `src/widgets/*` + `src/controllers/WidgetManager.swift` |
| `Sources/Helium/extensions/*` | `src/extensions/*`（LunarDate、FontUtils、WeatherUtils、UsefulFunctions、EZTimer 及 Swift 扩展） |
| `Sources/Helium/helpers/ts/*` | `src/helpers/ts/*`（TSEventFetcher、pac_helper） |
| `Sources/Helium/helpers/private_headers/*` | 同名目录（原样保留） |
| `Sources/Helium/views/*` | `src/views/*`（去掉 TabView 主页、WidgetConfigureView 空壳） |
| `Sources/Helium/HeliumToolView.swift` | （新增）Facet 工具页 |

未搬的上游文件及原因：

- `src/app/MainApplication.{h,mm}`、`MainApplicationDelegate.mm`、`views/UIApplicationViews.swift`（TabView/RootView）：Facet 有自己的 App 生命周期与导航。
- `src/widgets/DeviceScaleManager.{h,m}`、`src/controllers/DeviceScaleManager.swift`、`SelectPresetView.swift`、`WidgetConfigureView.swift`、`FlipEffect.swift`：上游即死代码（无调用点）。

---

## 4. 权限（entitlements）

叠加层需要「以 root persona 再拉起自己 + 在状态栏层级托管窗口 + 接收 HID 事件」，`Facet.tipa.entitlements` 增加了：

- `com.apple.private.persona-mgmt`（`posix_spawn` persona 99）
- `com.apple.system-task-ports`、`task_for_pid-allow`、`run-unsigned-code`、`get-task-allow`
- `com.apple.backboard.client`、`com.apple.springboard-ui.client`
- `com.apple.springboard.accessibility-window-hosting`（`SBSAccessibilityWindowHostingController`）
- `com.apple.private.hid.client.event-dispatch` / `event-monitor` / `event-filter`、`com.apple.private.hid.manager.client`、`com.apple.hid.manager.user-access-device`
- `com.apple.private.memorystatus`、`com.apple.private.kernel.jetsam`
- `user-preference-read` / `user-preference-write`
- mach-register：`com.huami.facet.gsEvents`、`com.leemin.helium.gsEvents`（两套都放行，改 bundle id 也不会失效）

`Facet.entitlements`（普通签名用）没有改：自签版本拿不到这些私有权限，只保留「编辑小组件」的能力。

---

## 5. 构建

```bash
brew install xcodegen
xcodegen generate --spec project.yml
open Facet.xcodeproj      # 或直接走 .github/workflows/build.yml
```

构建期关键设置（已在 `project.yml`）：

- `HEADER_SEARCH_PATHS` 增加 `$(SRCROOT)/Sources`、`$(SRCROOT)/Sources/Helium`
  （**没有**把 `helpers/private_headers` 加进去，否则会遮蔽系统的 `<libproc.h>` 等头文件）
- `Sources/Helium/**` 随 `Sources` 目录自动进入主 target，无需额外配置
- 私有符号走 `dlopen`，因此不需要 `-undefined dynamic_lookup`，也不会污染全局链接选项

静态回归检查：

```bash
python3 scripts/test-helium-merge.py
```

它校验：入口是否仍是 C `main()`、有没有残留 `@main`、桥接头是否还导出 HUD 启动器、旧头文件 `Helium-Swift.h` 是否清干净、新增文案三语是否齐全、tipa 权限是否还在、`project.yml` 的头文件路径是否合理。CI 中已加入这一步。

---

## 6. 设备上的验证清单

1. 装 `.tipa`，打开 工具 → 状态栏小组件 → 启动叠加层；退出 Facet，确认叠加层还在。
2. 「小组件组」→ `+` 新建，选左/中/右，进入编辑：
   - 添加「时间」，修改字号/颜色/偏移 → 保存，叠加层应立即刷新（走 `NOTIFY_RELOAD_HUD`）。
   - 切换横屏，确认 `offsetLX/offsetLY` 生效。
3. 设置页填和风天气 API Key，添加「天气」，确认能取到 Location ID 与实时天气。
4. 锁屏后确认叠加层自动隐藏（`SpringBoardLockStatusChanged`），解锁后恢复。
5. `respring` / 重启 SpringBoard，确认 HUD 被 `SBSpringBoardDidLaunchNotification` 重新拉起。
6. 停止叠加层，确认 `hud.pid` 被清理、`-check` 返回 0。

排查顺序（HUD 不显示时）：`log stream --predicate 'process == "Facet"'` 看
`[Helium]` 前缀日志 → `dlopen failed` 说明私有框架路径不对（越狱设备路径可能不同）→
`missing symbol` 说明符号名变化 → 无日志则检查 tipa 权限是否被覆盖。

---

## 7. 已知限制与风险

1. **只有巨魔包能显示叠加层**：自签版本缺 persona / window-hosting 权限，`posix_spawn` 会失败。工具页里已写清。
2. **偏好文件仍是 `com.leemin.helium.plist`**：与上游 schema 一致，已有 Helium 用户升级后小组件配置可直接沿用；代价是 `UserDefaults` 域名的所有权不直观，已在 `HeliumPrefix.h` / `HeliumPrefs.swift` 注释说明。
3. **私有符号靠运行时解析**：不同 iOS 版本若改了符号名（例如 `UIApplicationInitialize`），表现为 HUD 直接退出并打日志。`HeliumPrivateLink.m` 里已做「带下划线兜底」。
4. **HUD 进程会加载 Swift 运行时**：因为 Facet 主二进制是 Swift 应用。上游 Helium 也有 Swift 文件，行为一致，但首帧会略慢。
5. **Info.plist 里有 scene manifest，上游 Helium 没有**：HUD 走的是 `UIApplicationInstantiateSingleton` + `__completeAndRunAsPlugin` 的非 scene 生命周期。`HUDMainApplicationDelegate` 已做兼容（有 scene 就 `initWithWindowScene:`，没有就 `initWithFrame:`），但这是本合并里最值得先在真机确认的一点：如果窗口不显示，优先检查 `application.connectedScenes` 是否为空、以及 `SBSAccessibilityWindowHostingController` 的 `registerWindowWithContextID:atLevel:` 是否收到非 0 的 contextID。
5. **`HUDRootViewController` 的私有 API 布局假设**（状态栏高度、刘海判断）沿用上游，未在 iOS 27 上重新标定；如有偏移，改 `getStatusBarHeight` / `anchor` 系列常量即可。
6. 未在真机编译验证（本次合并环境无 Xcode / iOS SDK），只做了静态检查；首次出包请重点看「HUD 能否启动」与「窗口能否显示」两条。

---

## 8. 后续可以做的事

- 把 `Complication` 式的小组件（如天气图标、进度条）补齐上游其余模块。
- 把 HUD 状态做成 Facet 首页卡片（现在只有工具页里的开关）。
- 若上游 Helium 更新，按第 3 节表格逐目录 diff，`HeliumPrefix.h` / `HeliumPrivateLink` / 入口三处一般不需要再动。
