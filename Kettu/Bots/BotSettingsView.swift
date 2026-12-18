import KettuKit
import SwiftUI

/// Single-page scrollable Bot settings (Desktop 12-08 hi-fi):
/// - Top identity card (avatar w/ edit badge, name, `@handle · on <Computer>`, chevron -> identity editor);
/// - Horizontal section-jump chips: `Role`, `Model`, `Access`, `Who can call it`, `Notifications`, `Limits`, `Computer`, `Pause or delete`;
/// - Preserves ALL PR #214 capabilities (persistent Default chat level, MCP tool grants, webhook auth modes, etc.).
struct BotSettingsView: View {
  enum Anchor: String, CaseIterable, Identifiable {
    case role
    case model
    case access
    case whoCanCall
    case notifications
    case limits
    case computer
    case pauseOrDelete

    var id: String { rawValue }

    var title: LocalizedStringKey {
      switch self {
      case .role: "Role"
      case .model: "Model"
      case .access: "Access"
      case .whoCanCall: "Who can call it"
      case .notifications: "Notifications"
      case .limits: "Limits"
      case .computer: "Computer"
      case .pauseOrDelete: "Pause or delete"
      }
    }

    init(initialTab: BotSettingsRoute.Tab) {
      switch initialTab {
      case .brain: self = .role
      case .access: self = .access
      case .triggers: self = .whoCanCall
      case .system: self = .computer
      }
    }
  }

  let host: HostModel
  let botId: String
  private let initialAnchor: Anchor

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var activeAnchor: Anchor
  @State private var didInitialScroll = false
  @State private var identitySheetOpen = false
  @State private var avatarPickerOpen = false
  @State private var addResourceOpen = false
  @State private var newWebhookOpen = false
  @State private var deleteSheetOpen = false
  @State private var newWebhookSecret: BotWebhookSecretResult?
  @State private var fullAccessConfirm: (grant: BotGrant, apply: () -> Void)?
  @State private var moveHomeTarget: BotHostTarget?
  @State private var movingHome = false
  @State private var exporting = false
  @State private var exportedURL: URL?
  @State private var spaceSummary: BotSpaceList?
  @State private var routines: [Routine] = []
  @State private var failure: String?

  init(host: HostModel, botId: String, initialTab: BotSettingsRoute.Tab = .brain) {
    self.host = host
    self.botId = botId
    let anchor = Anchor(initialTab: initialTab)
    self.initialAnchor = anchor
    _activeAnchor = State(initialValue: anchor)
  }

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    Group {
      if let bot {
        ScrollViewReader { proxy in
          VStack(spacing: 0) {
            sectionJumpBar(proxy: proxy)

            Form {
              // Top Identity Card
              identityCardSection(bot)

              // 1. Role
              BotRoleSettingsSection(host: host, bot: bot, onSave: saveChanges)
                .id(Anchor.role)

              // 2. Model (Agent, Model, Reasoning effort, Default chat level)
              BotModelSettingsSection(host: host, bot: bot, online: online, onSave: saveChanges)
                .id(Anchor.model)

              // 3. Access (Projects/Folders/Computers, SSH, MCP tool grants, Bot files)
              BotAccessSettingsContent(
                host: host,
                bot: bot,
                online: online,
                spaceSummary: spaceSummary,
                onAddResource: { addResourceOpen = true },
                onOpenWorkspace: {
                  app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .space)))
                },
                onRequestFullAccess: { grant, apply in
                  fullAccessConfirm = (grant: grant, apply: apply)
                },
                onSave: saveChanges
              )
              .id(Anchor.access)

              // 4. Who can call it (You, Channels, Webhooks, Routines, Privacy & Collaboration)
              BotTriggersSettingsContent(
                host: host,
                bot: bot,
                online: online,
                routines: routines,
                onNewWebhook: { newWebhookOpen = true },
                onSave: saveChanges
              )
              .id(Anchor.whoCanCall)

              // 5. Notifications
              BotNotificationsSettingsSection(
                notify: bot.notify ?? .standard,
                online: online,
                onSave: saveChanges
              )
              .id(Anchor.notifications)

              // 6. Limits
              BotLimitsSettingsSection(
                limits: bot.limits,
                online: online,
                onSave: saveChanges
              )
              .id(Anchor.limits)

              // 7. Computer
              BotComputerSettingsSection(
                host: host,
                bot: bot,
                online: online,
                movingHome: movingHome,
                onPickMoveHome: { moveHomeTarget = $0 }
              )
              .id(Anchor.computer)

              // 8. Pause or delete
              BotLifecycleSettingsSection(
                host: host,
                bot: bot,
                online: online,
                exporting: exporting,
                exportedURL: exportedURL,
                onExport: { exportBot(bot) },
                onRequestDelete: { deleteSheetOpen = true }
              )
              .id(Anchor.pauseOrDelete)
            }
            .deskForm()
          }
          .background(Palette.desk.ignoresSafeArea())
          .onAppear {
            guard !didInitialScroll else { return }
            didInitialScroll = true
            if initialAnchor != .role {
              DispatchQueue.main.async {
                withAnimation(.snappy(duration: 0.25)) {
                  proxy.scrollTo(initialAnchor, anchor: .top)
                }
              }
            }
          }
        }
        .kettuNavigationTitle(Text("Bot settings"), subtitle: bot.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(host.id)/\(botId)/\(online)") {
          guard online else { return }
          async let targetsTask: Void = host.refreshBotTargets()
          async let sshTask: Void = host.refreshSshServers()
          async let spaceTask = try? host.botSpaceList(botId)
          async let routinesTask = try? host.client.routines()
          _ = await (targetsTask, sshTask)
          if let list = await spaceTask {
            spaceSummary = list
          }
          if let list = await routinesTask {
            routines = list.routines.filter { $0.botId == botId }
          }
        }
        .sheet(isPresented: $identitySheetOpen) {
          BotIdentityEditorSheet(host: host, bot: bot, onSave: saveChanges)
        }
        .sheet(isPresented: $avatarPickerOpen) {
          BotAvatarPickerSheet(
            initialAvatar: bot.avatar,
            botName: bot.name,
            host: host,
            botId: bot.id
          ) { picked in
            saveChanges(BotChanges(avatar: picked))
          }
        }
        .sheet(isPresented: $addResourceOpen) {
          BotAddResourceSheet(host: host, existing: bot.effectiveGrants) { added in
            let merged = BotGrant.merging(bot.effectiveGrants, with: added)
            saveChanges(BotChanges(grants: merged))
          }
        }
        .sheet(isPresented: $newWebhookOpen) {
          BotNewWebhookSheet(host: host, bot: bot) { secret in
            newWebhookSecret = secret
          }
        }
        .sheet(item: $newWebhookSecret) { result in
          BotWebhookSecretSheet(result: result)
        }
        .sheet(isPresented: $deleteSheetOpen) {
          BotDeleteSheet(host: host, bot: bot) {
            dismiss()
          }
        }
        .alert(
          "Grant Full access?",
          isPresented: Binding(get: { fullAccessConfirm != nil }, set: { if !$0 { fullAccessConfirm = nil } })
        ) {
          Button("Allow Full access", role: .destructive) {
            let fn = fullAccessConfirm?.apply
            fullAccessConfirm = nil
            fn?()
          }
          Button("Cancel", role: .cancel) { fullAccessConfirm = nil }
        } message: {
          Text(
            "Full access lets \(bot.name) edit files and run commands on \(fullAccessConfirm?.grant.displayName ?? "this resource") without routine confirmation prompts."
          )
        }
        .alert(
          "Move \(bot.name) to \(moveHomeTarget?.name ?? "")?",
          isPresented: Binding(get: { moveHomeTarget != nil }, set: { if !$0 { moveHomeTarget = nil } })
        ) {
          Button("Move computer") {
            if let target = moveHomeTarget, let targetId = target.hostId {
              performMoveHome(to: targetId)
            }
            moveHomeTarget = nil
          }
          Button("Cancel", role: .cancel) { moveHomeTarget = nil }
        } message: {
          Text(
            "All chats, memory, files, and configuration will move to \(moveHomeTarget?.name ?? "the other computer"). Make sure no active tasks are running."
          )
        }
        .failureAlert($failure)
      } else {
        ContentUnavailableView("Bot not found", image: .bot)
      }
    }
  }

  // MARK: - Section Jump Bar & Identity Card

  private func sectionJumpBar(proxy: ScrollViewProxy) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(Anchor.allCases) { anchor in
          let active = activeAnchor == anchor
          Button {
            activeAnchor = anchor
            withAnimation(.snappy(duration: 0.25)) {
              proxy.scrollTo(anchor, anchor: .top)
            }
          } label: {
            Text(anchor.title)
              .font(Typography.scaled(12.5, active ? .semibold : .medium, relativeTo: .caption))
              .foregroundStyle(active ? Palette.primaryInk : Palette.ink2)
              .padding(.horizontal, 11)
              .padding(.vertical, 6)
              .background(active ? Palette.primaryBg : Palette.card, in: Capsule())
              .overlay {
                Capsule().strokeBorder(active ? Palette.control.opacity(0.35) : Palette.line, lineWidth: 0.5)
              }
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 9)
    }
    .background(Palette.desk)
    .overlay(alignment: .bottom) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
    }
  }

  private func identityCardSection(_ bot: BotView) -> some View {
    Section {
      HStack(spacing: 13) {
        Button {
          avatarPickerOpen = true
        } label: {
          BotAvatarView(
            avatar: bot.avatar,
            size: 52,
            status: bot.status,
            isPrivate: bot.isPrivate,
            offline: !online,
            host: host,
            botId: bot.id,
            fallbackName: bot.name,
            ground: Palette.card
          )
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .edit)
              .font(Typography.icon(9.5, .bold))
              .foregroundStyle(.white)
              .padding(3.5)
              .background(Palette.ink, in: Circle())
              .offset(x: 3, y: 3)
          }
        }
        .buttonStyle(.plain)
        .disabled(!online)

        Button {
          identitySheetOpen = true
        } label: {
          HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2.5) {
              Text(verbatim: bot.name)
                .font(Typography.scaled(16.5, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Text(
                verbatim: bot.handle.isEmpty
                  ? String(localized: "on \(host.displayName)")
                  : String(localized: "@\(bot.handle) · on \(host.displayName)")
              )
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              if !bot.description.isEmpty {
                Text(verbatim: bot.description)
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(1)
              }
            }
            Spacer(minLength: 6)
            Image(icon: .chevronRight)
              .font(Typography.icon(12))
              .foregroundStyle(.tertiary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!online)
      }
      .padding(.vertical, 3)
    }
  }

  // MARK: - Actions

  private func saveChanges(_ changes: BotChanges) {
    Task {
      do {
        _ = try await host.updateBot(botId, changes: changes)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func exportBot(_ bot: BotView) {
    exporting = true
    Task {
      defer { exporting = false }
      do {
        let res = try await host.exportBot(bot.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(res.fileName)
        try res.data.write(to: url, options: .atomic)
        exportedURL = url
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func performMoveHome(to hostId: String) {
    movingHome = true
    Task {
      defer { movingHome = false }
      do {
        try await host.moveBotHome(botId, toHostId: hostId)
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - Identity Editor Sheet

private struct BotIdentityEditorSheet: View {
  let host: HostModel
  let bot: BotView
  let onSave: (BotChanges) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var nameDraft: String
  @State private var handleDraft: String
  @State private var descDraft: String

  init(host: HostModel, bot: BotView, onSave: @escaping (BotChanges) -> Void) {
    self.host = host
    self.bot = bot
    self.onSave = onSave
    _nameDraft = State(initialValue: bot.name)
    _handleDraft = State(initialValue: bot.handle)
    _descDraft = State(initialValue: bot.description)
  }

  private var canSave: Bool {
    !nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (nameDraft != bot.name || handleDraft != bot.handle || descDraft != bot.description)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Name & handle") {
          TextField("Bot name", text: $nameDraft)
          HStack(spacing: 2) {
            Text(verbatim: "@").foregroundStyle(Palette.ink3)
            TextField("handle", text: $handleDraft)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(Typography.mono(14, relativeTo: .callout))
          }
        }

        Section("One-line summary") {
          TextField("What does this Bot help you with?", text: $descDraft, axis: .vertical)
            .lineLimit(2...4)
        }
      }
      .deskForm()
      .navigationTitle("Edit identity")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            onSave(
              BotChanges(
                name: nameDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                handle: handleDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                description: descDraft.trimmingCharacters(in: .whitespacesAndNewlines)
              ))
            dismiss()
          }
          .disabled(!canSave)
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

// MARK: - 1. Role Section & Full-Screen ROLE.md Editor

private struct BotRoleSettingsSection: View {
  let host: HostModel
  let bot: BotView
  let onSave: (BotChanges) -> Void

  var body: some View {
    let trimmedRole = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = trimmedRole.isEmpty ? 0 : trimmedRole.components(separatedBy: .newlines).count
    let hasDelivery = trimmedRole.range(of: #"(?im)^#{1,3}\s+.*(交付|deliver)"#, options: .regularExpression) != nil
    let headline = BotDisplay.roleFirstSentence(for: bot)

    Section {
      NavigationLink {
        BotRoleEditorPage(host: host, bot: bot, onSave: onSave)
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(verbatim: headline.isEmpty ? String(localized: "No role written yet") : headline)
              .font(Typography.scaled(15, .medium, relativeTo: .body))
              .foregroundStyle(headline.isEmpty ? Palette.ink3 : Palette.ink)
              .lineLimit(1)
            if hasDelivery {
              Text("Delivery rules")
                .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
                .foregroundStyle(Palette.primaryInk)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Palette.primaryBg, in: Capsule())
                .fixedSize()
            }
          }
          Text(
            lines > 0
              ? String(localized: "ROLE.md · ^[\(lines) line](inflect: true) · Tap to read or edit")
              : String(localized: "Describe responsibilities and code delivery rules")
          )
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        .padding(.vertical, 2)
      }
    } header: {
      HStack {
        Text("Role")
        Spacer()
        if let changedAt = bot.roleChangedAt {
          Text("Updated \(BotV2Labels.relativeTime(changedAt))")
            .font(.caption2)
            .textCase(nil)
            .foregroundStyle(Palette.ink3)
        }
      }
    } footer: {
      Text(
        "What \(bot.name) owns, how it works, and any code delivery rules. Shared with every chat and dispatched task."
      )
    }
  }
}

/// Full-screen `ROLE.md` reader & editor with Edit / Preview toggle.
private struct BotRoleEditorPage: View {
  let host: HostModel
  let bot: BotView
  let onSave: (BotChanges) -> Void

  @State private var editing: Bool
  @State private var draft: String

  private var online: Bool { host.state.isConnected }

  init(host: HostModel, bot: BotView, onSave: @escaping (BotChanges) -> Void) {
    self.host = host
    self.bot = bot
    self.onSave = onSave
    let empty = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    _editing = State(initialValue: empty)
    _draft = State(initialValue: bot.roleMarkdown)
  }

  var body: some View {
    Group {
      if editing {
        TextEditor(text: $draft)
          .font(Typography.scaled(15, relativeTo: .body))
          .scrollContentBackground(.hidden)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .background(Palette.app)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
              ContentUnavailableView(
                "No role yet",
                image: .doc,
                description: Text("Write what \(bot.name) handles and how it delivers code changes.")
              )
              .padding(.top, 48)
            } else {
              MarkdownText(markdown: trimmed)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 16)
        }
        .background(Palette.app)
      }
    }
    .kettuNavigationTitle(Text("ROLE.md"), subtitle: bot.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(editing ? "Preview" : "Edit") {
          editing.toggle()
        }
        .disabled(!online && !editing)
      }
      if draft != bot.roleMarkdown {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            onSave(BotChanges(roleMarkdown: draft))
            editing = false
          }
          .disabled(!online)
        }
      }
    }
  }
}

// MARK: - 2. Model Section (Agent, Model, Reasoning effort, Default chat level)

private struct BotModelSettingsSection: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let onSave: (BotChanges) -> Void

  var body: some View {
    let agents = host.botAgentChoices
    let agentEntry = host.agentOptions.first(where: { $0.agentId == bot.agentId })
    let modelOpt = agentEntry?.config.first(where: { $0.category == .model && !$0.isBoolean })
    let selectedModel = (bot.model?.isEmpty == false ? bot.model : nil) ?? modelOpt?.stringValue
    let effortOpt = agentEntry?.effortOption(for: selectedModel)

    Section {
      Picker(
        "Agent",
        selection: Binding(
          get: { bot.agentId },
          set: { onSave(BotChanges(agentId: $0, clearModel: true, clearEffort: true)) }
        )
      ) {
        ForEach(agents) { ag in
          Text(verbatim: ag.name).tag(ag.id)
        }
        if !agents.contains(where: { $0.id == bot.agentId }) {
          Text(verbatim: host.agentName(bot.agentId)).tag(bot.agentId)
        }
      }
      .disabled(!online)

      if let choices = modelOpt?.choices, !choices.isEmpty {
        Picker(
          "Model",
          selection: Binding(
            get: { bot.model ?? "" },
            set: { val in
              if val.isEmpty {
                onSave(BotChanges(clearModel: true, clearEffort: true))
              } else {
                onSave(BotChanges(model: val, clearEffort: true))
              }
            }
          )
        ) {
          Text("Agent default").tag("")
          ForEach(choices, id: \.value) { opt in
            Text(verbatim: opt.name).tag(opt.value)
          }
        }
        .disabled(!online)
      }

      if let effortOpt, !effortOpt.effortStops.isEmpty {
        Picker(
          "Reasoning effort",
          selection: Binding(
            get: { bot.effort ?? "" },
            set: { val in
              if val.isEmpty {
                onSave(BotChanges(clearEffort: true))
              } else {
                onSave(BotChanges(effort: val))
              }
            }
          )
        ) {
          Text("Model default").tag("")
          ForEach(effortOpt.effortStops) { stop in
            Text(verbatim: stop.name).tag(stop.value)
          }
        }
        .disabled(!online)
      }

      Picker(
        "Default chat level",
        selection: Binding(
          get: { bot.chatLevel ?? BotView.defaultChatLevel },
          set: { onSave(BotChanges(chatLevel: $0)) }
        )
      ) {
        ForEach(BotGrantLevel.allCases, id: \.self) { level in
          Text(verbatim: BotV2Labels.grantLevelTitle(level)).tag(level)
        }
      }
      .disabled(!online)
    } header: {
      Text("Model")
    } footer: {
      Text(
        "Default engine for new chats and tasks. Direct chats start at this permission level; dispatched project work stays within Access."
      )
    }
  }
}

// MARK: - 3. Access Section (Projects, Folders, Computers, SSH, MCP Tool Grants, Files)

private struct BotAccessSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let spaceSummary: BotSpaceList?
  let onAddResource: () -> Void
  let onOpenWorkspace: () -> Void
  let onRequestFullAccess: (BotGrant, @escaping () -> Void) -> Void
  let onSave: (BotChanges) -> Void

  var body: some View {
    let grants = bot.effectiveGrants
    let hostGrants = grants.filter(\.isPlaceGrant)
    let sshGrants = grants.filter {
      if case .ssh = $0 { return true }
      return false
    }
    let mcpToolGrants = grants.filter(\.isMcpToolGrant)

    Group {
      Section {
        Button(action: onAddResource) {
          Label("Add project, folder, computer, or SSH…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(!online)

        if hostGrants.isEmpty {
          Text("No projects or computers granted yet. \(bot.name) will ask you in chat before touching anything.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(hostGrants) { grant in
            grantRow(grant)
          }
        }

        ForEach(sshGrants) { grant in
          grantRow(grant)
        }

        Button(action: onOpenWorkspace) {
          HStack(spacing: 10) {
            Image(icon: .folderOpen)
              .font(Typography.icon(16))
              .foregroundStyle(Palette.folder)
            VStack(alignment: .leading, spacing: 2) {
              Text("\(bot.name)’s files")
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              if let spaceSummary {
                Text("\(spaceSummary.totalFileCount) files · \(BotV2Labels.byteSizeText(spaceSummary.totalBytes))")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .monospacedDigit()
              } else {
                Text("Notes, files you send, and temporary files")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
            Spacer()
            Image(icon: .chevronRight)
              .font(Typography.icon(12))
              .foregroundStyle(.tertiary)
          }
          .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
      } header: {
        Text("Access")
      } footer: {
        Text(
          "Projects, computers, and SSH servers \(bot.name) may touch when dispatched. Outside channels stay capped by their own entry limit."
        )
      }

      Section {
        Toggle(
          "Show work sessions under projects",
          isOn: Binding(
            get: { bot.showsWorkInProjects },
            set: { onSave(BotChanges(showWorkInProjects: $0)) }
          )
        )
        .disabled(!online)
      } header: {
        Text("Project sidebar")
      } footer: {
        Text(
          "List \(bot.name)'s project work sessions under their projects while running and after completion. Turn off to manage them inside \(bot.name)'s view only."
        )
      }

      if !mcpToolGrants.isEmpty {
        Section {
          ForEach(mcpToolGrants) { grant in
            mcpToolGrantRow(grant)
          }
        } header: {
          Text("MCP tool grants (\(mcpToolGrants.count))")
        } footer: {
          Text(
            "MCP tools permanently allowed for \(bot.name) run without asking again. Revoke any tool to require confirmation."
          )
        }
      }
    }
  }

  private func grantRow(_ grant: BotGrant) -> some View {
    HStack(spacing: 10) {
      Image(icon: grantIcon(grant))
        .font(Typography.icon(16))
        .foregroundStyle(Palette.iconInk)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: grant.displayName)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: grantSubtitle(grant))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 6)

      switch grant {
      case .ssh(_, _, let lvl):
        Menu {
          ForEach(BotSshGrantLevel.allCases, id: \.self) { option in
            Button {
              updateGrant(grant.withSshLevel(option))
            } label: {
              if option == lvl {
                Label(BotV2Labels.sshLevelTitle(option), image: .check)
              } else {
                Text(verbatim: BotV2Labels.sshLevelTitle(option))
              }
            }
          }
          Divider()
          Button("Remove", role: .destructive) { removeGrant(grant) }
        } label: {
          BotSshLevelPill(level: lvl)
        }
        .disabled(!online)

      case .project(_, _, _, _, let lvl), .folder(_, _, _, _, let lvl), .computer(_, _, let lvl):
        Menu {
          ForEach(BotGrantLevel.allCases, id: \.self) { option in
            Button {
              if option == .full && lvl != .full {
                onRequestFullAccess(grant) { updateGrant(grant.withLevel(.full)) }
              } else {
                updateGrant(grant.withLevel(option))
              }
            } label: {
              if option == lvl {
                Label(BotV2Labels.grantLevelTitle(option), image: .check)
              } else {
                Text(verbatim: BotV2Labels.grantLevelTitle(option))
              }
            }
          }
          Divider()
          Button("Remove", role: .destructive) { removeGrant(grant) }
        } label: {
          BotGrantLevelPill(level: lvl, compact: true)
        }
        .disabled(!online)

      case .mcpTool:
        Button("Revoke", role: .destructive) {
          removeGrant(grant)
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .buttonStyle(.plain)
        .disabled(!online)
      }
    }
    .swipeActions(edge: .trailing) {
      Button("Remove", role: .destructive) {
        removeGrant(grant)
      }
      .disabled(!online)
    }
  }

  private func mcpToolGrantRow(_ grant: BotGrant) -> some View {
    HStack(spacing: 10) {
      Image(icon: .mcp)
        .font(Typography.icon(16))
        .foregroundStyle(Palette.iconInk)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: grant.displayName)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: grantSubtitle(grant))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 6)
      Button("Revoke", role: .destructive) {
        removeGrant(grant)
      }
      .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
      .buttonStyle(.plain)
      .disabled(!online)
    }
    .swipeActions(edge: .trailing) {
      Button("Revoke", role: .destructive) {
        removeGrant(grant)
      }
      .disabled(!online)
    }
  }

  private func grantIcon(_ grant: BotGrant) -> ImageResource {
    switch grant {
    case .project: .folder
    case .folder: .folderOpen
    case .computer: .computer
    case .ssh: .server
    case .mcpTool: .mcp
    }
  }

  private func grantSubtitle(_ grant: BotGrant) -> String {
    switch grant {
    case .project(let hId, let hName, let path, _, _):
      "\(hName ?? (hId == nil ? host.displayName : hId ?? "")) · \(path)"
    case .folder(let hId, let hName, let path, _, _):
      "Folder · \(hName ?? (hId == nil ? host.displayName : hId ?? "")) · \(path)"
    case .computer:
      String(localized: "Whole computer · all projects")
    case .ssh(let serverId, _, _):
      host.sshServers.first { $0.id == serverId }?.endpoint ?? serverId
    case .mcpTool(let server, _, let grantedAt):
      if let grantedAt, grantedAt > 0 {
        "\(server) · \(String(localized: "Allowed \(BotV2Labels.relativeTime(Double(grantedAt)))"))"
      } else {
        server.isEmpty ? String(localized: "Always allow") : server
      }
    }
  }

  private func updateGrant(_ next: BotGrant) {
    let merged = BotGrant.merging(bot.effectiveGrants, with: [next])
    onSave(BotChanges(grants: merged))
  }

  private func removeGrant(_ target: BotGrant) {
    let remaining = bot.effectiveGrants.filter { $0.id != target.id }
    onSave(BotChanges(grants: remaining))
  }
}

// MARK: - 4. Who can call it (Channels, Webhooks, Routines, Privacy & Collaboration)

private struct BotTriggersSettingsContent: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let routines: [Routine]
  let onNewWebhook: () -> Void
  let onSave: (BotChanges) -> Void

  var body: some View {
    let locale = WorkflowLocale.code
    let webhooks = bot.webhooks ?? []
    let collab = bot.collab ?? .standard
    let isPrivate = collab.isPrivate
    let otherBots = host.bots.filter { $0.id != bot.id }

    Group {
      Section {
        if isPrivate {
          HStack(alignment: .top, spacing: 10) {
            Image(icon: .lock)
              .font(Typography.icon(15, .medium))
              .foregroundStyle(Palette.warning)
              .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
              Text("Private mode is on")
                .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
              Text("Channels, webhooks, and handoffs from other Bots are paused while Private Bot is enabled.")
                .font(Typography.scaled(12.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
            }
          }
          .padding(.vertical, 2)
        }

        // Chat channels
        if host.botChannels.isEmpty {
          NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .plugins)) {
            HStack(spacing: 10) {
              Image(icon: .plug)
                .font(Typography.icon(16))
                .foregroundStyle(Palette.iconInk)
              VStack(alignment: .leading, spacing: 2) {
                Text("No channel plugin installed")
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Text("Install Telegram, Feishu, or GitHub from Marketplace")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
          }
        } else {
          ForEach(host.botChannels) { channel in
            let isOneToOne = channel.effectiveMode == .connections
            let conn = channel.connection(for: bot.id)
            let enabled = bot.binding(for: channel.channelKey)?.enabled == true
            NavigationLink {
              BotChannelEntryPage(host: host, botId: bot.id, channelKey: channel.channelKey)
            } label: {
              HStack(spacing: 10) {
                BotPluginIconTile(channel: channel, size: 32, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: channel.shownTitle(locale: locale))
                    .font(Typography.scaled(15, .medium, relativeTo: .body))
                  if isOneToOne {
                    Text(
                      verbatim: conn?.identity?.label
                        ?? (conn?.set.isEmpty == false
                          ? String(localized: "Configured") : String(localized: "Not connected"))
                    )
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                  } else {
                    Text(enabled ? String(localized: "Shared app · Active") : String(localized: "Shared app · Off"))
                      .font(Typography.scaled(12, relativeTo: .caption))
                      .foregroundStyle(Palette.ink3)
                  }
                }
                Spacer()
                if enabled && !isPrivate {
                  Circle().fill(Palette.online).frame(width: 7, height: 7)
                }
              }
            }
            .opacity(isPrivate ? 0.52 : 1)
          }
        }

        // Webhooks (preserving PR #214 auth mode pill & detail page)
        ForEach(webhooks) { hook in
          NavigationLink {
            BotWebhookDetailPage(host: host, botId: bot.id, webhookId: hook.id)
          } label: {
            HStack(spacing: 6) {
              Image(icon: .link)
                .font(Typography.icon(15))
                .foregroundStyle(Palette.iconInk)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: hook.name)
                  .font(Typography.scaled(15, .medium, relativeTo: .body))
                Text(verbatim: hook.project?.name ?? String(localized: "Bot workspace"))
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
              Spacer()
              BotWebhookAuthModePill(mode: hook.authMode)
              BotGrantLevelPill(level: hook.maxLevel, compact: true)
              if !hook.enabled {
                BotMiniTag("Off")
              }
            }
          }
          .opacity(isPrivate ? 0.52 : 1)
        }

        Button(action: onNewWebhook) {
          Label("New webhook…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(!online || isPrivate)

        // Routines
        ForEach(routines) { routine in
          HStack(spacing: 10) {
            Image(icon: .routines)
              .font(Typography.icon(16))
              .foregroundStyle(Palette.iconInk)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: routine.name)
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Text(verbatim: RoutineFormat.words(routine.trigger.schedule, short: true))
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer()
            if !routine.enabled {
              BotMiniTag("Paused")
            }
          }
        }

        NavigationLink(value: AppRoute.routines(hostId: host.id)) {
          Label("Manage Routines", image: .routines)
            .foregroundStyle(Palette.primaryInk)
        }

        // Privacy & Bot handoffs
        Toggle(
          "Private Bot",
          isOn: Binding(
            get: { collab.isPrivate },
            set: { val in
              var next = collab
              next.isPrivate = val
              onSave(BotChanges(collab: next))
            }
          )
        )
        .disabled(!online)

        if !collab.isPrivate {
          Toggle(
            "Accept handoffs from other Bots",
            isOn: Binding(
              get: { collab.acceptHandoffs },
              set: { val in
                var next = collab
                next.acceptHandoffs = val
                onSave(BotChanges(collab: next))
              }
            )
          )
          .disabled(!online)
        }
      } header: {
        Text("Who can call it")
      } footer: {
        Text(
          "Ways to reach \(bot.name) besides your own chats: chat channels, webhooks, Routines, and handoffs from other Bots."
        )
      }

      if collab.isPrivate && !otherBots.isEmpty {
        Section {
          ForEach(otherBots) { peer in
            let allowed = collab.exceptions.contains(peer.id)
            Button {
              var next = collab
              if allowed {
                next.exceptions.removeAll { $0 == peer.id }
              } else {
                next.exceptions.append(peer.id)
              }
              onSave(BotChanges(collab: next))
            } label: {
              HStack(spacing: 10) {
                BotAvatarView(avatar: peer.avatar, size: 28, host: host, botId: peer.id, fallbackName: peer.name)
                Text(verbatim: peer.name).foregroundStyle(Palette.ink)
                Spacer()
                if allowed {
                  Image(icon: .check).foregroundStyle(Palette.primaryInk)
                }
              }
            }
            .disabled(!online)
          }
        } header: {
          Text("Handoff exceptions")
        } footer: {
          Text("Bots selected here may still hand work to \(bot.name) when you ask them directly.")
        }
      }
    }
  }
}

// MARK: - 5. Notifications Section

private struct BotNotificationsSettingsSection: View {
  let notify: BotNotify
  let online: Bool
  let onSave: (BotChanges) -> Void

  var body: some View {
    Section {
      Toggle(
        "Waiting for approval",
        isOn: Binding(
          get: { notify.waiting },
          set: {
            var n = notify; n.waiting = $0; onSave(BotChanges(notify: n))
          }
        )
      )
      Toggle(
        "Task finished",
        isOn: Binding(
          get: { notify.done },
          set: {
            var n = notify; n.done = $0; onSave(BotChanges(notify: n))
          }
        )
      )
      Toggle(
        "Task failed",
        isOn: Binding(
          get: { notify.failed },
          set: {
            var n = notify; n.failed = $0; onSave(BotChanges(notify: n))
          }
        )
      )
    } header: {
      Text("Notifications")
    } footer: {
      Text("Choose when Tutti notifies you about this Bot’s background work.")
    }
    .disabled(!online)
  }
}

// MARK: - 6. Limits Section

private struct BotLimitsSettingsSection: View {
  private static let concurrentChoices = [1, 2, 3, 4, 5, 6, 8, 10]
  private static let dailyChoices = [10, 20, 50, 100, 200, 500]
  private static let unattendedRoundChoices = [5, 10, 20, 50]

  let limits: BotLimits
  let online: Bool
  let onSave: (BotChanges) -> Void

  var body: some View {
    Section {
      Picker(
        "At the same time",
        selection: Binding<Int?>(
          get: { limits.maxConcurrent },
          set: { value in
            var next = limits
            next.maxConcurrent = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.concurrentChoices, current: limits.maxConcurrent), id: \.self) { count in
          Text("^[\(count) session](inflect: true)").tag(Optional(count))
        }
      }

      Picker(
        "A day at most",
        selection: Binding<Int?>(
          get: { limits.maxDaily },
          set: { value in
            var next = limits
            next.maxDaily = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.dailyChoices, current: limits.maxDaily), id: \.self) { count in
          Text("^[\(count) session](inflect: true)").tag(Optional(count))
        }
      }

      Picker(
        "Time limit for triggered sessions",
        selection: Binding<Int?>(
          get: { limits.timeLimitMinutes },
          set: { value in
            var next = limits
            next.timeLimitMinutes = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Routine.timeLimits, current: limits.timeLimitMinutes), id: \.self) { minutes in
          Text(verbatim: RoutineFormat.minutes(minutes)).tag(Optional(minutes))
        }
      }

      Picker(
        "Unattended back-and-forth",
        selection: Binding<Int?>(
          get: { limits.maxUnattendedRounds },
          set: { value in
            var next = limits
            next.maxUnattendedRounds = value
            onSave(BotChanges(limits: next))
          }
        )
      ) {
        Text("Unlimited").tag(Int?.none)
        ForEach(Self.choices(Self.unattendedRoundChoices, current: limits.maxUnattendedRounds), id: \.self) { count in
          Text("^[\(count) round](inflect: true)").tag(Optional(count))
        }
      }
    } header: {
      Text("Limits")
    } footer: {
      Text(
        "Guardrails for unattended triggers (channels, Routines, and webhooks). Your own direct chats are never blocked."
      )
    }
    .disabled(!online)
  }

  private static func choices(_ preset: [Int], current: Int?) -> [Int] {
    guard let current, !preset.contains(current) else { return preset }
    return (preset + [current]).sorted()
  }
}

// MARK: - 7. Computer Section

private struct BotComputerSettingsSection: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let movingHome: Bool
  let onPickMoveHome: (BotHostTarget) -> Void

  var body: some View {
    let otherOnlineTargets = host.botTargets.filter { !$0.isSelf && $0.online && $0.hostId != nil }
    Section {
      LabeledContent("Lives on", value: host.displayName)
      if !otherOnlineTargets.isEmpty {
        Menu {
          ForEach(otherOnlineTargets) { target in
            Button(target.name) {
              onPickMoveHome(target)
            }
          }
        } label: {
          HStack {
            if movingHome { DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk) } else { Image(icon: .swap) }
            Text("Move to another computer…")
          }
        }
        .disabled(!online || movingHome || bot.activeCount > 0)
      }
    } header: {
      Text("Computer")
    } footer: {
      Text("Where \(bot.name)’s chats, memory, and files live. It can still dispatch tasks to any authorized computer.")
    }
  }
}

// MARK: - 8. Pause or delete Section

private struct BotLifecycleSettingsSection: View {
  let host: HostModel
  let bot: BotView
  let online: Bool
  let exporting: Bool
  let exportedURL: URL?
  let onExport: () -> Void
  let onRequestDelete: () -> Void

  var body: some View {
    Section {
      Button {
        host.setBotPaused(bot.id, paused: !bot.paused)
      } label: {
        Label(bot.paused ? "Resume \(bot.name)" : "Pause \(bot.name)", image: bot.paused ? .play : .pause)
      }
      .disabled(!online)

      if let exportedURL {
        ShareLink(item: exportedURL) {
          Label("Share .zip archive", image: .share)
        }
      } else {
        Button(action: onExport) {
          HStack {
            if exporting {
              DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
            } else {
              Image(icon: .download)
            }
            Text(exporting ? "Exporting .zip…" : "Export Bot (.zip)")
          }
        }
        .disabled(!online || exporting)
      }

      Button("Delete \(bot.name)…", role: .destructive, action: onRequestDelete)
        .disabled(!online)
    } header: {
      Text("Pause or delete")
    } footer: {
      Text(
        "Pausing keeps \(bot.name)’s memory and files intact while turning away new work. Deleting can export a .zip first."
      )
    }
  }
}

// MARK: - Add Resources Sheet (Projects & Computers / SSH Servers)

struct BotAddResourceSheet: View {
  enum Kind: String, CaseIterable {
    case computers
    case ssh
  }

  let host: HostModel
  let existing: [BotGrant]
  let onAdd: ([BotGrant]) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var kind: Kind = .computers
  @State private var level: BotGrantLevel = .commands
  @State private var sshLevel: BotSshGrantLevel = .read
  @State private var selectedGrants: [BotGrant] = []
  @State private var folderHostId: String? = nil
  @State private var folderPath = ""
  @State private var checkingFolder = false
  @State private var folderError: String?

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Picker("Resource type", selection: $kind) {
          Text("Projects & Computers").tag(Kind.computers)
          Text("SSH Servers").tag(Kind.ssh)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)

        List {
          if kind == .computers {
            Section("Grant level for added items") {
              Picker("Level", selection: $level) {
                ForEach(BotGrantLevel.allCases, id: \.self) { lvl in
                  Text(verbatim: BotV2Labels.grantLevelTitle(lvl)).tag(lvl)
                }
              }
            }

            ForEach(host.botTargets) { target in
              Section(target.isSelf ? "\(target.name) (Home)" : target.name) {
                let compGrant = BotGrant.computer(hostId: target.hostId, hostName: target.name, level: level)
                selectRow(title: String(localized: "Whole computer (all projects)"), icon: .computer, grant: compGrant)

                ForEach(target.projects) { proj in
                  let pGrant = BotGrant.project(
                    hostId: target.hostId, hostName: target.name, path: proj.path, name: proj.name, level: level)
                  selectRow(title: proj.name, subtitle: proj.path, icon: .folder, grant: pGrant)
                }
              }
            }

            Section {
              if host.botTargets.count > 1 {
                Picker("Computer", selection: $folderHostId) {
                  ForEach(host.botTargets) { t in
                    Text(verbatim: t.name).tag(t.hostId)
                  }
                }
              }
              TextField("/absolute/path/to/folder", text: $folderPath)
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              if let folderError {
                Text(verbatim: folderError)
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.danger)
              }
              Button {
                addCheckedFolder()
              } label: {
                HStack {
                  if checkingFolder {
                    DotMatrix(phase: .chase, size: 13, tint: Palette.primaryInk)
                  } else {
                    Image(icon: .folderAdd)
                  }
                  Text("Verify & add folder")
                }
              }
              .disabled(checkingFolder || folderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
              Text("Extra folder (outside sidebar projects)")
            }
          } else {
            Section("SSH access level") {
              Picker("SSH level", selection: $sshLevel) {
                Text("Read-only").tag(BotSshGrantLevel.read)
                Text("Run commands").tag(BotSshGrantLevel.exec)
              }
              .pickerStyle(.segmented)
            }

            Section("Managed SSH servers") {
              if host.sshServers.isEmpty {
                Text("No Kettu-managed SSH servers configured on \(host.displayName).")
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
              } else {
                ForEach(host.sshServers) { srv in
                  let grant = BotGrant.ssh(
                    serverId: srv.id,
                    name: srv.alias.isEmpty ? srv.endpoint : srv.alias,
                    level: sshLevel)
                  selectRow(
                    title: srv.alias.isEmpty ? srv.host : srv.alias,
                    subtitle: srv.endpoint + (srv.tier == .production ? " · Production" : ""),
                    icon: .server,
                    grant: grant
                  )
                }
              }
            }
          }
        }
        .listStyle(.insetGrouped)
      }
      .navigationTitle("Add resources")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add (\(selectedGrants.count))") {
            onAdd(selectedGrants)
            dismiss()
          }
          .disabled(selectedGrants.isEmpty)
        }
      }
      .task {
        async let t: Void = host.refreshBotTargets()
        async let s: Void = host.refreshSshServers()
        _ = await (t, s)
      }
    }
    .presentationDetents([.large])
  }

  private func selectRow(title: String, subtitle: String? = nil, icon: ImageResource, grant: BotGrant) -> some View {
    let picked = selectedGrants.contains { $0.id == grant.id }
    let already = existing.contains { $0.id == grant.id }
    return Button {
      if picked {
        selectedGrants.removeAll { $0.id == grant.id }
      } else {
        selectedGrants.append(grant)
      }
    } label: {
      HStack(spacing: 10) {
        Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: title).foregroundStyle(Palette.ink).lineLimit(1)
          if let subtitle {
            Text(verbatim: subtitle)
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer()
        if picked {
          Image(icon: .checkCircle).foregroundStyle(Palette.primaryInk)
        } else if already {
          BotMiniTag("Granted")
        }
      }
    }
    .buttonStyle(.plain)
  }

  private func addCheckedFolder() {
    let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    checkingFolder = true
    folderError = nil
    Task {
      defer { checkingFolder = false }
      do {
        let res = try await host.checkBotFolder(hostId: folderHostId, path: trimmed)
        switch res {
        case .ok(let normalizedPath, let name):
          let hostName = host.botTargets.first { $0.hostId == folderHostId }?.name ?? host.displayName
          let grant = BotGrant.folder(
            hostId: folderHostId, hostName: hostName, path: normalizedPath, name: name, level: level)
          if !selectedGrants.contains(where: { $0.id == grant.id }) {
            selectedGrants.append(grant)
          }
          folderPath = ""
        case .denied(_, let reason):
          folderError = reason.isEmpty ? String(localized: "This folder cannot be granted.") : reason
        }
      } catch {
        folderError = host.words(for: error)
      }
    }
  }
}
