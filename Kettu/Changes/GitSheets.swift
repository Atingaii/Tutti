import KettuKit
import SwiftUI

// The Changes page's Git writes that need more than a tap: committing chosen files, opening a pull
// request and switching or making a branch.

/// Commit to the branch: a message the host's lightweight model drafts from the ticked files, which
/// can be changed or drafted again, the files with their ticks, then Commit, and Commit and push
/// where the branch can be pushed. Nothing is staged apart: the ticked files are the commit.
struct CommitSheet: View {
  let model: ChangesModel
  /// Opened from Commit and push, which then leads.
  let andPush: Bool
  @State private var subject = ""
  @State private var details = ""
  /// The message as last drafted, so the note goes once it is changed.
  @State private var drafted: (subject: String, details: String)?
  @State private var drafting = false
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  private var status: GitStatus? { model.status }
  private var canPush: Bool { status?.pushTarget != nil }
  private var message: String {
    let body = details.trimmingCharacters(in: .whitespacesAndNewlines)
    let head = subject.trimmingCharacters(in: .whitespacesAndNewlines)
    return body.isEmpty ? head : head + "\n\n" + body
  }

  private var ready: Bool {
    !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.ticked.isEmpty && model.moving == nil
  }

  var body: some View {
    FittedSheet {
      SheetHeader(title: Text("Commit to \(status?.head.branch ?? "")"))
    } content: {
      VStack(alignment: .leading, spacing: 0) {
        field.padding(.horizontal, 16)
        draftNote.padding(.leading, 18).padding(.top, 8)
        HStack {
          Text("Files")
          Spacer()
          Text("\(model.ticked.count) of \(model.files.count) files").fontWeight(.regular)
        }
        .font(Typography.section)
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 6)
        ForEach(model.files) { file in
          Button {
            model.tick(file.path)
          } label: {
            HStack(spacing: 10) {
              TickBox(on: !model.unticked.contains(file.path))
              TickedFileRow(file: file, counts: model.uncommitted.counts(file))
            }
            .padding(.horizontal, 20)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(model.unticked.contains(file.path) ? [] : .isSelected)
        }
        HStack(spacing: 8) {
          if canPush {
            Button {
              commit(push: true)
            } label: {
              HStack(spacing: 7) {
                if model.moving == .push || model.moving == .publish {
                  ProgressView().controlSize(.small)
                } else {
                  Image(icon: .arrowUp).font(Typography.icon(16))
                }
                Text(status?.upstream == nil ? "Commit and publish branch" : "Commit and push").lineLimit(1)
              }
            }
            .buttonStyle(KettuButtonStyle(kind: andPush ? .primary : .secondary, size: .large, fill: true))
          }
          Button {
            commit(push: false)
          } label: {
            if model.moving == .commit && !andPush { ProgressView().controlSize(.small) } else { Text("Commit") }
          }
          .buttonStyle(KettuButtonStyle(kind: andPush && canPush ? .secondary : .primary, size: .large, fill: true))
        }
        .disabled(!ready)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
      }
    }
    .interactiveDismissDisabled(model.moving != nil)
    .task { await draft() }
  }

  /// The message in one field: the summary line over the description, and Draft again at its corner.
  private var field: some View {
    VStack(alignment: .leading, spacing: 6) {
      TextField("Summary", text: $subject, axis: .vertical)
        .font(Typography.scaled(16, .medium, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .lineLimit(1...3)
        .padding(.trailing, 34)
        .focused($focused)
      TextField("Description", text: $details, axis: .vertical)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(3)
        .lineLimit(1...8)
    }
    .padding(.horizontal, 12)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      Color.clear.raised(.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .overlay(alignment: .topTrailing) {
      Button {
        Task { await draft(again: true) }
      } label: {
        Group {
          if drafting { ProgressView().controlSize(.small) } else { Image(icon: .refresh).font(Typography.icon(16)) }
        }
        .foregroundStyle(Palette.iconInk)
        .frame(width: 30, height: 30)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      }
      .buttonStyle(.plain)
      .disabled(drafting || model.ticked.isEmpty)
      .padding(8)
      .accessibilityLabel("Draft the message again")
    }
  }

  @ViewBuilder private var draftNote: some View {
    let unchanged = drafted.map { $0.subject == subject && $0.details == details } ?? false
    if drafting || unchanged {
      HStack(spacing: 5) {
        Image(icon: .sparkles).font(Typography.icon(13))
        Text(drafting ? "Drafting…" : "Drafted from the ticked files")
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
  }

  /// Asks the host's lightweight model for a message; a host that cannot leaves the field to the user.
  private func draft(again: Bool = false) async {
    guard again || subject.isEmpty, !model.ticked.isEmpty else { return }
    drafting = true
    defer { drafting = false }
    guard let text = try? await model.draftMessage() else { return }
    let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    let head = String(parts.first ?? "").trimmingCharacters(in: .whitespaces)
    let body = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
    subject = head
    details = body
    drafted = (head, body)
  }

  private func commit(push: Bool) {
    let paths = model.ticked.map(\.path)
    let publish = model.status?.upstream == nil
    Task {
      guard await model.commit(message: message, paths: paths) else { return }
      if push {
        if publish { _ = await model.publish() } else { _ = await model.pushNow() }
      }
      dismiss()
    }
  }
}

/// Create pull request for the branch with the GitHub CLI on the computer, pushing first when the
/// branch has commits the remote lacks.
struct CreatePullRequestSheet: View {
  let model: ChangesModel
  @State private var title: String
  @State private var details = ""
  @State private var base: String
  @State private var draft = false
  @State private var branches: [String] = []
  @State private var busy = false
  /// The title and description as the host's lightweight model drafted them.
  @State private var drafted: PullRequestDraft?
  @State private var drafting = false
  @Environment(\.dismiss) private var dismiss

  init(model: ChangesModel) {
    self.model = model
    let status = model.status
    let suggested = Self.suggest(branch: status?.head.branch ?? "", subjects: status?.commits.map(\.subject) ?? [])
    _title = State(initialValue: suggested.title)
    _details = State(initialValue: suggested.body)
    _base = State(initialValue: status?.defaultBranch ?? "")
  }

  /// The desktop's suggestion: a lone commit's subject, else the branch's name as words over the
  /// commits' subjects, oldest first.
  static func suggest(branch: String, subjects: [String]) -> (title: String, body: String) {
    if subjects.count == 1 { return (subjects[0], "") }
    var name = branch.replacing(/^[^\/]+\//, with: "").replacing(/[-_]+/, with: " ")
      .trimmingCharacters(in: .whitespaces)
    if name.isEmpty { name = branch }
    return (
      name.prefix(1).uppercased() + name.dropFirst(), subjects.reversed().map { "- \($0)" }.joined(separator: "\n")
    )
  }

  private var unpushed: Int { model.status?.upstream?.ahead ?? 0 }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Title", text: $title)
          TextField("Description", text: $details, axis: .vertical).lineLimit(3...8)
        } footer: {
          if drafting || drafted.map({ $0.title == title && $0.body == details }) == true {
            HStack(spacing: 5) {
              Image(icon: .sparkles).font(Typography.icon(13))
              Text(drafting ? "Drafting…" : "Drafted from the branch's commits")
            }
          }
        }
        Section {
          Picker("Base", selection: $base) {
            ForEach(Array(Set(branches + [base])).filter { !$0.isEmpty }.sorted(), id: \.self) {
              Text(verbatim: $0).tag($0)
            }
          }
          .pickerStyle(.menu)
          Toggle("Open as a draft", isOn: $draft).toggleStyle(SoftToggleStyle())
        } footer: {
          FormFootnoteMark {
            footer
          }
        }
      }
      .deskForm()
      .navigationTitle("Create pull request")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
      }
      .safeAreaInset(edge: .bottom) {
        ActionPill(title: Text("Create pull request"), ink: true, height: 50, wide: true, busy: busy, action: create)
          .disabled(
            busy || title.trimmingCharacters(in: .whitespaces).isEmpty || base.isEmpty
              || base == model.status?.head.branch
          )
          .padding(.horizontal, 20)
          .padding(.bottom, 4)
      }
      .task {
        let list = try? await model.host.client.gitBranches(model.projectPath)
        branches = (list?.branches.map(\.name) ?? []).filter { $0 != model.status?.head.branch }
      }
      .task(id: base) { await draft() }
    }
    .presentationDetents([.large])
    .interactiveDismissDisabled(busy)
  }

  /// Asks the host's lightweight model for the title and description against the base, replacing
  /// the suggestion only while the user has not changed it; a host that cannot keeps the suggestion.
  private func draft() async {
    guard !base.isEmpty, base != model.status?.head.branch else { return }
    let untouched = drafted.map { $0.title == title && $0.body == details } ?? true
    guard untouched else { return }
    drafting = true
    defer { drafting = false }
    guard let draft = try? await model.host.client.gitPullRequestDraft(model.projectPath, base: base) else { return }
    guard drafted.map({ $0.title == title && $0.body == details }) ?? true else { return }
    title = draft.title
    details = draft.body
    drafted = draft
  }

  private var footer: Text {
    let commits = model.status?.commits.count ?? 0
    let counts = commits == 1 ? Text("1 commit") : Text("\(commits) commits")
    guard unpushed > 0 else { return counts }
    return Text("\(counts). Pushes first, since the branch has commits that aren't on GitHub.")
  }

  private func create() {
    busy = true
    Task {
      defer { busy = false }
      if unpushed > 0 {
        guard await model.pushNow() else { return }
      }
      if await model.createPullRequest(title: title, body: details, base: base, draft: draft) { dismiss() }
    }
  }
}

/// Switch branch: the session's branch, then the recent ones, a branch checked out in another
/// worktree dimmed; what is typed that names no branch can be made from here.
struct BranchSheet: View {
  let model: ChangesModel
  /// The branch the session's worktree works on.
  let sessionBranch: String?
  @State private var list: BranchList?
  @State private var query = ""
  @State private var naming = false
  @State private var newName = ""
  @Environment(\.dismiss) private var dismiss

  private var current: String? { model.status?.head.branch }

  var body: some View {
    NavigationStack {
      Form {
        let branches = (list?.branches ?? []).filter {
          query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
        }
        let typed = query.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, !(list?.branches ?? []).contains(where: { $0.name == typed }) {
          Section {
            Button {
              switchTo(typed, create: true)
            } label: {
              Label {
                Text("Create \(Text(verbatim: typed).fontWeight(.semibold)) from here")
              } icon: {
                Image(icon: .plus)
              }
            }
          }
        }
        if let sessionBranch, let own = branches.first(where: { $0.name == sessionBranch }) {
          Section("This session") { row(own) }
        }
        let recent = branches.filter { $0.name != sessionBranch }
        if !recent.isEmpty {
          Section {
            ForEach(recent, id: \.name) { row($0) }
          } header: {
            Text("Recent")
          } footer: {
            FormFootnoteMark {
              if let held = recent.first(where: { $0.worktree != nil && !$0.current }), let folder = held.worktree {
                Text("\(held.name) is checked out in \(folder)")
              }
            }
          }
        }
        Section {
          Button {
            newName = ""
            naming = true
          } label: {
            Label("New branch from here…", image: .plus)
          }
        }
      }
      .deskForm()
      .overlay {
        if list == nil { ProgressView() }
      }
      .searchable(
        text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find or create a branch"
      )
      .navigationTitle("Switch branch")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", image: .close) { dismiss() }
        }
      }
      .alert("New branch", isPresented: $naming) {
        TextField("Name", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
        Button("Create branch") { switchTo(newName.trimmingCharacters(in: .whitespaces), create: true) }
          .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Starts from \(current ?? "") and switches to it; uncommitted changes come along.")
      }
      .task { list = try? await model.host.client.gitBranches(model.projectPath) }
    }
    .presentationDetents([.large])
  }

  private func row(_ branch: BranchInfo) -> some View {
    let elsewhere = branch.worktree != nil && !branch.current
    return Button {
      switchTo(branch.name, create: false)
    } label: {
      HStack(spacing: 10) {
        Image(icon: .branch).font(Typography.icon(17)).foregroundStyle(.secondary).frame(
          width: Typography.iconSpace(20))
        Text(verbatim: branch.name).foregroundStyle(Palette.ink).lineLimit(1)
        if branch.name == model.status?.defaultBranch {
          Text("default").font(.subheadline).foregroundStyle(.secondary)
        } else if elsewhere {
          Text("in a worktree").font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if branch.current {
          Image(icon: .check).font(Typography.icon(17)).foregroundStyle(Palette.control)
        }
      }
      // A List row's button tints its label; branches read as text.
      .foregroundStyle(Palette.ink)
      .opacity(elsewhere ? 0.45 : 1)
    }
    .disabled(elsewhere || branch.current || model.moving != nil)
  }

  private func switchTo(_ name: String, create: Bool) {
    guard !name.isEmpty else { return }
    Task {
      if await model.switchBranch(name, create: create) { dismiss() }
    }
  }
}
