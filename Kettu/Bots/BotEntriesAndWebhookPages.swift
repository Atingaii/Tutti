import KettuKit
import SwiftUI
import UIKit

// Bot v2 入口（Entries）详情页全套：
// - BotChannelEntryPage：一对一独立凭据连接、Test、6 位 /pair 配对、主人解绑、群名单同意/移除、回帖策略与权限上限；兼容共享渠道（GitHub）。
// - BotWebhookDetailPage / BotNewWebhookPage / BotWebhookSecretSheet：Webhook 全链路 CRUD、一次性密钥与最近调用日志。

// MARK: - 1. 外部渠道详情页（一对一 & 共享）

struct BotChannelEntryPage: View {
  let host: HostModel
  let botId: String
  let channelKey: String

  @State private var connectSheetOpen = false
  @State private var disconnectConfirm = false
  @State private var testing = false
  @State private var testResult: BotChannelTestResult?
  @State private var pairingBusy = false
  @State private var localPairingCode: BotPairingCode?
  @State private var scopeDraft = ""
  @State private var failure: String?

  private var bot: BotView? { host.bot(botId) }
  private var channel: BotChannelView? { host.botChannels.first { $0.channelKey == channelKey } }
  private var binding: BotChannelBinding { bot?.binding(for: channelKey) ?? BotChannelBinding() }
  private var connection: BotChannelConnectionView? { channel?.connection(for: botId) }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    Group {
      if let bot, let channel {
        let locale = WorkflowLocale.code
        let isOneToOne = channel.effectiveMode == .connections
        List {
          // 顶部身份与连接状态
          Section {
            HStack(spacing: 12) {
              BotPluginIconTile(channel: channel, size: 42, cornerRadius: 11)
              VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: channel.shownTitle(locale: locale))
                  .font(Typography.scaled(16, .semibold, relativeTo: .headline))
                if isOneToOne {
                  if let identity = connection?.identity {
                    Text(verbatim: identity.label)
                      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                      .foregroundStyle(Palette.primaryInk)
                  } else {
                    Text("Not connected yet")
                      .font(Typography.scaled(13, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink3)
                  }
                } else {
                  Text("Shared app · Routes by @\(bot.handle)")
                    .font(Typography.scaled(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                }
              }
              Spacer()
              statusBadge(isOneToOne ? (connection?.state ?? .off) : channel.state)
            }
            .padding(.vertical, 3)

            if isOneToOne, connection?.conflict == true {
              HStack(spacing: 8) {
                Image(icon: .alert).foregroundStyle(Palette.danger)
                Text("Another instance is polling this bot token. Disconnect it elsewhere so messages arrive reliably.")
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.danger)
              }
            }

            if let detail = (isOneToOne ? connection?.detail : channel.detail), !detail.isEmpty {
              Text(verbatim: detail)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink2)
            }

            Toggle(
              "Enabled for \(bot.name)",
              isOn: Binding(
                get: { binding.enabled },
                set: { newVal in updateBinding(BotChannelBindingPatch(enabled: newVal)) }
              )
            )
            .disabled(!online || (isOneToOne && (connection?.set.isEmpty ?? true)))
          }

          // 一对一独立凭据区
          if isOneToOne {
            Section("Bot connection") {
              Button {
                connectSheetOpen = true
              } label: {
                Label(
                  (connection?.set.isEmpty ?? true) ? "Connect credentials…" : "Update credentials…",
                  image: .key
                )
              }
              .disabled(!online)

              if let conn = connection, !conn.set.isEmpty {
                Button {
                  runTest(botId: bot.id)
                } label: {
                  HStack {
                    if testing {
                      DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
                    } else {
                      Image(icon: .checkCircle)
                    }
                    Text(testing ? "Testing connection…" : "Test connection")
                  }
                }
                .disabled(!online || testing)

                if let testResult {
                  HStack(spacing: 6) {
                    Image(icon: testResult.ok ? .check : .alert)
                      .foregroundStyle(testResult.ok ? Palette.online : Palette.danger)
                    Text(
                      verbatim: testResult.ok
                        ? (testResult.label ?? String(localized: "Connected"))
                        : (testResult.error ?? String(localized: "Test failed"))
                    )
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(testResult.ok ? Palette.online : Palette.danger)
                  }
                }

                Button("Disconnect & forget credentials", role: .destructive) {
                  disconnectConfirm = true
                }
                .disabled(!online)
              }
            }
          }

          // 主人 6 位配对码与已配对主人列表
          if channel.capabilities.pairing != false, !isOneToOne || !(connection?.set.isEmpty ?? true) {
            ownerPairingSection(bot: bot, channel: channel, isOneToOne: isOneToOne)
          }

          // 群聊名单与审批（一对一支持群聊时）
          if isOneToOne, channel.capabilities.group == true, let groups = connection?.groups {
            groupsSection(bot: bot, groups: groups)
          }

          // 回复策略与权限上限
          Section("Behavior & safety") {
            let replyMode = binding.replyMode ?? "review_first"
            Picker(
              "Group replies",
              selection: Binding(
                get: { replyMode },
                set: { updateBinding(BotChannelBindingPatch(replyMode: $0)) }
              )
            ) {
              Text("Review first").tag("review_first")
              Text("Send automatically").tag("auto")
              Text("Keep in Tutti").tag("kettu_only")
            }
            .disabled(!online)

            let replyLen = binding.replyLength ?? "summary"
            Picker(
              "Reply length",
              selection: Binding(
                get: { replyLen },
                set: { updateBinding(BotChannelBindingPatch(replyLength: $0)) }
              )
            ) {
              Text("Summary").tag("summary")
              Text("Full reply").tag("full")
            }
            .disabled(!online)

            let maxLvl = binding.maxLevel ?? .read
            Picker(
              "Group ceiling",
              selection: Binding(
                get: { maxLvl },
                set: { updateBinding(BotChannelBindingPatch(maxLevel: $0)) }
              )
            ) {
              Text("Read-only").tag(BotGrantLevel.read)
              Text("Read & write").tag(BotGrantLevel.write)
              Text("Read, write & commands").tag(BotGrantLevel.commands)
              Text("Full access").tag(BotGrantLevel.full)
            }
            .disabled(!online)

            // 群聊默认代码项目
            let grantedProjects = projectGrants(of: bot)
            Picker(
              "Group project",
              selection: Binding<String>(
                get: { binding.project?.path ?? "" },
                set: { path in
                  if path.isEmpty {
                    updateBinding(BotChannelBindingPatch(project: .some(nil)))
                  } else if let picked = grantedProjects.first(where: { $0.path == path }) {
                    updateBinding(BotChannelBindingPatch(project: .some(picked)))
                  }
                }
              )
            ) {
              Text("Bot workspace (default)").tag("")
              ForEach(grantedProjects, id: \.path) { proj in
                Text(verbatim: proj.name).tag(proj.path)
              }
            }
            .disabled(!online)
          }

          // 共享渠道路由范围（如 GitHub repos）
          if channel.capabilities.scopes == true {
            Section {
              ForEach(binding.scope ?? [], id: \.self) { scope in
                Text(verbatim: scope)
                  .font(Typography.mono(13.5, relativeTo: .footnote))
              }
              .onDelete { offsets in
                var list = binding.scope ?? []
                list.remove(atOffsets: offsets)
                updateBinding(BotChannelBindingPatch(scope: list))
              }

              HStack {
                TextField("owner/repo", text: $scopeDraft)
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                Button("Add") {
                  let cleaned = scopeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                  guard !cleaned.isEmpty else { return }
                  var list = binding.scope ?? []
                  if !list.contains(cleaned) { list.append(cleaned) }
                  scopeDraft = ""
                  updateBinding(BotChannelBindingPatch(scope: list))
                }
                .disabled(scopeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !online)
              }
            } header: {
              Text("Routing scopes")
            } footer: {
              Text("Limit which repositories or topics route to \(bot.name).")
            }
          }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(channel.shownTitle(locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $connectSheetOpen) {
          if let spec = channel.connection {
            BotChannelConnectSheet(
              host: host, botId: bot.id, channel: channel, spec: spec, existing: connection)
          }
        }
        .alert("Disconnect \(channel.shownTitle(locale: locale))?", isPresented: $disconnectConfirm) {
          Button("Disconnect", role: .destructive) {
            Task {
              do {
                _ = try await host.disconnectBotChannel(botId: bot.id, channelKey: channelKey)
              } catch {
                failure = host.words(for: error)
              }
            }
          }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text(
            "Credentials are deleted from \(host.displayName)’s key store and this Bot stops receiving messages here.")
        }
        .failureAlert($failure)
      } else {
        ContentUnavailableView("Channel not found", image: .plug)
      }
    }
  }

  @ViewBuilder
  private func ownerPairingSection(bot: BotView, channel: BotChannelView, isOneToOne: Bool) -> some View {
    let activeCode = localPairingCode ?? (isOneToOne ? connection?.pairingCode : channel.pairingCode)
    let owners = connection?.owners ?? []
    Section {
      if let code = activeCode, code.expiresAt > Date().timeIntervalSince1970 * 1000 {
        VStack(alignment: .leading, spacing: 6) {
          Text("Send this code in a private message to pair:")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
          HStack {
            Text(verbatim: "/pair \(code.code)")
              .font(Typography.mono(20, relativeTo: .title3, weight: .bold))
              .foregroundStyle(Palette.primaryInk)
              .textSelection(.enabled)
            Spacer()
            Button {
              UIPasteboard.general.string = "/pair \(code.code)"
            } label: {
              Label("Copy", image: .copy)
                .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            }
            .buttonStyle(.secondary(.regular))
          }
        }
        .padding(.vertical, 4)
      }

      Button {
        startPairing(botId: isOneToOne ? bot.id : nil)
      } label: {
        HStack {
          if pairingBusy {
            DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
          } else {
            Image(icon: .userCheck)
          }
          Text("Generate 6-digit /pair code")
        }
      }
      .disabled(!online || pairingBusy)

      ForEach(owners) { owner in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: owner.label.isEmpty ? owner.id : owner.label)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
            Text("Paired \(BotV2Labels.relativeTime(owner.pairedAt))")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer()
          Button("Unbind", role: .destructive) {
            Task {
              do {
                try await host.unbindBotChannelOwner(botId: bot.id, channelKey: channelKey, ownerId: owner.id)
              } catch {
                failure = host.words(for: error)
              }
            }
          }
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .buttonStyle(.plain)
          .disabled(!online)
        }
      }
    } header: {
      Text("Paired owners")
    } footer: {
      Text("Only paired owner accounts count as you. Everyone else is treated as outside input.")
    }
  }

  @ViewBuilder
  private func groupsSection(bot: BotView, groups: [BotChannelGroupView]) -> some View {
    let asking = groups.filter { $0.state == .asking }
    let joined = groups.filter { $0.state == .joined }
    Section("Groups (\(joined.count))") {
      if asking.isEmpty && joined.isEmpty {
        Text("Mention this Bot in any group to request joining.")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      }
      ForEach(asking) { grp in
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Circle().fill(Palette.attDot).frame(width: 7, height: 7)
            Text(verbatim: grp.title)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            Spacer()
            Text("Asking").font(Typography.scaled(11.5, .semibold, relativeTo: .caption2)).foregroundStyle(Palette.att)
          }
          if let ask = grp.ask {
            Text(verbatim: "\(ask.senderLabel): \(ask.text)")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
          }
          HStack(spacing: 8) {
            Button("Join group") { answerGroup(botId: bot.id, chatId: grp.chatId, join: true) }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(!online)
            Button("Decline") { answerGroup(botId: bot.id, chatId: grp.chatId, join: false) }
              .buttonStyle(.quiet(.regular, fill: true))
              .disabled(!online)
          }
        }
        .padding(.vertical, 3)
      }

      ForEach(joined) { grp in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: grp.title)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
            if let last = grp.lastAt {
              Text("Last mention \(BotV2Labels.relativeTime(last))")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
          }
          Spacer()
        }
        .swipeActions(edge: .trailing) {
          Button("Remove", role: .destructive) {
            Task {
              do {
                try await host.removeBotChannelGroup(botId: bot.id, channelKey: channelKey, chatId: grp.chatId)
              } catch {
                failure = host.words(for: error)
              }
            }
          }
        }
      }
    }
  }

  private func statusBadge(_ state: BotChannelConnectionState) -> some View {
    let (label, ink, tint): (String, Color, Color) =
      switch state {
      case .connected: (String(localized: "Connected"), Palette.online, Palette.successTint)
      case .connecting, .reconnecting: (String(localized: "Connecting"), Palette.warning, Palette.warningTint)
      case .error: (String(localized: "Error"), Palette.danger, Palette.dangerTint)
      case .off: (String(localized: "Off"), Palette.ink3, Palette.subtle)
      }
    return Text(verbatim: label)
      .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
      .foregroundStyle(ink)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(tint, in: Capsule())
  }

  private func projectGrants(of bot: BotView) -> [BotChannelProject] {
    bot.effectiveGrants.compactMap { grant in
      if case .project(let hostId, _, let path, let name, _) = grant {
        return BotChannelProject(hostId: hostId, path: path, name: name ?? SessionLocationInfo.lastPathComponent(path))
      }
      return nil
    }
  }

  private func updateBinding(_ patch: BotChannelBindingPatch) {
    Task {
      do {
        _ = try await host.bindBotChannel(botId: botId, channelKey: channelKey, binding: patch)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func runTest(botId: String?) {
    testing = true
    testResult = nil
    Task {
      defer { testing = false }
      do {
        testResult = try await host.testBotChannel(channelKey, botId: botId)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func startPairing(botId: String?) {
    pairingBusy = true
    Task {
      defer { pairingBusy = false }
      do {
        localPairingCode = try await host.startBotChannelPairing(channelKey, botId: botId)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func answerGroup(botId: String, chatId: String, join: Bool) {
    Task {
      do {
        try await host.answerBotChannelGroup(botId: botId, channelKey: channelKey, chatId: chatId, join: join)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// 一对一渠道动态凭据表单 Sheet（按插件声明字段渲染，密钥仅发往宿主机钥匙串）。
struct BotChannelConnectSheet: View {
  let host: HostModel
  let botId: String
  let channel: BotChannelView
  let spec: BotChannelConnectionSpec
  let existing: BotChannelConnectionView?

  @Environment(\.dismiss) private var dismiss
  @State private var values: [String: String] = [:]
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    let locale = WorkflowLocale.code
    NavigationStack {
      Form {
        Section {
          ForEach(spec.fields) { field in
            let isAlreadySet = existing?.set.contains(field.key) == true
            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: field.shownTitle(locale: locale))
                .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
              if field.type == "select", let options = field.options {
                Picker(field.shownTitle(locale: locale), selection: binding(for: field.key)) {
                  ForEach(options, id: \.value) { opt in
                    Text(verbatim: opt.shownTitle(locale: locale)).tag(opt.value)
                  }
                }
                .labelsHidden()
              } else if field.isSecret {
                SecureField(
                  isAlreadySet ? String(localized: "Saved · leave blank to keep") : field.shownTitle(locale: locale),
                  text: binding(for: field.key)
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              } else {
                TextField(field.shownTitle(locale: locale), text: binding(for: field.key))
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
              }
              if let desc = field.shownDescription(locale: locale) {
                Text(verbatim: desc)
                  .font(Typography.scaled(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 2)
          }
        } footer: {
          if let help = spec.shownHelp(locale: locale) {
            Text(verbatim: help)
          }
        }
      }
      .navigationTitle("Connect \(channel.shownTitle(locale: locale))")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(saving ? "Saving…" : "Connect") {
            save()
          }
          .disabled(saving || !host.state.isConnected)
        }
      }
      .onAppear {
        for field in spec.fields {
          if let existingVal = existing?.fields[field.key], !field.isSecret {
            values[field.key] = existingVal
          } else if field.type == "select", let first = field.options?.first?.value {
            values[field.key] = first
          }
        }
      }
      .failureAlert($failure)
    }
    .presentationDetents([.medium, .large])
  }

  private func binding(for key: String) -> Binding<String> {
    Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
  }

  private func save() {
    saving = true
    let payload = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    Task {
      defer { saving = false }
      do {
        _ = try await host.connectBotChannel(botId: botId, channelKey: channel.channelKey, credentials: payload)
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - 2. Webhook 详情页、新建页与一次性密钥 Sheet

struct BotWebhookDetailPage: View {
  let host: HostModel
  let botId: String
  let webhookId: String

  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var instruction = ""
  @State private var maxLevel: BotGrantLevel = .read
  @State private var authMode: BotWebhookAuthMode = .signature
  @State private var authHeader = ""
  @State private var callbackUrl = ""
  @State private var selectedProjectPath = ""
  @State private var saving = false
  @State private var rotating = false
  @State private var confirmRotate = false
  @State private var confirmDelete = false
  @State private var secretShown: BotWebhookSecretResult?
  @State private var copiedUrl = false
  @State private var failure: String?

  private var bot: BotView? { host.bot(botId) }
  private var webhook: BotWebhook? { bot?.webhooks?.first { $0.id == webhookId } }
  private var deliveries: [BotWebhookDelivery] {
    (bot?.webhookDeliveries ?? []).filter { $0.webhookId == webhookId }
  }
  private var online: Bool { host.state.isConnected }
  private var authHeaderValid: Bool {
    authMode != .token || isValidBotWebhookAuthHeaderInput(authHeader)
  }

  var body: some View {
    Group {
      if let bot, let webhook {
        let fullUrl = bot.webhookBaseUrl.map {
          "\($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(webhook.id)"
        }
        let grantedProjects = projectGrants(of: bot)
        Form {
          Section {
            Toggle(
              "Enabled",
              isOn: Binding(
                get: { webhook.enabled },
                set: { newVal in
                  Task {
                    do {
                      _ = try await host.updateBotWebhook(
                        botId: bot.id, webhookId: webhook.id, changes: BotWebhookInput(enabled: newVal))
                    } catch { failure = host.words(for: error) }
                  }
                }
              )
            )
            .disabled(!online)

            if let fullUrl {
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                  Text("Endpoint URL")
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                  Spacer()
                  BotWebhookAuthModePill(mode: webhook.authMode)
                  if webhook.authMode == .token, let hdr = webhook.authHeader, !hdr.isEmpty {
                    BotMiniTag(verbatim: hdr)
                  }
                }
                Text(verbatim: fullUrl)
                  .font(Typography.mono(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink)
                  .textSelection(.enabled)
                Button {
                  UIPasteboard.general.string = fullUrl
                  copiedUrl = true
                } label: {
                  Label(copiedUrl ? "Copied URL" : "Copy URL", image: copiedUrl ? .check : .copy)
                    .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
                }
                .buttonStyle(.secondary(.regular))
              }
              .padding(.vertical, 3)
            } else {
              HStack {
                Text("Sign in to a Kettu account on \(host.displayName) to get a reachable webhook URL.")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.warning)
                Spacer(minLength: 6)
                BotWebhookAuthModePill(mode: webhook.authMode)
              }
            }
          }

          Section {
            Picker("Authentication", selection: $authMode) {
              ForEach(BotWebhookAuthMode.allCases, id: \.self) { mode in
                Text(verbatim: BotV2Labels.webhookAuthModeTitle(mode)).tag(mode)
              }
            }
            .disabled(!online)

            Text(verbatim: BotV2Labels.webhookAuthModeDescription(authMode))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)

            if authMode == .token {
              VStack(alignment: .leading, spacing: 4) {
                TextField("Custom header (optional, e.g. X-Codeup-Token)", text: $authHeader)
                  .font(Typography.mono(13.5, relativeTo: .footnote))
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                if !authHeaderValid {
                  Text("Header name may only contain letters, digits, and hyphens (max 64 characters).")
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.danger)
                } else {
                  Text("Leave empty to accept built-in token headers, Authorization: Bearer, or ?token= / ?secret=.")
                    .font(Typography.scaled(11.5, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink3)
                }
              }
              .padding(.vertical, 2)
            } else if authMode == .none {
              HStack(alignment: .top, spacing: 8) {
                Image(icon: .alert)
                  .font(Typography.icon(15, .medium))
                  .foregroundStyle(Palette.warning)
                  .padding(.top, 1)
                Text(
                  "Anyone with this URL can trigger this Bot without a secret. Keep the maximum permission level as low as possible."
                )
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 3)
            }
          } header: {
            Text("Authentication")
          }

          Section("Configuration") {
            TextField("Name", text: $name)
            VStack(alignment: .leading, spacing: 4) {
              Text("Instruction")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
              TextField("What to do when called", text: $instruction, axis: .vertical)
                .lineLimit(3...6)
            }
            Picker("Max level", selection: $maxLevel) {
              Text("Read-only").tag(BotGrantLevel.read)
              Text("Read & write").tag(BotGrantLevel.write)
              Text("Read, write & commands").tag(BotGrantLevel.commands)
              Text("Full access").tag(BotGrantLevel.full)
            }
            Picker("Run in", selection: $selectedProjectPath) {
              Text("Bot workspace (default)").tag("")
              ForEach(grantedProjects, id: \.path) { proj in
                Text(verbatim: proj.name).tag(proj.path)
              }
            }
            TextField("Callback URL (optional)", text: $callbackUrl)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .keyboardType(.URL)

            Button(saving ? "Saving…" : "Save changes") {
              save(bot: bot, webhook: webhook, grantedProjects: grantedProjects)
            }
            .disabled(
              saving || !online || !authHeaderValid
                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
          }

          Section {
            LabeledContent("Secret rotated", value: BotV2Labels.relativeTime(webhook.secretAt))
            Button {
              confirmRotate = true
            } label: {
              HStack {
                if rotating {
                  DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
                } else {
                  Image(icon: .rotate)
                }
                Text(rotateButtonTitle(for: webhook.authMode))
              }
            }
            .disabled(!online || rotating)
          } header: {
            Text(secretSectionTitle(for: webhook.authMode))
          } footer: {
            Text(secretSectionFooter(for: webhook.authMode, hostName: host.displayName))
          }

          Section("Recent calls (\(deliveries.count))") {
            if deliveries.isEmpty {
              Text("No calls received yet.")
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
            } else {
              ForEach(deliveries) { call in
                HStack(spacing: 8) {
                  Circle()
                    .fill(call.status == .accepted ? Palette.online : Palette.danger)
                    .frame(width: 7, height: 7)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(
                      verbatim: call.status == .accepted
                        ? (call.outcome?.rawValue.capitalized ?? String(localized: "Accepted"))
                        : BotV2Labels.webhookCauseText(call.cause, fallback: call.reason)
                    )
                    .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                    Text(verbatim: BotV2Labels.relativeTime(call.at))
                      .font(Typography.scaled(11.5, relativeTo: .caption2))
                      .foregroundStyle(Palette.ink3)
                  }
                  Spacer()
                  if let cb = call.callback {
                    BotMiniTag(verbatim: cb == .sent ? "Callback ok" : "Callback err")
                  }
                }
              }
            }
          }

          Section {
            Button("Delete webhook", role: .destructive) {
              confirmDelete = true
            }
            .disabled(!online)
          }
        }
        .navigationTitle(webhook.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
          name = webhook.name
          instruction = webhook.instruction
          maxLevel = webhook.maxLevel
          authMode = webhook.authMode
          authHeader = webhook.authHeader ?? ""
          callbackUrl = webhook.callbackUrl ?? ""
          selectedProjectPath = webhook.project?.path ?? ""
        }
        .alert("Rotate signing secret?", isPresented: $confirmRotate) {
          Button("Rotate", role: .destructive) { rotateSecret(bot: bot) }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("The old secret stops working immediately.")
        }
        .alert("Delete webhook?", isPresented: $confirmDelete) {
          Button("Delete", role: .destructive) { deleteWebhook(bot: bot) }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("Incoming requests to this URL will be rejected immediately.")
        }
        .sheet(item: $secretShown) { result in
          BotWebhookSecretSheet(result: result)
        }
        .failureAlert($failure)
      } else {
        ContentUnavailableView("Webhook not found", image: .link)
      }
    }
  }

  private func projectGrants(of bot: BotView) -> [BotChannelProject] {
    bot.effectiveGrants.compactMap { grant in
      if case .project(let hostId, _, let path, let name, _) = grant {
        return BotChannelProject(hostId: hostId, path: path, name: name ?? SessionLocationInfo.lastPathComponent(path))
      }
      return nil
    }
  }

  private func secretSectionTitle(for mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "Signing secret")
    case .token: String(localized: "Webhook token")
    case .none: String(localized: "Callback secret")
    }
  }

  private func rotateButtonTitle(for mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "Rotate signing secret")
    case .token: String(localized: "Rotate webhook token")
    case .none: String(localized: "Rotate callback secret")
    }
  }

  private func secretSectionFooter(for mode: BotWebhookAuthMode, hostName: String) -> String {
    switch mode {
    case .none:
      String(
        localized:
          "No-auth mode does not require a secret for incoming calls; the secret is only used to sign callback responses."
      )
    case .signature, .token:
      String(
        localized:
          "Secrets are stored only in \(hostName)’s key store and shown once on creation or rotation.")
    }
  }

  private func save(bot: BotView, webhook: BotWebhook, grantedProjects: [BotChannelProject]) {
    guard authHeaderValid else { return }
    saving = true
    let cb = callbackUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let proj: BotChannelProject? =
      selectedProjectPath.isEmpty
      ? nil
      : grantedProjects.first { $0.path == selectedProjectPath }
    let nextAuthHeader: String?? =
      if authMode == .token {
        .some(cleanBotWebhookAuthHeader(authHeader))
      } else if webhook.authHeader != nil {
        .some(nil)
      } else {
        nil
      }
    let input = BotWebhookInput(
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
      maxLevel: maxLevel,
      callbackUrl: .some(cb.isEmpty ? nil : cb),
      authMode: authMode,
      authHeader: nextAuthHeader,
      project: .some(proj)
    )
    Task {
      defer { saving = false }
      do {
        _ = try await host.updateBotWebhook(botId: bot.id, webhookId: webhookId, changes: input)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func rotateSecret(bot: BotView) {
    rotating = true
    Task {
      defer { rotating = false }
      do {
        secretShown = try await host.rotateBotWebhook(botId: bot.id, webhookId: webhookId)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func deleteWebhook(bot: BotView) {
    Task {
      do {
        _ = try await host.removeBotWebhook(botId: bot.id, webhookId: webhookId)
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// 新建 Webhook 表单 Sheet，创建成功后立刻弹出一次性密钥 Sheet。
struct BotNewWebhookSheet: View {
  let host: HostModel
  let bot: BotView
  let onCreated: (BotWebhookSecretResult) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var instruction = ""
  @State private var maxLevel: BotGrantLevel = .read
  @State private var authMode: BotWebhookAuthMode = .signature
  @State private var authHeader = ""
  @State private var callbackUrl = ""
  @State private var selectedProjectPath = ""
  @State private var creating = false
  @State private var failure: String?

  private var authHeaderValid: Bool {
    authMode != .token || isValidBotWebhookAuthHeaderInput(authHeader)
  }

  private var grantedProjects: [BotChannelProject] {
    bot.effectiveGrants.compactMap { grant in
      if case .project(let hostId, _, let path, let name, _) = grant {
        return BotChannelProject(hostId: hostId, path: path, name: name ?? SessionLocationInfo.lastPathComponent(path))
      }
      return nil
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name (e.g. Sentry alerts)", text: $name)
          TextField("Instruction for each incoming payload", text: $instruction, axis: .vertical)
            .lineLimit(3...6)
        }
        Section("Authentication") {
          Picker("Authentication", selection: $authMode) {
            ForEach(BotWebhookAuthMode.allCases, id: \.self) { mode in
              Text(verbatim: BotV2Labels.webhookAuthModeTitle(mode)).tag(mode)
            }
          }
          Text(verbatim: BotV2Labels.webhookAuthModeDescription(authMode))
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)

          if authMode == .token {
            VStack(alignment: .leading, spacing: 4) {
              TextField("Custom header (optional, e.g. X-Codeup-Token)", text: $authHeader)
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              if !authHeaderValid {
                Text("Header name may only contain letters, digits, and hyphens (max 64 characters).")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.danger)
              } else {
                Text("Leave empty to accept built-in token headers, Authorization: Bearer, or ?token= / ?secret=.")
                  .font(Typography.scaled(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 2)
          } else if authMode == .none {
            HStack(alignment: .top, spacing: 8) {
              Image(icon: .alert)
                .font(Typography.icon(15, .medium))
                .foregroundStyle(Palette.warning)
                .padding(.top, 1)
              Text(
                "Anyone with this URL can trigger this Bot without a secret. Keep the maximum permission level as low as possible."
              )
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.warning)
              .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 3)
          }
        }
        Section("Scope & safety") {
          Picker("Max level", selection: $maxLevel) {
            Text("Read-only").tag(BotGrantLevel.read)
            Text("Read & write").tag(BotGrantLevel.write)
            Text("Read, write & commands").tag(BotGrantLevel.commands)
            Text("Full access").tag(BotGrantLevel.full)
          }
          Picker("Run in", selection: $selectedProjectPath) {
            Text("Bot workspace (default)").tag("")
            ForEach(grantedProjects, id: \.path) { proj in
              Text(verbatim: proj.name).tag(proj.path)
            }
          }
          TextField("Callback URL (optional)", text: $callbackUrl)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        }
      }
      .navigationTitle("New webhook")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(creating ? "Creating…" : "Create") {
            create()
          }
          .disabled(
            creating || !host.state.isConnected || !authHeaderValid
              || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          )
        }
      }
      .failureAlert($failure)
    }
    .presentationDetents([.medium, .large])
  }

  private func create() {
    guard authHeaderValid else { return }
    creating = true
    let cb = callbackUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let proj = grantedProjects.first { $0.path == selectedProjectPath }
    let cleanedHeader = authMode == .token ? cleanBotWebhookAuthHeader(authHeader) : nil
    let input = BotWebhookInput(
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
      maxLevel: maxLevel,
      callbackUrl: cb.isEmpty ? nil : .some(cb),
      enabled: true,
      authMode: authMode,
      authHeader: cleanedHeader.map { .some($0) },
      project: proj.map { .some($0) }
    )
    Task {
      defer { creating = false }
      do {
        let result = try await host.createBotWebhook(botId: bot.id, webhook: input)
        dismiss()
        onCreated(result)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// One-time webhook secret / token sheet (never shown again once dismissed).
struct BotWebhookSecretSheet: View {
  let result: BotWebhookSecretResult

  @Environment(\.dismiss) private var dismiss
  @State private var copiedSecret = false
  @State private var copiedUrl = false
  @State private var copiedTokenUrl = false

  private var webhook: BotWebhook? {
    if let wid = result.webhookId {
      return result.bot.webhooks?.first { $0.id == wid }
    }
    return result.bot.webhooks?.last
  }

  private var authMode: BotWebhookAuthMode {
    webhook?.authMode ?? .signature
  }

  private var authHeader: String? {
    webhook?.authHeader
  }

  private var tokenUrl: String {
    let encoded = result.secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? result.secret
    return result.url.contains("?") ? "\(result.url)&token=\(encoded)" : "\(result.url)?token=\(encoded)"
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 10) {
            Image(icon: authMode == .none ? .link : .key)
              .font(Typography.icon(18))
              .foregroundStyle(authMode == .none ? Palette.warning : Palette.att)
            Text(verbatim: noticeText)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(authMode == .none ? Palette.warning : Palette.att)
          }
        }

        Section("Endpoint URL") {
          Text(verbatim: result.url)
            .font(Typography.mono(12.5, relativeTo: .caption))
            .textSelection(.enabled)
          Button {
            UIPasteboard.general.string = result.url
            copiedUrl = true
          } label: {
            Label(copiedUrl ? "Copied URL" : "Copy URL", image: copiedUrl ? .check : .copy)
          }
        }

        if authMode == .token {
          Section("URL with token") {
            Text(verbatim: tokenUrl)
              .font(Typography.mono(12.5, relativeTo: .caption))
              .textSelection(.enabled)
            Button {
              UIPasteboard.general.string = tokenUrl
              copiedTokenUrl = true
            } label: {
              Label(copiedTokenUrl ? "Copied URL" : "Copy URL with token", image: copiedTokenUrl ? .check : .copy)
            }
          }
        }

        Section(secretHeading) {
          Text(verbatim: result.secret)
            .font(Typography.mono(13.5, relativeTo: .footnote, weight: .semibold))
            .foregroundStyle(Palette.primaryInk)
            .textSelection(.enabled)
          Button {
            UIPasteboard.general.string = result.secret
            copiedSecret = true
          } label: {
            Label(copiedSecret ? "Copied secret" : "Copy secret", image: copiedSecret ? .check : .copy)
          }
        }
      }
      .navigationTitle(sheetTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("I've saved it") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private var sheetTitle: String {
    switch authMode {
    case .signature: String(localized: "Webhook secret")
    case .token: String(localized: "Save your webhook token")
    case .none: String(localized: "Webhook URL ready")
    }
  }

  private var secretHeading: String {
    switch authMode {
    case .signature: String(localized: "Signing secret (HMAC-SHA256)")
    case .token: String(localized: "Webhook token")
    case .none: String(localized: "Callback secret")
    }
  }

  private var noticeText: String {
    switch authMode {
    case .signature:
      String(localized: "Save this signing secret now. It will never be shown again.")
    case .token:
      if let authHeader, !authHeader.isEmpty {
        String(
          localized:
            "This token is shown only once. Send it in the \(authHeader) header, Authorization: Bearer, or ?token=.")
      } else {
        String(
          localized:
            "This token is shown only once. Send it in a supported token header, Authorization: Bearer, or ?token=.")
      }
    case .none:
      String(
        localized:
          "No-auth mode accepts requests to this URL without verification. Save the secret below only if you verify callback responses."
      )
    }
  }
}
