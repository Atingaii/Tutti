<p align="center">
  <img src="./src/renderer/web/workspace-public/assets/tutti-83b92370.png" width="84" alt="" />
</p>

<h1 align="center">Tutti</h1>

<p align="center">
  Run Claude Code, Codex, OpenCode, Pi, and 40+ other coding agents side by side across your Linux machines, all in one window.
</p>

<p align="center">
  <a href="https://tutti.sparkon.cn/login">Open Tutti</a> ·
  <a href="https://github.com/Atingaii/Tutti/releases/latest">Download for macOS or Windows</a> ·
  <a href="https://github.com/Atingaii/Tutti/releases/latest">Android</a> ·
  <a href="https://github.com/Atingaii/Tutti/tree/ios">iPhone / iPad</a> ·
  <a href="./browser-extension/README.md">Install the browser extension</a> ·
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

On macOS and Windows, use local agents and terminals straight away. Select **Sign in** in the bottom-left account menu to connect your Linux computers. Use the same account on all clients to see the same paired computers. Registration and password recovery open in the system browser. Desktop downloads are preview builds. macOS uses ad hoc signing without notarization and Windows installers are unsigned.

Use **Tutti Web** or [download Tutti for Android 8.0+](https://tutti.sparkon.cn/workspace/android/Tutti-0.1.135.apk). Sign in with the same account to see the same Linux computers without pairing them again. [Android source](https://tutti.sparkon.cn/workspace/android/Tutti-0.1.135-source.tar.gz) · [SHA-256 checksums](https://tutti.sparkon.cn/workspace/android/SHA256SUMS)

For iPhone and iPad on iOS 18 or later, download the [unsigned IPA](https://github.com/Atingaii/Tutti/releases/download/v0.1.135/Tutti-0.1.135.ipa) or the [iOS source](https://github.com/Atingaii/Tutti/releases/download/v0.1.135/Tutti-0.1.135-ios-source.tar.gz). Sign the IPA with your own Apple signing identity and provisioning profile before installing. This build includes only the main app. Download and re-sign each update from [GitHub Releases](https://github.com/Atingaii/Tutti/releases/latest).

1. [Create an account](https://tutti.sparkon.cn/register) with a verified email and password or use GitHub or Google. If you already have an account, sign in to Tutti Web and link GitHub or Google under **Settings → Account and computers → Sign-in methods**.
2. Open **Settings → Account and computers** and generate a one-time command under **Add computer**. Run it as your regular user on the Linux machine that will run your agents. Keep the command private.
3. Once the computer is online, select it in **New session**. Check **Settings → Harnesses** for installed tools such as Codex or Claude Code. Sign in to the agent on that machine if needed.
4. Repeat the second step for each additional computer. Use the account menu to review the list or revoke access.

You can draft a task and adjust browser preferences before connecting a computer. If you joined with only an email, set a username once in **My account**. [Password recovery](https://tutti.sparkon.cn/forgot-password) uses your verified email.

## Working across machines

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/hosts-en-dark.png" />
  <img src="./assets/screenshots/hosts-en-light.png" width="100%" alt="Hosts settings with two online Linux computers, CPU and memory readings, and the Generate command button" />
</picture>

- **Hosts** shows connection status and available CPU and memory readings for each machine.
- **Connection route** appears under **Account and computers** when multiple routes are available. Automatic tries high-priority routes first. Prefer switches to a backup when needed and retries the preferred route after recovery. Only restricts new connections to one route. Switch back to Automatic if that route is unavailable.
- **Agents** and **Harnesses** let you choose which computer to configure. Check the selected computer before installing or updating a tool.
- **Account settings** carry terminal font and clipboard choices, document saving and usage display preferences across sign-ins. Each computer keeps its shell, log imports and files. Usage totals combine the computers you can access.
- **Memory** and cross-computer sync are on by default. Global entries, edits and deletions sync between online computers on the same account. You can turn off either option in Settings. Turning off sync keeps existing copies. Project and Bot memories stay on their original computer.
- **Providers**, **SSH servers**, **Archived** and **Sharing** group items by computer. You can copy eligible configurations without credentials. Restoring an archived session returns it to its original computer.
- **Custom providers** accept an endpoint URL. Generic base URLs default to OpenAI Chat. Paste the full request URL for gateways that only serve Anthropic Messages or OpenAI Responses. The computer running Claude Code or Codex translates requests locally when needed.
- **Usage** shows tokens, requests and estimated API costs for models with pricing data. A subscription bill can differ from the estimate. Select **Requests** or **Turns** for session totals under the current filters. Select a linked session to inspect its full request history.
- **Usage since a message** is available from your message's context menu, its chart button, and the message outline. It groups records by model for the selected session and its listed descendants. The first direct child started after the message splits the selected session's usage into before and after dispatch. Follow-ups to existing children do not change the split. Agents that only report completed turns may include work from earlier in the same turn.
- **External logs** can be imported per computer in **Settings → Usage**. Expand the list to see Claude Code, Codex, OpenCode, Pi, Google Antigravity, Grok, ZCode, CodeBuddy Code, Qoder CLI, MiniMax Code and DeepSeek Harness. Tutti imports usage metadata and skips entries that report only credits. Conversation text stays out of the usage database.
- **Project settings** can load hooks and MCP servers that run commands as your Linux user. Review project configuration permissions before opening an unfamiliar repository.

## Find a session

Use **Ctrl+K** (**Cmd+K** on Mac) to search the computers shown in this window. Try `in:title installer agent:codex` for a title or `in:messages timeout model:gpt-6` for a message. A title search skips the conversation index. Select **Include archived** to look in archived sessions too.

Combine `is:waiting`, `is:running`, `is:unread` or `is:error` with a date range. For example, `is:waiting after:2026-12-01 before:2027-01-01` finds sessions that need your input and were last updated in December, using your local time. The first day is included and the last date is excluded. Escape a literal filter with a backslash, as in `\model:demo`.

## Bring Bots into a room

In **Settings → Bots & Rooms**, choose a computer, then select **New Bot**. Write its instructions or choose **Use template**. A role template copies instructions. You grant the Bot access to folders and tools separately. Editing a template leaves existing Bots unchanged.

**Use template** and **New template** open the same gallery. Search by task or browse development, quality, teamwork and writing. Preview the instructions before applying them. You can also start blank. A name, handle or avatar you customized stays in place.

In the gallery, choose **New template** to write your own instructions or fill them from the current Bot. Choose **Customize** on a built-in example to save an independent copy. Find saved templates under **My templates** on that computer. Previewing or saving a template leaves the Bot draft unchanged until you apply it.

In the sidebar, expand **Bots** under a computer to see its Bots. Tutti remembers this choice separately for each computer. The folded row shows running work, unread messages and requests for attention.

New chats with personal Bots in Tutti default to full access. On upgrade, existing personal Bots without a fixed level also get this default. Older versions stored **Follow agent default** and an unset level the same way. To keep following the agent, select it once more under **Model**. Restarts and sync will preserve that choice. Modes chosen for individual chats stay in effect.

Check the level when adding resources. New projects, folders and computers default to full access, and new SSH grants allow commands. Upgrades keep existing grants and channel limits without adding resources.

Open **Rooms → New room** and choose a chair Bot. Try “Have someone compare these logs, ask another member to review the conclusion, and report back here.” The chair can invite existing Bots or create room assistants and give them work. Use `@` to address a member directly.

- **Room only** lists assistants the chair created here. They use the chair’s agent and model in their own workspaces. They belong to this room and stay out of the personal Bot sidebar.
- **Invited** lists existing Bots, including those on other computers. They keep their identity, permissions and sidebar entries. An invitation alone starts no work and grants no project access. For cross-computer work, both sides must allow handoffs and the recipient must accept them.

You can confirm a chair’s request to remove a member in the room. Removing a member keeps the Bot and lets current work finish.

Select the room status in the top right to see when the chair is responding, which tasks need your input and what other computers delivered. Choose **View in chat** to jump to a receipt or **Open work session** to inspect the work when a session is available.

In a Bot’s settings, open **Identity and instructions → Rooms** to see the rooms it hosts or has joined. When you create a room here, that Bot is already selected as the host.

To reuse a Bot’s instructions, choose **Save as template** in its settings. Templates stay on the selected computer and are also available to sessions and workflows. You can copy a plugin’s read-only template to edit it.

To return to a chat while editing a template, choose **Cancel → Keep draft**. Reopen **Bots & Rooms** on the same computer to continue. Drafts expire when you reload or close the window.

To schedule work, choose a Bot in **Routines**. Under **Working folder**, use the **Bot workspace** for a separate folder or choose a project or folder the Bot can already access on that computer.

## Ask a Bot to check a delivery

Task coordination is on by default for personal Bots. In the main chat, describe the result and say what must wait. For example, try this before a release.

> Keep this work under “Client setup”. Test a fresh installation and an upgrade separately. Save the logs for this version. Draft release notes when both checks pass. Leave merging and publishing to me.

Open **Tasks** to see the results. The Bot can ask the same worker for missing evidence or send a failed check back for repair, twice each by default. A new version needs fresh proof. A skipped test, an unsupported check or a result from another version leaves the draft waiting. You can request a separate read-only review for a supported local task. That starts another agent session and can use more tokens.

Routine reports from a batch can wait up to 15 minutes for other results. Approvals and blockers surface separately. On supported Codex chats, the computer tracks the batch while the Bot waits. If a restart leaves a submission uncertain, check the work record before retrying. Tutti will not automatically repeat that submission.

Open the Bot’s side panel. **Tasks** shows what needs you now. Choose **Items** to pick up a longer project where you left off. The Bot’s home computer keeps the brief, linked tasks, decisions and your notes. Reopen an item to see what changed, expand its progress log or correct a decision. You can retrieve the original message while its chat is available to you. Saving an item does not turn its contents into long-term memory.

To pause coordination, open the Bot’s settings and turn off **Model → Task coordination**. Turning it off keeps the record and pauses work waiting for acceptance. Turn it on to continue, or cancel the waiting task. Earlier custom rules stay in effect until you choose **Use recommended settings**. This leaves resource grants and specialist permissions intact.

### Return to your daily Bot

Select **Set as daily Bot** in a personal Bot’s sidebar menu. Select **Daily Bot** from another project or the empty home screen to open its current main chat. The shortcut is saved for your account on this client. Removing it keeps the Bot and its conversations. If the home computer is offline, wait for it to reconnect.

Expand **Work summary** above the message box to see decisions, results and ongoing tasks. Add a task reference to your draft or correct its item in the work record. Task details show delivery versions and recorded usage. Unmerged files stay in their original worktree. If the file has changed, ask for a new delivery.

Pause, resume and take over apply to the selected task. Confirming takeover lets you continue in the same session and ends the Bot’s automatic follow-up. If the stop is unconfirmed, wait for the worker to reconnect. Acceptance satisfies a task dependency. Merging and publishing still need separate authorization.

### Confirm future work

In your personal main chat, try “Assign a specialist to review upgrade compatibility from now on. First compare these two logs.” The Bot can create or reuse a specialist. Next time, ask the same specialist to follow up. Automatic assignments follow the main Bot’s agent, model and chat permissions. Each specialist works on supplied material in a separate workspace. Existing limits and revocations stay in effect. For daily checks, schedule a routine.

- In **Memory**, edit, save or dismiss private suggestions. Only saved suggestions become long-term memories.
- Ask the Bot to check once by a deadline or specify a schedule and reporting conditions. Check your quoted request and the scope on the confirmation card. Checks without changes can stay in the run history. Reschedule or disable them in **Routines**.
- Stop active work in task details. Model usage for specialists is metered separately.

## Overview and Inbox

Open **Overview** to see active sessions, Bot work and workflows by project. Select a row for details. **Inbox** separates requests that need your input, new messages and items you have seen. When a session archives itself, its summary stays in Inbox. Reply to the summary to restore the session and continue the work.

## Marketplace and workflows

In **Settings → Workflows**, choose the computer, set the default step agent and concurrency, and review which models Auto may use. To keep manual workflows without suggestions in chat, turn off suggestions only. New sessions remember the last Chat or Workflow mode for each project. The same page links to the template catalog and installed workflows.

Refreshing the public marketplace catalog never installs anything.

Open **Marketplace → Installed** on the computer that has the skills. Choose **Check for updates** next to the filters. If updates are available, the button shows their count. Update one item or choose **Update all**. A skill keeps its on/off state and assigned agents. Use the refresh button in the menu to check again.

Open **Marketplace** on the selected computer to browse the public catalog and manage installed extensions. Check what a plugin or MCP server can access before installing it. In the workflow editor, select the step's role and tools under advanced settings. Files attached at launch go to the first agent step on the current computer. To try a failed scheduled task again, expand the failed run and choose **Run again**. This uses the current settings and leaves the schedule unchanged.

Under **Marketplace → Appearance → Bot avatars**, hover over a pack or select an expression to preview it before installing. Animated packs change expression as the Bot works. Previously saved single images in the sidebar now nod during work and move differently when a task needs you or finishes. You can keep the existing avatar. Power saving and reduced motion still show the current state. Removing a pack keeps the applied avatar.

To publish a pack, provide an image or a distinct pose for each of the five states. A local pack only needs the idle image.

## Client updates

Choose **Settings → About** to check now or turn off background checks on that device. While running, macOS and Windows check at startup and hourly, and Android checks every six hours. Checks only look for a newer version. You choose whether to download it, then when to install it. The macOS preview opens the disk image for you to complete installation in Finder.

This choice is separate from Linux workspace service updates and agent updates.

## Linux requirements

Use an x86-64 or ARM64 Linux host with systemd user services. The installer uses `curl`, `openssl`, `sha256sum`, `flock`, `tar`, `systemctl` and `loginctl`. It needs permission to keep the user service running after logout.

| On the computer                                            | Location or command                   |
| ---------------------------------------------------------- | ------------------------------------- |
| Installation                                               | `~/.local/share/tutti/`               |
| Session data and workspace state                           | `~/.local/share/tutti/data/`          |
| Default working directories for sessions without a project | `~/.local/share/tutti/data/scratch/`  |
| Service status                                             | `~/.local/bin/tutti-workspace status` |
| Connection status                                          | `~/.local/bin/tutti-workspace relay`  |

Computers enrolled with signed updates check for new releases as they report in, even when the web app is closed. An hourly timer also checks for updates. Tutti downloads and verifies a new package while you work. After 30 seconds, an eligible foreground session can continue after the update. Tutti checks the saved turn and reconnects before asking the agent to continue, which may use additional tokens. Terminal commands, tools in progress, approvals and background jobs delay the switch. If a managed OpenCode service is the only blocker, Tutti checks for active sessions and child processes twice. It asks OpenCode to stop only when both checks confirm it is idle. Computers without this recovery capability update when idle. Check progress in **Settings → Hosts**. Agent CLI updates are managed separately.

Open **Update options** to check which sessions can continue and how many terminal or background processes could stop. Forcing an update can interrupt work. Tutti checks each session again before restart. It can automatically continue an eligible session even if another session needs manual review. It never replays a shell command on your behalf. Check unfinished operations before resuming manually.

Older computers without a signed updater need **Update now** once, with terminal access and an existing project or session folder. An update from the old domain verifies the new connection before moving your computer. Your pairing and conversations stay intact.

## How computers connect

A computer enrolled through your account connects out to Tutti over HTTPS and secure WebSockets.
It needs no inbound port. The primary relay can reuse the computer's connection across browser
sessions. Each browser has its own encrypted channel. A regional or older relay can use a separate
outbound connection.

Account-managed computers keep direct connections, WebRTC, and port forwarding off, including
during fallback. Coding agents and the terminal can still run commands. On a company network,
check your organization's remote access and data handling rules before you enroll a computer.

## Self-hosting

A deployment needs the web build, account service, relay and Linux installer. The account service manages sign-in and computer enrollment. The browser connects to each machine through an encrypted channel. The account service does not hold a central copy of your conversations.

Start with the [deployment guide](./tools/workspace/README.md) for the workspace build, HTTPS routes, email verification, Cloudflare Turnstile, release signing and upgrades. The repository includes shared code from the upstream desktop project. Use the **workspace** build for Tutti.

## Origin and licenses

Tutti is based on [the upstream project](./NOTICE) by Amigoer and contributors. The code is licensed under [AGPL-3.0-only](./LICENSE) with the [affectUI exception](./LICENSE-EXCEPTION). The [plugin API](./packages/plugin-api/LICENSE) and [Winkfold avatars](./src/renderer/web/workspace-public/assets/winkfold/NOTICE.txt) have separate license notices.
