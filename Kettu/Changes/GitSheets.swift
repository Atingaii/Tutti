import KettuKit
import SwiftUI

// The Changes page's Git writes that need more than a tap: committing chosen files, opening a pull
// request and switching or making a branch.

/// A commit message, or a pull request's title and description.
struct GitMessage: Equatable {
  var title: String
  var body: String
}

extension ChangesModel {
  /// Where a sheet's text is kept in `gitDrafts`: by project and branch.
  fileprivate func draftKey(_ sheet: String) -> String { "\(sheet)\n\(projectPath)\n\(status?.head.branch ?? "")" }

  /// Keeps what was typed, and forgets text that is still what the sheet filled in.
  fileprivate func keep(_ text: GitMessage, filled: GitMessage, at key: String) {
    host.gitDrafts[key] = text == filled || text == GitMessage(title: "", body: "") ? nil : text
  }
}

/// Commit to the branch: a message the host's lightweight model drafts from the ticked files, which
/// can be changed or drafted again, the files with their ticks, then Commit, and Commit and push
/// where the branch can be pushed. Nothing is staged apart: the ticked files are the commit.
struct CommitSheet: View {
  let model: ChangesModel
  /// Opened from Commit and push, which then leads.
  let andPush: Bool
  @State private var subject = ""
  @State private var details = ""
  private struct PushFailure {
    let publish: Bool
    let message: String
  }

  /// The message as last drafted, so the note goes once it is changed.
  @State private var drafted: (subject: String, details: String)?
  @State private var drafting = false
  @State private var pushFailure: PushFailure?
  @FocusState private var focused: Bool
  @Environment(\.putAway) private var putAway

  init(model: ChangesModel, andPush: Bool) {
    self.model = model
    self.andPush = andPush
    let kept = model.host.gitDrafts[model.draftKey("commit")]
    _subject = State(initialValue: kept?.title ?? "")
    _details = State(initialValue: kept?.body ?? "")
  }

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
    VStack(alignment: .leading, spacing: 0) {
      DrawerHead(title: Text("Commit"), note: Text(verbatim: status?.head.branch ?? ""))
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
    .drawerHeight(.fit, fill: Palette.card)
    .task { await draft() }
    .onChange(of: subject) { keep() }
    .onChange(of: details) { keep() }
    .alert(
      pushFailure?.publish == true
        ? String(localized: "Committed, but couldn't publish") : String(localized: "Committed, but couldn't push"),
      isPresented: Binding(get: { pushFailure != nil }, set: { if !$0 { pushFailure = nil } })
    ) {
      Button("OK", role: .cancel) { putAway() }
    } message: {
      Text(pushFailure?.message ?? "")
    }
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

  private func keep() {
    model.keep(
      GitMessage(title: subject, body: details),
      filled: GitMessage(title: drafted?.subject ?? "", body: drafted?.details ?? ""), at: model.draftKey("commit"))
  }

  /// Asks the host's lightweight model for a message; a host that cannot leaves the field to the user.
  private func draft(again: Bool = false) async {
    guard again || (subject.isEmpty && details.isEmpty), !model.ticked.isEmpty else { return }
    drafting = true
    defer { drafting = false }
    let before = (subject: subject, details: details)
    guard let text = try? await model.draftMessage() else { return }
    // What was typed while the model was writing stays.
    guard subject == before.subject, details == before.details else { return }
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
    let key = model.draftKey("commit")
    Task {
      guard await model.commit(message: message, paths: paths) else { return }
      model.host.gitDrafts[key] = nil
      if push {
        let pushed = publish ? await model.publish() : await model.pushNow()
        guard pushed else {
          // Consume `actionError` so only this alert says the commit succeeded before the push failed.
          let fallback =
            publish
            ? String(localized: "The commit is saved on this computer. Try publishing again from Changes.")
            : String(localized: "The commit is saved on this computer. Try pushing again from Changes.")
          let reason = model.actionError
          model.actionError = nil
          pushFailure = PushFailure(publish: publish, message: reason ?? fallback)
          return
        }
      }
      putAway()
    }
  }
}

/// Create pull request for the branch with the GitHub CLI on the computer, pushing first when the
/// branch has commits the remote lacks.
struct CreatePullRequestSheet: View {
  let model: ChangesModel
  @State private var title: String
  @State private var details = ""
  /// The title and description the fields opened with.
  @State private var suggested: (title: String, body: String)
  @State private var base: String
  @State private var draft = false
  @State private var branches: [String] = []
  @State private var busy = false
  /// The title and description as the host's lightweight model drafted them.
  @State private var drafted: PullRequestDraft?
  @State private var drafting = false
  @Environment(\.putAway) private var putAway

  init(model: ChangesModel) {
    self.model = model
    let status = model.status
    let suggested = Self.suggest(branch: status?.head.branch ?? "", subjects: status?.commits.map(\.subject) ?? [])
    _suggested = State(initialValue: suggested)
    let kept = model.host.gitDrafts[model.draftKey("pullRequest")]
    _title = State(initialValue: kept?.title ?? suggested.title)
    _details = State(initialValue: kept?.body ?? suggested.body)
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

  /// The branches to choose the base from: the default one, then the others as the computer lists
  /// them, the latest commit first.
  private var bases: [String] {
    let first = model.status?.defaultBranch ?? base
    let others = branches.filter { $0 != first }
    let chosen = base == first || others.contains(base) ? [] : [base]
    return ([first] + chosen + others).filter { !$0.isEmpty }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      DrawerHead(title: Text("Create pull request"), note: footer).padding(.bottom, -14)
      VStack(alignment: .leading, spacing: 8) {
        VStack(alignment: .leading, spacing: 6) {
          TextField("Title", text: $title, axis: .vertical)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1...3)
          TextField("Description", text: $details, axis: .vertical)
            .font(Typography.scaled(15, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(3)
            .lineLimit(3...8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairlineCard()
        if drafting || drafted.map({ $0.title == title && $0.body == details }) == true {
          HStack(spacing: 5) {
            Image(icon: .sparkles).font(Typography.icon(13))
            Text(drafting ? "Drafting…" : "Drafted from the branch's commits")
          }
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .padding(.leading, 4)
        }
      }
      .padding(.horizontal, 16)
      DrawerCard {
        PickButton(
          title: Text("Base"), prompt: Text("Find a branch"),
          items: bases.map { name in .row(name, icon: .branch, on: name == base) { base = name } }
        ) {
          HStack(spacing: 8) {
            Text("Base").foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Text(verbatim: base).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
            Image(icon: .upDown).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          .font(Typography.body)
          .padding(.horizontal, 14)
          .frame(minHeight: 48)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        DrawerLine(inset: 14)
        Toggle(isOn: $draft) { Text("Open as a draft").font(Typography.body).foregroundStyle(Palette.ink) }
          .toggleStyle(.soft)
          .padding(.horizontal, 14)
          .frame(minHeight: 48)
      }
      Button(action: create) {
        if busy { ProgressView().controlSize(.small) } else { Text("Create pull request") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(
        busy || title.trimmingCharacters(in: .whitespaces).isEmpty || base.isEmpty || base == model.status?.head.branch
      )
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
    }
    .drawerHeight(.fit)
    .task {
      let list = try? await model.host.client.gitBranches(model.projectPath)
      branches = (list?.branches.map(\.name) ?? []).filter { $0 != model.status?.head.branch }
    }
    .task(id: base) { await draft() }
    .onChange(of: title) { keep() }
    .onChange(of: details) { keep() }
  }

  private func keep() {
    let filled = drafted.map { GitMessage(title: $0.title, body: $0.body) }
    model.keep(
      GitMessage(title: title, body: details),
      filled: filled ?? GitMessage(title: suggested.title, body: suggested.body), at: model.draftKey("pullRequest"))
  }

  /// Asks the host's lightweight model for the title and description against the base, replacing
  /// the suggestion only while the user has not changed it; a host that cannot keeps the suggestion.
  private func draft() async {
    // Picking another base cancels the draft on its way and starts this again.
    drafting = false
    guard !base.isEmpty, base != model.status?.head.branch else { return }
    let filled = drafted.map { (title: $0.title, body: $0.body) } ?? suggested
    guard title == filled.title, details == filled.body else { return }
    drafting = true
    defer { if !Task.isCancelled { drafting = false } }
    guard let draft = try? await model.host.client.gitPullRequestDraft(model.projectPath, base: base) else { return }
    // A cancelled request can still answer, with the draft for the base before.
    guard !Task.isCancelled, title == filled.title, details == filled.body else { return }
    title = draft.title
    details = draft.body
    drafted = draft
  }

  private var footer: Text {
    let commits = model.status?.commits.count ?? 0
    let counts = commits == 1 ? Text("1 commit") : Text("\(commits) commits")
    guard unpushed > 0 else { return counts }
    return Text("\(counts), pushed first")
  }

  private func create() {
    busy = true
    let key = model.draftKey("pullRequest")
    Task {
      defer { busy = false }
      if unpushed > 0 {
        guard await model.pushNow() else { return }
      }
      guard await model.createPullRequest(title: title, body: details, base: base, draft: draft) else { return }
      model.host.gitDrafts[key] = nil
      putAway()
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
  @Environment(\.putAway) private var putAway

  var body: some View {
    let known = list?.branches ?? []
    let typed = query.trimmingCharacters(in: .whitespaces)
    let found = known.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
    let ordered = found.filter { $0.name == sessionBranch } + found.filter { $0.name != sessionBranch }
    VStack(spacing: 12) {
      DrawerHead(title: Text("Switch branch")).padding(.bottom, -12)
      HStack(spacing: 8) {
        Image(icon: .search).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
        TextField("Find or create a branch", text: $query)
          .font(Typography.scaled(15.5, relativeTo: .callout))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 40)
      .background(Palette.selected, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .padding(.horizontal, 16)
      if list == nil {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          DrawerCard {
            if !typed.isEmpty, !known.contains(where: { $0.name == typed }) {
              DrawerRow(
                icon: .plus, title: Text("Create \(Text(verbatim: typed).fontWeight(.semibold))"), chevron: false
              ) {
                switchTo(typed, create: true)
              } trail: {
                Text("from here")
              }
              if !ordered.isEmpty { DrawerLine() }
            }
            ForEach(Array(ordered.enumerated()), id: \.element.name) { index, branch in
              if index > 0 { DrawerLine() }
              row(branch)
            }
          }
          .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
      }
    }
    .drawerHeight(.full)
    .task { list = try? await model.host.client.gitBranches(model.projectPath) }
  }

  private func row(_ branch: BranchInfo) -> some View {
    let elsewhere = branch.worktree != nil && !branch.current
    return DrawerRow(icon: .branch, title: Text(verbatim: branch.name), chevron: false) {
      switchTo(branch.name, create: false)
    } trail: {
      if branch.current {
        Image(icon: .check).font(Typography.icon(17)).foregroundStyle(Palette.control)
          .accessibilityLabel("Current")
      } else if branch.name == model.status?.defaultBranch {
        Text("default")
      } else if elsewhere {
        Text("in a worktree")
      } else if branch.name == sessionBranch {
        Text("this session")
      }
    }
    .opacity(elsewhere ? 0.45 : 1)
    .disabled(elsewhere || branch.current || model.moving != nil)
  }

  private func switchTo(_ name: String, create: Bool) {
    guard !name.isEmpty else { return }
    Task {
      if await model.switchBranch(name, create: create) { putAway() }
    }
  }
}
