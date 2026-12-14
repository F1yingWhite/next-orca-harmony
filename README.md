<p align="left">
  <img src="./harmony/entry/src/main/resources/base/media/startIcon.png" alt="PodPilot" width="88" height="88" />
</p>

# PodPilot

**适配 Orca 桌面端的鸿蒙 AI 智能体与终端客户端**  
_HarmonyOS companion for Orca — remote AI agents & terminals_

> **非官方社区声明 / Unofficial Notice**  
> **PodPilot** 是适配 Orca 桌面端的非官方社区鸿蒙（HarmonyOS NEXT）客户端，基于 MIT 协议的开源项目 [`stablyai/orca`](https://github.com/stablyai/orca) 构建，与 Lovecast Inc. / Stably AI 无隶属或官方合作关系。  
> **PodPilot** is an unofficial community HarmonyOS companion client for Orca built on top of [`stablyai/orca`](https://github.com/stablyai/orca) (MIT License) and is not affiliated with or endorsed by Lovecast Inc. / Stably AI.

<p align="left">
  <img src="https://img.shields.io/badge/HarmonyOS-6.0%2B%20(API%2020%2B)-0A59F7?style=flat" alt="HarmonyOS 6.0+ (API 20+)" />
  <a href="https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw"><img src="https://img.shields.io/badge/App%20Test-v0.1.16%20%E5%B7%B2%E5%BC%80%E6%94%BE%20%7C%20v0.1.18%20%E5%AE%A1%E6%A0%B8%E4%B8%AD-07C160?style=flat" alt="App Test v0.1.16 已开放 | v0.1.18 审核中" /></a>
  <img src="https://img.shields.io/badge/license-MIT-08C?style=flat" alt="License: MIT" />
  <a href="https://afdian.com/a/floyd4900"><img src="https://img.shields.io/badge/%E7%88%B1%E5%8F%91%E7%94%B5-Afdian-946ce6?style=flat" alt="Sponsor on Afdian" /></a>
</p>

## 当前分发状态

- **App Test（华为「应用尝鲜」/ AppTest 邀请测试）**：**v0.1.16 已开放测试，v0.1.18 测试版已提交审核（已切换至华为新版 AppTest 客户端分发）**，邀请链接：[`https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw`](https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw)（邀请码有效期至 `2026-12-16`）。
- **其他安装路径**：也可以在 GitHub Releases 下载 `.hap` 自行重签名安装，或使用 DevEco Studio 从源码编译安装。

---

## 核心功能

作为桌面端 Orca 的鸿蒙伴侣客户端，主要提供以下能力：

- **通知与实况窗**：支持本地通知提醒与快捷回复；在已加入 AGC 调测白名单的设备或正式上架后，支持通过系统实况窗跟踪运行中的任务与待审批状态。
- **统一动态**：集中查看所有主机上的 Bots 与 AI 智能体动态，优先呈现待确认审批、未读更新和正在运行中的任务。
- **用量统计**：支持查看各配对主机的账号配额使用情况、重置倒计时、预付费余额与使用统计。
- **智能体对话、审批与终端**：支持查看和参与 Bots / AI 会话、文件/技能引用、语音听写输入、审批与问答交互、远程终端操作以及基础 Git 状态查看。
- **工作区与文件管理**：在 **我的 → 工作区** 中管理所有工作区（搜索、筛选、新建与归档），并支持目录浏览、Markdown 与代码文件预览。
- **多通道远程连接与多端适配**：支持内网直连、私有组网（内置 `liborca_tsnet.so`）与 Orca Relay 自动切换，适配手机与平板布局，支持指纹/面容锁与深浅色主题切换。

---

## 应用截图

以下均为 HarmonyOS 6.0 真机实拍（已开启内置演示模式脱敏）：

> 更多双端演示模式脱敏商店截图位于 `docs/assets/store-screenshots/`（如 [手机端](./docs/assets/store-screenshots/phone/01-feed.jpg) / [平板端](./docs/assets/store-screenshots/tablet/01-feed.jpg)）。

|                     智能体会话列表                      |                        工作区管理                         |
| :-----------------------------------------------------: | :-------------------------------------------------------: |
|   ![智能体会话列表](./docs/assets/podpilot-feed.jpg)    |   ![工作区管理](./docs/assets/podpilot-workspaces.jpg)    |
|                  **分屏 AI 会话详情**                   |                  **多端连接与演示脱敏**                   |
| ![分屏 AI 会话详情](./docs/assets/podpilot-session.jpg) | ![多端连接与演示脱敏](./docs/assets/podpilot-devices.jpg) |

<div align="center">

**系统实况窗（Live View）**

![系统实况窗](./docs/assets/podpilot-liveview.jpg)

</div>

---

## 使用说明与已知限制

为保证社区自签可用性与真机稳定运行，当前版本存在以下限制：

1. **分发方式与签名差异**  
   HarmonyOS NEXT 要求安装包经过证书签名。通过 [**App Test 邀请测试**](https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw) 可通过华为应用市场 / **AppTest** 客户端直接下载安装与自动更新；如果使用 GitHub Releases 未签名 `.hap` 自行重签名安装，个人账号调试证书存在有效期限制（未实名约 **14 天**，实名约 **180 天 ~ 1 年**，过期后重新签名覆盖安装即可保留数据）。
2. **实况窗与后台保活**
   - **实况窗权限说明**：华为仅向已在应用市场**正式上架**的应用开放全量实况窗权限。在 App Test 测试与社区自签阶段，仅被添加到 AGC **调测设备管理**（Push Token 白名单）的设备可触发系统实况窗；其余设备会自动回退为本地通知（支持快捷回复）与应用内实时状态提示。
   - **后台保活**：未开通系统级 Push 权限前，应用被系统彻底清理后无法离线唤醒。
3. **仅限桌面端伴侣架构**  
   所有代码执行、AI 智能体与终端会话均运行在已配对的桌面端 Orca 主机上，客户端不内置本地 Shell 或本地模型运行时。
4. **仅申请常规权限与隐私合规**  
   [module.json5](./harmony/entry/src/main/module.json5) 仅申请网络、振动、生物识别、手势、麦克风等 6 项常规权限，未申请受限权限；首次启动需同意《隐私政策与用户协议》，诊断日志默认关闭（Opt-in）且剪贴板读取改用系统安全控件 `PasteButton` 临时授权，社区用户使用普通个人华为账号即可完成自签名安装。
5. **桌面端版本兼容**  
   部分较新交互能力依赖桌面端 Orca 对应版本的协议支持；若桌面端版本较旧，客户端会自动提示或隐藏对应入口。

---

## 支持设备与系统要求

- **系统版本**：HarmonyOS `6.0.0(20)`（API 20）及以上
- **设备类型**：手机（Phone）、平板（Tablet），`arm64-v8a`
- **包名（Bundle Name）**：`io.github.warecast.nextorca`

---

## 安装方式

### 方式一：华为「应用尝鲜」/ AGC 邀请测试（推荐，已开放）

> **状态**：**v0.1.16 已开放测试，v0.1.18 测试版已提交审核（已切换至华为新版 AppTest 客户端分发）**  
> **邀请测试链接**：[`https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw`](https://appgallery.huawei.com/link/invite-test-wap?taskId=00a13cd79383cf5c4abda37ca69196f1&invitationCode=5RxrS11OTmw)

1. 在鸿蒙手机 / 平板 **自带系统浏览器** 中打开上方邀请测试链接（首次参与按提示通过华为应用市场安装 **AppTest** 客户端）。
2. 点击 **开始测试（Start test）** 后在 AppTest 客户端下载安装（后续新测试版支持自动升级）。

### 方式二：下载 GitHub Releases 预编译 `.hap` + 一键重签名安装（备选）

Release 中的 `entry-default-unsigned.hap` 已内置原生库与前端资源，**无需配置 Go / NDK / DevEco Studio 编译环境**。

1. 前往本仓库 [Releases](https://github.com/warecast/next-orca-harmony/releases) 下载最新的 `entry-default-unsigned.hap`。
2. 在鸿蒙设备上开启 **开发者模式** 与 **USB 调试 / 无线调试**（`设置 → 系统 → 开发者选项`）。
3. 在电脑上使用开源重签名工具（如 `auto-installer` 或 `HapSign`）登录个人华为账号，选择下载的 `.hap` 重签名并安装。

### 方式三：开发者从源码构建

1. **安装依赖**：
   ```bash
   pnpm install
   ```
2. **（可选）交叉编译 `liborca_tsnet.so`**（需要 Go 1.27+ 与 DevEco OHOS NDK）：
   ```bash
   ./harmony/tailscale-go/build_ohos.sh
   ```
3. **编译运行 / 打包**：
   - 方式 A：使用 **DevEco Studio** 打开 `harmony/` 目录，配置个人签名后运行到真机。
   - 方式 B：使用根目录脚本构建与安装：
     ```bash
     pnpm harmony:dev -- --build-only   # 构建 Debug HAP
     pnpm harmony:dev                  # 构建并安装启动到已连接设备
     ```

---

## 赞助支持 / Sponsor

PodPilot 是一项由个人在业余时间持续维护的开源社区项目。如果它对你有帮助，欢迎请作者喝杯咖啡（详情见 [SPONSOR.md](./SPONSOR.md)）：

- **爱发电（支持微信 / 支付宝）**：<https://afdian.com/a/floyd4900>
- **微信赞赏码**：

<p align="left">
  <img src="docs/assets/wechat-tip-qr.jpg" alt="微信赞赏码" width="220" />
</p>

> **声明**：以上渠道均为**纯自愿打赏**，不对应任何付费功能解锁、商业授权或技术支持 SLA，且不支持退款。

---

## 开源协议与致谢

- 上游桌面与移动端核心代码由 [stablyai/orca](https://github.com/stablyai/orca) 开源提供，遵循 [MIT License](./LICENSE)（`Copyright (c) 2026 Lovecast Inc.`）。
- 本项目打包分发的二进制产物包含 Tailscale、WireGuard Go、gVisor 等第三方组件，完整版权声明见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
