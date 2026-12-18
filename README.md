<div align="center">
  <img src="Resources/Icons/EagleMascot.jpeg" width="136" alt="ZJU Connect for Mac — 鹰娘" style="border-radius: 28px;" />

  <h1>ZJU Connect for Mac</h1>

  <p>
    <strong>原生 macOS（Apple Silicon）的 ZJU 校园网客户端</strong><br/>
    轻量原生体验 · 一键校外 RVPN · 网页认证 · 有线 L2TP · 与本地代理无缝共存
  </p>

  <p>
    <img alt="Platform" src="https://img.shields.io/badge/macOS-13.0%2B%20(Apple%20Silicon)-0D6EDB?style=flat-square&logo=apple&logoColor=white" />
    <img alt="Swift" src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" />
    <img alt="Version" src="https://img.shields.io/badge/Version-v0.3.1--dev-1482E0?style=flat-square" />
    <img alt="License" src="https://img.shields.io/badge/License-LGPL--3.0-17A675?style=flat-square" />
  </p>
</div>

> **开发阶段说明**：本项目当前处于 `0.3.X-dev` 活跃开发与持续打磨阶段。欢迎通过 [Issues](https://github.com/Sage-Tempest/ZJU-Connect-for-Mac/issues) 反馈问题或提交 [Pull Requests](https://github.com/Sage-Tempest/ZJU-Connect-for-Mac/pulls) 共同完善。  
> 功能设计对齐 [ZJU-Connect-for-Windows](https://github.com/Mythologyli/ZJU-Connect-for-Windows)，全部 macOS 客户端代码基于 Swift / SwiftUI / AppKit 独立原生编写。

---

## 目录

- [一、我该选哪种工作模式？](#一我该选哪种工作模式)
- [二、快速上手（3 步连上校内网）](#二快速上手3-步连上校内网)
- [三、与其他本地代理工具完美共存](#三与其他本地代理工具完美共存)
- [四、终端、SSH 与实验室服务器指引](#四终端ssh-与实验室服务器指引)
- [五、校园有线网 L2TP 与静态路由](#五校园有线网-l2tp-与静态路由)
- [六、核心特性与安全隐私设计](#六核心特性与安全隐私设计)
- [七、常见问题（FAQ）](#七常见问题faq)
- [八、开发者指南：从源码构建与目录结构](#八开发者指南从源码构建与目录结构)
- [九、开源协议与致谢](#九开源协议与致谢)

---

## 一、我该选哪种工作模式？

软件支持日常三种联网方式，按自己当前所在场景选择即可：

| 你当前的场景 | 推荐模式 | 能做什么 |
| :--- | :--- | :--- |
| **在校外 / 用手机热点**，想访问 CC98、NexusHD、浙大图书馆、校内系统或连实验室服务器 | **RVPN** | 通过 `zju-connect` 接入浙大 RVPN，支持系统代理分流、与其他本地代理共存、或开启 TUN 全局直通终端/SSH |
| **在校内**，刚连上 `ZJUWLAN` 或插上宿舍网线，需要认证联网 | **网页认证登录** | 无需打开浏览器弹窗，一键完成校园网登录/注销（支持主校区、海宁国际校区及自定义门户） |
| **在校内有线网**，想使用系统原生 L2TP 拨号 + 校网直连加速 | **有线网 L2TP** | 自动配置无 IPsec 的 `l2tpnoipsec`、生成安装描述文件，并可一键添加 11 条浙大校网静态路由 |

---

## 二、快速上手（3 步连上校内网）

### 第 1 步：下载并安装
1. 前往本仓库右侧的 **[Releases](https://github.com/Sage-Tempest/ZJU-Connect-for-Mac/releases)** 页面下载最新版 `ZJU-Connect-for-Mac-v*-arm64.dmg`（目前支持 **Apple Silicon M** 系列 Mac）。
2. 双击打开 DMG，将 **ZJU Connect for Mac.app** 拖入 **Applications（应用程序）** 文件夹。

> **首次打开提示「无法验证开发者」或「已损坏，无法打开」怎么办？**  
> 这是正常现象：个人开源软件没有购买 Apple 付费开发者证书，macOS 会默认拦截网上下载的应用。按下面任选一种方式放行即可：
>
> **方法一**：
> 1. 先点弹窗里的「完成」或「取消」，**不要点移到废纸篓**。
> 2. 打开左上角  → **系统设置** → **隐私与安全性**，滑到最下方。
> 3. 找到「已阻止使用 "ZJU Connect for Mac"」，点击 **「仍要打开」** 并输入开机密码 / 按指纹即可。
>
> **方法二（如果提示「已损坏」或上面找不到「仍要打开」）**：
> 1. 同时按键盘 **`⌘ Command + 空格键`**，在弹出的搜索框里输入 **`终端`**（英文系统输入 `Terminal`），按 **回车** 打开窗口。
> 2. **完整复制**下面这一行字，粘贴进刚打开的窗口里并按 **回车**，没有报错、跳出新的一行就说明成功了：
>    ```bash
>    xattr -cr "/Applications/ZJU Connect for Mac.app"
>    ```
> 3. 关掉终端窗口，重新双击打开 **ZJU Connect for Mac** 即可正常使用。

### 第 2 步：填写浙大网络账号
打开应用 → 点击底部 **「设置 → 通用」**，填入你的**浙大网络账号**（学号/工号）与**上网密码**，点击 **「应用」** 保存。
> **注意**：部分同学的「校园网络密码」与「浙大统一身份认证密码」并不相同，请填写用于连校园网/RVPN 的密码。密码通过 **macOS 钥匙串（Keychain）** 加密保存，不会以明文写入配置文件。

### 第 3 步：一键连接
回到主界面，确认工作模式为 **RVPN** 且 **「接管系统代理」** 开关处于开启状态，点击 **「连接服务器」**。  
按弹窗完成图形点选或短信验证码后，即可直接访问校内资源。关闭主窗口会自动最小化到顶部菜单栏（不会断网）；断开连接或彻底退出软件时会自动还原或清理系统代理。

#### 菜单栏图标状态一眼看懂
顶部状态栏图标会根据当前状态自动切换，无需打开主窗口即可知道网络模式：

| 图标形态 | 状态含义 |
| :--- | :--- |
| 镂空盾 | 未连接（待机中） |
| 镂空盾 + `⋮` | 正在连接 / 等待验证 |
| 实心盾 + `✦` | RVPN 已连接（仅本地端口，未接管系统代理） |
| 实心盾 + **`P`** | RVPN 已连接 + **已接管 macOS 系统代理** |
| 实心盾 + **`T`** | RVPN 已连接 + **TUN 全局虚拟网卡模式** |
| 实心盾（Wi-Fi）+ **`W`** | **网页认证**已登录 |
| 实心盾（网口）+ **`L`** | **有线网 L2TP** 已连接 |

---

## 三、与其他本地代理工具完美共存

不用手写任何复杂分流规则，即可同时访问**浙大内网 / 学术数据库**与**其他网络**：

1. 确保你的本地代理工具已开启本地 HTTP / 混合代理端口（例如 `7890`）。
2. 打开本软件 **「设置 → 代理共存」**，开启 **「非校网流量转发给上游 HTTP 代理」**。
3. 点击 **「自动检测」**（或手动填写如 `http://127.0.0.1:7890`），点击 **「应用」** 后连接 RVPN。

**内置智能容错中继与第三方 TUN 自动绕过**：
- 命中浙大内网及校内采购的学术数据库（IEEE / Springer / Elsevier 等）的请求自动走 **RVPN**，其余流量自动转交给上游代理。
- 若已开启其他软件的 **TUN 虚拟网卡模式**，启动 RVPN 时会自动检测并绑定物理网卡与真实 DHCP DNS（`--bind-interface` / `--local-dns-server`）绕过虚拟网卡劫持，无需在意启动顺序。
- 如果上游代理**没开或中途被关闭**，内置中继会在毫秒内自动将非校网流量切换为**直连**并通过系统通知与主界面状态提醒你，不会卡死断网；之后重新打开上游代理会自动无缝切回，无需重连 RVPN。
- 如果你在对方代理软件里开启了「系统代理守卫（System Proxy Guard）」，建议将其关闭，避免与本软件互相抢占 macOS 系统代理（本软件也内置防乒乓保护，检测到反复抢占会自动退让并提醒）。

---

## 四、终端、SSH 与实验室服务器指引

为什么浏览器能打开 CC98，但在终端（zsh）里 `ssh` 或 `ping` 连不上校内机器？  
因为普通模式下软件只提供 HTTP / SOCKS5 代理，**OpenSSH 不会读取 `http_proxy` 环境变量，ICMP (`ping`) 也不走代理**。提供以下三种常用方案：

### 方案 A：开启「TUN 全局模式」
在主界面开启 **「TUN 全局模式」** 后连接（首次连接会弹出一次 Touch ID / 管理员授权，断开时无需重复授权且自动清理路由与 DNS；休眠唤醒后若虚拟 IP 变更也会自动热同步系统 DNS）。  
开启后，终端里的 `ssh` / `scp` / `ping`、数据库客户端和各类 IDE 均可直接访问校内 `10.x.x.x` 地址。

### 方案 B：普通模式下临时 SSH / SCP
不想开 TUN、又临时需要连校内服务器时，直接在命令中附加 `-o ProxyCommand` 走本地 SOCKS5 代理（默认端口 `11080`，把示例中的用户名、IP、端口替换成你自己的即可）：

```bash
# 临时 SSH 登录校内服务器
ssh -o "ProxyCommand=nc -X 5 -x 127.0.0.1:11080 %h %p" -p 22 your_username@10.x.x.x

# 临时 SCP 传输文件
scp -o "ProxyCommand=nc -X 5 -x 127.0.0.1:11080 %h %p" -P 22 ./local_file your_username@10.x.x.x:~/
```

> 对于 `curl` / `git` / `pip` / `brew` 等支持代理环境变量的命令，可直接点击主界面 **「复制终端代理命令」**，在终端粘贴执行 `export http_proxy=... https_proxy=... all_proxy=...`。

### 方案 C：长期使用 `~/.ssh/config` 自动分流
在 `~/.ssh/config` 中写入如下示例，软件会自动探测本地 `11080` 端口：**校外开着 RVPN 自动走代理，回到校内没开 RVPN 自动直连**：

```sshconfig
Host lab-server
    HostName 10.x.x.x
    Port 22
    User your_username
    ProxyCommand sh -c 'nc -z 127.0.0.1 11080 2>/dev/null && exec nc -X 5 -x 127.0.0.1:11080 %h %p || exec nc %h %p'
```

*(软件内置的 **「指南 → TUN 与终端」** 中也集成了以上全部示例，并支持一键复制)*

---

## 五、校园有线网 L2TP 与静态路由

浙大校园有线网的 L2TP 协议不启用 IPsec，macOS 原生设置直接新建 L2TP 会拨号失败。本软件提供了一键配置方案：

1. 将模式切换至 **有线网 L2TP**，点击主界面 **「创建 VPN」**（或顶部菜单 **「高级 → 创建 L2TP VPN...」**）。
2. 软件会自动向 `/etc/ppp/options` 写入 `plugin L2TP.ppp` 与 `l2tpnoipsec`，并生成 `.mobileconfig` 描述文件。
3. 在弹出的 **「系统设置 → 通用 → 设备管理」** 中双击安装即可完成创建，随后直接在软件里一键连接/断开。
4. 如需校内直连加速（如访问校内 RDP / NexusHD），点击主界面 **「设置路由」** / **「删除路由」** 即可一键管理 11 条浙大校网静态路由；若部分 USB-C 扩展坞出现 L2TP 连上后网页打不开，软件会自动检测并提示一键修复。

---

## 六、核心特性与安全隐私设计

面向开发者与注重系统洁净度的用户，本项目在底层做了完整的原生化与安全加固：

- **原生 SwiftUI + AppKit 架构**：适配 macOS 26+ **Liquid Glass（液态玻璃）**，向下兼容 macOS 13–15 细腻毛玻璃；AppKit 直接接管主窗口尺寸边界与等比缩放，可折叠彩色语法高亮日志抽屉支持过滤与自动滚动锁定。
- **凭证安全**：密码仅保存于 macOS Keychain（`SecItemUpdate` / `SecItemAdd`），绝不静默降级为明文写入 `UserDefaults`。
- **隐私脱敏与权限收紧**：
  - 本地日志文件以 `0600` 权限创建、自动轮转与容量上限清理（单文件 5MB / 总上限 20MB），写入前自动将本机主目录路径替换为 `~/` 并脱敏意外出现的密码参数。
  - TUN 模式临时脚本启动后立即自毁，IPC 管道与临时日志目录严格限定 `0700` / `0600` 权限。
  - 上游中继在直连回退时自动剥离 `Proxy-Authorization` 请求头，避免代理凭证泄露给源站。
- **系统状态自愈**：接管系统代理前自动备份原代理（含 PAC），断开/退出/异常崩溃重启后自动恢复（且探活原代理，避免恢复已关闭的死代理）；支持单实例保护，防止重复启动误清运行中实例的系统代理。
- **上游核心可验证**：内置的 `zju-connect` 与 `weblogin` 均为上游官方发布二进制，经 SHA256 严格校验后以未修改的独立子进程调用，无代码注入或闭源黑箱。

---

## 七、常见问题（FAQ）

<details>
<summary><strong>1. 打开时提示「ZJU Connect for Mac 已损坏，无法打开」或「无法验证开发者」？</strong></summary>

这是 macOS Gatekeeper 对未经过 Apple 付费公证的开源应用的默认拦截。可先在 **系统设置 → 隐私与安全性** 最下方点击 **「仍要打开」**；如果提示「已损坏」或未出现该按钮，按 **`⌘ Command + 空格键`** 搜索打开 **终端（Terminal）**，粘贴执行下面一行命令后重新打开即可：
```bash
xattr -cr "/Applications/ZJU Connect for Mac.app"
```
</details>

<details>
<summary><strong>2. 为什么我点击连接后提示登录失败，但浏览器能登统一身份认证？</strong></summary>

请检查 **「设置 → 通用」** 中的账号密码是否为**浙大上网密码**（很多同学的网络密码和统一身份认证密码不一样），并在 **「设置 → RVPN」** 中确认「登录方式」（普通上网账号 / IDC / INTL）与「RVPN 协议」（默认 `aTrust`）选择正确。
</details>

<details>
<summary><strong>3. 开启系统代理后，为什么提示「检测到系统代理被反复抢占」？</strong></summary>

通常是因为其他本地代理软件开启了「系统代理守卫（System Proxy Guard）」，导致双方反复覆写 macOS 系统代理。请关闭对方软件的系统代理守卫，再在本软件「设置 → 代理共存」中填入对方端口（如 `http://127.0.0.1:7890`），即可和平共存。
</details>

<details>
<summary><strong>4. 支持 Intel 芯片（x86_64）的 Mac 吗？</strong></summary>

目前官方构建脚本与内置核心二进制仅针对 **Apple Silicon (`arm64`)** 编译测试。如果你使用 Intel Mac，可在 `Scripts/fetch_binaries.sh` 中替换为上游对应的 `darwin-amd64` 二进制并自行从源码编译。
</details>

---

## 八、开发者指南：从源码构建与目录结构

### 环境要求
- macOS 13.0+（Apple Silicon `arm64`）
- Swift 6.0+（无需安装完整版 Xcode，仅安装 `xcode-select --install` 命令行工具即可编译与打包）

### 常用开发命令

```bash
# 1. 克隆仓库
git clone https://github.com/Sage-Tempest/ZJU-Connect-for-Mac.git
cd ZJU-Connect-for-Mac

# 2. 下载并校验上游核心二进制（zju-connect v1.3.1 & weblogin v1.0.3，仅存本地不入库）
./Scripts/fetch_binaries.sh

# 3. 运行全部 37 项单元与集成测试
# 若已安装完整 Xcode：
swift test
# 若仅安装 Command Line Tools（未装 Xcode.app）：
swift test -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib

# 4. 构建 Release 应用包与 DMG 安装镜像
./Scripts/package_dmg.sh
```

打包完成后产物位于 `dist/`（已被 `.gitignore` 忽略，发布时请上传至 GitHub Releases）：
- `dist/ZJU Connect for Mac.app`
- `dist/ZJU-Connect-for-Mac-v0.3.1-dev-arm64.dmg`

### 仓库结构与开源范围说明

```text
ZJU-Connect-for-Mac/
├── Package.swift                        # SwiftPM 工程定义（ZJUConnectCore + ZJUConnectMac + Tests）
├── Sources/
│   ├── ZJUConnectCore/                  # 平台核心库（纯业务逻辑、无 UI 依赖、全可单元测试）
│   │   ├── Models/                      # 配置模型、网络检测结果模型
│   │   └── Services/                    # RVPN/TUN 进程控制、智能中继、系统代理守卫、Keychain、WebLogin、L2TP、日志轮转脱敏
│   └── ZJUConnectMac/                   # 原生 macOS 界面层（SwiftUI + AppKit）
│       ├── ZJUConnectMacApp.swift       # AppKit 窗口生命周期、单实例保护、7 状态自定义菜单栏图标
│       ├── AppState.swift               # 全局响应式状态机与会话管理
│       ├── ThemeManager.swift           # 外观模式、系统强调色联动与图标动态着色
│       └── Views/                       # 主界面、液态玻璃设计系统、设置页、使用指南/诊断/关于、交互式验证码弹窗
├── Tests/ZJUConnectMacTests/            # 37 项单元与集成测试（中继、TUN、系统代理、日志脱敏、L2TP 等）
├── Scripts/                             # 上游二进制拉取校验脚本、macOS 图标生成脚本、DMG 打包脚本
├── Resources/
│   ├── Icons/                           # 鹰娘应用图标与内嵌形象原图
│   ├── Licenses/                        # 完整开源协议文本（LGPL-3.0 / AGPL-3.0 / MIT）
│   └── Binaries/.gitkeep                # 本地二进制目录占位（实际二进制不入库，构建时自动拉取并校验 SHA256）
├── LICENSE                              # 本项目开源协议（LGPL-3.0）
└── THIRD_PARTY_LICENSES.md              # 第三方组件与许可证声明
```

---

## 九、开源协议与致谢

本项目自身全部 Swift 源代码采用 **[GNU Lesser General Public License v3.0 (LGPL-3.0)](LICENSE)** 开源协议。

特别感谢以下开源项目与作者的卓越工作（详细版权与协议文本见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 及 `Resources/Licenses/`）：

- **[ZJU-Connect-for-Windows](https://github.com/Mythologyli/ZJU-Connect-for-Windows)**（by Myth · `LGPL-3.0`）— 本项目的功能设计与交互参考来源
- **[zju-connect](https://github.com/Mythologyli/zju-connect)**（by Myth & contributors · `AGPL-3.0`，基于 [lyc8503/EasierConnect](https://github.com/lyc8503/EasierConnect)）— 浙大 RVPN 核心命令行程序
- **[zju-web-login](https://github.com/Mythologyli/zju-web-login)**（by Azuk 443 / Myth · `MIT`）— 浙大校园网网页认证登录命令行工具
- 感谢社区贡献者 **[@1171800312](https://github.com/1171800312)**（PR #1）在第三方 TUN 共存、代理回退防死循环与非校园网提示上的重要贡献
