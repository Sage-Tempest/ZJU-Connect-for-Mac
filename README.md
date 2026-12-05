# ZJU Connect for Mac

原生 SwiftUI / AppKit 浙江大学校园网 macOS 客户端（Apple Silicon / arm64），功能对齐 [ZJU-Connect-for-Windows](https://github.com/Mythologyli/ZJU-Connect-for-Windows)。

## 核心功能

- **RVPN 模式（内置 `zju-connect` v1.3.1 `darwin-arm64`）**
  - 支持 `aTrust` / `EasyConnect` 协议及多种登录方式（上网账号 / IDC 运维账号 / INTL ID）
  - 本地 SOCKS5 / HTTP 代理 + 一键设置/清除 macOS 系统代理（自动配置绕过列表，支持自动备份并在断开/退出时还原原系统代理）
  - **与 Clash 等代理工具共存（智能容错中继）**：支持配置非校网流量上游 HTTP 代理（如 `http://127.0.0.1:7890`）；内置本地智能中继，上游代理未运行或中途关闭时自动无缝回退为直连并弹窗提醒，重新启动后自动切回，断开或退出时自动还原原系统代理
  - **TUN 全局代理模式**：支持自动设置路由与 DNS 劫持（连接时单次管理员授权，支持实时日志与验证码交互，断开无需重复输密码）
  - 完整交互式验证弹窗：短信验证码、图形点选验证码、图片字符验证码
  - TCP / UDP 端口转发规则管理
  - 自动选择线路、断线自动重连、调试模式
- **网页认证登录（内置 `zju-web-login` v1.0.3 `macOS-arm64`）**
  - 支持选择并刷新本机活跃网络接口（Wi-Fi / USB 有线网卡等）
  - 支持主校区、海宁国际校区及自定义登录 URL
- **有线网 L2TP 模式**
  - 一键写入 `/etc/ppp/options`（`plugin L2TP.ppp` + `l2tpnoipsec`，解决浙大有线网无 IPsec L2TP 拨号）并生成 Apple `.mobileconfig` L2TP VPN 描述文件
  - 通过 `scutil --nc` 控制拨号、状态监控、定时 ICMP 连通性检测与自动重连
  - 一键添加/删除 11 条浙大校网静态路由（同时写入内核路由表与网络服务持久化配置）
- **原生 Apple Liquid Glass 体验**
  - 原生适配 macOS 26+ **Liquid Glass**（液态玻璃卡片、胶囊切换器与玻璃按钮），向下兼容 macOS 13–15 细腻毛玻璃材质
  - 紧凑主控制面板 + 可折叠彩色语法高亮日志抽屉（支持过滤与自动滚动锁定），隐藏标题栏融合窗口
  - 菜单栏 7 状态自定义极简「求是鹰翼盾」模板图标（未连接 / 认证中 / RVPN / 系统代理 / TUN / 网页认证 / L2TP）、一键复制终端代理命令（`export http_proxy=...`）、内置新手指南（含临时 SSH 命令与 `~/.ssh/config` 自动分流指引）与统一液态玻璃设置页
  - 密码安全保存于 **macOS Keychain**
  - 开机静默自启动（LaunchAgent `-s`）与启动后自动连接
  - 本机网络环境检测 + 二维码网络诊断（`diagnosis.myth.cx`）、单实例保护

## 从源码构建与打包 DMG

无需安装完整版 Xcode，仅需 macOS Command Line Tools（Swift 6+）：

```bash
swift test
./Scripts/package_dmg.sh
```

构建产物位于 `dist/`：
- `dist/ZJU Connect for Mac.app`
- `dist/ZJU-Connect-for-Mac-v0.2.20-dev-arm64.dmg`

## 开源协议与致谢

本项目自身代码采用 **LGPL-3.0** 协议（见 [LICENSE](LICENSE)）。内置未修改的独立命令行核心程序及完整第三方协议说明见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 `Resources/Licenses/`。
