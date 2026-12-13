<p align="center">
  <img src="Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Facet" width="112" height="112">
</p>

<h1 align="center">Facet</h1>

<p align="center">
  <a href="https://github.com/huami1314/Facet/releases/latest"><img src="https://img.shields.io/badge/version-0.1.5-blue" alt="Version"></a>
  <a href="#下载"><img src="https://img.shields.io/badge/iOS-16.0%E2%80%9327.3%20RC-black?logo=apple" alt="Platform"></a>
  <a href="https://github.com/huami1314/Facet"><img src="https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift" alt="SwiftUI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPLv3-blue" alt="License"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README_ZH-CN.md">简体中文</a>
</p>

适用于 iPhone 的系统自定义工具：钱包卡面、状态栏覆盖、全局偏好开关与通话录音提示音静音。由 [huamidev](https://github.com/huami1314) 开发。

## 功能

| 分类 | 工具与选项 |
| --- | --- |
| 钱包卡面 | 扫描钱包卡片、二级详情页、交互式拖动与双指缩放裁剪（`1536×969`）、自动备份、历史备份与一键还原 |
| Passcode Theme | 导入 ZIP / `.passthm` 按键图案、预览十个数字、自动检查系统缓存、应用并校验备份、恢复已有图案，以及可选的 SpringBoard 刷新 |
| 自定义应用图标 | 扫描桌面应用、正方形拖动缩放裁剪、自动隐藏原应用并原地替换、单条或一键还原原始布局 |
| 状态栏 | 主/副卡运营商名称、蜂窝信号格数、时钟文字、电量百分比、Wi-Fi 格数、一键还原 |
| 系统偏好 | 状态栏显示构建号、冻结时钟图标秒针、Metal 性能 HUD、配件开发者模式 |
| 通话录音提示音 | 静音通话录音开始/结束提示音、自动备份与还原 |
| 刷新 SpringBoard | 内置 NeoSpring 刷新 |
| 诊断与多语言 | 内置运行日志；支持英文、简体中文、繁体中文；Passcode Theme 使用英文 |

### Passcode Theme

打开「Tools → Passcode Theme」。该工具使用与 Facet 其他工具一致的原生 Form 分组与操作行，标签、导入状态、结果和诊断统一使用英文。

「Import Theme」接受包含完整 0–9 图片集的 ZIP 或 ZIP 格式 `.passthm` 文件，也支持 `en-2-A B C--white.png` 等 TelephonyUI 文件名。页面以紧凑网格显示十张实际按键图片；「文件」关闭后，导入进度与错误仍会显示。保存的主题仅包含按键图片，旧版保存的完整数字主题仍可读取。

1. 打开工具并导入主题。Facet 自动检查 `/private/var/mobile/Library/Caches` 下现有的 `TelephonyUI-8`、`TelephonyUI-9` 和 `TelephonyUI-10` PNG 缓存，检查过程中仍可导入。检查失败时显示原因及重试操作，正常流程不需要手动检查。导入主题与系统按键均就绪后，Apply 自动可用。
2. 选择右上角工具栏中的「Apply」，与 Facet 其他工具的布局保持一致。Facet 按现有图片尺寸准备图案，保存持久备份，写入替换图片并读回校验。失败时尝试恢复原数据，恢复失败也会明确报告。Apply 在浅色与深色外观下均使用原生工具栏样式。
3. Apply 或 Restore 成功后，结果提示框会像其他 Facet 工具一样提供「Refresh SpringBoard」和「Later」。请先检查锁屏；如果仍显示之前的图案，再选择「Refresh SpringBoard」，否则选择「Later」。只有明确点击刷新按钮才会执行刷新。操作失败时仅显示错误，不提供刷新选项。
4. 使用页面最底部最后一组的「Restore original passcode theme」恢复并验证保存的图案。首次备份是 Facet 修改前手机上已有的图片，可能来自其他主题应用，不一定是 Apple 出厂图案。

按键写入复用检查阶段获得的 Library 访问权限，不再强制为每个 TelephonyUI 目录重复申请。写入器在截断前核对打开文件的身份，处理中断及部分写入，检查同步错误，并保留事务读回与恢复。设备拒绝访问时，错误会标明失败的操作。缓存发现失败或不支持的布局也会阻止 Apply。

**设备反馈：** 一名用户报告，在运行 **iOS 27.3（构建号 24C65）的 iPhone 16 Pro** 上 Apply 成功，未刷新 SpringBoard 就看到了新图案。这是单一用户的实机反馈，不代表 Restore、可选刷新操作或其他设备与系统版本已经得到验证。文件读回校验确认的是已保存的字节，锁屏显示效果仍需在设备上检查。

#### 验证

在 macOS 13 或更高版本上使用 Swift 5.9+ 运行 `scripts/test-lock-screen.sh`，可验证压缩包解析、导入生命周期、主题保存及旧版完整按键主题迁移。首次运行会下载固定版本的 ZIPFoundation。

`scripts/test-keypad-artwork.sh` 在隔离的真实 macOS 文件上测试正式路径检查器与现有文件写入器，包括缩短内容后的替换、缺失文件不被创建、`/var` 别名，以及拒绝符号链接、目录和范围外路径；另有中断、部分写入及事务恢复失败测试。这些检查不执行 iOS 权限授予。

安装 Xcode、iOS Simulator 运行时与 XcodeGen 后，可运行 `scripts/test-keypad-ui.sh`。隔离测试应用使用正式页面和导入器，通过 Apple「文件」选择模拟 `.passthm` 与 ZIP 文件，检查取消后重开、无效文件保留旧主题，以及英语/越南语启动语言下均使用英文的功能文本。自动检查使用内存模拟缓存；专门启用的模拟写入用于验证成功/失败反馈和可选刷新回调，其中的成功提示只代表模拟文件。浅色/深色截图包括右上角已启用的 Apply 按钮与底部最后一组的 Restore 操作。测试应用不会写入设备缓存，也不会真正刷新 SpringBoard。完整应用启动、实机缓存写入、iCloud 与第三方文件提供器仍需另外验证。日志、源码哈希及截图保存在 `KEYPAD_UI_RESULT_DIR`（CI 默认 `$RUNNER_TEMP/facet-keypad-ui-results`）。

## 截图

<p align="center">
  <img src="docs/facet-tools.png" alt="工具" width="22%">
  <img src="docs/app-card-list.png" alt="钱包卡面" width="22%">
  <img src="docs/statusbar-page.png" alt="状态栏" width="22%">
  <img src="docs/facet-about.png" alt="关于" width="22%">
</p>

## 下载

请在 [Releases](https://github.com/huami1314/Facet/releases/latest) 下载 IPA，无需 App Group 或配对文件。

自签名时请确保 App 的 Bundle ID 与描述文件的 App ID 一致（或使用通配描述文件），也可以直接使用 SideStore、AltStore 或 LiveContainer 安装。

## 鸣谢

- [lostfnm / Simon Münch — hotd0g](https://github.com/lostfnm/hotd0g)
- [rooootdev — NeoSpring](https://github.com/rooootdev/neospring)
- [LinkPass888 — AirBeep](https://github.com/LinkPass888/AirBeep)
- [leminlimez — Nugget](https://github.com/leminlimez/Nugget)
