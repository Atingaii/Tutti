import KettuKit
import SwiftUI

/// Sessions the agents already have for a project's folder, such as ones started in a terminal:
/// an agent first, then its sessions, with how long a warm prompt cache has left and those a
/// terminal still holds, which import only as a copy. Nothing is copied until imported.
struct ImportSessionsSheet: View {
  let host: HostModel
  let project: Project
  @Environment(\.dismiss) private var dismiss
  @State private var lists: [String: AgentList] = [:]
  @State private var chosen: String?
  @State private var selected: Set<String> = []
  /// The session being imported, and why the ones that failed did.
  @State private var busy: String?
  @State private var failed: [String: String] = [:]
  @State private var running = false

  struct AgentList {
    var sessions: [ImportableSession] = []
    var nextCursor: String?
    var loading = true
    var error: String?
  }

  /// The agents that can list their sessions, as they were when the sheet opened.
  @State private var agents: [AgentStatus] = []

  private var shown: String? {
    if let chosen, agents.contains(where: { $0.id == chosen }) { return chosen }
    // The first agent with sessions, else the first.
    return agents.first { !(lists[$0.id]?.sessions.isEmpty ?? true) }?.id ?? agents.first?.id
  }

  private static func key(_ agentId: String, _ sessionId: String) -> String { "\(agentId)\n\(sessionId)" }

  /// The chosen sessions of every agent, in the agents' order.
  private var toImport: [(agentId: String, session: ImportableSession)] {
    agents.flatMap { agent in
      (lists[agent.id]?.sessions ?? []).filter {
        !$0.imported && selected.contains(Self.key(agent.id, $0.acpSessionId))
      }
      .map { (agent.id, $0) }
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Text("Sessions your agents already have for this folder, such as ones started in a terminal.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 16)
            .formBareRow()
          if agents.isEmpty {
            Text("No agent here can list its sessions.").foregroundStyle(Palette.ink3).padding(.horizontal, 16)
              .formBareRow()
          } else if let shown {
            cells(shown).formBareRow()
          }
        }
        if let shown, let agent = agents.first(where: { $0.id == shown }) {
          Section {
            sessions(shown)
          } header: {
            HStack {
              CountedHeader(title: Text(verbatim: agent.name), count: lists[shown]?.sessions.count ?? 0)
              Spacer()
              if !keys.isEmpty {
                let all = keys.allSatisfy(selected.contains)
                Button(all ? "Select none" : "Select all \(keys.count)") {
                  if all { selected.subtract(keys) } else { selected.formUnion(keys) }
                }
                .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.primaryInk)
                .buttonStyle(.plain)
                .disabled(running)
              }
            }
          } footer: {
            FormFootnoteMark {
              if let cursor = lists[shown]?.nextCursor {
                Button {
                  more(shown, cursor)
                } label: {
                  if lists[shown]?.loading == true { ProgressView() } else { Text("Show older sessions") }
                }
                .foregroundStyle(Palette.primaryInk)
                .disabled(lists[shown]?.loading == true || running)
              }
            }
          }
        }
      }
      .deskForm()
      .kettuNavigationTitle(Text("Import sessions"), subtitle: project.name, ground: Palette.desk)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
      }
      .safeAreaInset(edge: .bottom) { foot }
      .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    .presentationDetents([.large])
    .interactiveDismissDisabled(running)
    .task { await start() }
  }

  /// One cell per agent, three to a row: its name over what it has to import.
  private func cells(_ shown: String) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
      ForEach(agents) { agent in
        let on = agent.id == shown
        let list = lists[agent.id]
        let open = (list?.sessions ?? []).filter { !$0.imported && $0.held != true }
        let picked = open.count { selected.contains(Self.key(agent.id, $0.acpSessionId)) }
        Button {
          chosen = agent.id
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
              AgentMark(agent.id, size: 15)
              Text(verbatim: agent.name).lineLimit(1).minimumScaleFactor(0.9)
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(open.isEmpty && list?.loading == false ? Palette.ink3 : Palette.ink)
            Group {
              if list == nil || (list?.loading == true && list?.sessions.isEmpty == true) {
                Text("Reading…")
              } else if open.isEmpty {
                Text("None")
              } else if picked > 0 {
                Text("\(picked) / \(open.count) selected")
              } else {
                Text("\(open.count) to import")
              }
            }
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(on ? Palette.primaryInk : Palette.ink3)
            .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 8)
          .padding(.vertical, 9)
          .raised(.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .overlay {
            if on {
              RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.control, lineWidth: 1.5)
                .padding(-0.5)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
    .padding(.horizontal, 0)
  }

  @ViewBuilder private func sessions(_ agentId: String) -> some View {
    let list = lists[agentId]
    if let error = list?.error, list?.sessions.isEmpty ?? true {
      Text(verbatim: error).foregroundStyle(Palette.dangerStrong)
    } else if list == nil || (list?.loading == true && list?.sessions.isEmpty == true) {
      ForEach(0..<3, id: \.self) { _ in
        Text(verbatim: "Fix the flaky streak test").redacted(reason: .placeholder)
      }
    } else if let list, list.sessions.isEmpty {
      Text("No sessions for this folder.").foregroundStyle(Palette.ink3)
    } else if let list {
      ForEach(list.sessions) { session in row(agentId, session) }
      if list.nextCursor == nil, let error = list.error {
        Text(verbatim: error).foregroundStyle(Palette.dangerStrong)
      }
    }
  }

  private func row(_ agentId: String, _ session: ImportableSession) -> some View {
    let key = Self.key(agentId, session.acpSessionId)
    let on = selected.contains(key)
    let held = session.held == true && !session.imported
    let off = session.imported || held
    return HStack(alignment: .top, spacing: 12) {
      Group {
        if busy == key {
          ProgressView().controlSize(.small)
        } else if session.imported {
          Image(icon: .check).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        } else if held {
          Image(icon: .terminal).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        } else {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(on ? Palette.control : .clear)
            .overlay {
              if on {
                Image(icon: .check).font(Typography.icon(13, .bold)).foregroundStyle(.white)
              } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1.5)
              }
            }
        }
      }
      .frame(width: 20, height: 20)
      .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: session.title ?? String(localized: "Untitled session"))
          .font(Typography.scaled(15.5, relativeTo: .callout))
          .foregroundStyle(off ? Palette.ink3 : Palette.ink)
          .lineLimit(1)
        TimelineView(.periodic(from: .now, by: 30)) { context in
          subline(session, at: context.date).font(Typography.facts).lineLimit(1)
        }
        if let failure = failed[key] {
          Text(verbatim: failure).font(Typography.facts).foregroundStyle(Palette.dangerStrong).lineLimit(2)
        }
      }
      Spacer(minLength: 6)
      if held {
        Button("Fork a copy") { fork(agentId, session) }
          .buttonStyle(.secondary(.small))
          .disabled(running)
          .frame(maxHeight: .infinity)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture {
      guard !off, !running else { return }
      if on { selected.remove(key) } else { selected.insert(key) }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
  }

  /// "Cache 3 min left · 2 min ago", "Open in a terminal · exit it there first", "Imported".
  private func subline(_ session: ImportableSession, at now: Date) -> Text {
    if session.imported { return Text("Imported").foregroundStyle(Palette.ink3) }
    if session.held == true { return Text("Open in a terminal · exit it there first").foregroundStyle(Palette.ink3) }
    let age = session.updatedTime.map { Text(verbatim: Self.ago(host.clock.local($0), now: now)) }
    if let cache = session.cache, let ttl = cache.ttl {
      let left = (cache.lastRequestAt + ttl) / 1000 - now.timeIntervalSince1970
      if left > 0 {
        let minutes = max(1, Int((left / 60).rounded(.up)))
        let warm = Text("\(Text(Image(icon: .timer))) Cache \(minutes) min left").foregroundStyle(Palette.att)
        return age.map { Text("\(warm) · \($0.foregroundStyle(Palette.ink3))") } ?? warm
      }
    }
    return (age ?? Text(verbatim: "")).foregroundStyle(Palette.ink3)
  }

  /// The selectable sessions of the agent shown, for Select all.
  private var keys: [String] {
    guard let shown else { return [] }
    return (lists[shown]?.sessions ?? []).filter { !$0.imported && $0.held != true }.map {
      Self.key(shown, $0.acpSessionId)
    }
  }

  private var foot: some View {
    let count = toImport.count
    let fromAgents = Set(toImport.map(\.agentId)).count
    return HStack(spacing: 12) {
      Group {
        if count > 0 {
          Text("\(count) sessions from \(fromAgents) agents")
        } else {
          Text("Nothing selected")
        }
      }
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      Spacer(minLength: 0)
      Button(action: importSelected) {
        if running {
          HStack(spacing: 8) {
            ProgressView().tint(Palette.primaryInk)
            Text("Importing…")
          }
        } else if count == 0 {
          Text("Import")
        } else {
          Text("Import \(count) sessions")
        }
      }
      .buttonStyle(.primary(.large))
      .disabled(running || count == 0)
    }
    .padding(.leading, 18)
    .padding(.trailing, 6)
    .padding(.vertical, 6)
    .kettuGlass(in: Capsule(), fallback: .tray)
    .padding(.horizontal, 12)
    .padding(.bottom, 4)
  }

  /// A session another process holds is imported as a copy, which leaves the original there.
  private func fork(_ agentId: String, _ session: ImportableSession) {
    let key = Self.key(agentId, session.acpSessionId)
    busy = key
    Task {
      defer { busy = nil }
      do {
        _ = try await host.client.importSession(
          agentId: agentId, projectPath: project.path, acpSessionId: session.acpSessionId, fork: true)
        await read(agentId, cursor: nil)
      } catch {
        failed[key] = error.localizedDescription
      }
    }
  }

  private func start() async {
    agents = host.agents.filter {
      $0.capabilities?.listSessions == true && $0.disabled != true && $0.registered != false && $0.canStart
    }
    await withTaskGroup(of: Void.self) { group in
      for agent in agents { group.addTask { await read(agent.id, cursor: nil) } }
    }
  }

  private func more(_ agentId: String, _ cursor: String) {
    lists[agentId, default: AgentList()].loading = true
    Task { await read(agentId, cursor: cursor) }
  }

  private func read(_ agentId: String, cursor: String?) async {
    do {
      let page = try await host.client.importableSessions(agentId: agentId, projectPath: project.path, cursor: cursor)
      var list = lists[agentId] ?? AgentList()
      list.sessions = (cursor == nil ? [] : list.sessions) + page.sessions
      list.nextCursor = page.nextCursor
      list.loading = false
      list.error = nil
      lists[agentId] = list
    } catch {
      var list = lists[agentId] ?? AgentList()
      list.loading = false
      list.nextCursor = nil
      list.error = error.localizedDescription
      lists[agentId] = list
    }
  }

  /// Imports the chosen ones in order; the failed ones stay chosen beside their reasons.
  private func importSelected() {
    let chosen = toImport
    guard !chosen.isEmpty, !running else { return }
    running = true
    failed = [:]
    Task {
      var failures = 0
      for item in chosen {
        let key = Self.key(item.agentId, item.session.acpSessionId)
        busy = key
        do {
          _ = try await host.client.importSession(
            agentId: item.agentId, projectPath: project.path, acpSessionId: item.session.acpSessionId)
          if let index = lists[item.agentId]?.sessions.firstIndex(where: {
            $0.acpSessionId == item.session.acpSessionId
          }) {
            lists[item.agentId]?.sessions[index].imported = true
          }
          selected.remove(key)
        } catch {
          failed[key] = error.localizedDescription
          failures += 1
        }
      }
      busy = nil
      running = false
      if failures == 0 { dismiss() }
    }
  }

  /// "2 h ago", "3 d ago", as the desktop's import list writes ages.
  private static func ago(_ ms: Double, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince1970 - ms / 1000)
    if seconds < 60 { return String(localized: "just now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min ago") }
    if seconds < 86_400 { return String(localized: "\(Int(seconds / 3600)) h ago") }
    if seconds < 604_800 { return String(localized: "\(Int(seconds / 86_400)) d ago") }
    return String(localized: "\(Int(seconds / 604_800)) w ago")
  }
}
