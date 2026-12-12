<p align="center">
  <img src="./src/renderer/web/workspace-public/assets/tutti-83b92370.png" width="84" alt="" />
</p>

<h1 align="center">Tutti</h1>

<p align="center">
  在一个窗口里并排使用多台 Linux 电脑上的 Claude Code、Codex、OpenCode、Pi 和另外 40 多种编程智能体。
</p>

<p align="center">
  <a href="https://tutti.sparkon.cn/login">打开 Tutti</a> ·
  <a href="https://github.com/Atingaii/Tutti/releases/latest">下载 macOS、Windows 或 Android 版</a> ·
  <a href="./README.md">English</a> ·
  <a href="./tools/workspace/README.md">自建部署指南</a>
</p>

Tutti 将多台 Linux 电脑上的会话放在同一个侧边栏里，每条会话都标明执行电脑。点击历史会话，Tutti 会自动连接原来的电脑。新建会话时，可以重新选择执行电脑。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/workspace-zh-CN-dark.png" />
  <img src="./assets/screenshots/workspace-zh-CN-light.png" width="100%" alt="Tutti 网页工作台打开了 atlas 上的邮箱登录测试，侧边栏同时列出 studio 上的支付项目会话" />
</picture>

_图中为 Tutti 网页工作台的示例会话。点击左侧的「支付回调处理」，就能从 `atlas` 上的登录测试切换到 `studio` 上的支付项目。_

每台电脑各自保存文件、智能体凭据和会话记录。**查看完整对话或执行命令时，对应电脑需要在线。**

## 开始使用

macOS 和 Windows 客户端可以直接使用本机智能体和终端。在左下角账号菜单选择「登录」，用同一个 Tutti 账号即可看到网页版已绑定的 Linux 电脑，无需重新配对。注册和找回密码会在系统浏览器中打开。桌面版为预览版，macOS 使用临时签名，未经 Apple 公证，Windows 安装包没有代码签名。

使用 **Tutti 网页版**，或[下载安卓版（Android 8.0 及以上）](https://tutti.sparkon.cn/workspace/android/Tutti-1.0.0.apk)。使用同一个账号登录，各端会显示相同的 Linux 电脑，无需重新配对。[安卓源码](https://tutti.sparkon.cn/workspace/android/Tutti-1.0.0-source.tar.gz) · [SHA-256 校验值](https://tutti.sparkon.cn/workspace/android/SHA256SUMS)

1. [注册账号](https://tutti.sparkon.cn/register)，填写邮箱、邮箱验证码和密码，用户名选填。登录时可以用邮箱或用户名，密码相同。
2. 打开 **设置 → 电脑**，在 **添加电脑** 一栏生成一次性命令。用普通用户在运行智能体的 Linux 电脑上执行这条命令。请勿将命令发给他人。
3. 电脑上线后，在 **新建会话** 中选择它。打开 **设置 → Harness** 查看已安装的 Codex、Claude Code 等工具，按需在这台电脑上登录智能体账号。
4. 每增加一台电脑，重复第 2 步。你可以在账号菜单里查看已连接的电脑或撤销访问权限。

尚未连接电脑时，也可以先写草稿、调整浏览器偏好。只用邮箱注册的用户可以在 **我的账号** 中补设一次用户名。[忘记密码](https://tutti.sparkon.cn/forgot-password)时，使用已验证的邮箱找回。

## 多机使用

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/hosts-zh-CN-dark.png" />
  <img src="./assets/screenshots/hosts-zh-CN-light.png" width="100%" alt="电脑设置中显示两台在线 Linux 电脑的 CPU 和内存使用率，以及添加电脑的「生成命令」按钮" />
</picture>

- **电脑** 页面显示各台电脑的在线状态，以及能够获取的 CPU 和内存使用率。
- **智能体** 和 **Harness** 页面可以选择要配置的电脑。安装或更新工具前，请先核对当前选中的电脑。
- **用量** 页面显示 Token、请求数，并为有价格数据的模型估算 API 费用。估算值可能与订阅账单不同。
- **项目配置** 可以加载以当前 Linux 用户身份执行命令的钩子和 MCP 服务器。打开不熟悉的代码仓库前，请先检查项目配置授权。

## Linux 环境要求

支持 x86-64 和 ARM64 架构，需要 systemd 用户服务。安装脚本使用 `curl`、`openssl`、`sha256sum`、`flock`、`tar`、`systemctl` 和 `loginctl`。安装用户需要有权让后台服务在退出登录后继续运行。

| 用途                     | 目录或命令                            |
| ------------------------ | ------------------------------------- |
| 安装目录                 | `~/.local/share/tutti/`               |
| 会话数据和工作台状态     | `~/.local/share/tutti/data/`          |
| 无项目会话的默认工作目录 | `~/.local/share/tutti/data/scratch/`  |
| 查看服务状态             | `~/.local/bin/tutti-workspace status` |
| 查看连接状态             | `~/.local/bin/tutti-workspace relay`  |

在网页侧边栏点击 **更新**，或在 **设置 → 电脑** 中找到目标电脑，点击 **立即更新**。仍连接旧域名的电脑会在验证新域名连接成功后自动迁移，原有绑定和会话都会保留。旧版首次在线更新需要已授权的终端，以及可用的项目或会话目录。

通过签名安装包接入的电脑每小时检查一次更新。Tutti 会等任务结束后再重启 Linux 后台服务。为兼容已有安装，后台服务保留原名称。智能体命令行工具单独管理更新。

## 自建部署

部署需要网页资源、账号服务、中继和 Linux 安装脚本。账号服务负责登录和电脑绑定，浏览器通过加密通道分别连接每台电脑。账号服务不集中保存对话副本。

请按照[部署指南](./tools/workspace/README.md)构建工作台，配置 HTTPS 路由、邮件验证、Cloudflare Turnstile、版本签名和升级。仓库保留了与上游桌面项目共用的代码，部署 Tutti 时请选择 **workspace** 构建模式。

## 项目来源和许可

Tutti 基于 Amigoer 和贡献者开发的 [上游项目](./NOTICE)。代码采用 [AGPL-3.0-only](./LICENSE)，附带 [affectUI 例外条款](./LICENSE-EXCEPTION)。[插件 API](./packages/plugin-api/LICENSE) 和 [Winkfold 头像](./src/renderer/web/workspace-public/assets/winkfold/NOTICE.txt) 各有独立的许可声明。
