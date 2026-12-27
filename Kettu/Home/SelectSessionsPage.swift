import KettuKit
import SwiftUI

/// Home's sessions with a circle before each, to pin, mark, archive or delete many at once.
struct SelectSessionsPage: View {
  let hosts: [HostModel]
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @AppStorage(HomeBotOrder.key) private var botOrder = ""
  @State private var chosen: Set<String> = []
  @State private var deleting = false
  @State private var archiving: ArchivePickedAsk?
  @State private var archived = false

  var body: some View {
    let groups = groups
    let all = groups.flatMap(\.projects).flatMap(\.nodes)
    let picked = all.filter { chosen.contains($0.id) }.compactMap { node in node.session.map { (node.host, $0) } }
    NavigationStack {
      List {
        ForEach(groups, id: \.host.id) { group in
          Section {
            ForEach(group.projects) { project in
              folder(project)
              ForEach(project.nodes) { row($0) }
            }
          } header: {
            if groups.count > 1 { heading(group.host, first: group.host.id == groups.first?.host.id) }
          }
          .listSectionSeparator(.hidden)
        }
      }
      .environment(\.defaultMinListHeaderHeight, 0)
      .plainList()
      .listSectionSpacing(0)
      .kettuNavigationTitle(picked.isEmpty ? Text("Select sessions") : Text("\(picked.count) selected"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Image(icon: .close)
          }
          .accessibilityLabel("Close")
        }
        ToolbarItem(placement: .topBarTrailing) {
          if picked.count == all.count && !all.isEmpty {
            Button("Select none") { chosen = [] }
          } else {
            Button("Select all") { chosen = Set(all.map(\.id)) }
          }
        }
        ToolbarItemGroup(placement: .bottomBar) { actions(picked) }
      }
      .tint(Palette.ink)
    }
    .popHost()
    .sheet(item: $archiving, onDismiss: { if archived { dismiss() } }) { ask in
      ArchivePickedSheet(ask: ask) { subSessions in
        archive(ask.picked, subSessions: subSessions)
        archived = true
      }
    }
    .alert("Delete \(picked.count) sessions?", isPresented: $deleting) {
      Button("Delete", role: .destructive) {
        for (host, summary) in picked { host.delete(summary.id) }
        dismiss()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("They are deleted from the computer with everything in them. This cannot be undone.")
    }
    .sensoryFeedback(.selection, trigger: chosen)
  }

  private struct Group {
    let host: HostModel
    let projects: [HomeProject]
  }

  /// Every project's own sessions, on the computers that can take a change now.
  private var groups: [Group] {
    hosts.filter(\.state.isConnected).compactMap { host in
      let projects = HomeProject.rows(for: host, shownBotIds: app.shownProjectBotIds).compactMap {
        item -> HomeProject? in
        let nodes = item.rows.flatMap(\.nodes).filter { $0.session.map { !$0.isBotWork } ?? false }
        return nodes.isEmpty ? nil : HomeProject(host: host, project: item.project, nodes: nodes)
      }
      let named = projects.filter { $0.project != nil } + projects.filter { $0.project == nil }
      return named.isEmpty ? nil : Group(host: host, projects: named)
    }
  }

  private func heading(_ host: HostModel, first: Bool) -> some View {
    HStack(spacing: 10) {
      HostIcon(host.info, size: 18, relativeTo: .callout).frame(width: HomeSize.mark)
      Text(verbatim: host.displayName).font(Typography.scaled(16, .semibold, relativeTo: .callout)).lineLimit(1)
      Spacer(minLength: 0)
    }
    .foregroundStyle(Palette.ink)
    .homeRow()
    .background(Palette.app)
    .textCase(nil)
    .listRowInsets(EdgeInsets())
    .accessibilityAddTraits(.isHeader)
  }

  private func folder(_ item: HomeProject) -> some View {
    let ids = item.nodes.map(\.id)
    let whole = ids.allSatisfy(chosen.contains)
    return Button {
      if whole { chosen.subtract(ids) } else { chosen.formUnion(ids) }
    } label: {
      HStack(spacing: 10) {
        SwiftUI.Group {
          if let project = item.project {
            ProjectIconMark(
              icon: project.icon, size: 23, fallback: .folder(repo: project.isRepository), dynamicType: false)
          } else {
            Image(icon: .folder).font(Typography.icon(20)).foregroundStyle(Palette.ink2)
          }
        }
        .frame(width: HomeSize.mark)
        item.name.font(Typography.scaled(17, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 0)
      }
      .homeRow()
    }
    .buttonStyle(RowPressStyle())
    .accessibilityHint(whole ? Text("Double-tap to select none of it") : Text("Double-tap to select all of it"))
    .plainRow()
  }

  private func row(_ node: HomeNode) -> some View {
    let on = chosen.contains(node.id)
    return Button {
      if on { chosen.remove(node.id) } else { chosen.insert(node.id) }
    } label: {
      HStack(spacing: 12) {
        ZStack {
          Circle().strokeBorder(Palette.faint, lineWidth: 1.4).opacity(on ? 0 : 1)
          if on {
            Circle().fill(Palette.control)
            Image(icon: .check).font(Typography.icon(13, .bold)).foregroundStyle(.white)
          }
        }
        .frame(width: 22, height: 22)
        HomeNodeLabel(node: node, run: nil, counts: false)
      }
      .homeRow()
    }
    .buttonStyle(RowPressStyle())
    .accessibilityAddTraits(on ? .isSelected : [])
    .plainRow()
  }

  @ViewBuilder private func actions(_ picked: [(HostModel, SessionSummary)]) -> some View {
    PopButton(items: {
      let model = PinMenuModel.buildMultiSession(
        sessions: picked.map { host, summary in
          (
            scratch: summary.scratch,
            current: summary.effectivePinScope,
            supportsSidebarPins: host.supportsSidebarPins,
            computerName: host.displayName
          )
        },
        showsComputerLevel: app.showsComputerLevel
      )
      return PinPopMenuItems.subItems(
        model: model,
        onPick: { scope in
          if picked.count == 1 {
            act(picked) { host, summary in app.pinSession(host, summary, to: scope) }
          } else {
            let previous = picked.map { ($0.0, $0.1.id, $0.1.effectivePinScope) }
            act(picked) { host, summary in app.pinSession(host, summary, to: scope, showToast: false) }
            app.toast = Toast(message: scope.pinnedNotice) {
              for (host, id, prior) in previous {
                if let current = host.summary(id) { app.pinSession(host, current, to: prior, showToast: false) }
              }
            }
          }
        },
        onUnpin: {
          if picked.count == 1 {
            act(picked) { host, summary in app.pinSession(host, summary, to: nil) }
          } else {
            let previous = picked.map { ($0.0, $0.1.id, $0.1.effectivePinScope) }
            act(picked) { host, summary in app.pinSession(host, summary, to: nil, showToast: false) }
            app.toast = Toast(message: String(localized: "Unpinned")) {
              for (host, id, prior) in previous {
                if let current = host.summary(id) { app.pinSession(host, current, to: prior, showToast: false) }
              }
            }
          }
        }
      )
    }) {
      Image(icon: .pin)
    }
    .accessibilityLabel(Text("Pin"))
    .disabled(picked.isEmpty)
    Spacer()
    Button {
      act(picked) { host, summary in if summary.attention == .unread { host.markUnread(summary.id, false) } }
    } label: {
      Image(icon: .checkDouble)
    }
    .accessibilityLabel("Mark as read")
    .disabled(!picked.contains { $0.1.attention == .unread })
    Spacer()
    Button {
      let ask = ArchivePickedAsk(picked: picked)
      if ask.selections.contains(where: { !$0.selection.running.isEmpty }) {
        archiving = ask
      } else {
        archive(picked, subSessions: true)
        dismiss()
      }
    } label: {
      Image(icon: .archiveBox)
    }
    .accessibilityLabel("Archive")
    .disabled(picked.isEmpty)
    Spacer()
    Button(role: .destructive) {
      deleting = true
    } label: {
      Image(icon: .trash).foregroundStyle(picked.isEmpty ? Palette.faint : Palette.danger)
    }
    .accessibilityLabel("Delete")
    .disabled(picked.isEmpty)
  }

  private func archive(_ picked: [(HostModel, SessionSummary)], subSessions: Bool) {
    let undoItems = picked.map { ($0.0, $0.1.id, $0.1.effectivePinScope) }
    for (host, selection) in ArchivePickedAsk(picked: picked).selections {
      for id in selection.targets(subSessions: subSessions) { host.archive(id, subSessions: subSessions) }
    }
    app.toast = Toast(message: String(localized: "Archived \(picked.count) sessions")) {
      for (host, id, pin) in undoItems { host.unarchive(id, restorePin: pin) }
    }
  }

  private func act(_ picked: [(HostModel, SessionSummary)], _ each: (HostModel, SessionSummary) -> Void) {
    for (host, summary) in picked { each(host, summary) }
    dismiss()
  }
}

/// Archiving the picked sessions while some of them, or sessions under them, still run.
private struct ArchivePickedAsk: Identifiable {
  let id = UUID()
  let picked: [(HostModel, SessionSummary)]

  @MainActor var selections: [(host: HostModel, selection: ArchiveSelection)] {
    var hosts: [HostModel] = []
    for (host, _) in picked where !hosts.contains(where: { $0 === host }) { hosts.append(host) }
    return hosts.map { host in
      let ids = picked.filter { $0.0 === host }.map(\.1.id)
      return (host, ArchiveSelection(ids, summaries: host.summaries))
    }
  }
}

/// The confirm sheet before archiving several sessions with work running: what runs, a warning
/// that archiving stops it, then the choices archiving one session offers.
private struct ArchivePickedSheet: View {
  let ask: ArchivePickedAsk
  let confirm: (_ subSessions: Bool) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var work: [String: RunningWork] = [:]

  var body: some View {
    let selections = ask.selections
    let running = selections.flatMap { item in item.selection.running.map { (item.host, $0) } }
    VStack(alignment: .leading, spacing: 0) {
      Text("Archive \(ask.picked.count) sessions?")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 20)
        .padding(.top, 28)
      Text("Still running:")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 20)
        .padding(.top, 14)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(Array(running.enumerated()), id: \.element.1.id) { index, item in
            ArchiveSessionRow(host: item.0, session: item.1, work: work[item.1.id])
              .overlay(alignment: .top) {
                if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
              }
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      .scrollBounceBehavior(.basedOnSize)
      .padding(.horizontal, 20)
      .padding(.top, 8)
      Banner(tone: .warn, icon: .alert) {
        Text("Archiving stops what these sessions are running, and Undo does not bring it back.")
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 20)
      .padding(.top, 12)
      VStack(spacing: 8) {
        if selections.contains(where: \.selection.hasUnpickedSubSessions) {
          Button {
            confirm(false)
            dismiss()
          } label: {
            Text("Archive only selected")
          }
          .buttonStyle(.secondary(.large, fill: true))
        }
        Button {
          confirm(true)
          dismiss()
        } label: {
          Text("Stop and archive all")
        }
        .buttonStyle(.danger(.large, fill: true))
        Button("Cancel") { dismiss() }
          .buttonStyle(.ghost(.large, fill: true))
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
    }
    .presentationDetents([.fraction(0.66), .large])
    .kettuSheet()
    .task {
      for item in selections {
        guard let found = try? await item.host.client.runningWork(item.selection.running.map(\.id)) else { continue }
        for entry in found { work[entry.sessionId] = entry }
      }
    }
  }
}
