import KettuKit
import SwiftUI

/// Formatting helpers for New session's v21 agent cards and picker rows.
enum NewSessionAgentFormat {
  /// Card and row title: includes the harness name for added multi-account agents (e.g. "Claude Code · Work").
  @MainActor static func title(_ status: AgentStatus, host: HostModel) -> String {
    if status.isDefault == false {
      let harness = status.harnessName ?? host.harnessName(status.id)
      if !harness.isEmpty, !status.name.localizedCaseInsensitiveContains(harness) {
        return "\(harness) · \(status.name)"
      }
    }
    return status.name
  }

  /// Short line 2 shown on the compact agent card grid.
  @MainActor static func cardSubtitle(_ status: AgentStatus, host: HostModel) -> (text: String, warning: Bool) {
    if host.requiresOfficialSignIn(status) {
      return (String(localized: "Sign in"), true)
    }
    if status.isOutdatedForNewSession {
      return (status.outdatedReason, true)
    }
    let bound = host.boundProviders(for: status.id)
    if host.isOfficialDisabled(for: status.id) {
      if bound.isEmpty {
        return (String(localized: "No model sources"), true)
      }
      return (bound.map(\.provider.name).joined(separator: " · "), false)
    }
    if status.signIn == "required", !bound.isEmpty {
      return (bound.map(\.provider.name).joined(separator: " · "), false)
    }
    if let account = status.account {
      if account.kind == "api-key" || account.kind == "api_key" {
        let label = account.label.trimmingCharacters(in: .whitespaces)
        return (label.isEmpty ? String(localized: "API key") : String(localized: "\(label) · API key"), false)
      }
      if let tier = account.tier?.trimmingCharacters(in: .whitespaces), !tier.isEmpty {
        return (tier, false)
      }
      let label = account.label.trimmingCharacters(in: .whitespaces)
      if !label.isEmpty { return (label, false) }
    }
    if status.apiKey?.set == true {
      return (String(localized: "API key"), false)
    }
    if let version = status.version, !version.isEmpty {
      return (version, false)
    }
    return ("", false)
  }

  /// Detailed subtitle shown inside the "All agents" sheet (plan + email, or API key, or status).
  @MainActor static func sheetSubtitle(_ status: AgentStatus, host: HostModel) -> (text: String, warning: Bool) {
    if host.requiresOfficialSignIn(status) {
      return (String(localized: "Not signed in"), false)
    }
    if status.isOutdatedForNewSession {
      return (status.outdatedReason, true)
    }
    let bound = host.boundProviders(for: status.id)
    if host.isOfficialDisabled(for: status.id) {
      if bound.isEmpty {
        return (String(localized: "No model sources"), true)
      }
      return (bound.map(\.provider.name).joined(separator: " · "), false)
    }
    if status.signIn == "required", !bound.isEmpty {
      return (bound.map(\.provider.name).joined(separator: " · "), false)
    }
    if let account = status.account {
      if account.kind == "api-key" || account.kind == "api_key" {
        let label = account.label.trimmingCharacters(in: .whitespaces)
        return (label.isEmpty ? String(localized: "API key") : String(localized: "\(label) · API key"), false)
      }
      let parts = [account.tier, account.email]
        .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      if !parts.isEmpty { return (parts.joined(separator: " · "), false) }
      let label = account.label.trimmingCharacters(in: .whitespaces)
      if !label.isEmpty { return (label, false) }
    }
    if status.apiKey?.set == true {
      return (String(localized: "API key"), false)
    }
    if let version = status.version, !version.isEmpty {
      return (version, false)
    }
    return ("", false)
  }
}

extension AgentStatus {
  /// Installed on the computer but blocked from starting until updated (e.g. CLI or Node too old).
  var isOutdatedForNewSession: Bool {
    guard isListed, hidden != true, !canStart else { return false }
    if state == "node-outdated" || state == "outdated" { return true }
    if let why = unusedProgram?.why.kind, why == "range" || why == "manifest" { return true }
    return false
  }

  var outdatedReason: String {
    if state == "node-outdated" {
      return String(localized: "Node.js is too old")
    }
    if let range = unusedProgram?.why.range, !range.isEmpty {
      return String(localized: "Too old (needs \(range))")
    }
    if let detail = unusedProgram?.why.detail, !detail.isEmpty {
      return detail
    }
    return String(localized: "Update needed")
  }
}

extension HostModel {
  /// Installed agents that cannot run until updated, shown in New session's All agents sheet.
  var outdatedAgents: [AgentStatus] {
    agents.filter(\.isOutdatedForNewSession)
  }
}

// MARK: - Section Header

/// Compact v21 block heading with an optional trailing blue "All N ›" trigger.
struct NewSessionSectionHeader: View {
  let title: LocalizedStringKey
  var allCount: Int? = nil
  var onAll: (() -> Void)? = nil

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title)
        .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      if let allCount, let onAll {
        Button(action: onAll) {
          HStack(spacing: 2) {
            Text("All \(allCount)")
            Image(icon: .chevronRight).font(Typography.icon(12, .semibold))
          }
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 18)
  }
}

// MARK: - Block 2: Computer Capsules

/// Horizontal capsules of paired computers in Home's `hostOrder` (online first, unreachable dimmed
/// last). Hidden when only 1 computer is paired; 5+ paired computers show 3 online capsules plus
/// "All N ›", always keeping the selected computer visible.
struct NewSessionComputerBlock: View {
  let paired: [HostModel]
  let selectedId: String?
  let onSelect: (HostModel) -> Void
  let onOpenAll: () -> Void

  private var ordered: [HostModel] {
    let online = paired.filter { $0.state.isConnected }
    let unreachable = paired.filter { !$0.state.isConnected }
    return online + unreachable
  }

  private var displayed: [HostModel] {
    let all = ordered
    guard all.count >= 5 else { return all }
    let online = all.filter { $0.state.isConnected }
    let pool = online.isEmpty ? all : online
    var top = Array(pool.prefix(3))
    if let selectedId,
      !top.contains(where: { $0.id == selectedId }),
      let selected = all.first(where: { $0.id == selectedId })
    {
      if top.count >= 3 {
        top[2] = selected
      } else {
        top.append(selected)
      }
    }
    return top
  }

  var body: some View {
    if paired.count > 1 {
      VStack(alignment: .leading, spacing: 8) {
        NewSessionSectionHeader(
          title: "Computer",
          allCount: paired.count >= 5 ? paired.count : nil,
          onAll: paired.count >= 5 ? onOpenAll : nil
        )
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(displayed) { item in
              capsule(item)
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 1)
        }
      }
    }
  }

  private func capsule(_ item: HostModel) -> some View {
    let online = item.state.isConnected
    let selected = online && item.id == selectedId
    let shape = Capsule()
    return Button {
      if online {
        onSelect(item)
      } else {
        onOpenAll()
      }
    } label: {
      HStack(spacing: 6) {
        HostIcon(item.info, size: 14, relativeTo: .subheadline)
          .foregroundStyle(selected ? Palette.control : (online ? Palette.iconInk : Palette.faint))
        Text(verbatim: item.displayName)
          .font(Typography.scaled(14, selected ? .semibold : .medium, relativeTo: .subheadline))
          .foregroundStyle(selected ? Palette.control : (online ? Palette.ink : Palette.ink3))
          .lineLimit(1)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 36)
      .background(
        selected ? Palette.controlTint : (online ? Palette.card : Palette.subtle),
        in: shape
      )
      .overlay(
        shape.strokeBorder(selected ? Palette.control : Palette.line, lineWidth: selected ? 1.2 : 0.5)
      )
      .opacity(online ? 1 : 0.55)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityHint(online ? Text(verbatim: "") : Text("Show why this computer is unreachable"))
  }
}

// MARK: - Block 3: Project + Working Directory Card

/// Two-row grouped card: Row 1 picks the project (or No project), Row 2 picks Local vs New worktree.
struct NewSessionProjectBlock: View {
  let host: HostModel
  let projectPath: String?
  let noProject: Bool
  let projectNeedsChoice: Bool
  let workflowMode: Bool
  let gitBase: String?
  let worktreePlace: WorktreePlace?
  let inWorktree: Bool
  let switchNote: String?
  let onOpenProject: () -> Void
  let onOpenWorktree: () -> Void

  private var selectedProject: Project? {
    guard let projectPath, !noProject, !projectNeedsChoice else { return nil }
    return host.projects.first { $0.path == projectPath }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      NewSessionSectionHeader(title: "Project")
      VStack(spacing: 0) {
        projectRow
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
        workingDirectoryRow
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
      )
      .padding(.horizontal, 16)
      if let switchNote {
        Text(verbatim: switchNote)
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 20)
      }
    }
  }

  private var projectRow: some View {
    Button(action: onOpenProject) {
      HStack(spacing: 11) {
        Group {
          if projectNeedsChoice {
            Image(icon: .folder).font(Typography.icon(19)).foregroundStyle(Palette.control)
          } else if noProject || projectPath == nil {
            DashedFolder(size: 19)
          } else {
            ProjectIconMark(
              icon: selectedProject?.icon,
              size: 19,
              fallback: .folder(),
              defaultIconTint: Palette.iconInk
            )
          }
        }
        .frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          if projectNeedsChoice {
            Text("Choose a project")
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.control)
            Text("\(host.projects.count) on \(host.displayName), or No project")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          } else if noProject || projectPath == nil {
            Text("No project")
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Scratch folder on \(host.displayName)")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          } else if let path = projectPath {
            Text(verbatim: selectedProject?.name ?? host.projectName(path))
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(verbatim: NewSessionView.shortPath(path))
              .font(Typography.mono(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .truncationMode(.head)
          }
        }
        Spacer(minLength: 6)
        Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 54)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private var workingDirectoryRow: some View {
    if workflowMode {
      HStack(spacing: 11) {
        Image(icon: .branch).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(gitBase != nil ? "New worktree" : "Project folder")
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          if let gitBase {
            Text("Each step runs on a new branch cut from \(gitBase)")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .truncationMode(.middle)
          } else {
            Text("Each step runs in its own session")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .opacity(projectNeedsChoice || noProject ? 0.45 : 1)
    } else if projectNeedsChoice || noProject || projectPath == nil {
      HStack(spacing: 11) {
        Image(icon: .branch).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text("Where it works")
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("After you choose a project")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .opacity(0.45)
    } else if let worktreePlace {
      Button(action: onOpenWorktree) {
        HStack(spacing: 11) {
          Image(icon: .branch).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 24)
          VStack(alignment: .leading, spacing: 1) {
            Text(inWorktree ? "New worktree" : "Local")
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: worktreeSubtitle(worktreePlace))
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          Spacer(minLength: 6)
          Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    } else {
      HStack(spacing: 11) {
        Image(icon: .branch).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text("Local")
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("Project folder")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .opacity(0.75)
    }
  }

  private func worktreeSubtitle(_ place: WorktreePlace) -> String {
    let choice = WorktreeChoice.shared
    if inWorktree {
      let base = (choice.base(host: place.host, project: place.project) ?? place.current).map(place.label) ?? ""
      if case .named(let branch) = choice.namedBranch(host: place.host, project: place.project),
        BranchName.isValid(branch)
      {
        return base.isEmpty ? branch : String(localized: "\(branch) from \(base)")
      }
      return base.isEmpty
        ? String(localized: "Auto branch")
        : String(localized: "Auto branch from \(base)")
    } else {
      let current = place.current.map(place.label) ?? String(localized: "Project folder")
      if place.uncommitted > 0 {
        return String(localized: "\(current) · \(place.uncommitted) changed")
      }
      return current
    }
  }
}

// MARK: - Block 4: Agent Grid

/// Grid of usable agents on the selected computer (1 = full width, 2–4 = 2-column grid, 5+ = 4 cards
/// + "All N ›" keeping the selected agent visible). Multi-account agents appear as separate cards.
struct NewSessionAgentBlock: View {
  let host: HostModel
  let agents: [AgentStatus]
  let selectedAgentId: String?
  let agentNeedsChoice: Bool
  let role: KettuRole?
  let switchNote: String?
  let onSelect: (AgentStatus) -> Void
  let onSignIn: (AgentStatus) -> Void
  let onOpenAll: () -> Void

  private var allCount: Int { agents.count + host.outdatedAgents.count }
  private var hasRoles: Bool { !HostPlugins.of(host).roles.isEmpty }
  private var showsAllButton: Bool {
    agents.count >= 5 || !host.outdatedAgents.isEmpty || hasRoles
  }

  private var visibleAgents: [AgentStatus] {
    guard agents.count > 4 else { return agents }
    var top = Array(agents.prefix(4))
    if !agentNeedsChoice, let selectedAgentId,
      !top.contains(where: { $0.id == selectedAgentId }),
      let picked = agents.first(where: { $0.id == selectedAgentId })
    {
      top[3] = picked
    }
    return top
  }

  var body: some View {
    if !agents.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        NewSessionSectionHeader(
          title: "Agent",
          allCount: showsAllButton ? allCount : nil,
          onAll: showsAllButton ? onOpenAll : nil
        )
        let cards = visibleAgents
        if cards.count == 1, let only = cards.first {
          agentCard(only)
            .padding(.horizontal, 16)
        } else {
          LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            spacing: 8
          ) {
            ForEach(cards) { status in
              agentCard(status)
            }
          }
          .padding(.horizontal, 16)
        }
        if let role {
          HStack(spacing: 6) {
            Image(icon: .user).font(Typography.icon(13)).foregroundStyle(Palette.control)
            Text("Starting as \(Text(verbatim: role.title).fontWeight(.medium))")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
            Spacer(minLength: 4)
            Button("Change") { onOpenAll() }
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.control)
              .buttonStyle(.plain)
          }
          .padding(.horizontal, 20)
        }
        if let switchNote {
          Text(verbatim: switchNote)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
        }
      }
    }
  }

  private func agentCard(_ status: AgentStatus) -> some View {
    let selected = !agentNeedsChoice && status.id == selectedAgentId
    let needsSignIn = host.requiresOfficialSignIn(status)
    let sub = NewSessionAgentFormat.cardSubtitle(status, host: host)
    let title = NewSessionAgentFormat.title(status, host: host)
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    return Button {
      if needsSignIn {
        onSignIn(status)
      } else {
        onSelect(status)
      }
    } label: {
      HStack(spacing: 10) {
        AgentMark(status.id, size: 22).frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: title)
            .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if !sub.text.isEmpty {
            Text(verbatim: sub.text)
              .font(Typography.scaled(12, sub.warning ? .medium : .regular, relativeTo: .caption))
              .foregroundStyle(sub.warning ? Palette.att : Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 2)
        if selected {
          Image(icon: .check)
            .font(Typography.icon(14, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
      .background(selected ? Palette.controlTint : Palette.card, in: shape)
      .overlay(
        shape.strokeBorder(selected ? Palette.control : Palette.line, lineWidth: selected ? 1.2 : 0.5)
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - Workflow Picker Block

/// Workflow selection row shown in Workflow mode above "Who does each step".
struct NewSessionWorkflowBlock: View {
  let entry: WorkflowEntry?
  let workflow: Workflow?
  let onChoose: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      NewSessionSectionHeader(title: "Workflow")
      Button(action: onChoose) {
        HStack(spacing: 11) {
          Image(icon: .flowchart)
            .font(Typography.icon(18))
            .foregroundStyle(Palette.iconInk)
            .frame(width: 24)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry?.shownName ?? String(localized: "Choose a workflow"))
              .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(entry == nil ? Palette.control : Palette.ink)
              .lineLimit(1)
            if let workflow {
              WorkflowSheet.chain(workflow)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(2)
            } else {
              Text("Multi-step task on a new worktree")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 6)
          Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 16)
    }
  }
}
