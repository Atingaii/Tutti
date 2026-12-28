import KettuKit
import SwiftUI

/// Bot setup and settings share the same starter gallery and computer-specific templates.
struct RolesPage: View {
  let host: HostModel
  var currentInstructions: String = ""
  var currentName: String = ""
  var use: ((RoleDraft, BotExampleSpec?) -> Void)?
  @State private var query = ""
  @State private var category: BotExampleSpec.Group?
  @State private var preview: TemplatePreview?
  @State private var pending: TemplateAction?
  @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 136
  @Environment(\.dismiss) private var dismiss
  @State private var roles: [KettuRole]?
  @State private var reading: KettuRole?
  @State private var duplicating = false
  @State private var unsupported = false
  @State private var readError: String?
  @State private var editing: RoleEdit?
  @State private var failure: String?

  var body: some View {
    let visible = (roles ?? []).filter { matches([$0.title, $0.description, $0.ref]) }
    let custom = visible.filter { $0.origin == .user }
    let plugins = visible.filter { $0.origin != .user }
    Form {
      Section {
        SetLeadText(
          text: use == nil
            ? Text("Reuse instructions in Bots and new sessions. Editing a template leaves existing Bots unchanged.")
            : Text("Copy the instructions into this Bot. Its model, tools and access stay the same."))
      }
      if host.isMine && host.state.isConnected {
        if unsupported {
          Section { NeedsNewerKettu(host: host, icon: .user) }
        } else if let readError, roles == nil {
          Section {
            SetRow(
              Text("Couldn’t load templates"), note: Text(verbatim: readError), lead: .icon(.alertCircle),
              noteLines: nil
            ) {}
            Button("Try again") { Task { await read() } }
          }
        } else if roles == nil {
          Section { LoadingRow(host: host) }
        } else {
          if !custom.isEmpty {
            Section {
              ForEach(custom) { role in
                SetAction {
                  open(role)
                } row: {
                  SetRow(
                    Text(verbatim: role.title), note: Self.note(role.description), lead: .icon(.user),
                    value: suggested(role))
                }
                .contextMenu {
                  if use == nil {
                    Button("Duplicate", image: .copy) { open(role, copy: true) }
                  }
                }
              }
            } header: {
              SetHead(Text("My templates"), count: custom.count)
            }
          }
          if !plugins.isEmpty {
            Section {
              ForEach(plugins) { role in
                SetAction {
                  open(role, copy: true)
                } row: {
                  SetRow(Text(verbatim: role.title), note: Self.plugin(role), lead: .icon(.user)) {}
                }
                .accessibilityHint(use == nil ? Text("Makes a copy of your own") : Text("Use template"))
              }
            } header: {
              SetHead(Text("Plugin templates"), count: plugins.count)
            } footer: {
              if use == nil { FormFootnoteMark { Text("Copy one to make it your own.") } }
            }
          }
        }
      }
      starters
    }
    .disabled(reading != nil)
    .formPage(use == nil ? Text("Bot templates") : Text("Choose a template"), computer: host)
    .searchable(text: $query, prompt: Text("Search templates"))
    .toolbar {
      if reading != nil {
        ToolbarItem(placement: .topBarTrailing) { ProgressView() }
      } else if host.isMine, roles != nil, !unsupported {
        ToolbarItem(placement: .topBarTrailing) {
          Button("New template", image: .plus) { editing = RoleEdit(taken: taken) }
            .disabled(!host.state.isConnected)
        }
      }
    }
    .refreshable { await read() }
    .task(id: reading) {
      guard let item = reading else { return }
      await load(item)
    }
    .task(id: host.state.isConnected) { await follow() }
    .sheet(item: $preview, onDismiss: finishPreview) { value in
      templatePreview(value).kettuSheet()
    }
    .sheet(item: $editing) { edit in
      RoleEditor(host: host, edit: edit, currentName: currentName, currentInstructions: currentInstructions) {
        query = ""
        await read()
      }.kettuSheet()
    }
    .failureAlert($failure)
  }

  private var taken: Set<String> {
    Set((roles ?? []).compactMap { $0.ref.split(separator: ":").last.map(String.init) })
  }

  /// The agent a role suggests, by its name on the computer.
  private func suggested(_ role: KettuRole) -> Text {
    guard let id = role.suggests.agent else { return Text("Any agent") }
    return Text(verbatim: host.agentName(id))
  }

  private static func note(_ line: String) -> Text? { line.isEmpty ? nil : Text(verbatim: line) }

  private static func plugin(_ role: KettuRole) -> Text? {
    if case .plugin(_, _, let title) = role.origin { return Text(verbatim: title) }
    return nil
  }

  private func follow() async {
    guard host.isMine, host.state.isConnected else { return }
    await read()
    for await event in host.events() {
      let type = event["type"]?.stringValue
      if type == "roles.changed" || type == "plugins.changed" { await read() }
    }
  }

  private func read() async {
    guard host.isMine, host.state.isConnected else { return }
    do {
      let list = try await host.client.kettuRoles()
      try Task.checkCancellation()
      roles = list
      unsupported = false
      readError = nil
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      unsupported = true
    } catch is CancellationError {
      return
    } catch {
      if roles == nil { readError = error.localizedDescription } else { failure = error.localizedDescription }
    }
  }

  private func open(_ item: KettuRole, copy: Bool = false) {
    duplicating = copy
    reading = item
  }

  private func load(_ item: KettuRole) async {
    defer { if reading == item { reading = nil } }
    do {
      let draft = try await host.client.roleDraft(for: item)
      try Task.checkCancellation()
      guard reading == item, host.state.isConnected else { return }
      if use != nil {
        preview = TemplatePreview(draft: draft, starter: nil)
      } else {
        editing = RoleEdit(source: draft, copy: duplicating || item.origin != .user, taken: taken)
      }
    } catch is CancellationError {
      return
    } catch RoleTemplateError.changed {
      failure = String(localized: "This template changed. Choose it again.")
      await read()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func matches(_ fields: [String]) -> Bool {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(term) }
  }

  private var starters: some View {
    let shown = BotExampleSpec.all.filter { item in
      (category == nil || category == item.group)
        && matches([item.templateName, item.templateNote, item.defaultHandle, item.group.templateSection])
    }
    return Section {
      if shown.isEmpty {
        if !(roles ?? []).contains(where: { matches([$0.title, $0.description, $0.ref]) }) || category != nil {
          Text("No matching templates").foregroundStyle(Palette.ink3)
        }
      } else {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 10)], spacing: 10) {
          ForEach(shown) { item in
            Button {
              preview = TemplatePreview(draft: item.templateDraft, starter: item)
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                BotAvatarView(
                  avatar: item.avatar, size: 34, fallbackName: item.templateName, ground: Palette.card,
                  showStatusDot: false, quiet: true)
                Text(verbatim: item.templateName)
                  .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
                  .foregroundStyle(Palette.ink).lineLimit(2, reservesSpace: true)
                Text(verbatim: item.templateNote)
                  .font(Typography.facts).foregroundStyle(Palette.ink2).lineLimit(3, reservesSpace: true)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
              .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(Text("Template preview"))
          }
        }
        .formBareRow()
      }
    } header: {
      SetHead(title: Text("Starter templates")) {
        Menu {
          Picker("Pick a category", selection: $category) {
            Text("All templates").tag(nil as BotExampleSpec.Group?)
            ForEach(BotExampleSpec.Group.allCases, id: \.self) { group in
              Text(verbatim: group.templateSection).tag(Optional(group))
            }
          }
        } label: {
          HStack(spacing: 4) {
            if let category { Text(verbatim: category.templateSection) } else { Text("All templates") }
            Image(icon: .chevronDown).font(Typography.icon(12))
          }
        }
      }
    }
  }

  private struct TemplatePreview: Identifiable {
    let id = UUID()
    let draft: RoleDraft
    let starter: BotExampleSpec?
  }

  private enum TemplateAction {
    case apply(TemplatePreview)
    case customize(RoleEdit)
  }

  /// Wait for the preview to leave before opening an editor or returning to the Bot.
  private func finishPreview() {
    let action = pending
    pending = nil
    switch action {
    case .apply(let item):
      use?(item.draft, item.starter)
      dismiss()
    case .customize(let edit): editing = edit
    case nil: break
    }
  }

  private func templatePreview(_ item: TemplatePreview) -> some View {
    let draft = item.draft
    let long = draft.body.utf16.count > RoleDraft.botInstructionLimit
    let replace =
      !currentInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && currentInstructions != draft.body
    return NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 12) {
            if let starter = item.starter {
              BotAvatarView(
                avatar: starter.avatar, size: 44, fallbackName: draft.title, ground: Palette.card,
                showStatusDot: false, quiet: true)
            }
            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: draft.title).font(.headline).foregroundStyle(Palette.ink)
              if !draft.description.isEmpty {
                Text(verbatim: draft.description).font(Typography.facts).foregroundStyle(Palette.ink2)
              }
            }
          }
          Divider()
          Text(verbatim: draft.body).font(Typography.body).lineSpacing(3)
            .foregroundStyle(Palette.ink).textSelection(.enabled)
          if long, use != nil {
            Text("Shorten the template to 20,000 characters to use it in a Bot.").foregroundStyle(Palette.danger)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
      }
      .navigationTitle(Text("Template preview"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", image: .close) { preview = nil }.labelStyle(.iconOnly)
        }
        if host.isMine, host.state.isConnected, roles != nil, !unsupported {
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              if let starter = item.starter {
                pending = .customize(RoleEdit(starter: starter, taken: taken))
              } else {
                pending = .customize(RoleEdit(source: draft, copy: true, taken: taken))
              }
              preview = nil
            } label: {
              if item.starter == nil { Text("Duplicate") } else { Text("Customize") }
            }
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if use != nil {
          VStack(spacing: 10) {
            Divider()
            Button {
              pending = .apply(item)
              preview = nil
            } label: {
              Group {
                if replace { Text("Replace instructions") } else { Text("Use template") }
              }.frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(long)
            .padding(.horizontal, 20).padding(.bottom, 10)
          }
          .background(Palette.card)
        }
      }
    }.background(Palette.card)
  }
}

/// What a role's editor opens on: one of the owner's, a copy, a starter or a blank one.
struct RoleEdit: Identifiable {
  let id = UUID()
  /// The file it edits; nil while it makes a new one.
  var slug: String?
  var draft: RoleDraft
  let taken: Set<String>

  init(taken: Set<String>) {
    draft = RoleDraft(slug: "", title: "", body: "")
    self.taken = taken
  }

  init(source: RoleDraft, copy: Bool, taken: Set<String>) {
    if copy {
      draft = RoleDraft(
        slug: "", title: String(localized: "\(source.title) (Copy)"), description: source.description,
        suggests: source.suggests, needs: source.needs, body: source.body)
    } else {
      slug = source.slug
      draft = source
    }
    self.taken = taken
  }

  init(starter: BotExampleSpec, taken: Set<String>) {
    draft = starter.templateDraft
    self.taken = taken
  }
}

/// A role's editor: its name, the agent it suggests, what it needs and its instructions.
private struct RoleEditor: View {
  let host: HostModel
  let edit: RoleEdit
  let currentName: String
  let currentInstructions: String
  let saved: () async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var draft: RoleDraft
  @State private var library: MarketSettings?
  @State private var saving = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  init(
    host: HostModel, edit: RoleEdit, currentName: String, currentInstructions: String, saved: @escaping () async -> Void
  ) {
    self.host = host
    self.edit = edit
    self.currentName = currentName
    self.currentInstructions = currentInstructions
    self.saved = saved
    _draft = State(initialValue: edit.draft)
  }

  private var title: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var bytes: Int { draft.body.utf8.count }
  private var ready: Bool {
    !title.isEmpty && title.utf16.count <= 100 && draft.description.utf16.count <= 500
      && !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && bytes <= RoleDraft.maxBodyBytes && (edit.slug == nil || draft != edit.draft)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SetField(Text("Name"), prompt: Text("Code Reviewer"), text: $draft.title)
          SetField(Text("In one line"), text: $draft.description)
          if draft.body.isEmpty && edit.slug == nil
            && !currentInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          {
            Button("Fill from current Bot") {
              if draft.title.isEmpty { draft.title = currentName }
              draft.body = currentInstructions
            }
          }
        }
        runsWith
        Section {
          TextField(
            "Role instructions", text: $draft.body,
            prompt: Text("Who it is, what it looks at first, and how it answers").foregroundStyle(Palette.faint),
            axis: .vertical
          )
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
          .lineLimit(8...)
          .lineSpacing(2)
        } header: {
          SetHead(title: Text("Role instructions")) {
            let used = (Double(bytes) / 1024).formatted(.number.precision(.fractionLength(1)))
            Text(verbatim: "\(used) / 32 KiB")
              .fontWeight(.regular).monospacedDigit()
              .foregroundStyle(bytes > RoleDraft.maxBodyBytes ? Palette.danger : Palette.faint)
          }
        }
        if let slug = edit.slug {
          Section { SetDanger(title: Text("Delete template")) { askRemove(slug) } }
        }
      }
      .formPage(edit.slug == nil ? Text("New template") : Text(verbatim: title))
      .scrollDismissesKeyboard(.interactively)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save", action: save).disabled(!ready || saving)
        }
      }
    }
    .interactiveDismissDisabled(draft != edit.draft)
    .confirmation($confirm)
    .failureAlert($failure)
    .task { library = try? await host.client.marketplace() }
  }

  // MARK: Runs with

  private var agent: AgentStatus? {
    guard let id = draft.suggests.agent else { return nil }
    return host.setUpAgents.first { $0.id == id } ?? host.setUpAgents.first { AgentMark.harness($0.id) == id }
  }

  private var options: AgentOptions? { host.agentOptions.first { $0.agentId == agent?.id } }

  private var runsWith: some View {
    Section {
      SetMenu(
        Text("Suggested agent"), lead: agent.map { .agent($0.id) } ?? .icon(.robot),
        value: draft.suggests.agent.map { Text(verbatim: host.agentName($0)) } ?? Text("Any agent")
      ) {
        [.row(String(localized: "Any agent"), icon: .robot, on: draft.suggests.agent == nil) { pick(nil) }, .line]
          + host.setUpAgents.map { one in
            .row(one.name, art: AgentMark(one.id, size: 20), on: one.id == draft.suggests.agent) { pick(one.id) }
          }
      }
      if let agent, options?.config.first(where: { $0.category == .model })?.choices?.isEmpty == false {
        SetMenu(
          Text("Suggested model"), lead: .icon(.cpu),
          value: draft.suggests.model.map { id in
            Text(verbatim: host.modelTitle(id, agentId: agent.id).words)
          } ?? Text("Agent default"), cut: .head
        ) {
          [.row(String(localized: "Agent default"), on: draft.suggests.model == nil) { draft.suggests.model = nil }]
            + host.modelItems(of: agent.id, on: draft.suggests.model) { draft.suggests.model = $0 }
        }
      }
      if let levels {
        SetMenu(
          Text("Reasoning effort"), lead: .icon(.think),
          value: draft.suggests.effort.map { id in
            Text(verbatim: levels.first { $0.value == id }?.name ?? id.capitalized)
          } ?? Text("Model default")
        ) {
          [.row(String(localized: "Model default"), on: draft.suggests.effort == nil) { draft.suggests.effort = nil }]
            + levels.map { level in
              .row(level.name, on: level.value == draft.suggests.effort) { draft.suggests.effort = level.value }
            }
        }
      }
      SetPush {
        RoleNeedsPage(
          title: Text("Skills it needs"), known: library?.skills.map(\.name) ?? [], prompt: "code-review",
          chosen: $draft.needs.skills)
      } label: {
        SetRow(Text("Skills it needs"), lead: .icon(.puzzle), value: Self.count(draft.needs.skills))
      }
      SetPush {
        RoleNeedsPage(
          title: Text("MCP servers it needs"), known: library?.mcp.map(\.name) ?? [], prompt: "github",
          chosen: $draft.needs.mcp)
      } label: {
        SetRow(Text("MCP servers it needs"), lead: .icon(.mcp), value: Self.count(draft.needs.mcp))
      }
    } header: {
      Text("Runs with")
    }
  }

  /// The efforts of the suggested model, or of the one the agent runs without one. An effort already
  /// suggested keeps its row while they are not known.
  private var levels: [ConfigOption.Choice]? {
    let model = draft.suggests.model ?? options?.config.first { $0.category == .model }?.stringValue
    let option = model.flatMap { options?.levels?[$0] } ?? options?.config.first { $0.category == .thoughtLevel }
    if let choices = option?.choices, !choices.isEmpty { return choices }
    return draft.suggests.effort == nil ? nil : []
  }

  private static func count(_ list: [String]) -> Text {
    list.isEmpty ? Text("None") : Text(list.count, format: .number)
  }

  /// Another agent has its own models, so a model picked for the last one goes.
  private func pick(_ id: String?) {
    guard draft.suggests.agent != id else { return }
    draft.suggests = RoleSuggests(agent: id)
  }

  // MARK: Actions

  private func save() {
    saving = true
    var next = draft
    next.title = title
    next.description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
    if next.slug.isEmpty { next.slug = RoleDraft.slug(for: title, taken: edit.taken) }
    Task {
      defer { saving = false }
      do {
        try await host.client.saveRole(next)
        await saved()
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func askRemove(_ slug: String) {
    confirm = Confirmation(
      title: String(localized: "Delete “\(edit.draft.title)”?"),
      message: String(
        localized:
          "Its file is removed from \(host.displayName). Sessions using it keep its name until you switch them."),
      action: String(localized: "Delete")
    ) {
      Task {
        do {
          try await host.client.deleteRole(slug, version: edit.draft.version)
          await saved()
          dismiss()
        } catch {
          failure = error.localizedDescription
        }
      }
    }
  }
}

/// The skills or servers a role needs: picked from those on the computer, or typed by name.
private struct RoleNeedsPage: View {
  let title: Text
  let known: [String]
  let prompt: String
  @Binding var chosen: [String]
  @State private var typed = ""

  var body: some View {
    let names = known + chosen.filter { !known.contains($0) }
    Form {
      if !names.isEmpty {
        Section {
          ForEach(names, id: \.self) { name in
            let on = chosen.contains(name)
            Button {
              if on { chosen.removeAll { $0 == name } } else { chosen.append(name) }
            } label: {
              SetRow(Text(verbatim: name)) { SetPick(on: on) }
            }
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        } footer: {
          FormFootnoteMark { Text("Tutti checks they are there before a session starts with this role.") }
        }
      }
      Section {
        SetField(name: Text("By name"), prompt: Text(verbatim: prompt), text: $typed, mono: true) {
          Button("Add", action: add)
            .buttonStyle(.secondary(.small))
            .disabled(name.isEmpty)
        }
        .onSubmit(add)
      }
    }
    .formPage(title)
  }

  private var name: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func add() {
    guard !name.isEmpty else { return }
    if !chosen.contains(name) { chosen.append(name) }
    typed = ""
  }
}
