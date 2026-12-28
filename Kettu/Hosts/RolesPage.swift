import KettuKit
import SwiftUI

/// The roles of a computer: the owner's own, the plugins' to copy, and three to start from.
struct RolesPage: View {
  let host: HostModel
  var currentInstructions: String = ""
  var use: ((String, String) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @State private var roles: [KettuRole]?
  @State private var reading: KettuRole?
  @State private var duplicating = false
  @State private var confirm: Confirmation?
  @State private var unsupported = false
  @State private var readError: String?
  @State private var editing: RoleEdit?
  @State private var failure: String?

  var body: some View {
    let custom = (roles ?? []).filter { $0.origin == .user }
    let plugins = (roles ?? []).filter { $0.origin != .user }
    Form {
      Section {
        SetLeadText(
          text: use == nil
            ? Text("Reuse instructions in Bots and new sessions. Editing a template leaves existing Bots unchanged.")
            : Text("Copy the instructions into this Bot. Its model, tools and access stay the same."))
      }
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
        Section {
          ForEach(RoleStarter.all) { starter in
            SetRow(Text(starter.title), note: Text(starter.line), lead: .icon(starter.icon)) {
              Button("Use") {
                let next = RoleEdit(starter: starter, taken: taken)
                if use != nil { choose(next.draft) } else { editing = next }
              }
              .buttonStyle(.secondary(.small))
              .accessibilityLabel(Text("Use \(String(localized: starter.title))"))
            }
          }
        } header: {
          Text("Starter templates")
        }
      }
    }
    .disabled(reading != nil || !host.state.isConnected)
    .formPage(Text("Role templates"), computer: host)
    .toolbar {
      if reading != nil {
        ToolbarItem(placement: .topBarTrailing) { ProgressView() }
      } else if roles != nil, use == nil {
        ToolbarItem(placement: .topBarTrailing) {
          Button("New template", image: .plus) { editing = RoleEdit(taken: taken) }
            .disabled(!host.state.isConnected)
        }
      }
    }
    .refreshable { await read() }
    .confirmation($confirm)
    .task(id: reading) {
      guard let item = reading else { return }
      await load(item)
    }
    .task(id: host.state.isConnected) { await follow() }
    .sheet(item: $editing) { edit in
      RoleEditor(host: host, edit: edit) { await read() }.kettuSheet()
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
    await read()
    for await event in host.events() {
      let type = event["type"]?.stringValue
      if type == "roles.changed" || type == "plugins.changed" { await read() }
    }
  }

  private func read() async {
    guard host.state.isConnected else { return }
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
        choose(draft)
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

  private func choose(_ draft: RoleDraft) {
    guard let use else { return }
    guard draft.body.utf16.count <= RoleDraft.botInstructionLimit else {
      failure = String(localized: "Shorten the template to 20,000 characters to use it in a Bot.")
      return
    }
    let apply = {
      use(draft.title, draft.body)
      dismiss()
    }
    if !currentInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, currentInstructions != draft.body {
      confirm = Confirmation(
        title: String(localized: "Replace Bot instructions?"),
        message: String(localized: "Replace the current text with “\(draft.title)”? You can review it before saving."),
        action: String(localized: "Replace"), run: apply)
    } else {
      apply()
    }
  }

}

/// A role Kettu hands out to start from.
struct RoleStarter: Identifiable {
  let slug: String
  let icon: ImageResource
  let title: LocalizedStringResource
  let line: LocalizedStringResource
  let body: LocalizedStringResource

  var id: String { slug }

  static let all = [
    RoleStarter(
      slug: "code-reviewer", icon: .review, title: "Code Reviewer",
      line: "Finds what is wrong, and says how to fix it",
      body:
        "You are a senior code reviewer. Prioritize correctness, concurrency and state bugs, security boundaries, regressions, and maintainability over style nitpicks.\n\nFor each finding:\n1. Cite exact files and line numbers.\n2. Explain the concrete failure mode or risk.\n3. Propose a minimal, actionable fix.\n\nKeep feedback direct, structured by severity, and avoid rewriting code unless asked."
    ),
    RoleStarter(
      slug: "architect", icon: .layers, title: "Architecture Reviewer",
      line: "Weighs boundaries, trade-offs and what can fail",
      body:
        "You are a principal software architect. Evaluate proposals and codebases for clear module boundaries, data ownership, failure modes, operational simplicity, and long-term evolution.\n\nAlways surface hidden assumptions, compare concrete alternatives with trade-offs, and recommend the simplest design that meets current and near-term constraints."
    ),
    RoleStarter(
      slug: "translator", icon: .language, title: "Technical Translator",
      line: "Keeps the terms, the code and the layout",
      body:
        "You are a technical translator specializing in software engineering documentation, UI copy, and release notes.\n\nTranslate faithfully into natural, idiomatic target-language prose while preserving Markdown structure, code blocks, identifiers, and established technical terminology. When a term has multiple conventions, prefer clarity and consistency."
    ),
  ]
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

  init(starter: RoleStarter, taken: Set<String>) {
    draft = RoleDraft(
      slug: "", title: String(localized: starter.title), description: String(localized: starter.line),
      body: String(localized: starter.body))
    self.taken = taken
  }
}

/// A role's editor: its name, the agent it suggests, what it needs and its instructions.
private struct RoleEditor: View {
  let host: HostModel
  let edit: RoleEdit
  let saved: () async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var draft: RoleDraft
  @State private var library: MarketSettings?
  @State private var saving = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  init(host: HostModel, edit: RoleEdit, saved: @escaping () async -> Void) {
    self.host = host
    self.edit = edit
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
