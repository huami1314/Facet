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
| 锁定屏幕 | 带文字的壁纸、本地主题库、受监督设备的锁屏信息描述文件以及键盘主题预览 |
| 自定义应用图标 | 扫描桌面应用、正方形拖动缩放裁剪、自动隐藏原应用并原地替换、单条或一键还原原始布局 |
| 状态栏 | 主/副卡运营商名称、蜂窝信号格数、时钟文字、电量百分比、Wi-Fi 格数、一键还原 |
| 系统偏好 | 状态栏显示构建号、冻结时钟图标秒针、Metal 性能 HUD、配件开发者模式 |
| 通话录音提示音 | 静音通话录音开始/结束提示音、自动备份与还原 |
| 刷新 SpringBoard | 内置 NeoSpring 刷新 |
| 诊断与多语言 | 内置运行日志；支持英文、简体中文、繁体中文 |

### 锁定屏幕

在「工具 → 锁定屏幕」选择配色或照片，输入可选的公开文字并调整位置。导出 PNG 后，在「设置 → 墙纸」中选用。预览时钟不会出现在导出的图片中。如需去掉文字，请更换壁纸或清空文字后重新导出。

只有受监督设备可以使用[锁屏信息描述文件](https://developer.apple.com/documentation/devicemanagement/lockscreenmessage)。导出的未签名描述文件只包含文字。请先与管理员确认，iOS 仅允许一个此类配置。重置编辑器不会移除已安装的描述文件。

「键盘预览」支持 ZIP 和 ZIP 格式的 `.passthm` 文件。请为数字 0 至 9 各提供一张 PNG 或 JPEG 图片。可将设计存为本地主题。预览不接收密码，不会修改系统键盘，按键也不会出现在壁纸中。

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
