import KettuKit
import SwiftUI

/// A Home row's long-press menu, as the desktop's session menu has it: Stop while it runs, then
/// pin, read state, rename and notifications, fork and New sub-session, its pull request, the
/// resume command and the session ID, the archives and Delete last.
struct HomeSessionMenu: View {
  let host: HostModel
  let summary: SessionSummary
  /// Sessions hang under it: Archive all and Archive only this session stand side by side.
  let hasKids: Bool
  let rename: () -> Void
  let archive: () -> Void
  let delete: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @Environment(\.openURL) private var openURL

  var body: some View {
    if summary.isBotWork, let botRef = summary.bot, let resolved = app.resolveBot(for: botRef, fallbackHost: host) {
      Section {
        Button {
          app.open(BotRef(hostId: resolved.host.id, botId: resolved.bot.id))
        } label: {
          Label("Open Bot chat", image: .bot)
        }
      }
    }
    if summary.working {
      Section {
        Button {
          host.stop(summary.id)
        } label: {
          Label("Stop", image: .stop)
        }
      }
    }
    Section {
      // The computer pins and archives only top-level user sessions; sub-sessions and read-only bot_work cannot be pinned.
      if summary.parentId == nil && !summary.isBotWork {
        PinSystemMenuItem(
          target: PinPickerTarget(subject: .session(host, summary)), disabled: !host.state.isConnected)
      }
      Button {
        host.markUnread(summary.id, summary.attention != .unread)
      } label: {
        Label {
          summary.attention == .unread ? Text("Mark as read") : Text("Mark as unread")
        } icon: {
          Image(icon: summary.attention == .unread ? .circle : .inbox)
        }
      }
      FollowMenuItem(subject: .session(hostId: host.id, sessionId: summary.id))
      if !summary.isBotWork {
        Button(action: rename) {
          Label("Rename…", image: .edit)
        }
      }
      if let muted = NotificationsModel.shared.states[host.id]?.choices.muted.contains(summary.id) {
        Button {
          Task { try? await NotificationsModel.shared.setMuted(!muted, session: summary.id, on: host) }
        } label: {
          Label {
            muted ? Text("Unmute notifications") : Text("Mute notifications")
          } icon: {
            Image(icon: muted ? .bell : .bellOff)
          }
        }
      }
    }
    Section {
      Button {
        Task {
          if let id = await host.fork(summary.id) {
            app.open(SessionRef(hostId: host.id, sessionId: id), regular: splitCanDockColumns)
          }
        }
      } label: {
        Label("Fork", image: .gitFork)
      }
      if !summary.isBotWork {
        Button {
          app.open(.newSubSession(SessionRef(hostId: host.id, sessionId: summary.id)))
        } label: {
          Label("New sub-session", image: .subsession)
        }
      }
    }
    let pr = summary.pr.flatMap { pr in URL(string: pr.url).map { (pr.number, $0) } }
    let resume = ResumeCommand.of(summary)
    // A prepared session has had no first message yet, so it has no ID to hand on.
    let started = summary.prepared == nil
    if pr != nil || resume != nil || started {
      Section {
        if let (number, url) = pr {
          Button {
            openURL(url)
          } label: {
            Label("Pull request #\(String(number))", image: .pr)
          }
        }
        if let resume {
          Button {
            UIPasteboard.general.string = resume
          } label: {
            Label("Copy resume command", image: .terminal)
          }
        }
        if started {
          Button {
            app.copySessionID(summary.copyableID)
          } label: {
            Label("Copy session ID", image: .copy)
          }
        }
      }
    }
    Section {
      if summary.parentId == nil {
        if hasKids {
          Button(action: archive) {
            Label("Archive all", image: .archive)
          }
          Button {
            archiveOnly(app: app, host: host, summary: summary)
          } label: {
            Label("Archive only this session", image: .doc)
          }
        } else {
          Button(action: archive) {
            Label("Archive", image: .archive)
          }
        }
      }
      Button("Delete…", image: .trash, role: .destructive, action: delete)
        .destructiveMenuIcon()
    }
  }
}

extension SessionSummary {
  /// The ID the desktop copies, which session tools take: the agent's own once it is known.
  var copyableID: String { acpSessionId ?? id }
}

extension AppModel {
  /// Copies a session ID from a menu that closes on the pick, and says so.
  func copySessionID(_ id: String) {
    UIPasteboard.general.string = id
    toast = Toast(message: String(localized: "Copied the session ID"), action: String(localized: "OK")) {}
  }
}

/// A session in an archive confirm sheet, with what it runs.
struct ArchiveSessionRow: View {
  let host: HostModel
  let session: SessionSummary
  let work: RunningWork?

  var body: some View {
    HStack(spacing: 10) {
      Bubble(size: 24) { AgentMark(session.agentId, size: 13) }
        .overlay(alignment: .bottomTrailing) {
          if session.working { TypingBadge(live: true).scaleEffect(0.8).offset(x: 6, y: 4) }
        }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: session.shownTitle).font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink).lineLimit(1)
        line.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .frame(minHeight: 52)
  }

  /// "Running pnpm bench", "Running", or "Idle · finished 4 min ago".
  private var line: Text {
    if let command = work?.commands.first {
      return Text("Running \(Text(verbatim: command).font(Typography.mono(12.5, relativeTo: .caption)))")
    }
    if session.working || work?.turn == true { return Text("Running") }
    let updatedAt = host.clock.local(session.updatedAt)
    if Date.now.timeIntervalSince1970 * 1000 - updatedAt < 60_000 { return Text("Idle") }
    let ago = RelativeTime.short(updatedAt)
    return Text("Idle · finished \(ago) ago")
  }
}

/// Archives a session and leaves what hangs under it in the list, with Undo. A host before 0.1.13
/// takes no choice and archives the whole tree.
@MainActor func archiveOnly(app: AppModel, host: HostModel, summary: SessionSummary) {
  app.archive(host, summary, subSessions: false)
}

extension HostModel {
  /// Stops a session's turn.
  func stop(_ id: String) {
    Task {
      do { try await client.cancel(id) } catch { actionError = words(for: error) }
    }
  }

  /// The sessions the user started under a session, at any depth, oldest first.
  func subSessions(of id: String) -> [SessionSummary] {
    var out: [SessionSummary] = []
    var queue = [id]
    var seen: Set<String> = [id]
    while !queue.isEmpty {
      let parent = queue.removeFirst()
      let kids = summaries.values.filter { $0.parentId == parent && $0.archivedAt == nil }
        .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
      for kid in kids where seen.insert(kid.id).inserted {
        if kid.origin == .user { out.append(kid) }
        queue.append(kid.id)
      }
    }
    return out
  }
}

/// A swipe action as a round light button: the color's tint with the icon in the color.
struct SwipeButton: View {
  let title: Text
  let icon: ImageResource
  let color: Color
  let action: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button(action: action) {
      SwiftUI.Label {
        title
      } icon: {
        tinted
      }
    }
    .tint(color.opacity(scheme == .dark ? 0.22 : 0.13))
    .labelStyle(.iconOnly)
  }

  /// The system draws a swipe action's icon white; an original-colored image keeps the color.
  private var tinted: Image {
    let name = ImageResource.iconNames[icon] ?? ""
    let config = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
    let resolved = UIColor(color).resolvedColor(
      with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
    guard
      let image = UIImage(named: name, in: nil, with: config)?.withTintColor(resolved, renderingMode: .alwaysOriginal)
    else { return Image(icon: icon) }
    return Image(uiImage: image)
  }
}

extension View {
  /// Asks for a session's new title.
  func renameSessionAlert(isPresented: Binding<Bool>, host: HostModel, summary: SessionSummary) -> some View {
    modifier(RenameSessionAlert(isPresented: isPresented, host: host, summary: summary))
  }
}

private struct RenameSessionAlert: ViewModifier {
  @Binding var isPresented: Bool
  let host: HostModel
  let summary: SessionSummary
  @State private var title = ""

  func body(content: Content) -> some View {
    content
      .alert("Rename session", isPresented: $isPresented) {
        TextField("Title", text: $title)
        Button("Cancel", role: .cancel) {}
        Button("Rename") {
          let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
          Task {
            do { try await host.client.rename(summary.id, title: text.isEmpty ? nil : text) } catch {
              host.actionError = host.words(for: error)
            }
          }
        }
      }
      .onChange(of: isPresented) { _, now in if now { title = summary.title ?? "" } }
  }
}

/// Archiving a session while it, or a session under it, still runs.
struct ArchiveAsk: Identifiable {
  let host: HostModel
  let summary: SessionSummary
  let kids: [SessionSummary]
  var id: String { summary.id }
}

extension ArchiveAsk {
  /// Nil when archiving the session stops nothing that runs, so it needs no question.
  @MainActor init?(host: HostModel, stopping summary: SessionSummary) {
    let kids = host.subSessions(of: summary.id)
    guard ArchiveStake(summary, subSessions: kids).asks else { return nil }
    self.init(host: host, summary: summary, kids: kids)
  }
}

/// The confirm sheet before archiving stops work. With sub-sessions: each one with what it runs, a
/// warning, then Archive only this, Stop and archive all and Cancel. Without: the warning, then
/// Stop and archive and Cancel.
struct ArchiveSheet: View {
  let ask: ArchiveAsk
  /// Called once the session is archived, by either button.
  var archived: () -> Void = {}
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var work: [String: RunningWork] = [:]

  var body: some View {
    if ask.kids.isEmpty { alone } else { tree }
  }

  private var title: some View {
    Text("Archive \u{201C}\(ask.summary.shownTitle)\u{201D}?")
      .font(Typography.scaled(20, .semibold, relativeTo: .title3))
      .foregroundStyle(Palette.ink)
      .lineLimit(2)
      .padding(.horizontal, 20)
      .padding(.top, 28)
  }

  /// What archiving stops that Undo does not bring back.
  private var warning: Text {
    let stake = ArchiveStake(ask.summary, subSessions: ask.kids)
    if !stake.own {
      return Text("Archiving all stops what the sub-sessions are running, and Undo does not bring it back.")
    }
    if stake.subSessions {
      return Text(
        "Archiving stops what this session is running, and archiving all stops the sub-sessions too. Undo does not bring it back."
      )
    }
    return Text("Archiving stops what this session is running, and Undo does not bring it back.")
  }

  /// The session by itself, while its own turn runs.
  private var alone: some View {
    VStack(alignment: .leading, spacing: 0) {
      title
      Banner(tone: .warn, icon: .alert) {
        warning.fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 20)
      .padding(.top, 14)
      VStack(spacing: 8) {
        Button {
          app.archive(ask.host, ask.summary)
          dismiss()
          archived()
        } label: {
          Text("Stop and archive")
        }
        .buttonStyle(.danger(.large, fill: true))
        Button("Cancel") { dismiss() }
          .buttonStyle(.ghost(.large, fill: true))
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
      Spacer(minLength: 0)
    }
    .presentationDetents([.medium, .large])
    .kettuSheet()
  }

  private var tree: some View {
    VStack(alignment: .leading, spacing: 0) {
      title
      Text("It has \(ask.kids.count) sub-sessions:")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 20)
        .padding(.top, 14)
      VStack(spacing: 0) {
        ForEach(Array(ask.kids.enumerated()), id: \.element.id) { index, kid in
          ArchiveSessionRow(host: ask.host, session: kid, work: work[kid.id])
            .overlay(alignment: .top) {
              if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
            }
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 2)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .padding(.horizontal, 20)
      .padding(.top, 8)
      Banner(tone: .warn, icon: .alert) {
        warning.fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 20)
      .padding(.top, 12)
      VStack(spacing: 8) {
        Button {
          archiveOnly(app: app, host: ask.host, summary: ask.summary)
          dismiss()
          archived()
        } label: {
          Text("Archive only this")
        }
        .buttonStyle(.secondary(.large, fill: true))
        Button {
          app.archive(ask.host, ask.summary)
          dismiss()
          archived()
        } label: {
          Text("Stop and archive all")
        }
        .buttonStyle(.danger(.large, fill: true))
        Button("Cancel") { dismiss() }
          .buttonStyle(.ghost(.large, fill: true))
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
      Spacer(minLength: 0)
    }
    .presentationDetents([.medium, .large])
    .kettuSheet()
    .task {
      let ids = ask.kids.map(\.id)
      guard let found = try? await ask.host.client.runningWork(ids) else { return }
      work = Dictionary(found.map { ($0.sessionId, $0) }, uniquingKeysWith: { a, _ in a })
    }
  }
}
