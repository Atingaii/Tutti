import KettuKit
import SwiftUI

// MARK: - Computer "All" Sheet / Popover

/// Lists every paired computer (online first with connection type and live CPU/Mem, unreachable
/// dimmed last with explicit reason), plus search when more than 8 computers are paired.
struct NewSessionComputerSheet: View {
  let paired: [HostModel]
  let selectedId: String?
  let onSelect: (HostModel) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  private var filtered: [HostModel] {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    let source = trimmed.isEmpty ? paired : paired.filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
    let online = source.filter { $0.state.isConnected }
    let offline = source.filter { !$0.state.isConnected }
    return online + offline
  }

  var body: some View {
    FittedSheet {
      SheetHeader(
        title: Text("Computer"),
        note: paired.count == 1 ? Text("1 computer") : Text("\(paired.count) computers")
      )
    } content: {
      VStack(alignment: .leading, spacing: 12) {
        if paired.count > 8 {
          searchField(prompt: "Search computers…", text: $query)
        }
        let hosts = filtered
        if hosts.isEmpty {
          Text("No computers match")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
          VStack(spacing: 0) {
            ForEach(Array(hosts.enumerated()), id: \.element.id) { index, host in
              if index > 0 {
                Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
              }
              row(host)
            }
          }
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
          )
        }
        Text("The project and agent stay if that computer has them. What you attached here is dropped.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
  }

  private func row(_ host: HostModel) -> some View {
    let online = host.state.isConnected
    let selected = online && host.id == selectedId
    let needsUpdate = host.needsKettuUpdate
    return Button {
      guard online else { return }
      onSelect(host)
      dismiss()
    } label: {
      HStack(spacing: 11) {
        HostIcon(host.info, size: 19, relativeTo: .body)
          .foregroundStyle(online ? Palette.iconInk : Palette.faint)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: host.displayName)
            .font(Typography.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(online ? Palette.ink : Palette.ink3)
            .lineLimit(1)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: connectionText(host, at: context.date))
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(needsUpdate ? Palette.warning : Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 6)
        if online, let live = host.load.shownLive {
          LoadFigures(load: live.load)
        }
        if online {
          Image(icon: .check)
            .font(Typography.icon(17, .semibold))
            .foregroundStyle(Palette.control)
            .opacity(selected ? 1 : 0)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 54)
      .opacity(online ? 1 : 0.6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!online)
    .followsLoad(host)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func connectionText(_ host: HostModel, at now: Date) -> String {
    if host.needsKettuUpdate {
      return String(localized: "Update Tutti on this computer to connect")
    }
    if host.info.sharedBy != nil && host.state.isConnected {
      return String(localized: "Shared · \(host.pickerConnection(at: now))")
    }
    return host.pickerConnection(at: now)
  }
}

// MARK: - Project Picker Sheet / Popover

/// Searchable Project picker: No project, Recent (top 4 + "N more" expander), Open a folder on
/// <Computer>… (with New folder creation), and Import sessions….
struct NewSessionProjectSheet: View {
  let host: HostModel
  let selectedPath: String?
  let noProject: Bool
  let projectNeedsChoice: Bool
  let onSelect: (String?) -> Void
  let onOpenFolder: () -> Void
  let onImportSessions: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @State private var expanded = false

  private var recentProjects: [Project] {
    host.projects.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private var matching: [Project] {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return recentProjects }
    return recentProjects.filter {
      $0.name.localizedCaseInsensitiveContains(trimmed)
        || $0.path.localizedCaseInsensitiveContains(trimmed)
    }
  }

  private var shown: [Project] {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    if !trimmed.isEmpty || expanded { return matching }
    return Array(matching.prefix(4))
  }

  private var remaining: Int {
    max(0, matching.count - shown.count)
  }

  var body: some View {
    FittedSheet {
      SheetHeader(
        title: Text("Project"),
        note: Text("\(host.projects.count) on \(host.displayName)")
      )
    } content: {
      VStack(alignment: .leading, spacing: 12) {
        searchField(prompt: "Search projects…", text: $query)

        // No project card
        let noProjectOn = noProject && !projectNeedsChoice
        Button {
          onSelect(nil)
          dismiss()
        } label: {
          HStack(spacing: 11) {
            DashedFolder(size: 19).frame(width: 24)
            Text("No project")
              .font(Typography.body.weight(noProjectOn ? .semibold : .regular))
              .foregroundStyle(Palette.ink)
            Spacer(minLength: 6)
            if noProjectOn {
              Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control)
            }
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 50)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(noProjectOn ? .isSelected : [])

        // Recent projects card
        if !matching.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Text(query.trimmingCharacters(in: .whitespaces).isEmpty ? "Recent" : "Matching projects")
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 4)
            VStack(spacing: 0) {
              ForEach(Array(shown.enumerated()), id: \.element.path) { index, project in
                if index > 0 {
                  Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
                }
                projectRow(project)
              }
              if remaining > 0 {
                Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
                Button {
                  withAnimation(.easeOut(duration: 0.2)) { expanded = true }
                } label: {
                  HStack(spacing: 11) {
                    Color.clear.frame(width: 24, height: 1)
                    Text("\(remaining) more")
                      .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
                      .foregroundStyle(Palette.control)
                    Spacer(minLength: 6)
                    Image(icon: .chevronDown).font(Typography.icon(15)).foregroundStyle(Palette.control)
                  }
                  .padding(.horizontal, 14)
                  .frame(minHeight: 46)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
            )
          }
        } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
          Text("No projects match")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }

        // Actions card
        VStack(spacing: 0) {
          Button {
            dismiss()
            onOpenFolder()
          } label: {
            HStack(spacing: 11) {
              Image(icon: .folderOpen).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
              Text("Open a folder on \(host.displayName)…")
                .font(Typography.body)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 6)
              Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if !host.projects.isEmpty {
            Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
            Button {
              dismiss()
              onImportSessions()
            } label: {
              HStack(spacing: 11) {
                Image(icon: .download).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
                Text("Import sessions…")
                  .font(Typography.body)
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Spacer(minLength: 6)
                Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
              }
              .padding(.horizontal, 14)
              .frame(minHeight: 50)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
  }

  private func projectRow(_ project: Project) -> some View {
    let selected = !noProject && !projectNeedsChoice && selectedPath == project.path
    return Button {
      onSelect(project.path)
      dismiss()
    } label: {
      HStack(spacing: 11) {
        ProjectIconMark(
          icon: project.icon,
          size: 19,
          fallback: .folder(),
          defaultIconTint: Palette.iconInk
        )
        .frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: project.name)
            .font(Typography.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(verbatim: NewSessionView.shortPath(project.path))
            .font(Typography.mono(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.head)
        }
        Spacer(minLength: 6)
        if selected {
          Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .frame(minHeight: 52)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - Agent "All" Sheet / Popover

/// Lists every usable agent and outdated agent on the computer (plan, email, Default badge, usage
/// warning, Sign in / Update buttons), plus Roles and Manage agents….
struct NewSessionAgentSheet: View {
  let host: HostModel
  let selectedAgentId: String?
  let agentNeedsChoice: Bool
  let activeRole: String?
  let onSelectAgent: (AgentStatus) -> Void
  let onSelectRole: (KettuRole) -> Void
  let onSignIn: (AgentStatus) -> Void
  let onManage: () -> Void
  let onOpenAgentPage: (AgentStatus) -> Void
  @Environment(\.dismiss) private var dismiss
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used
  @State private var updating: Set<String> = []

  private var usableAgents: [AgentStatus] { host.agents.menuAgents }
  private var outdatedAgents: [AgentStatus] { host.outdatedAgents }
  private var allAgents: [AgentStatus] { usableAgents + outdatedAgents }
  private var roles: [KettuRole] { HostPlugins.of(host).roles }

  var body: some View {
    FittedSheet {
      SheetHeader(
        title: Text("Agent"),
        note: allAgents.count == 1
          ? Text("1 agent on \(host.displayName)")
          : Text("\(allAgents.count) agents on \(host.displayName)")
      )
    } content: {
      VStack(alignment: .leading, spacing: 10) {
        sectionHeading("Agents")
        VStack(spacing: 0) {
          ForEach(Array(allAgents.enumerated()), id: \.element.id) { index, status in
            if index > 0 {
              Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
            }
            agentRow(status)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )

        if !roles.isEmpty {
          sectionHeading("Roles").padding(.top, 4)
          VStack(spacing: 0) {
            ForEach(Array(roles.enumerated()), id: \.element.ref) { index, role in
              if index > 0 {
                Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
              }
              roleRow(role)
            }
          }
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
          )
        }

        Button {
          dismiss()
          onManage()
        } label: {
          HStack(spacing: 11) {
            Image(icon: .sliders).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 24)
            Text("Manage agents…")
              .font(Typography.body)
              .foregroundStyle(Palette.ink)
            Spacer(minLength: 6)
            Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 50)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
  }

  private func sectionHeading(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 4)
  }

  private func agentRow(_ status: AgentStatus) -> some View {
    let outdated = status.isOutdatedForNewSession
    let needsSignIn = host.requiresOfficialSignIn(status)
    let selected = !outdated && !agentNeedsChoice && status.id == selectedAgentId
    let sub = NewSessionAgentFormat.sheetSubtitle(status, host: host)
    let tag = !outdated && !needsSignIn ? ModelMenu.tag(status, host: host, displayMode: planLimitDisplayMode) : nil
    let title = NewSessionAgentFormat.title(status, host: host)
    return HStack(spacing: 11) {
      Button {
        guard !outdated else {
          dismiss()
          onOpenAgentPage(status)
          return
        }
        if needsSignIn {
          dismiss()
          onSignIn(status)
        } else {
          onSelectAgent(status)
          dismiss()
        }
      } label: {
        HStack(spacing: 11) {
          AgentMark(status.id, size: 20).frame(width: 24)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
              .font(Typography.body.weight(selected ? .semibold : .regular))
              .foregroundStyle(outdated ? Palette.ink3 : Palette.ink)
              .lineLimit(1)
            if !sub.text.isEmpty {
              Text(verbatim: sub.text)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(sub.warning ? Palette.warning : Palette.ink3)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if status.isDefault == true && !outdated && !needsSignIn {
        Text("Default")
          .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(Palette.subtle, in: Capsule())
      }
      if let tag {
        Text(tag.text)
          .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
          .foregroundStyle(tag.bad ? Palette.dangerStrong : Palette.warning)
          .monospacedDigit()
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(tag.bad ? Palette.dangerTint : Palette.warningTint, in: Capsule())
      }
      if needsSignIn && !outdated {
        Button("Sign in") {
          dismiss()
          onSignIn(status)
        }
        .buttonStyle(.secondary(.small))
      } else if outdated {
        if updating.contains(status.id) || status.task?.state == "running" {
          ProgressView().controlSize(.small)
        } else {
          Button("Update") {
            triggerUpdate(status)
          }
          .buttonStyle(.secondary(.small))
        }
      } else if selected {
        Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 54)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func roleRow(_ role: KettuRole) -> some View {
    let selected = role.ref == activeRole
    let suggestion = roleSuggestion(role)
    return Button {
      onSelectRole(role)
      dismiss()
    } label: {
      HStack(spacing: 11) {
        Image(icon: .user).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: role.title)
            .font(Typography.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if let suggestion {
            Text(verbatim: suggestion)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 6)
        Text(verbatim: roleSource(role))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .lineLimit(1)
        if selected {
          Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func triggerUpdate(_ status: AgentStatus) {
    if status.state == "node-outdated" {
      dismiss()
      onOpenAgentPage(status)
      return
    }
    updating.insert(status.id)
    Task {
      defer { updating.remove(status.id) }
      do {
        try await host.client.updateAgent(status.id)
        await host.refreshAgents()
      } catch {
        dismiss()
        onOpenAgentPage(status)
      }
    }
  }

  private func roleSuggestion(_ role: KettuRole) -> String? {
    let agent = role.suggests.agent.map { id in
      host.agents.contains { $0.id == id } ? host.agentName(id) : host.harnessName(id)
    }
    let line = [agent, role.suggests.model, role.suggests.effort].compactMap(\.self).joined(separator: " · ")
    return line.isEmpty ? nil : line
  }

  private func roleSource(_ role: KettuRole) -> String {
    switch role.origin {
    case .plugin(_, _, let title): title
    case .user: String(localized: "Yours")
    }
  }
}

// MARK: - Shared Search Input

private func searchField(prompt: LocalizedStringKey, text: Binding<String>) -> some View {
  let box = RoundedRectangle(cornerRadius: 12, style: .continuous)
  return HStack(spacing: 8) {
    Image(icon: .search).font(Typography.icon(16)).foregroundStyle(Palette.faint)
    TextField(prompt, text: text)
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .submitLabel(.search)
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
    if !text.wrappedValue.isEmpty {
      Button {
        text.wrappedValue = ""
      } label: {
        Image(icon: .xCircle).font(Typography.icon(15)).foregroundStyle(Palette.faint)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Clear"))
    }
  }
  .padding(.horizontal, 12)
  .frame(height: 40)
  .background(Palette.subtle, in: box)
  .overlay(box.strokeBorder(Palette.line, lineWidth: 0.5))
}

/// Adaptive picker presentation: uses a popover on regular-width iPad layouts and a bottom sheet on iPhone.
struct AdaptivePickerPresentation<PickerContent: View>: ViewModifier {
  @Binding var isPresented: Bool
  let regular: Bool
  var popoverWidth: CGFloat = 390
  @ViewBuilder let picker: () -> PickerContent

  func body(content: Content) -> some View {
    if regular {
      content.popover(isPresented: $isPresented) {
        picker()
          .frame(minWidth: popoverWidth, maxWidth: popoverWidth)
      }
    } else {
      content.sheet(isPresented: $isPresented) {
        picker()
      }
    }
  }
}

extension View {
  func adaptivePicker<PickerContent: View>(
    isPresented: Binding<Bool>,
    regular: Bool,
    popoverWidth: CGFloat = 390,
    @ViewBuilder content: @escaping () -> PickerContent
  ) -> some View {
    modifier(
      AdaptivePickerPresentation(
        isPresented: isPresented, regular: regular, popoverWidth: popoverWidth, picker: content))
  }
}
