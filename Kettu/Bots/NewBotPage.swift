import KettuKit
import SwiftUI

/// 2-step New Bot creation flow (`g8-bots/new.html` + `_newform.html`):
/// - Step 1 (skipped when `prefill != nil`): Pick `Lives on` computer + starter template or `Start blank`;
/// - Step 2: Form with Avatar, Name / `@handle` / Summary, Lives on, Agent & Model & Reasoning, Role (`ROLE.md`), Access.
struct NewBotPage: View {
  private enum Step {
    case chooseStart
    case form
  }

  let initialHostId: String?
  let prefill: NewBotRoute.Prefill?

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var step: Step
  @State private var selectedHostId: String
  @State private var name: String
  @State private var handle: String
  @State private var description: String
  @State private var avatar: BotAvatar
  @State private var agentId: String
  @State private var model: String?
  @State private var effort: String?
  @State private var grants: [BotGrant]
  @State private var roleMarkdown: String
  @State private var limits: BotLimits
  @State private var handleEdited = false
  @State private var avatarPickerOpen = false
  @State private var addResourceOpen = false
  @State private var creating = false
  @State private var failure: String?

  init(hostId: String?, prefill: NewBotRoute.Prefill? = nil) {
    self.initialHostId = hostId
    self.prefill = prefill
    _step = State(initialValue: prefill != nil ? .form : .chooseStart)
    _selectedHostId = State(initialValue: hostId ?? "")
    _name = State(initialValue: prefill?.name ?? "")
    _handle = State(initialValue: prefill?.handle ?? "")
    _description = State(initialValue: prefill?.description ?? "")
    _avatar = State(initialValue: prefill?.avatar ?? .preset(preset: .fox, palette: .fox))
    _agentId = State(initialValue: prefill?.agentId ?? "claude-code")
    _model = State(initialValue: prefill?.model)
    _effort = State(initialValue: nil)
    _grants = State(initialValue: prefill?.grants ?? [])
    _roleMarkdown = State(initialValue: prefill?.roleMarkdown ?? "")
    _limits = State(initialValue: prefill?.limits ?? .standard)
    _handleEdited = State(initialValue: prefill != nil)
  }

  private var targetHost: HostModel? {
    app.host(selectedHostId)
      ?? app.hosts.first(where: { $0.state.isConnected })
      ?? app.hosts.first
  }

  private var canCreate: Bool {
    guard let host = targetHost, host.state.isConnected, !creating else { return false }
    return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    Group {
      switch step {
      case .chooseStart:
        step1Chooser
      case .form:
        step2Form
      }
    }
    .navigationTitle(step == .chooseStart ? "New Bot" : (name.isEmpty ? "New Bot" : name))
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      if selectedHostId.isEmpty, let first = targetHost {
        selectedHostId = first.id
        if let firstAgent = first.botAgentChoices.first, prefill == nil {
          agentId = firstAgent.id
        }
      }
    }
    .task(id: targetHost?.id) {
      guard let host = targetHost, host.state.isConnected else { return }
      if host.agentOptions.isEmpty {
        await host.refreshAgentOptions()
      }
    }
    .sheet(isPresented: $avatarPickerOpen) {
      BotAvatarPickerSheet(initialAvatar: avatar, botName: name) { picked in
        avatar = picked
      }
    }
    .sheet(isPresented: $addResourceOpen) {
      if let host = targetHost {
        BotAddResourceSheet(host: host, existing: grants) { added in
          grants = BotGrant.merging(grants, with: added)
        }
      }
    }
    .failureAlert($failure)
  }

  // MARK: - Step 1: Pick Computer + Template or Start Blank

  private var step1Chooser: some View {
    Form {
      Section {
        if app.hosts.count > 1 {
          Picker("Lives on", selection: $selectedHostId) {
            ForEach(app.hosts) { h in
              Text(verbatim: h.displayName).tag(h.id)
            }
          }
        } else if let host = targetHost {
          LabeledContent("Lives on", value: host.displayName)
        }
      } header: {
        Text("Computer")
      } footer: {
        Text("Chats, memory, and files live on this computer. You can still grant projects on other paired computers.")
      }

      Section {
        ForEach(BotExampleSpec.all) { example in
          Button {
            applyExample(example)
            withAnimation(.snappy(duration: 0.22)) {
              step = .form
            }
          } label: {
            HStack(spacing: 12) {
              BotAvatarView(
                avatar: example.avatar,
                size: 42,
                fallbackName: BotV2Labels.exampleTitle(example.id),
                ground: Palette.card
              )
              VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: BotV2Labels.exampleTitle(example.id))
                  .font(Typography.scaled(15, .semibold, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Text(verbatim: BotV2Labels.exampleDescription(example.id))
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(2)
                HStack(spacing: 5) {
                  ForEach(exampleTags(for: example.id), id: \.self) { tag in
                    BotMiniTag(verbatim: tag)
                  }
                }
                .padding(.top, 2)
              }
              Spacer(minLength: 4)
              Image(icon: .chevronRight)
                .font(Typography.icon(12))
                .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } header: {
        Text("Start from a template")
      }

      Section {
        Button {
          resetBlank()
          withAnimation(.snappy(duration: 0.22)) {
            step = .form
          }
        } label: {
          HStack(spacing: 12) {
            Image(icon: .plusCircle)
              .font(Typography.icon(20))
              .foregroundStyle(Palette.primaryInk)
              .frame(width: 42, height: 42)
              .background(Palette.primaryBg, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
              Text("Start blank")
                .font(Typography.scaled(15, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("Configure name, model, role, and access from scratch")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 4)
            Image(icon: .chevronRight)
              .font(Typography.icon(12))
              .foregroundStyle(.tertiary)
          }
          .padding(.vertical, 3)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .deskForm()
  }

  // MARK: - Step 2: Full Form

  private var step2Form: some View {
    let agentEntry = targetHost?.agentOptions.first(where: { $0.agentId == agentId })
    let modelOpt = agentEntry?.config.first(where: { $0.category == .model && !$0.isBoolean })
    let selectedModel = (model?.isEmpty == false ? model : nil) ?? modelOpt?.stringValue
    let effortOpt = agentEntry?.effortOption(for: selectedModel)

    return Form {
      // Avatar, Name, Handle, Summary
      Section {
        HStack(spacing: 14) {
          Button {
            avatarPickerOpen = true
          } label: {
            BotAvatarView(avatar: avatar, size: 60, fallbackName: name, ground: Palette.card)
              .overlay(alignment: .bottomTrailing) {
                Image(icon: .edit)
                  .font(Typography.icon(10, .bold))
                  .foregroundStyle(.white)
                  .padding(4)
                  .background(Palette.ink, in: Circle())
                  .offset(x: 3, y: 3)
              }
          }
          .buttonStyle(.plain)

          VStack(alignment: .leading, spacing: 6) {
            TextField("Bot name (e.g. Dev Manager)", text: $name)
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .onChange(of: name) { _, newVal in
                if !handleEdited {
                  handle = Self.deriveHandle(from: newVal)
                }
              }
            HStack(spacing: 2) {
              Text(verbatim: "@").foregroundStyle(Palette.ink3)
              TextField("handle", text: $handle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(Typography.mono(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .onChange(of: handle) { _, _ in
                  if !name.isEmpty { handleEdited = true }
                }
            }
          }
        }
        .padding(.vertical, 3)

        TextField("One-line summary", text: $description, axis: .vertical)
          .lineLimit(1...3)
      }

      // Lives on + Agent & Model & Reasoning
      Section {
        if app.hosts.count > 1 {
          Picker("Lives on", selection: $selectedHostId) {
            ForEach(app.hosts) { h in
              Text(verbatim: h.displayName).tag(h.id)
            }
          }
        } else if let host = targetHost {
          LabeledContent("Lives on", value: host.displayName)
        }

        if let host = targetHost {
          let agents = host.botAgentChoices
          Picker("Agent", selection: $agentId) {
            ForEach(agents) { ag in
              Text(verbatim: ag.name).tag(ag.id)
            }
            if !agents.contains(where: { $0.id == agentId }) {
              Text(verbatim: host.agentName(agentId)).tag(agentId)
            }
          }
          .onChange(of: agentId) { _, _ in
            model = nil
            effort = nil
          }
        }

        if let choices = modelOpt?.choices, !choices.isEmpty {
          Picker(
            "Model",
            selection: Binding(
              get: { model ?? "" },
              set: { val in
                model = val.isEmpty ? nil : val
                effort = nil
              }
            )
          ) {
            Text("Agent default").tag("")
            ForEach(choices, id: \.value) { opt in
              Text(verbatim: opt.name).tag(opt.value)
            }
          }
        }

        if let effortOpt, !effortOpt.effortStops.isEmpty {
          Picker(
            "Reasoning",
            selection: Binding(
              get: { effort ?? "" },
              set: { val in
                effort = val.isEmpty ? nil : val
              }
            )
          ) {
            Text("Model default").tag("")
            ForEach(effortOpt.effortStops) { stop in
              Text(verbatim: stop.name).tag(stop.value)
            }
          }
        }
      } header: {
        Text("Computer & model")
      } footer: {
        Text("Direct chats follow the composer’s permission mode; dispatched project work stays within Access.")
      }

      // Role (ROLE.md)
      Section("Role") {
        TextField("Instructions, coding rules, and how to deliver changes…", text: $roleMarkdown, axis: .vertical)
          .font(Typography.mono(13.5, relativeTo: .footnote))
          .lineLimit(5...12)
      }

      // Access
      Section {
        ForEach(grants) { grant in
          HStack(spacing: 8) {
            Text(verbatim: grant.displayName)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .lineLimit(1)
            Spacer()
            switch grant {
            case .ssh(_, _, let lvl):
              BotSshLevelPill(level: lvl)
            case .mcpTool:
              BotMiniTag("Always allow")
            case .project(_, _, _, _, let lvl), .folder(_, _, _, _, let lvl), .computer(_, _, let lvl):
              BotGrantLevelPill(level: lvl, compact: true)
            }
          }
        }
        .onDelete { offsets in
          grants.remove(atOffsets: offsets)
        }

        Button {
          addResourceOpen = true
        } label: {
          Label("Add project, computer, or SSH…", image: .plusCircle)
            .foregroundStyle(Palette.primaryInk)
        }
        .disabled(targetHost?.state.isConnected != true)
      } header: {
        Text("Access (\(grants.count))")
      } footer: {
        Text("Optional. You can always approve new projects or SSH servers right in chat later.")
      }
    }
    .deskForm()
    .toolbar {
      if prefill == nil {
        ToolbarItem(placement: .topBarLeading) {
          Button("Templates") {
            withAnimation(.snappy(duration: 0.22)) {
              step = .chooseStart
            }
          }
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(creating ? "Creating…" : "Create") {
          createBot()
        }
        .disabled(!canCreate)
      }
    }
  }

  private func exampleTags(for id: String) -> [String] {
    switch id {
    case "code-reviewer", "pr-reviewer":
      return [String(localized: "Read only"), String(localized: "Code review")]
    case "ops", "ci-oncall":
      return [String(localized: "Edit & run"), String(localized: "CI & ops")]
    default:
      return [String(localized: "Edit & run"), String(localized: "Dispatch")]
    }
  }

  private func resetBlank() {
    name = ""
    handle = ""
    description = ""
    roleMarkdown = ""
    handleEdited = false
  }

  private func applyExample(_ example: BotExampleSpec) {
    name = BotV2Labels.exampleTitle(example.id)
    handle = example.defaultHandle
    handleEdited = true
    description = BotV2Labels.exampleDescription(example.id)
    avatar = example.avatar
    limits = example.limits
    roleMarkdown = BotV2Labels.exampleRoleMarkdown(example.id)
  }

  private func createBot() {
    guard let host = targetHost else { return }
    creating = true
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let draft = BotDraft(
      name: trimmedName,
      handle: cleanedHandle.isEmpty ? nil : cleanedHandle,
      description: description.trimmingCharacters(in: .whitespacesAndNewlines),
      avatar: avatar,
      agentId: agentId,
      model: model,
      effort: effort,
      grants: grants,
      limits: limits,
      roleMarkdown: roleMarkdown
    )
    Task {
      defer { creating = false }
      do {
        let created = try await host.createBot(draft)
        if let sid = prefill?.sourceSessionId, let eid = prefill?.sourceEntryId {
          try? await host.client.answerBotChange(sid, entryId: eid, decision: .confirm, createdBotId: created.id)
        }
        dismiss()
        app.open(BotRef(hostId: host.id, botId: created.id))
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private static func deriveHandle(from name: String) -> String {
    let lowered = name.lowercased()
    let scalars = lowered.unicodeScalars.map { ch -> Character in
      if CharacterSet.alphanumerics.contains(ch) { return Character(ch) }
      return "-"
    }
    let collapsed = String(scalars)
      .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
      .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return String(collapsed.prefix(24))
  }
}
