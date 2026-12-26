<p align="center">
  <img src="./src/renderer/web/workspace-public/assets/tutti-83b92370.png" width="84" alt="" />
</p>

<h1 align="center">Tutti</h1>

<p align="center">
  在一个窗口里并排使用多台 Linux 电脑上的 Claude Code、Codex、OpenCode、Pi 和另外 40 多种编程智能体。
</p>

<p align="center">
  <a href="https://tutti.sparkon.cn/login">打开 Tutti</a> ·
  <a href="https://github.com/Atingaii/Tutti/releases/latest">下载 macOS 或 Windows 版</a> ·
  <a href="https://github.com/Atingaii/Tutti/releases/latest">Android</a> ·
  <a href="https://github.com/Atingaii/Tutti/tree/ios">iPhone / iPad</a> ·
  <a href="./browser-extension/README.md">安装浏览器扩展</a> ·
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

使用 **Tutti 网页版**，或[下载安卓版（Android 8.0 及以上）](https://tutti.sparkon.cn/workspace/android/Tutti-0.1.123.apk)。使用同一个账号登录，各端会显示相同的 Linux 电脑，无需重新配对。[安卓源码](https://tutti.sparkon.cn/workspace/android/Tutti-0.1.123-source.tar.gz) · [SHA-256 校验值](https://tutti.sparkon.cn/workspace/android/SHA256SUMS)

iPhone 和 iPad 支持 iOS 18 及以上系统。下载[未签名 IPA](https://github.com/Atingaii/Tutti/releases/download/v0.1.123/Tutti-0.1.123.ipa) 或 [iOS 源码](https://github.com/Atingaii/Tutti/releases/download/v0.1.123/Tutti-0.1.123-ios-source.tar.gz)。安装前须使用自己的 Apple 签名身份和描述文件重新签名。此包仅含主应用，更新时请从 [GitHub Release](https://github.com/Atingaii/Tutti/releases/latest) 下载新版并重新签名。

1. 在[注册页面](https://tutti.sparkon.cn/register)使用邮箱验证码和密码注册，也可以选择 GitHub 或 Google。已有账号可登录网页版，在 **设置 → 账号与电脑 → 登录方式** 中绑定 GitHub 或 Google。
2. 打开 **设置 → 账号与电脑**，在 **添加电脑** 一栏生成一次性命令。用普通用户在运行智能体的 Linux 电脑上执行这条命令。请勿将命令发给他人。
3. 电脑上线后，在 **新建会话** 中选择它。打开 **设置 → Harness** 查看已安装的 Codex、Claude Code 等工具，按需在这台电脑上登录智能体账号。
4. 每增加一台电脑，重复第 2 步。你可以在账号菜单里查看已连接的电脑或撤销访问权限。

尚未连接电脑时，也可以先写草稿、调整浏览器偏好。只用邮箱注册的用户可以在 **我的账号** 中补设一次用户名。[忘记密码](https://tutti.sparkon.cn/forgot-password)时，使用已验证的邮箱找回。

## 多机使用

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/hosts-zh-CN-dark.png" />
  <img src="./assets/screenshots/hosts-zh-CN-light.png" width="100%" alt="电脑设置中显示两台在线 Linux 电脑的 CPU 和内存使用率，以及添加电脑的「生成命令」按钮" />
</picture>

- **电脑** 页面显示各台电脑的在线状态，以及能够获取的 CPU 和内存使用率。
- 可用线路有多条时，在 **账号与电脑 → 连接线路** 中选择。**自动择优** 先尝试高优先级线路。**优先** 会在首选线路不可用时切换到备用线路，恢复后尝试切回。**固定** 只允许新连接使用指定线路，若连不上，可改回自动择优。
- **智能体** 和 **Harness** 页面可以选择要配置的电脑。安装或更新工具前，请先核对当前选中的电脑。
- **账号偏好** 会同步终端字体和复制粘贴设置、文档保存偏好及用量显示方式。Shell、日志导入和文件按电脑管理。用量默认汇总可访问电脑的记录。
- **使用记忆** 和 **跨电脑同步全局记忆** 默认开启，可在「设置 → 记忆」中分别关闭。同一账号下同时在线的电脑会同步全局记忆的增删改。关闭同步后保留已有副本。项目和 Bot 记忆留在原电脑。
- **模型服务商**、**SSH 服务器**、**已归档** 和 **分享** 按电脑集中展示。符合条件的配置可以手动复制，不带凭据。恢复归档会话时，会话仍在原电脑上。
- **自定义服务商** 可直接粘贴接口地址。通用根地址默认按 OpenAI Chat 处理。仅支持 Anthropic Messages 或 OpenAI Responses 的中转服务请粘贴完整请求地址。Claude Code 和 Codex 需要转换时，由运行会话的电脑在本地完成。
- **用量** 页面显示 Token、请求数，并为有价格数据的模型估算 API 费用。估算值可能与订阅账单不同。点击「请求数」或「轮数」可按当前筛选查看各会话的用量。选择有关联记录的会话，可查看完整的请求历史。
- **从此消息开始统计用量** 可从自己消息的右键菜单、图表按钮或消息大纲打开。按模型查看当前会话及同组列表中下级会话的用量。以这条消息之后首次新建直属子会话的时间区分委派前后，给已有子会话追加任务不会改变分界。只在一轮结束时上报的智能体可能包含这条消息之前的同轮消耗。
- **外部日志** 可在「设置 → 用量」中选择电脑后按需导入。展开列表可查看 Claude Code、Codex、OpenCode、Pi、Google Antigravity、Grok、ZCode、CodeBuddy Code、Qoder CLI、MiniMax Code 和 DeepSeek Harness。Tutti 只导入用量相关信息，跳过仅提供积分的记录，对话正文不会存入用量数据库。
- **项目配置** 可以加载以当前 Linux 用户身份执行命令的钩子和 MCP 服务器。打开不熟悉的代码仓库前，请先检查项目配置授权。

## 查找会话

按 **Ctrl+K**（Mac 上按 **Cmd+K**）搜索当前窗口显示的电脑。输入 `in:title 安装 agent:codex` 可以按标题查找，输入 `in:messages 超时 model:gpt-6` 可以查找消息。只查标题时不会查询对话正文索引。勾选「包含已归档」也能查找归档会话。

可以把 `is:waiting`（等你处理）、`is:running`（运行中）、`is:unread`（未读）或 `is:error`（出错）与日期范围组合使用。例如 `is:waiting after:2026-12-01 before:2027-01-01` 会按本地时间查找 12 月最后更新、正在等你处理的会话。起始日期当天算在内，结束日期当天不算。要搜索筛选词本身，可在前面加反斜杠，如 `\model:demo`。

## 让 Bot 核对交付结果

打开 Bot 设置，在**模型与默认权限**中开启**任务协调与验收**。每个 Bot 默认关闭。如果开关不可用，请先更新 Bot 所在电脑。可以在个人对话里这样说。

> 把这次工作记到「客户端接入」事项里。分别测试新安装命令和旧配对流程，保留当前版本的测试结果。两项都通过后再起草发布说明，先别合并或发布。

在**任务**里可以看到工作会话交付了什么、哪些检查已经通过。如果只通过一项，起草任务会继续等待。缺证据时可向原会话补证，检查失败时可退回原会话返工。修改后需要按新版本复验。另一台电脑的结果也要与当前版本一致。可核验的材料包括 Vitest、Node 或 pytest 的单文件测试结果，以及带行号的文档摘录。证据不足时会保留「未验证」。

在工作记录里可以关联任务、更正决定或查看原话。选择独立复核会另开只读会话。关闭增强会保留记录，暂停仍在等待验收的后续任务。重新开启即可继续，也可以在任务列表中取消等待。普通对话和未要求验收的任务沿用原有流程。

开启合并常规进度后，可以设置等待同批任务的最长时间。审批和阻塞仍单独提示。开启返回事项简报后，可以设置两次简报的最短间隔。间隔内的变化会留到下次查看，没有新变化就不显示简报。

在使用 Codex 的个人 Bot 对话中开启「合并常规进展报告」后，可以让 Bot 在派发完任务、关联好复验后调用一次 `wait_for_bot_work`。Codex 确认等待后，电脑负责跟踪进度，等待期间无需轮询主模型。出现需要处理的结果、达到等待时限或你再次发消息时，对话可以继续。如果重启后无法确认报告是否已发给模型，Tutti 不会自动重发。请先查看工作记录，再决定是否重新执行。

## 市场与工作流

在「设置 → 工作流」选择电脑，设置步骤默认智能体、并行上限和 Auto 可用的模型。只关闭「智能体能建议工作流」仍可手动运行工作流。新建会话会记住每个项目上次选用的「对话」或「工作流」模式。这里也能直接打开模板市场和已安装的工作流。

在「设置 → 角色」新建个人角色、从模板开始，或将只读的插件角色复制为个人副本。角色保存在所选电脑上。刷新市场公开目录不会安装任何内容。

在所选电脑的「市场」浏览公开目录和管理已安装的扩展。安装前请核对插件或 MCP 服务器的访问范围。工作流编辑器的步骤高级设置支持选择角色和工具。启动时添加的附件只交给当前电脑的首个智能体步骤。定时任务失败后，可以展开失败记录并选择「重新运行」，按当前配置执行一次，原计划保持不变。

打开 **市场 → 外观 → Bot 头像**，将指针停在头像包上，或点选表情，即可在安装前预览。支持动效的头像会随 Bot 的工作状态变化。开启省电或减少动态效果后，头像仍会切换表情，但不播放动画。移除头像包后，已应用的头像仍会保留在 Bot 上。

上架时，每个角色都需要用图片或不同姿态表达五种状态。本地导入只需空闲图片。

## 客户端更新

原生客户端可在 **设置 → 关于** 手动检查更新，也可以单独关闭这台设备的后台检查。应用运行时，macOS 和 Windows 在启动后及每小时检查一次，安卓每 6 小时检查一次。发现新版只会提示，由你决定是否下载、何时安装。macOS 预览版下载后会打开安装镜像，由你在访达中完成安装。

这个选项不影响 Linux 后台服务和智能体的更新。

## Linux 环境要求

支持 x86-64 和 ARM64 架构，需要 systemd 用户服务。安装脚本使用 `curl`、`openssl`、`sha256sum`、`flock`、`tar`、`systemctl` 和 `loginctl`。安装用户需要有权让后台服务在退出登录后继续运行。

| 用途                     | 目录或命令                            |
| ------------------------ | ------------------------------------- |
| 安装目录                 | `~/.local/share/tutti/`               |
| 会话数据和工作台状态     | `~/.local/share/tutti/data/`          |
| 无项目会话的默认工作目录 | `~/.local/share/tutti/data/scratch/`  |
| 查看服务状态             | `~/.local/bin/tutti-workspace status` |
| 查看连接状态             | `~/.local/bin/tutti-workspace relay`  |

已启用签名更新的电脑上线后会自动检查新版，网页关闭也能更新。电脑本地还会每小时检查一次。Tutti 会先下载并校验安装包。等待 30 秒后，可恢复的前台会话允许切换版本。重连成功并核对原会话和轮次后，Tutti 会请智能体继续工作，这可能额外消耗 Token。终端命令、执行中的工具、待审批操作和后台任务会推迟切换。如果只有 OpenCode 常驻服务阻止更新，Tutti 会检查两次，确认没有活跃会话和子进程后才请求 OpenCode 正常停止。尚不支持接续的旧版电脑会在空闲后更新。可在 **设置 → 电脑** 查看进度。智能体命令行工具单独管理更新。

在**更新选项**中，可以查看预计能自动续接的会话，以及可能受影响的终端和后台进程数量。强制更新可能中断工作。Tutti 会在重启前逐个复核，符合条件的会话可自动续接，其他会话留待手动检查。更新程序不会自动重放终端命令。手动继续前，请先检查尚未确认结果的操作。

尚未安装签名更新服务的旧版电脑，首次需要点击 **立即更新**，并具备已授权的终端和可用的项目或会话目录。仍连接旧域名的电脑会在验证新域名连接成功后自动迁移，原有绑定和会话都会保留。

## 电脑如何连接

通过账号绑定的电脑会主动通过 HTTPS 和加密 WebSocket 连接 Tutti，无需开放入站端口。多个浏览器可以复用电脑到主中继的长连接，每个浏览器都有独立的加密通道。使用区域中继或旧版中继时，电脑可能另外发起出站连接。

托管电脑关闭了直连、WebRTC 和端口转发，线路回退时也保持关闭。智能体和终端仍可执行命令。在公司网络中绑定电脑前，请先确认内部的远程访问和数据处理规定。

## 自建部署

部署需要网页资源、账号服务、中继和 Linux 安装脚本。账号服务负责登录和电脑绑定，浏览器通过加密通道分别连接每台电脑。账号服务不集中保存对话副本。

请按照[部署指南](./tools/workspace/README.md)构建工作台，配置 HTTPS 路由、邮件验证、Cloudflare Turnstile、版本签名和升级。仓库保留了与上游桌面项目共用的代码，部署 Tutti 时请选择 **workspace** 构建模式。

## 项目来源和许可

Tutti 基于 Amigoer 和贡献者开发的 [上游项目](./NOTICE)。代码采用 [AGPL-3.0-only](./LICENSE)，附带 [affectUI 例外条款](./LICENSE-EXCEPTION)。[插件 API](./packages/plugin-api/LICENSE) 和 [Winkfold 头像](./src/renderer/web/workspace-public/assets/winkfold/NOTICE.txt) 各有独立的许可声明。
