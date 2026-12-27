import KettuKit
import SwiftUI

/// Continue on another computer: picks a paired computer, project, agent, optional Git worktree toggle, and editable carried
/// context, then delegates via `sessions.delegate` (same computer) or creates a remote session
/// and records the delegation (`sessions.recordRemoteDelegation`).
struct SessionDelegateSheet: View {
  let model: SessionModel
  let opened: (SessionRef) -> Void

  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  @State private var selectedHostId: String = ""
  @State private var selectedProjectPath: String? = nil
  @State private var selectedAgentId: String = ""
  @State private var separateWorktree = true
  @State private var includeContext = true
  @State private var carriedContext = ""
  @State private var sameHostDelegateAgents: [DelegateTargetAgent] = []
  @State private var submitting = false
  @State private var errorText: String?

  private var targetHost: HostModel? {
    app.host(selectedHostId)
  }

  private var sortedHosts: [HostModel] {
    let online = app.hosts.filter { $0.state.isConnected }
    let offline = app.hosts.filter { !$0.state.isConnected }
    // Prefer other online computers first when continuing on another computer.
    let otherOnline = online.filter { $0.id != model.host.id }
    let selfOnline = online.filter { $0.id == model.host.id }
    return otherOnline + selfOnline + offline
  }

  private var targetProjects: [Project] {
    guard let host = targetHost else { return [] }
    return host.projects.filter { $0.archivedAt == nil }
  }

  private var targetAgents: [(id: String, name: String)] {
    guard let host = targetHost else { return [] }
    if host.id == model.host.id, !sameHostDelegateAgents.isEmpty {
      return sameHostDelegateAgents.filter { $0.status == "ready" }.map { ($0.id, $0.name) }
    }
    return host.agents
      .filter { $0.disabled != true && $0.uninstalled != true && $0.registered != false }
      .map { ($0.id, host.agentName($0.id)) }
  }

  private var canSubmit: Bool {
    guard !submitting, let host = targetHost, host.state.isConnected, !selectedAgentId.isEmpty else {
      return false
    }
    return !carriedContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !includeContext
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header

      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let errorText {
            HStack(spacing: 8) {
              Image(icon: .alert).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong)
              Text(verbatim: errorText)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.dangerStrong)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
          }

          sectionHeading("Target computer")
          VStack(spacing: 0) {
            ForEach(Array(sortedHosts.enumerated()), id: \.element.id) { idx, host in
              if idx > 0 {
                Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 56)
              }
              hostRow(host)
            }
          }
          .hairlineCard()
          .padding(.horizontal, 16)

          VStack(spacing: 0) {
            projectRow
            Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
            agentRow
            if selectedProjectPath != nil {
              Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
              worktreeRow
            }
          }
          .hairlineCard()
          .padding(.horizontal, 16)

          VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $includeContext) {
              VStack(alignment: .leading, spacing: 2) {
                Text("Include context from this session")
                  .font(Typography.scaled(15, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Text("Review and edit the exact context before sending.")
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .toggleStyle(.soft)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if includeContext {
              TextEditor(text: $carriedContext)
                .font(Typography.scaled(14, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 112)
                .padding(10)
                .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
          }
          .hairlineCard()
          .padding(.horizontal, 16)

          Button {
            submit()
          } label: {
            if submitting {
              ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else if let host = targetHost {
              Text("Continue on \(host.displayName)").frame(maxWidth: .infinity)
            } else {
              Text("Continue").frame(maxWidth: .infinity)
            }
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(!canSubmit)
          .padding(.horizontal, 16)
          .padding(.top, 4)
          .padding(.bottom, 22)
        }
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .drawerHeight(.full)
    .task {
      bootstrapSelections()
      await loadSameHostDelegateAgents()
    }
    .onChange(of: selectedHostId) { _, _ in
      syncDefaultsForSelectedHost()
    }
  }

  private var header: some View {
    let host = model.host
    let since = host.state.isConnected ? nil : host.cachedAt ?? model.cachedAt
    return DrawerHead(
      title: Text("Continue on another computer"),
      note: since.map { Text("\(host.displayName) is offline since \(OfflineCapsule.time($0))") }
        ?? Text("From \(host.displayName)"))
  }

  private func sectionHeading(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
  }

  private func hostRow(_ host: HostModel) -> some View {
    let online = host.state.isConnected
    let selected = selectedHostId == host.id
    return Button {
      guard online else { return }
      selectedHostId = host.id
    } label: {
      HStack(spacing: 11) {
        HostIcon(host.info, size: 16)
          .frame(width: 32, height: 32)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: host.displayName)
            .font(Typography.scaled(15, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(online ? "Online" : "Offline")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(online ? Palette.ok : Palette.ink3)
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check)
            .font(Typography.icon(16, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .opacity(online ? 1 : 0.45)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!online)
  }

  private var projectRow: some View {
    let projectName =
      selectedProjectPath.flatMap { path in
        targetHost?.projectName(path)
      } ?? String(localized: "No project")
    return HStack(spacing: 10) {
      Text("Target project")
        .font(Typography.scaled(15, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      PickButton(
        title: Text("Target project"), prompt: Text("Search projects"),
        items: [
          .row(String(localized: "No project"), icon: .chat, on: selectedProjectPath == nil) {
            selectedProjectPath = nil
          }
        ]
          + targetProjects.map { project in
            .row(project.name, icon: .folder, on: selectedProjectPath == project.path) {
              selectedProjectPath = project.path
            }
          }
      ) {
        HStack(spacing: 5) {
          ProjectFolderMark(size: 14)
          Text(verbatim: projectName)
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
          Image(icon: .upDown).font(Typography.icon(12)).foregroundStyle(Palette.faint)
        }
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 46)
  }

  private var agentRow: some View {
    let agentName = targetAgents.first(where: { $0.id == selectedAgentId })?.name ?? selectedAgentId
    return HStack(spacing: 10) {
      Text("Target agent")
        .font(Typography.scaled(15, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      PopButton(items: {
        targetAgents.map { agent in
          .row(agent.name, art: AgentMark(agent.id, size: 17), on: selectedAgentId == agent.id) {
            selectedAgentId = agent.id
          }
        }
      }) {
        HStack(spacing: 5) {
          if !selectedAgentId.isEmpty { AgentMark(selectedAgentId, size: 15) }
          Text(verbatim: agentName.isEmpty ? String(localized: "Choose agent") : agentName)
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
          Image(icon: .upDown).font(Typography.icon(12)).foregroundStyle(Palette.faint)
        }
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 46)
  }

  private var worktreeRow: some View {
    Toggle(isOn: $separateWorktree) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Start in a separate Git worktree")
          .font(Typography.scaled(15, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Text("Isolate edits on a new branch without touching the main checkout.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .toggleStyle(.soft)
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
  }

  private func bootstrapSelections() {
    if selectedHostId.isEmpty {
      selectedHostId = sortedHosts.first(where: { $0.state.isConnected })?.id ?? model.host.id
    }
    if carriedContext.isEmpty {
      carriedContext = Self.buildCarriedContext(model: model)
    }
    syncDefaultsForSelectedHost()
  }

  private func syncDefaultsForSelectedHost() {
    guard let host = targetHost else { return }
    let originName = model.projectPath.map { model.host.projectName($0) }
    if let originName,
      let matching = host.projects.first(where: { $0.archivedAt == nil && $0.name == originName })
    {
      selectedProjectPath = matching.path
    } else if host.id == model.host.id, let currentPath = model.projectPath, model.summary?.scratch != true {
      selectedProjectPath = currentPath
    } else {
      selectedProjectPath = host.projects.first(where: { $0.archivedAt == nil })?.path
    }
    let currentAgent = model.session?.agentId ?? model.summary?.agentId
    let available = targetAgents
    if let currentAgent, available.contains(where: { $0.id == currentAgent }) {
      selectedAgentId = currentAgent
    } else {
      selectedAgentId = available.first?.id ?? ""
    }
  }

  private func loadSameHostDelegateAgents() async {
    guard model.host.state.isConnected else { return }
    if let result = try? await model.host.client.delegateAgents(model.id), result.canDelegate {
      sameHostDelegateAgents = result.agents
      if selectedHostId == model.host.id {
        syncDefaultsForSelectedHost()
      }
    }
  }

  private func submit() {
    guard let targetHost, !selectedAgentId.isEmpty else { return }
    submitting = true
    errorText = nil
    let title = sessionTitle(summary: model.summary, session: model.session) ?? String(localized: "Continued session")
    let promptText: String =
      if includeContext, !carriedContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        carriedContext.trimmingCharacters(in: .whitespacesAndNewlines)
      } else {
        String(localized: "Continue the work from session \"\(title)\".")
      }
    let content: [UserContent] = [.text(promptText)]
    let sameHost = targetHost.id == model.host.id && selectedProjectPath == model.projectPath && !separateWorktree

    Task {
      defer { submitting = false }
      do {
        let created: SessionSummary
        if sameHost {
          let client = model.host.client
          let agentId = selectedAgentId
          created = try await SendOnce.shared(
            from: "delegate", on: model.host.id, to: model.id, sent: [agentId, title, promptText], client: client,
            untilAnswered: true,
            send: {
              try await client.delegate(model.id, agentId: agentId, content: content, title: title, requestId: $0)
            })
        } else {
          let worktree: NewWorktree? =
            (separateWorktree && selectedProjectPath != nil) ? NewWorktree(base: "HEAD", branch: nil) : nil
          created = try await SendOnce.shared.startSession(
            from: model.id, on: targetHost.id, agentId: selectedAgentId, projectPath: selectedProjectPath,
            prompt: content, worktree: worktree, client: targetHost.client)
          if model.host.state.isConnected {
            let record = RemoteDelegationRecord(
              sessionId: model.id,
              delegationId: UUID().uuidString.lowercased(),
              phase: "started",
              targetHostId: targetHost.id,
              targetHostName: targetHost.displayName,
              targetHostPlatform: targetHost.info.system,
              targetSessionId: created.id,
              targetProjectPath: selectedProjectPath,
              targetProjectName: selectedProjectPath.map { targetHost.projectName($0) },
              targetAgentId: selectedAgentId,
              targetAgentName: targetHost.agentName(selectedAgentId),
              targetTitle: created.title ?? title,
              promptPreview: String(promptText.prefix(200)),
              at: Date.now.timeIntervalSince1970 * 1000)
            _ = try? await model.host.client.recordRemoteDelegation(record)
          }
        }
        putAway()
        opened(SessionRef(hostId: targetHost.id, sessionId: created.id))
      } catch {
        errorText = targetHost.words(forSend: error)
      }
    }
  }

  /// Summarizes the current session title, branch, and recent turns into an editable handoff prompt.
  @MainActor
  static func buildCarriedContext(model: SessionModel) -> String {
    var parts: [String] = []
    let title = sessionTitle(summary: model.summary, session: model.session)
    let project = model.projectPath.map { model.host.projectName($0) }
    var lead: [String] = []
    if let title, !title.isEmpty { lead.append(title) }
    if let project, !project.isEmpty { lead.append("in \(project)") }
    if let branch = model.summary?.branch, !branch.isEmpty { lead.append("on \(branch)") }
    if !lead.isEmpty { parts.append(lead.joined(separator: " ") + ".") }

    let recentUsers = model.entries.compactMap { entry -> String? in
      guard case .user(let u) = entry, u.approval != true, u.kettu != true, u.kettuEvent?.isKettuDivider != true else {
        return nil
      }
      let text = SessionMentions.visibleText(u.content.plainText).trimmingCharacters(in: .whitespacesAndNewlines)
      return text.isEmpty ? nil : text
    }.suffix(2)

    let lastReply = model.entries.reversed().compactMap { entry -> String? in
      guard case .agent(let a) = entry else { return nil }
      let text = a.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
      return text.isEmpty ? nil : String(text.prefix(400))
    }.first

    if let lastUser = recentUsers.last {
      parts.append("Latest request: \(String(lastUser.prefix(280)))")
    }
    if let lastReply {
      parts.append("Latest progress: \(lastReply)")
    }
    return parts.joined(separator: "\n\n")
  }
}
