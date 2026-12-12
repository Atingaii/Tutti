<p align="center">
  <img src="./src/renderer/web/workspace-public/assets/tutti-83b92370.png" width="84" alt="" />
</p>

<h1 align="center">Tutti</h1>

<p align="center">
  Run coding agents on your Linux machines from one browser workspace.
</p>

<p align="center">
  <a href="https://kettu.sparkon.cn/login">Open Tutti</a> ·
  <a href="./README.zh-CN.md">简体中文</a> ·
  <a href="./tools/workspace/README.md">Self-hosting guide</a>
</p>

Tutti brings conversations from multiple Linux machines into one sidebar. Each conversation shows where it runs. Open a conversation and Tutti connects to that machine. Choose a different machine when you start a new task.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/workspace-en-dark.png" />
  <img src="./assets/screenshots/workspace-en-light.png" width="100%" alt="Tutti Web showing the Email sign-in conversation on atlas and payment sessions on studio in the same sidebar" />
</picture>

_Tutti Web with sample conversations. Select **Payment webhooks** to switch from the sign-in test on `atlas` to the payments project on `studio`._

Each machine keeps its own files, agent credentials and conversation history. **The machine must be online to open its full conversation or run a command.**

## Get started

This release supports a **web client and a Linux background service**. Tutti has no desktop or mobile app release.

1. [Create an account](https://kettu.sparkon.cn/register) with your email, the code sent to your inbox and a password. A username is optional. Sign in with either your email or username and the same password.
2. Open **Settings → Hosts** and generate a one-time command under **Add computer**. Run it as your regular user on the Linux machine that will run your agents. Keep the command private.
3. Once the computer is online, select it in **New session**. Check **Settings → Harnesses** for installed tools such as Codex or Claude Code. Sign in to the agent on that machine if needed.
4. Repeat the second step for each additional computer. Use the account menu to review the list or revoke access.

You can draft a task and adjust browser preferences before connecting a computer. If you joined with only an email, set a username once in **My account**. [Password recovery](https://kettu.sparkon.cn/forgot-password) uses your verified email.

## Working across machines

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/hosts-en-dark.png" />
  <img src="./assets/screenshots/hosts-en-light.png" width="100%" alt="Hosts settings with two online Linux computers, CPU and memory readings, and the Generate command button" />
</picture>

- **Hosts** shows connection status and available CPU and memory readings for each machine.
- **Agents** and **Harnesses** let you choose which computer to configure. Check the selected computer before installing or updating a tool.
- **Usage** shows tokens, requests and estimated API costs for models with pricing data. A subscription bill can differ from the estimate.
- **Project settings** can load hooks and MCP servers that run commands as your Linux user. Review project configuration permissions before opening an unfamiliar repository.

## Linux requirements

Use an x86-64 or ARM64 Linux host with systemd user services. The installer uses `curl`, `openssl`, `sha256sum`, `flock`, `tar`, `systemctl` and `loginctl`. It needs permission to keep the user service running after logout.

| On the computer                                            | Location or command                                  |
| ---------------------------------------------------------- | ---------------------------------------------------- |
| Installation                                               | `~/.local/share/tutti/`                              |
| Session data and workspace state                           | `~/.local/share/tutti/data/`                         |
| Default working directories for sessions without a project | `~/.local/share/tutti/data/scratch/`                 |
| Service status                                             | `systemctl --user status kettu-workspace.service`    |
| Recent logs                                                | `journalctl --user -u kettu-workspace.service -n 50` |

The service keeps its original name for compatibility. Signed installations check for Tutti updates hourly and defer restarting a busy machine. Agent CLI updates are managed separately.

## Self-hosting

A deployment needs the web build, account service, relay and Linux installer. The account service manages sign-in and computer enrollment. The browser connects to each machine through an encrypted channel. The account service does not hold a central copy of your conversations.

Start with the [deployment guide](./tools/workspace/README.md) for the workspace build, HTTPS routes, email verification, Cloudflare Turnstile, release signing and upgrades. The repository includes shared code from the upstream desktop project. Use the **workspace** build for Tutti.

## Origin and licenses

Tutti is based on [Kettu v0.1.63](https://github.com/KettuAI/Kettu/tree/v0.1.63) by Amigoer and contributors. The code is licensed under [AGPL-3.0-only](./LICENSE) with the [affectUI exception](./LICENSE-EXCEPTION). The [plugin API](./packages/plugin-api/LICENSE) and [Winkfold avatars](./src/renderer/web/workspace-public/assets/winkfold/NOTICE.txt) have separate license notices.
