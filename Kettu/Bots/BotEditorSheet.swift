import KettuKit
import SwiftUI

/// 新建 / 编辑 Bot 完整表单 Sheet（对齐高保真设计稿帧 14）：
/// - 新建模式顶部横滑模板选择（Dev Manager / PR Reviewer / CI On-Call / Blank）；
/// - 8 枚真实折纸动物头像网格选择器；
/// - Identity 分组卡：Name / Handle (@handle) / One-line role；
/// - Runtime & scope 分组卡：Home computer / Harness & model / Managed projects / 3 段 Permission ceiling；
/// - 底部全宽主按钮调用 `createBot` / `updateBot` 真实落盘。
struct BotEditorSheet: View {
  let initialHost: HostModel
  /// 传入既有 Bot 时进入编辑模式，为 nil 时进入新建模式。
  var editingBot: BotView? = nil
  /// 新建模式下可预填官方模板。
  var initialTemplate: BotStarterTemplate? = nil
  /// 创建或保存成功后的回调（回传所属主机与最新 BotView）。
  var onSaved: ((HostModel, BotView) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var selectedHostId: String
  @State private var selectedTemplateId: String?
  @State private var preset: BotAvatarPreset
  @State private var palette: BotAvatarPalette
  @State private var name: String
  @State private var handle: String
  @State private var handleEditedManually: Bool
  @State private var descriptionText: String
  @State private var agentId: String
  @State private var model: String?
  @State private var targets: [BotTargetRef]
  @State private var permissionLevel: PermissionScope.Level
  @State private var webAllowed: Bool
  @State private var limits: BotLimits
  @State private var roleMarkdown: String
  @State private var projectsSheetOpen = false
  @State private var saving = false
  @State private var errorMessage: String?

  private var isEditing: Bool { editingBot != nil }

  init(
    host: HostModel,
    editingBot: BotView? = nil,
    template: BotStarterTemplate? = nil,
    onSaved: ((HostModel, BotView) -> Void)? = nil
  ) {
    self.initialHost = host
    self.editingBot = editingBot
    self.initialTemplate = template
    self.onSaved = onSaved

    _selectedHostId = State(initialValue: host.id)

    if let bot = editingBot {
      _selectedTemplateId = State(initialValue: nil)
      if case .preset(let p, let pal) = bot.avatar {
        _preset = State(initialValue: p)
        _palette = State(initialValue: pal)
      } else {
        _preset = State(initialValue: .architect)
        _palette = State(initialValue: .fox)
      }
      _name = State(initialValue: bot.name)
      _handle = State(initialValue: bot.handle)
      _handleEditedManually = State(initialValue: true)
      _descriptionText = State(initialValue: bot.description)
      _agentId = State(initialValue: bot.agentId)
      _model = State(initialValue: bot.model)
      _targets = State(initialValue: bot.targets)
      _permissionLevel = State(initialValue: bot.scope.level)
      _webAllowed = State(initialValue: bot.scope.web)
      _limits = State(initialValue: bot.limits)
      _roleMarkdown = State(initialValue: bot.roleMarkdown)
    } else if let tpl = template {
      _selectedTemplateId = State(initialValue: tpl.id)
      if case .preset(let p, let pal) = tpl.avatar {
        _preset = State(initialValue: p)
        _palette = State(initialValue: pal)
      } else {
        _preset = State(initialValue: .architect)
        _palette = State(initialValue: .fox)
      }
      _name = State(initialValue: tpl.name)
      _handle = State(initialValue: tpl.handle)
      _handleEditedManually = State(initialValue: false)
      _descriptionText = State(initialValue: tpl.description)
      _agentId = State(initialValue: Self.defaultAgentId(for: host))
      _model = State(initialValue: nil)
      _targets = State(initialValue: [])
      _permissionLevel = State(initialValue: tpl.scope.level)
      _webAllowed = State(initialValue: tpl.scope.web)
      _limits = State(initialValue: tpl.limits)
      _roleMarkdown = State(initialValue: tpl.roleMarkdown)
    } else {
      _selectedTemplateId = State(initialValue: "blank")
      _preset = State(initialValue: .architect)
      _palette = State(initialValue: .fox)
      _name = State(initialValue: "")
      _handle = State(initialValue: "")
      _handleEditedManually = State(initialValue: false)
      _descriptionText = State(initialValue: "")
      _agentId = State(initialValue: Self.defaultAgentId(for: host))
      _model = State(initialValue: nil)
      _targets = State(initialValue: [])
      _permissionLevel = State(initialValue: .commands)
      _webAllowed = State(initialValue: true)
      _limits = State(initialValue: .standard)
      _roleMarkdown = State(initialValue: "")
    }
  }

  private static func defaultAgentId(for host: HostModel) -> String {
    let available = host.agents.menuAgents
    if let first = available.first { return first.id }
    return host.agents.first?.id ?? "claude-code"
  }

  private var targetHost: HostModel {
    if isEditing { return initialHost }
    return app.host(selectedHostId) ?? initialHost
  }

  private var availableHosts: [HostModel] {
    let connected = app.hosts.filter { $0.state.isConnected }
    return connected.isEmpty ? app.hosts : connected
  }

  private var availableAgents: [AgentStatus] {
    let ordered = targetHost.agents.menuAgents
    return ordered.isEmpty ? targetHost.agents : ordered
  }

  private var currentModelChoices: [ConfigOption.Choice] {
    guard let options = targetHost.agentOptions.first(where: { $0.agentId == agentId }),
      let modelOption = options.config.first(where: { $0.category == .model })
    else { return [] }
    return modelOption.choices ?? []
  }

  private var harnessModelLabel: String {
    let agentLabel = targetHost.agentName(agentId)
    if let model, !model.isEmpty {
      if let choice = currentModelChoices.first(where: { $0.value == model }) {
        return choice.name
      }
      return model
    }
    return agentLabel
  }

  private var projectsSummaryLabel: String {
    if targets.isEmpty {
      return String(localized: "Any project")
    }
    return String(localized: "\(targets.count) selected")
  }

  private var canSubmit: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !saving
      && targetHost.state.isConnected
  }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(
        title: Text(isEditing ? "Edit Bot" : "New Bot"),
        note: Text(
          isEditing
            ? "Update identity, runtime, and managed scope"
            : "Create an always-on coordinator on your computer"
        )
      )

      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if !isEditing {
            sectionLabel("Template", top: 4)
            templateStrip
          }

          sectionLabel("Avatar", top: isEditing ? 4 : 14)
          avatarGridCard
            .padding(.horizontal, 16)

          sectionLabel("Identity", top: 14)
          identityCard
            .padding(.horizontal, 16)

          sectionLabel("Runtime & scope", top: 14)
          runtimeCard
            .padding(.horizontal, 16)

          if let errorMessage {
            Text(verbatim: errorMessage)
              .font(Typography.facts)
              .foregroundStyle(Palette.danger)
              .padding(.horizontal, 20)
              .padding(.top, 12)
          }
        }
        .padding(.bottom, 24)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)

      SheetFooter(line: true) {
        Button(action: submit) {
          if saving {
            ProgressView().controlSize(.small)
          } else {
            Text(isEditing ? "Save changes" : "Create Bot")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(!canSubmit)
      }
    }
    .kettuSheet(desk: true)
    .presentationDetents([.large])
    .sheet(isPresented: $projectsSheetOpen) {
      BotProjectsSheet(host: targetHost, selected: targets) { updated in
        targets = updated
      }
    }
  }

  private func sectionLabel(_ title: LocalizedStringKey, top: CGFloat = 14) -> some View {
    Text(title)
      .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, top)
      .padding(.bottom, 6)
  }

  private var templateStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(BotStarterTemplate.presets) { tpl in
          let selected = selectedTemplateId == tpl.id
          Button {
            applyTemplate(tpl)
          } label: {
            HStack(spacing: 7) {
              BotAvatarView(avatar: tpl.avatar, size: 22, fallbackName: tpl.name)
              Text(verbatim: tpl.name)
                .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(selected ? Palette.primaryInk : Palette.ink)
            }
            .padding(.leading, 6)
            .padding(.trailing, 11)
            .frame(height: 34)
            .background(
              selected ? Palette.controlTint : Palette.card,
              in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Palette.control : Palette.line, lineWidth: selected ? 1.5 : 0.5)
            )
          }
          .buttonStyle(.plain)
        }

        let blankSelected = selectedTemplateId == "blank"
        Button {
          applyBlank()
        } label: {
          Text("Blank")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(blankSelected ? Palette.primaryInk : Palette.ink)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(
              blankSelected ? Palette.controlTint : Palette.card,
              in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(blankSelected ? Palette.control : Palette.line, lineWidth: blankSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 2)
    }
  }

  private var avatarGridCard: some View {
    let presets = BotAvatarPreset.allPresets
    let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    return LazyVGrid(columns: columns, spacing: 8) {
      ForEach(presets, id: \.rawValue) { item in
        let isSelected = preset == item
        let itemPalette = Self.defaultPalette(for: item)
        Button {
          preset = item
          palette = itemPalette
        } label: {
          ZStack {
            itemPalette.gradient
            Image(item.assetName)
              .resizable()
              .interpolation(.high)
              .scaledToFill()
          }
          .aspectRatio(1, contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .strokeBorder(isSelected ? Palette.control : Palette.line, lineWidth: isSelected ? 2.2 : 0.5)
          )
          .padding(2)
          .background(
            isSelected ? Palette.controlTint : Color.clear,
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
          )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: item.animalName))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
    .padding(11)
    .hairlineCard(radius: 18)
  }

  private var identityCard: some View {
    VStack(spacing: 0) {
      fieldRow(label: "Name", first: true) {
        TextField("e.g. Release Coordinator", text: $name)
          .font(Typography.scaled(15, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .onChange(of: name) { _, newValue in
            if !isEditing && !handleEditedManually {
              handle = BotDisplay.slugifyHandle(newValue)
            }
          }
      }

      fieldRow(label: "Handle (for @mentions)", first: false) {
        HStack(spacing: 2) {
          Text(verbatim: "@")
            .font(Typography.mono(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
          TextField("dev", text: $handle)
            .font(Typography.mono(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: handle) { _, newValue in
              let sanitized = BotDisplay.sanitizeHandleInput(newValue)
              if sanitized != newValue { handle = sanitized }
              handleEditedManually = true
            }
        }
      }

      fieldRow(label: "One-line role", first: false) {
        TextField("What this Bot coordinates or monitors", text: $descriptionText)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
      }
    }
    .hairlineCard(radius: 18)
  }

  private var runtimeCard: some View {
    VStack(spacing: 0) {
      // Home computer
      kvRow(first: true) {
        Text("Home computer")
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if !isEditing && availableHosts.count > 1 {
          Menu {
            ForEach(availableHosts) { candidate in
              Button {
                selectedHostId = candidate.id
                agentId = Self.defaultAgentId(for: candidate)
                model = nil
                targets = []
              } label: {
                HStack {
                  Text(verbatim: candidate.displayName)
                  if candidate.id == targetHost.id { Image(icon: .check) }
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: targetHost.displayName).foregroundStyle(Palette.ink)
              Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
            }
          }
        } else {
          Text(verbatim: targetHost.displayName)
            .foregroundStyle(Palette.ink2)
        }
      }

      // Harness & model
      kvRow(first: false) {
        Text("Harness & model")
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Menu {
          ForEach(availableAgents) { agent in
            let options = targetHost.agentOptions.first { $0.agentId == agent.id }
            let choices = options?.config.first { $0.category == .model }?.choices ?? []
            if choices.isEmpty {
              Button {
                agentId = agent.id
                model = nil
              } label: {
                HStack {
                  Text(verbatim: agent.name)
                  if agentId == agent.id && model == nil { Image(icon: .check) }
                }
              }
            } else {
              Menu(agent.name) {
                Button {
                  agentId = agent.id
                  model = nil
                } label: {
                  HStack {
                    Text("Default")
                    if agentId == agent.id && model == nil { Image(icon: .check) }
                  }
                }
                ForEach(choices, id: \.value) { choice in
                  Button {
                    agentId = agent.id
                    model = choice.value
                  } label: {
                    HStack {
                      Text(verbatim: choice.name)
                      if agentId == agent.id && model == choice.value { Image(icon: .check) }
                    }
                  }
                }
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Text(verbatim: harnessModelLabel)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
        }
      }

      // Managed projects
      Button {
        projectsSheetOpen = true
      } label: {
        kvRow(first: false) {
          Text("Managed projects")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          HStack(spacing: 4) {
            Text(verbatim: projectsSummaryLabel)
              .foregroundStyle(Palette.primaryInk)
              .fontWeight(.medium)
            Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      // Permission ceiling（3 段原生 Segmented）
      VStack(alignment: .leading, spacing: 7) {
        Text("Permission ceiling")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        Segmented(selection: $permissionLevel, options: PermissionScope.Level.allCases, small: true) { level in
          Text(verbatim: BotDisplay.permissionSegmentLabel(level))
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
      }
    }
    .hairlineCard(radius: 18)
  }

  private func fieldRow<Content: View>(label: LocalizedStringKey, first: Bool, @ViewBuilder content: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 3) {
      Text(label)
        .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
        .foregroundStyle(Palette.ink3)
      content()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) {
      if !first {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
      }
    }
  }

  private func kvRow<Content: View>(first: Bool, @ViewBuilder content: () -> Content) -> some View {
    HStack(spacing: 12) {
      content()
    }
    .font(Typography.scaled(14.5, relativeTo: .callout))
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .frame(minHeight: 46)
    .overlay(alignment: .top) {
      if !first {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
      }
    }
  }

  private func applyTemplate(_ tpl: BotStarterTemplate) {
    selectedTemplateId = tpl.id
    if case .preset(let p, let pal) = tpl.avatar {
      preset = p
      palette = pal
    }
    name = tpl.name
    handle = tpl.handle
    handleEditedManually = false
    descriptionText = tpl.description
    permissionLevel = tpl.scope.level
    webAllowed = tpl.scope.web
    limits = tpl.limits
    roleMarkdown = tpl.roleMarkdown
  }

  private func applyBlank() {
    selectedTemplateId = "blank"
    preset = .architect
    palette = .fox
    name = ""
    handle = ""
    handleEditedManually = false
    descriptionText = ""
    permissionLevel = .commands
    webAllowed = true
    limits = .standard
    roleMarkdown = ""
  }

  private static func defaultPalette(for preset: BotAvatarPreset) -> BotAvatarPalette {
    switch preset {
    case .fox: .fox
    case .owl: .indigo
    case .penguin: .amber
    case .bear: .sage
    case .rabbit: .rose
    case .lion: .cyan
    case .elephant: .slate
    case .whale: .plum
    case .turtle: .sage
    case .snail: .amber
    case .bat: .indigo
    case .lamb: .rose
    case .other: .fox
    }
  }

  private func submit() {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return }
    let resolvedHandle = {
      let clean = BotDisplay.sanitizeHandleInput(handle)
      return clean.isEmpty ? BotDisplay.slugifyHandle(trimmedName) : clean
    }()
    let trimmedDesc = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    let avatar: BotAvatar = .preset(preset: preset, palette: palette)
    let scope = PermissionScope(level: permissionLevel, web: webAllowed)
    let host = targetHost

    saving = true
    errorMessage = nil
    Task {
      do {
        let saved: BotView
        if let existing = editingBot {
          let changes = BotChanges(
            name: trimmedName,
            handle: resolvedHandle,
            description: trimmedDesc,
            avatar: avatar,
            agentId: agentId,
            model: model,
            clearModel: model == nil && existing.model != nil,
            targets: targets,
            scope: scope,
            limits: limits
          )
          saved = try await host.updateBot(existing.id, changes: changes)
        } else {
          let draft = BotDraft(
            name: trimmedName,
            handle: resolvedHandle,
            description: trimmedDesc,
            avatar: avatar,
            agentId: agentId,
            model: model,
            targets: targets,
            scope: scope,
            limits: limits,
            roleMarkdown: roleMarkdown.isEmpty ? nil : roleMarkdown
          )
          saved = try await host.createBot(draft)
        }
        onSaved?(host, saved)
        dismiss()
      } catch {
        errorMessage = host.words(for: error)
      }
      saving = false
    }
  }
}
