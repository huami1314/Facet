# 群测说明

测试包：`Facet-0.3.0-group-test.ipa`

本包 build：`20261228T153747Z-9110862`
标准包 SHA-256：`7efe4af926265490244d225184e3f2f03f77183262ccab75d524365ff4e39f63`
iPhone19,7/24A446 离线包：
`Facet-0.3.0-group-test-offline.ipa`
离线包 SHA-256：`3b499e467ee1cd991d428380d33e9712692f07f162e2e035c91d835e752a06f4`

这次包已经换成**完整上游 Terminus**：
- 不再包含 lara 后端、lara 模型、`Terminus-lara.log`。
- 不再包含 XPF、`FacetDynamicOffsets` 和旧的设备 profile 表。
- 所有内核地址、KASLR、ANE/socket carrier、MTE 指针都来自上游 Terminus。

## 开始前先看

1. 用备用手机测，不要拿日常主力机。
2. 装完打开 Facet。
3. 进入 **Tools → Kernel console** → **Copy full diagnostic report**。
4. 确认第一行版本号括号里是 `20261228T153747Z-9110862`；不是就删掉重装。
5. 首次初始化需要下载本机精确 kernelcache；失败就重启后重试，仍失败请换
   离线包（iPhone19,7/24A446）或把 `Documents/Terminus.log` 发给负责人。
   不要把网络问题当成内核问题。

## 测试步骤

### 第一步：初始化

1. 进入 **Tools → Kernel console**。
2. 点一次 **Initialize kernel read/write**。
3. 等待完成，不要连点。
4. 期望日志出现：
   - `KASLR ...` 和 `KRW carrier selected: socket`（42-bit 目标）
   - `Terminus: verifying kernel read/write/restore`
   - `Terminus: ready ... carrier=socket`
5. 若显示错误，保存错误原文和 `Terminus.log`。

### 第二步：切后台

1. 初始化成功后按 Home 回桌面，等 1–2 分钟。
2. 回到 Facet。
3. 记录：正常 / App 退出 / 手机重启。

### 第三步：文件读写（材质或字体）

1. 打开 **Desktop Material & UI Presets**。
2. 等系统文件访问自动激活。
3. 先试一个预设，例如 `Clear App Switcher Blur`，点 Apply。
4. 记录有变化 / 没变化 / 报错 / 重启。
5. 再试一次 **Material Tinting**，选 Dock 或 Control Center Background，
   调颜色/模糊后点 Apply。新的写法会保留原 recipe 结构并使用颜色矩阵/纯色着色。
6. 愿意的话再测系统字体替换，测完恢复默认字体。

### 第四步：SpringBoard RemoteCall（新功能，重点）

1. 打开 **SpringBoard RemoteCall**。
2. 先点 **Run getpid self-test**：
   - 成功：显示 `getpid self-test PASS (SpringBoard pid ...)`。
   - 失败：把 `RemoteCall Log` 和 `Terminus.log` 发回。
3. 成功后一次只测一项：
   - 状态栏时间格式（如 `HH:mm:ss`）→ Apply
   - Hide Icon Labels
   - Dock columns → Apply Dock Columns
   - Home Screen rows/columns → Apply Home Screen Grid
   - Enable Upside Down
   - Enable Floating Dock
   - Grid App Switcher
   - UIKit Debug Overlay（双击状态栏打开）
   - Performance HUD
4. 每项记录：生效 / 不生效 / 报错 / SpringBoard 重启或手机重启。
5. 这些菜单里的改动大多是运行时内存修改，Respring/重启会恢复。

### 第五步：隐藏 SpringBoard Plist（新功能）

1. 打开 **SpringBoard Plists & Hidden Settings**。
2. 进入 `SpringBoard`、`SpringBoard Preferences`、`Managed Preferences` 目录，
   确认在系统文件访问已激活时可以正常列出和预览 plist。
3. 试一个隐藏开关（例如 `Show Build Version` 或 `Disable Low Battery Alerts`），
   记录是否写入成功、Respring 后是否生效。
4. 修改前请记住原值；被测开关都是公开的偏好键，失败时关掉即可恢复默认。

## 崩溃后怎么发日志

如果手机自己重启了：
1. 开机解锁后打开 Facet 一次。
2. **不要点 Initialize / Apply / 任何开关。**
3. 进入 **Tools → Kernel console → Copy full diagnostic report**。
4. 把完整文字发回；必须包含 `Previous session log`。
5. 再按 **Settings → Privacy & Security → Analytics & Improvements →
   Analytics Data** 找最新 `panic-full-*.ips` 发回。

## 要交给负责人的内容

```text
手机型号：
iOS 版本 / Build：
测试包版本（诊断报告第一行括号里）：
安装方式（TrollStore / AltStore / Sideloadly）：

初始化：成功 / 失败（错误原文）
切后台 1–2 分钟：正常 / App 退出 / 手机重启
文件/材质预设：有变化 / 没变化 / 失败 / 重启
Material Tinting：成功 / 失败 / 重启
系统字体：测了 / 没测；结果：
RemoteCall getpid：成功 pid= / 失败
RemoteCall 单项：项目 + 结果（逐项列）
隐藏 SpringBoard plist 浏览：正常 / 失败
隐藏开关：项目 + 结果
崩溃前最后操作：
崩溃时间：

附件：
1. 完整诊断报告文字（带 Previous session log）
2. panic-full 文件（如果重启）
3. Terminus.log / RemoteCall Log（如果相关）
```

## 注意事项

- 不要一次开很多开关；一次只测一个。
- RemoteCall 是实验性功能，失败后不要连续重试；先保存日志，重启后再试。
- `Terminus` 现在只接受 socket carrier 上的 42-bit RemoteCall；非 socket 目标会拒绝初始化 RemoteCall。
- 不要公开转发测试包。
