import KettuKit
import SwiftUI

/// A new Bot on one page: what it starts from, who it is, what it runs on and what it can touch.
/// Everything else has a setting of its own once it is there.
struct NewBotPage: View {
  let hostId: String?
  let prefill: NewBotRoute.Prefill?

  @Environment(AppModel.self) private var app

  /// Shows the services an account can be connected from, in place of a Bot made here.
  @State private var connecting = false
  /// The example it starts from; nil for a blank one or one that was suggested.
  @State private var example: BotExampleSpec?
  @State private var namedByUser = false
  @State private var picturePicked = false
  @State private var home: String
  @State private var name: String
  @State private var avatar: BotAvatar
  @State private var agentId: String
  @State private var model: String?
  @State private var effort: String?
  @State private var grants: [BotGrant]
  @State private var role: String
  @State private var picking = false
  @State private var writing = false
  @State private var adding = false
  @State private var creating = false
  @State private var failure: String?
  @FocusState private var naming: Bool

  init(hostId: String?, prefill: NewBotRoute.Prefill? = nil) {
    self.hostId = hostId
    self.prefill = prefill
    _home = State(initialValue: hostId ?? "")
    _name = State(initialValue: prefill?.name ?? "")
    _avatar = State(initialValue: prefill?.avatar ?? .preset(preset: .fox, palette: .fox))
    _agentId = State(initialValue: prefill?.agentId ?? "")
    _model = State(initialValue: prefill?.model)
    _effort = State(initialValue: prefill?.effort)
    _grants = State(initialValue: prefill?.grants ?? [])
    _role = State(initialValue: prefill?.roleMarkdown ?? "")
  }

  private var host: HostModel? {
    if !home.isEmpty { return app.host(home) }
    return app.hosts.first { $0.state.isConnected } ?? app.hosts.first
  }

  private var online: Bool { host?.state.isConnected == true }
  private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  /// What the chosen agent is called by the computer: the one picked, else its first.
  private var agent: String { agentId.isEmpty ? host?.botAgentChoices.first?.id ?? "claude-code" : agentId }

  var body: some View {
    Form {
      if prefill == nil {
        Section {
          Segmented(selection: $connecting, options: [false, true]) {
            $0 ? Text("Connect an account") : Text("Make it in Tutti")
          }
          .formBareRow()
        }
      }
      if connecting {
        Section {
          ExternalProviderRows(hostId: host?.id)
        } footer: {
          FormFootnoteMark {
            Text(
              "Its main chat opens as soon as you are connected. Talking to it here is talking to your account there.")
          }
        }
      } else {
        own
      }
    }
    .formPage(Text("New Bot"))
    .scrollDismissesKeyboard(.interactively)
    .navigationBarBackButtonHidden()
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Close", image: .close) { app.goBack() }.labelStyle(.iconOnly)
      }
      ToolbarItem(placement: .confirmationAction) {
        if !connecting {
          Button(creating ? "Creating…" : "Create", action: create)
            .disabled(trimmedName.isEmpty || !online || creating)
        }
      }
    }
    .navigationDestination(isPresented: $writing) {
      BotRoleEditor(host: host, name: trimmedName, role: role) { text in
        role = text
        return true
      }
    }
    .drawer(isPresented: $picking) {
      BotAvatarPicker(initialAvatar: avatar, botName: name) {
        picturePicked = true
        avatar = $0
      }
    }
    .drawer(isPresented: $adding) {
      if let host {
        BotAddPlacesDrawer(host: host, name: trimmedName, existing: grants) {
          grants = BotGrant.merging(grants, with: $0)
        }
      }
    }
    .task(id: "\(host?.id ?? "")/\(online)") {
      guard let host, online else { return }
      if home.isEmpty { home = host.id }
      if host.agentOptions.isEmpty { await host.refreshAgentOptions() }
      await host.refreshBotTargets()
    }
    .failureAlert($failure)
  }

  /// A Bot made here: what it starts from, who it is, what it runs on and what it can touch.
  @ViewBuilder private var own: some View {
    Section {
      if let host {
        SetPush {
          RolesPage(
            host: host, currentInstructions: role, currentName: name,
            use: { draft, starter in
              guard self.host?.id == host.id else { return }
              if trimmedName.isEmpty || (!namedByUser && prefill == nil) {
                name = draft.title.utf16.count <= 60 ? draft.title : ""
                namedByUser = false
              }
              if !picturePicked && prefill?.avatar == nil {
                avatar = starter?.avatar ?? .preset(preset: .fox, palette: .fox)
              }
              example = starter
              role = draft.body
            })
        } label: {
          SetRow(Text("Choose a template"), lead: .icon(.users)) {}
        }
        .disabled(creating)
      }
      pictureRow
      HStack(spacing: 16) {
        Text("Name").foregroundStyle(Palette.ink)
        TextField(
          "Name",
          text: Binding(
            get: { name },
            set: { next in
              namedByUser = true
              name = next
            }), prompt: Text("Such as Dev").foregroundStyle(Palette.faint)
        )
        .multilineTextAlignment(.trailing)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .focused($naming)
        .submitLabel(.done)
      }
      Button {
        writing = true
      } label: {
        HStack(spacing: 12) {
          BotRowText(Text("Bot instructions"), note: Text(verbatim: roleLine))
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    } header: {
      Text("Identity")
    }
    Section {
      if let host { homeRow(host) }
      if let host { agentRow(host) }
    } header: {
      Text("Runs on")
    }
    Section {
      ForEach(grants) { grant in place(grant) }
      Button {
        adding = true
      } label: {
        Label("Add a project, folder or computer", image: .plus).foregroundStyle(Palette.primaryInk)
      }
      .disabled(!online)
    } header: {
      Text("Can touch")
    } footer: {
      FormFootnoteMark {
        Text(
          "Optional. \(trimmedName.isEmpty ? String(localized: "It") : trimmedName) asks in the chat when it needs more. Channels, webhooks and limits can wait until later."
        )
      }
    }
  }

  private var pictureRow: some View {
    Button {
      picking = true
    } label: {
      HStack(spacing: 12) {
        Text("Picture").foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
        BotAvatarView(
          avatar: avatar, size: 30, fallbackName: name, ground: Palette.card, showStatusDot: false, quiet: true)
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var roleLine: String {
    let words = BotDisplay.roleFirstSentence(role, name: trimmedName) ?? ""
    guard !words.isEmpty else { return String(localized: "What it looks after and how it works") }
    return words.hasSuffix(".") ? String(words.dropLast()) : words
  }

  // MARK: Runs on

  @ViewBuilder private func homeRow(_ host: HostModel) -> some View {
    let art = AnyView(HostIcon(host.info, size: 20).foregroundStyle(Palette.iconInk))
    if app.hosts.count > 1 {
      BotChoiceRow(title: Text("Home computer"), art: art, value: host.displayName) {
        app.hosts.map { other in
          .row(
            other.displayName, art: HostIcon(other.info, size: 18).foregroundStyle(Palette.iconInk),
            on: other.id == host.id, disabled: !other.state.isConnected
          ) {
            guard other.id != host.id else { return }
            home = other.id
            // What was picked is another computer's: its projects, agents and models.
            grants = []
            agentId = ""
            model = nil
            effort = nil
          }
        }
      }
    } else {
      HStack(spacing: 12) {
        art.frame(width: 20, height: 20).padding(.horizontal, 1)
        Text("Home computer").foregroundStyle(Palette.ink)
        Spacer(minLength: 12)
        Text(verbatim: host.displayName).font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
      }
    }
  }

  private func agentRow(_ host: HostModel) -> some View {
    let entry = host.agentOptions.first { $0.agentId == agent }
    let models = entry?.config.first { $0.category == .model && !$0.isBoolean }
    let current = model ?? models?.stringValue
    let stops = entry?.effortOption(for: current)
    let modelName = current.map { host.modelTitle($0, agentId: agent).words } ?? host.agentName(agent)
    let effortValue = effort ?? stops?.stringValue
    let effortName = stops?.effortStops.first { $0.value == effortValue }?.name
    return BotChoiceRow(
      title: Text("Agent"), art: AnyView(AgentMark(agent, size: 20)),
      value: [modelName, effortName].compactMap(\.self).joined(separator: " · ")
    ) {
      var items: [PopItem] = host.botAgentChoices.map { choice in
        .row(choice.name, art: AgentMark(choice.id, size: 18), on: choice.id == agent) {
          guard choice.id != agent else { return }
          agentId = choice.id
          model = nil
          effort = nil
        }
      }
      let choices = models?.choices ?? []
      if !choices.isEmpty || stops?.effortStops.isEmpty == false { items.append(.line) }
      if !choices.isEmpty {
        items.append(
          .more(
            String(localized: "Model"), icon: .cpu, value: modelName,
            host.modelItems(of: agent, on: current) {
              model = $0
              effort = nil
            }))
      }
      if let steps = stops?.effortStops, !steps.isEmpty {
        items.append(
          .more(
            String(localized: "Reasoning effort"), icon: .think, value: effortName,
            steps.map { step in .row(step.name, on: step.value == effortValue) { effort = step.value } }))
      }
      return items
    }
    .truncationMode(.head)
  }

  // MARK: Can touch

  @ViewBuilder private func place(_ grant: BotGrant) -> some View {
    if let host {
      HStack(spacing: 12) {
        BotPlaceMark(grant: grant, host: host)
        BotRowText(Text(verbatim: grant.displayName), note: Text(verbatim: BotPlaces.note(grant, on: host)))
          .frame(maxWidth: .infinity, alignment: .leading)
        if let level = grant.placeLevel {
          BotAccessSwitch(level: level) { level in
            if let index = grants.firstIndex(where: { $0.id == grant.id }) { grants[index] = grant.withLevel(level) }
          }
        }
      }
      .swipeActions(edge: .trailing) {
        Button("Remove", role: .destructive) { grants.removeAll { $0.id == grant.id } }
      }
    }
  }

  // MARK: Create

  private func create() {
    guard let host else { return }
    creating = true
    // The example's handle while it keeps the example's name, with a number when another Bot has it.
    let named = example.flatMap { $0.templateName == trimmedName ? $0.defaultHandle : nil }
    let wanted = prefill?.handle ?? named ?? BotDisplay.slugifyHandle(trimmedName)
    let taken = Set(host.bots.map(\.handle))
    let handle =
      taken.contains(wanted) ? (2...99).map { "\(wanted)-\($0)" }.first { !taken.contains($0) } ?? wanted : wanted
    let summary =
      prefill?.description ?? example.flatMap { role == $0.instructions ? $0.templateNote : nil }
      ?? BotDisplay.roleFirstSentence(role, name: trimmedName) ?? ""
    let draft = BotDraft(
      name: trimmedName, handle: handle.isEmpty ? nil : handle, description: summary, avatar: avatar,
      agentId: agent, model: model, effort: effort, grants: grants,
      limits: prefill?.limits ?? example?.limits ?? .standard, roleMarkdown: role)
    Task {
      defer { creating = false }
      do {
        let created = try await host.createBot(draft)
        if let session = prefill?.sourceSessionId, let entry = prefill?.sourceEntryId {
          try? await host.client.answerBotChange(session, entryId: entry, decision: .confirm, createdBotId: created.id)
        }
        app.goBack()
        app.open(BotRef(hostId: host.id, botId: created.id))
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
