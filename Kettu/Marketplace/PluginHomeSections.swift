import KettuKit
import SwiftUI

// 插件在 Marketplace 中的单一家园核心区块（拆分为独立非泛型子 View，避免 Release 编译时 TypeDecoder 栈溢出）：
// 开发版重载、挂起更新与跳过同名提示、设置与密钥抽屉、通知渠道、Bot 渠道及直达 Bots 入口、
// 插件能力落点与工具按 Agent 分配、子项清单（Skills / MCP / Commands / Roles 等）与权限说明。

/// 插件单一家园主体区块集合，由 `KettuPluginPage` 与已安装的 `CommunityItemPage` 共同复用。
struct PluginHomeSections: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  @Binding var sheet: MarketSheet?

  var body: some View {
    PluginReloadSection(model: model, plugin: plugin)
    PluginHeldBanner(plugin: plugin, sheet: $sheet)
    PluginSkippedBanner(skipped: plugin.skipped ?? [])
    PluginSettingsSection(model: model, plugin: plugin)
    PluginChannelsSection(model: model, plugin: plugin)
    PluginBotChannelsSection(model: model, plugin: plugin)
    PluginWhereSection(model: model, plugin: plugin)
    PluginInstalledItemsSection(model: model, plugin: plugin)
    PluginRunsSection(contents: plugin.contents)
    PluginWarningsNote(warnings: plugin.contents.warnings)
  }
}

// MARK: 开发版重载

/// 开发版插件的重载入口。
struct PluginReloadSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    if plugin.development {
      let busy = model.busy.contains(MarketplaceModel.pluginBusy(plugin.id))
      Section {
        Button {
          Task { await model.reloadPlugin(plugin) }
        } label: {
          HStack {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                Text("Reload from folder").foregroundStyle(Palette.ink)
                if case .local(let path) = plugin.source {
                  Text(verbatim: InstalledList.homeShort(path))
                    .font(Typography.mono(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
              }
            } icon: {
              Image(icon: .refresh)
            }
            Spacer(minLength: 8)
            if busy { DotMatrix(phase: .chase, size: 14, tint: Palette.ink3) }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
      }
    }
  }
}

/// 同名 Skill 跳过提示条（避免覆盖用户已有同名 Skill）。
private struct PluginSkippedBanner: View {
  let skipped: [PluginSkippedSkill]

  var body: some View {
    if !skipped.isEmpty {
      Section {
        Banner(tone: .neutral, icon: .info) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Some skills were skipped").fontWeight(.medium)
            Text(
              "Already installed on this computer: \(skipped.map(\.name).joined(separator: ", "))."
            )
          }
        }
        .formBareRow()
      }
    }
  }
}

/// 清单解析告警提示。
private struct PluginWarningsNote: View {
  let warnings: [String]

  var body: some View {
    if !warnings.isEmpty {
      Section {
        MarketNote(text: Text("Left out: \(warnings.prefix(3).joined(separator: "; "))"))
      }
    }
  }
}

// MARK: 设置与密钥

/// 插件声明的配置项表单（含必填缺失横幅、布尔/下拉/密钥/文本与 URL 编辑）。
struct PluginSettingsSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  @State private var secret: PluginSetting?
  @State private var failure: String?

  var body: some View {
    let settings = plugin.contents.settings
    Group {
      if !settings.isEmpty {
        let missing = plugin.missingRequiredSettings
        Section {
          if !missing.isEmpty && plugin.enabled {
            let locale = WorkflowLocale.code
            Banner(tone: .warn, icon: .alert) {
              VStack(alignment: .leading, spacing: 2) {
                Text("Needs setup").fontWeight(.medium)
                Text(
                  "Fill in \(missing.map { $0.shownTitle(locale: locale) }.formatted(.list(type: .and))) so this plugin can finish starting."
                )
              }
            }
            .formBareRow()
          }
          ForEach(settings) { setting in
            PluginSettingRow(
              model: model, plugin: plugin, setting: setting,
              onOpenSecret: { secret = setting },
              onFailure: { failure = $0 }
            )
            // On the row: on the section, a drawer would turn all of it into one row.
            .drawer(isPresented: Binding(get: { secret?.id == setting.id }, set: { if !$0 { secret = nil } })) {
              PluginSecretSheet(model: model, pluginId: plugin.id, setting: setting)
            }
          }
        } header: {
          Text("Settings")
        } footer: {
          FormFootnoteMark {
            Text("Kept on \(model.host.displayName). Only you can change them.")
          }
        }
      }
    }
    .failureAlert($failure)
  }
}

/// 单个插件配置项行（拆分独立非泛型 View，降低外层 Section 类型复杂度）。
private struct PluginSettingRow: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  let setting: PluginSetting
  let onOpenSecret: () -> Void
  let onFailure: (String) -> Void

  var body: some View {
    switch setting.type {
    case "boolean":
      Toggle(isOn: Binding(get: { boolValue }, set: { save(.bool($0)) })) {
        PluginSettingTitle(setting: setting)
      }
    case "select":
      let locale = WorkflowLocale.code
      LabeledContent {
        PopButton {
          (setting.options ?? []).map { option in
            .row(option.shownTitle(locale: locale), on: option.value == textValue) { save(.text(option.value)) }
          }
        } label: {
          MenuValue(
            text: Text(
              verbatim: setting.options?.first { $0.value == textValue }?.shownTitle(locale: locale) ?? textValue))
        }
      } label: {
        PluginSettingTitle(setting: setting)
      }
    case "secret":
      Button(action: onOpenSecret) {
        LabeledContent {
          HStack(spacing: 6) {
            if plugin.secretIsSet(setting.key) {
              Text("Set").foregroundStyle(Palette.success)
            } else if setting.required == true {
              Text("Required").foregroundStyle(Palette.warning)
            } else {
              Text("Not set").foregroundStyle(Palette.ink3)
            }
            Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
          }
        } label: {
          PluginSettingTitle(setting: setting)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    default:
      PluginTextSettingRow(model: model, plugin: plugin, setting: setting, onFailure: onFailure)
    }
  }

  private var boolValue: Bool {
    if case .bool(let value)? = plugin.setting(setting.key) { return value }
    if case .bool(let value)? = setting.defaultValue { return value }
    return false
  }

  private var textValue: String {
    if case .text(let value)? = plugin.setting(setting.key) { return value }
    if case .text(let value)? = setting.defaultValue { return value }
    return ""
  }

  private func save(_ value: PluginSettingValue) {
    Task {
      do {
        try await model.setPluginSetting(plugin, key: setting.key, value: value)
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }
}

/// 配置项标题与副标题说明。
private struct PluginSettingTitle: View {
  let setting: PluginSetting

  var body: some View {
    let locale = WorkflowLocale.code
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 5) {
        Text(verbatim: setting.shownTitle(locale: locale))
        if setting.required == true {
          Text(verbatim: "*").foregroundStyle(Palette.warning)
        }
      }
      if let note = setting.shownDescription(locale: locale), !note.isEmpty {
        Text(verbatim: note).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
  }
}

/// 文本或 URL 配置项行：失焦或提交时自动保存回宿主。
private struct PluginTextSettingRow: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  let setting: PluginSetting
  let onFailure: (String) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    let title = setting.shownTitle(locale: WorkflowLocale.code)
    LabeledContent {
      TextField(title, text: $draft)
        .multilineTextAlignment(.trailing)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(setting.type == "url" ? .URL : .default)
        .focused($focused)
        .onSubmit(save)
        .frame(maxWidth: 190)
    } label: {
      PluginSettingTitle(setting: setting)
    }
    .onAppear { draft = current }
    .onChange(of: current) { if !focused { draft = current } }
    .onChange(of: focused) { _, now in if !now { save() } }
  }

  private var current: String {
    if case .text(let value)? = plugin.setting(setting.key) { return value }
    if case .text(let value)? = setting.defaultValue { return value }
    return ""
  }

  private func save() {
    guard draft != current else { return }
    let value = draft
    Task {
      do {
        try await model.setPluginSetting(plugin, key: setting.key, value: .text(value))
      } catch {
        onFailure(error.localizedDescription)
        draft = current
      }
    }
  }
}

/// 密钥设置抽屉：仅经加密通道发送给宿主钥匙串保存。
struct PluginSecretSheet: View {
  let model: MarketplaceModel
  let pluginId: String
  let setting: PluginSetting
  @Environment(\.putAway) private var putAway
  @State private var value = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  private var host: HostModel { model.host }
  private var plugin: InstalledKettuPlugin? { model.kettuPlugins.plugin(pluginId) }
  private var isSet: Bool { plugin?.secretIsSet(setting.key) ?? false }
  private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    let title = setting.shownTitle(locale: WorkflowLocale.code)
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: title,
        note: String(
          localized:
            "Goes to \(host.displayName)’s keychain over the encrypted channel. This \(UIDevice.current.model) keeps nothing, and it is never shown again."
        ))
      HStack(spacing: 8) {
        Group {
          if shown {
            TextField(title, text: $value)
          } else {
            SecureField(title, text: $value)
          }
        }
        .font(Typography.scaled(16, relativeTo: .body))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .privacySensitive()
        Button {
          shown.toggle()
        } label: {
          Image(icon: shown ? .eye : .eyeOff).font(Typography.icon(17)).foregroundStyle(Palette.faint)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shown ? "Hide the value" : "Show the value")
      }
      .padding(.leading, 14)
      .frame(minHeight: 50)
      .hairlineCard(radius: 14)
      if let failure {
        Text(verbatim: failure).font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger)
          .padding(.top, 10)
      }
      HStack(spacing: 10) {
        if isSet {
          Button("Clear it") { save(nil) }.buttonStyle(.secondary(.large, fill: true))
        }
        Button(isSet ? "Change" : "Save") { save(trimmed) }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(trimmed.isEmpty)
      }
      .disabled(saving)
      .padding(.top, 16)
    }
    .onDisappear { value = "" }
    .marketDrawer()
  }

  private func save(_ next: String?) {
    guard let plugin else { return }
    saving = true
    failure = nil
    Task {
      defer { saving = false }
      do {
        try await model.setPluginSecret(plugin, key: setting.key, value: next)
        value = ""
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

// MARK: 通知渠道

/// 插件声明的通知渠道配置：按 5 类提醒事件自由开关。
struct PluginChannelsSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    let channels = plugin.contents.channels
    if !channels.isEmpty {
      let locale = WorkflowLocale.code
      ForEach(channels) { channel in
        PluginChannelGroup(model: model, plugin: plugin, channel: channel, locale: locale)
      }
    }
  }
}

private struct PluginChannelGroup: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  let channel: PluginChannelDecl
  let locale: String

  private var selected: Set<String> {
    Set(model.effectiveChannelKinds(for: plugin, channel: channel.id))
  }

  var body: some View {
    Section {
      ForEach(PluginNoticeKind.allCases) { kind in
        Toggle(
          isOn: Binding(
            get: { selected.contains(kind.rawValue) },
            set: { on in toggle(kind.rawValue, on: on) })
        ) {
          Text(kind.title)
        }
      }
    } header: {
      Text(verbatim: channel.shownTitle(locale: locale))
    } footer: {
      FormFootnoteMark {
        if let desc = channel.shownDescription(locale: locale) {
          Text(verbatim: desc)
        } else {
          Text("Choose which Tutti notifications this channel delivers.")
        }
      }
    }
  }

  private func toggle(_ kind: String, on: Bool) {
    let ordered = PluginSwitchQueue<[String]>.togglingChannelKind(
      kind, on: on, in: model.effectiveChannelKinds(for: plugin, channel: channel.id))
    Task { await model.setPluginChannelKinds(plugin, channel: channel.id, kinds: ordered) }
  }
}

extension PluginNoticeKind {
  var title: LocalizedStringKey {
    switch self {
    case .permission: "Permission requests"
    case .turnEnded: "Turn completed"
    case .error: "Session errors"
    case .routines: "Routine runs"
    case .planLimits: "Usage limits"
    }
  }
}

// MARK: Bot 渠道与直达 Bots 入口

/// 插件声明的双向 Bot 渠道清单（如飞书、Telegram、GitHub 等）及直达 Bots 管理的入口。
struct PluginBotChannelsSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  @Environment(AppModel.self) private var app

  var body: some View {
    let channels = plugin.declaredBotChannels
    if !channels.isEmpty {
      let locale = WorkflowLocale.code
      Section {
        ForEach(channels) { channel in
          PluginBotChannelRow(channel: channel, locale: locale)
        }
        Button {
          app.section = .home
          app.popToRoot()
        } label: {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text("Open Bots")
              Text("Connect and manage bots using these channels on \(model.host.displayName)")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
          } icon: {
            Image(icon: .bot)
          }
        }
      } header: {
        Text("Bot channels")
      } footer: {
        FormFootnoteMark {
          Text("Bind these channels to a Bot in Bots to chat with agents from external apps.")
        }
      }
    }
  }
}

private struct PluginBotChannelRow: View {
  let channel: PluginBotChannelDecl
  let locale: String

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: channel.shownTitle(locale: locale)).foregroundStyle(Palette.ink)
          if let short = channel.shortLabel, !short.isEmpty {
            KindTag(Text(verbatim: short))
          }
        }
        if let desc = channel.shownDescription(locale: locale) {
          Text(verbatim: desc)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        if !capabilitySummary.isEmpty {
          Text(verbatim: capabilitySummary)
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.faint)
        }
      }
    } icon: {
      Image(icon: .message).foregroundStyle(Palette.ink2)
    }
  }

  private var capabilitySummary: String {
    guard let cap = channel.capabilities else { return "" }
    var items: [String] = []
    if cap.direct == true { items.append(String(localized: "Direct chat")) }
    if cap.group == true { items.append(String(localized: "Group chat")) }
    if cap.pairing == true { items.append(String(localized: "Pairing")) }
    if cap.sharedApp == true { items.append(String(localized: "Shared app")) }
    return items.joined(separator: " · ")
  }
}

// MARK: 能力落点与工具按 Agent 分配

/// 展示该插件出现在 Kettu 的哪些位置，并允许按 Agent 分配插件自带工具。
struct PluginWhereSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  @Environment(AppModel.self) private var app
  @State private var choosingAgents = false

  /// Remote Desktop shows the computer's screen on this phone, from the computer's page.
  private var showsScreen: Bool {
    plugin.id == RemoteDesktopBinaryConstants.pluginId && !model.host.remoteDesktopUnsupported
  }

  var body: some View {
    let contents = plugin.contents
    let locale = WorkflowLocale.code
    let hasWhere =
      showsScreen || !contents.tools.isEmpty || !contents.views.isEmpty || !contents.mentions.isEmpty
      || !contents.links.isEmpty
      || !contents.actions.isEmpty || contents.memoryBackend != nil
    Group {
      if hasWhere {
        Section {
          if showsScreen {
            Button {
              app.open(.host(model.host.id))
            } label: {
              ChevronRow {
                TwoLineLabel(
                  title: Text("Screen"), note: Text("Computers, on \(model.host.displayName)"), icon: .cursor)
              }
            }
          }
          if !contents.tools.isEmpty {
            Button {
              choosingAgents = true
            } label: {
              LabeledContent {
                HStack(spacing: 6) {
                  marketAgentWords(model.effectiveToolAgents(for: plugin), model: model)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                  Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
                }
              } label: {
                TwoLineLabel(
                  title: Text("Agent tools"),
                  note: Text("^[\(contents.tools.count) tool](inflect: true) via Tutti MCP"),
                  icon: .wrench)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .drawer(isPresented: $choosingAgents) {
              PluginToolAgentsSheet(model: model, plugin: plugin)
            }
          }
          ForEach(contents.views) { view in
            TwoLineLabel(
              title: Text(verbatim: view.shownTitle(locale: locale)),
              note: view.shownDescription(locale: locale).map { Text(verbatim: $0) }
                ?? (view.page == true ? Text("Plugin page") : Text("Session side panel")),
              icon: .panel)
          }
          if !contents.mentions.isEmpty {
            TwoLineLabel(
              title: Text("@ mentions"),
              note: Text(verbatim: contents.mentions.map { $0.shownTitle(locale: locale) }.joined(separator: ", ")),
              icon: .at)
          }
          if !contents.links.isEmpty {
            TwoLineLabel(
              title: Text("Link cards in replies"),
              note: Text("^[\(contents.links.count) pattern](inflect: true)"),
              icon: .link)
          }
          if !contents.actions.isEmpty {
            TwoLineLabel(
              title: Text("Quick actions"),
              note: Text(verbatim: contents.actions.map { $0.shownTitle(locale: locale) }.joined(separator: ", ")),
              icon: .search)
          }
          if let backend = contents.memoryBackend {
            let title = backend.shownTitle(locale: locale)
            let layers = MemoryText.formattedLayers(backend.layers)
            NavigationLink {
              HostMemoryPage(host: model.host)
            } label: {
              LabeledContent {
                Text("Settings › Memory")
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              } label: {
                TwoLineLabel(
                  title: Text("Memory provider"),
                  note: Text("\(title) · \(layers)"),
                  icon: .brain
                )
              }
            }
          }
        } header: {
          Text("Where it shows up")
        }
      }
    }
  }
}

/// 插件工具按 Agent 分配抽屉。
private struct PluginToolAgentsSheet: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  private var current: MarketAgents {
    model.effectiveToolAgents(for: plugin)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "\(model.pluginName(plugin)) · Agent tools"),
        note: String(localized: "Choose which agents receive this plugin's tools in new sessions."))
      MarketSheetCard {
        ForEach(model.agents, id: \.id) { agent in
          AgentLine(agent: agent, note: MarketAgentNote.of(agent, model: model)) {
            Toggle(
              agent.name,
              isOn: Binding(get: { current.includes(agent.id) }, set: { on in set(agent.id, on: on) })
            )
            .toggleStyle(.soft)
            .labelsHidden()
          }
        }
      }
      if let failure = model.toolAgentsError(for: plugin.id) {
        Text(verbatim: failure)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.danger)
          .padding(.top, 10)
      }
    }
    .onAppear { model.toolAgentsDrawerOpened(for: plugin.id) }
    .onDisappear { model.toolAgentsDrawerClosed(for: plugin.id) }
    .marketDrawer()
  }

  private func set(_ agentId: String, on: Bool) {
    let next = current.setting(agentId, on, in: model)
    Task { await model.setPluginToolAgents(plugin, agents: next) }
  }
}

// MARK: 子项列表（Skills / MCP / Commands / Roles / Workflows / Themes / Templates）

/// 已安装插件带来的子项列表：MCP 与 Skill 子项可点击进入对应详情页查看配置与状态。
struct PluginInstalledItemsSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    let rows = PluginItemRow.rows(of: plugin.contents)
    if !rows.isEmpty {
      Section {
        ForEach(rows) { row in
          PluginInstalledItemLink(model: model, plugin: plugin, row: row)
        }
      } header: {
        Text("In this plugin")
      } footer: {
        FormFootnoteMark {
          Text("Everything in this plugin turns on, updates and uninstalls together with it.")
        }
      }
    }
  }
}

private struct PluginInstalledItemLink: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  let row: PluginItemRow

  var body: some View {
    if row.kind == .server, let serverId = keptServerId {
      NavigationLink {
        McpServerPage(model: model, serverId: serverId)
      } label: {
        line
      }
    } else if row.kind == .skill, let skill = keptSkill {
      NavigationLink {
        MarketItemPage(model: model, item: .keptSkill(skill))
      } label: {
        line
      }
    } else {
      line
    }
  }

  private var keptServerId: String? {
    let prefix = "plugin:\(plugin.id):\(row.title)"
    if let exact = model.keptServer(prefix) { return exact.id }
    return plugin.kept.servers.first { $0.hasSuffix(":\(row.title)") && model.keptServer($0) != nil }
  }

  private var keptSkill: MarketSkill? {
    let prefix = "plugin:\(plugin.id):\(row.title)"
    if let exact = model.keptSkill(prefix) { return exact }
    if let id = plugin.kept.skills.first(where: { $0.hasSuffix(":\(row.title)") }) {
      return model.keptSkill(id)
    }
    return nil
  }

  private var line: some View {
    PluginLine(icon: row.kind.icon, title: title, note: note, kind: row.kind.itemName)
  }

  @MainActor private var title: Text {
    row.kind == .command
      ? Text(verbatim: row.title).font(Typography.mono(15, relativeTo: .body)).foregroundStyle(Palette.primaryInk)
      : Text(verbatim: row.title)
  }

  @MainActor private var note: Text? {
    switch row.runs {
    case .url(let host)?: Text("Connects to \(host)")
    case .command(let cmd)?: Text("Runs \(cmd)")
    case nil: row.line.map { Text(verbatim: $0) }
    }
  }
}
