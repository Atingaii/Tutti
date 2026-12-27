import KettuKit
import SwiftUI

/// A computer's own terminals, whichever folder they started in; a new one starts in its home, or
/// in a project's folder when the home is not one.
struct HostTerminalPage: View {
  let host: HostModel
  @State private var home: String?
  /// The computer was asked for its home folder, whether or not it said.
  @State private var asked = false
  @State private var folder: String?

  /// The computer has said what it needs to for a folder to be chosen.
  private var ready: Bool { asked && host.known.contains(.projects) }
  private var start: String? {
    ready ? TerminalStart.folder(home: home, projects: host.projects, keeping: folder) : nil
  }

  var body: some View {
    TerminalPage(host: host, cwd: start, whole: true, home: home, noProject: ready && start == nil)
      .onChange(of: start, initial: true) { folder = start }
      .task(id: host.state.isConnected) {
        guard home == nil, host.state.isConnected else { return }
        home = try? await host.client.fsRoots().home
        asked = true
      }
  }
}

/// The project's terminals on the host, as tabs over a terminal that fills the page, with a key
/// bar above the keyboard. After five minutes away it asks for Face ID before showing again.
struct TerminalPage: View {
  let host: HostModel
  /// Where a new terminal starts: the session's project, or on the computer's page the folder
  /// `HostTerminalPage` chose.
  let cwd: String?
  var sessionId: String?
  /// Whether the project is a Git repository, for the mark on its line outside a session.
  var repo = false
  /// Every terminal of the computer, rather than the project's.
  var whole = false
  /// The computer's home folder, on its own page.
  var home: String?
  /// The computer has no project to start a terminal in.
  var noProject = false

  @Environment(AppModel.self) private var app: AppModel?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @State private var model: TerminalsModel?
  @State private var lock = TerminalLock()
  /// This page among those that show the computer's terminals.
  @State private var pageId = UUID()
  @State private var renaming: TerminalInfo?
  @State private var newName = ""
  @State private var closing: TerminalInfo?
  @State private var area = CGSize(width: 360, height: 480)
  /// The owner stopped letting devices use the terminal while the page was open.
  @State private var turnedOff = false
  /// A Take over or Hand back on its way.
  @State private var switching = false
  /// The terminals this page started in a project's folder because the home folder is not one.
  @State private var startedElsewhere: Set<String> = []
  /// Counts the times the page has its terminals read, after which it may start the first one.
  @State private var arrivals = 0

  /// Whose tabs show: the project's folder, or nil for the computer's.
  private var place: String? { whole ? nil : cwd }
  private var canType: Bool { host.state.isConnected && model?.connection == .connected }
  private var appLocked: Bool { app?.lock.locked == true || app?.lock.unlocking == true }

  private var offline: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }

  var body: some View {
    Group {
      if let model {
        content(model)
      } else {
        PanelEmpty(
          icon: .terminal, title: Text("Terminals are off on \(host.displayName)"),
          detail: Text("A terminal runs as you on the computer, so its owner turns it on there, in Remote access.")
        ) {
          NavigationLink {
            HostManagePage(host: host, page: .remote)
          } label: {
            Label("Remote access on \(host.displayName)", image: .wifi).labelStyle(.titleAndIcon)
          }
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .background(TerminalPalette.ground)
    .kettuNavigationTitle(Text("Terminal"), ground: TerminalPalette.ground) {
      HStack(spacing: 4) {
        if whole {
          HostIcon(host.info, size: 11, relativeTo: .caption)
          Text(verbatim: [host.displayName, folder].compactMap(\.self).joined(separator: " · "))
        } else if let cwd {
          Text(verbatim: host.projectName(cwd))
        }
      }
      .lineLimit(1)
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let model, let cwd, !lock.locked {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await newTerminal(model, in: cwd) }
          } label: {
            if model.creating { DotMatrix(phase: .chase, size: 15, tint: Palette.ink) } else { Image(icon: .plus) }
          }
          .disabled(!canType || model.creating)
          .accessibilityLabel("New terminal")
        }
      }
    }
    .toolbarColorScheme(.dark, for: .navigationBar)
    // The page is as dark as the terminal's own ground in either appearance.
    .environment(\.colorScheme, .dark)
    .task {
      guard let model = TerminalsModel.of(host) else { return }
      _ = lock.arrive(phase: scenePhase, appLocked: appLocked)
      self.model = model
      await model.reopenIfNeeded()
      if !model.loaded { await model.reload() }
      arrivals += 1
      await lock.unlock(automatic: true)
    }
    .onChange(of: host.terminalAllowed) { _, allowed in
      if !allowed { turnedOff = true }
    }
    .alert("Terminal turned off", isPresented: $turnedOff) {
      Button("OK") { dismiss() }
    } message: {
      Text("The owner of this computer stopped letting devices use its terminal. Its terminals keep running there.")
    }
    .onDisappear {
      lock.leave()
      model?.show(nil, in: place, by: pageId)
    }
    .onChange(of: appLocked) { _, locked in
      if lock.appLockChanged(locked) {
        Task { await lock.unlock(automatic: true) }
      }
    }
    .onChange(of: scenePhase) { old, phase in
      if lock.sceneChanged(from: old, to: phase, appLocked: appLocked) {
        Task { await lock.unlock(automatic: true) }
      }
    }
    .onChange(of: canType, initial: true) { model?.canType = canType }
    // Not from the task above, which keeps the folder as it was when the page appeared.
    .onChange(of: "\(cwd ?? "") \(canType) \(arrivals)") {
      if let model, arrivals > 0 { openFirst(model) }
    }
  }

  // MARK: Parts

  /// "~/code", where the shown terminal started.
  private var folder: String? {
    (model?.selected(in: place)?.projectPath ?? cwd).map(shortPath)
  }

  /// A path on the computer, under its home as "~" where the home is known.
  private func shortPath(_ path: String) -> String {
    guard let home, path == home || path.hasPrefix(home + "/") else { return NewSessionView.shortPath(path) }
    return "~" + path.dropFirst(home.count)
  }

  /// A terminal opened from a project's page: its folder, and that it belongs to no session.
  private func projectLine(_ cwd: String) -> some View {
    HStack(spacing: 7) {
      ProjectIconMark(
        icon: host.projectIcon(cwd),
        size: 14,
        fallback: .folder(repo: repo),
        defaultIconTint: Palette.iconInk,
        dynamicType: false
      )
      Text(verbatim: NewSessionView.shortPath(cwd))
        .font(Typography.mono(13, relativeTo: .footnote))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 0)
      Text("Not in a session").font(.footnote).foregroundStyle(.tertiary)
    }
    .padding(.horizontal, 16)
    .frame(height: 36)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  /// Under a terminal's tabs, why it did not start in the home folder, and where it did.
  private func elsewhereLine(_ path: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Image(icon: .folder).font(Typography.icon(13)).foregroundStyle(Palette.iconInk)
      Text("The home folder is not a project, so this terminal started in \(shortPath(path)).")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  /// Rename, Restart once it ended, and Close, on a tab's long press.
  @ViewBuilder private func terminalActions(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
    Button {
      newName = model.name(info)
      renaming = info
    } label: {
      Label("Rename", image: .edit)
    }
    if info.exitCode != nil || model.stale.contains(info.id) {
      Button {
        Task { await model.restart(info) }
      } label: {
        Label("Restart", image: .refresh)
      }
    }
    Button(role: .destructive) {
      close(info, model)
    } label: {
      Label("Close", image: .close)
    }
  }

  @ViewBuilder private func content(_ model: TerminalsModel) -> some View {
    let list = model.terminals(in: place)
    let shown = model.selected(in: place)
    VStack(spacing: 0) {
      tabs(model, list: list, shown: shown).disabled(lock.locked)
      if sessionId == nil, !whole, let cwd { projectLine(cwd) }
      if let shown, startedElsewhere.contains(shown.id), !lock.locked { elsewhereLine(shown.projectPath) }
      if let shown, let owner = shown.owner, !lock.locked { ownerLine(shown, owner, model) }
      ZStack {
        if let shown {
          // Locked, the tabs stay so the user knows where they are, and the output stays
          // blurred and takes no typing until they unlock.
          TerminalScreen(
            session: model.session(for: shown.id),
            focus: !lock.locked && canType && shown.exitCode == nil && !model.stale.contains(shown.id)
              && shown.control?.heldByAgent != true,
            locked: lock.locked
          )
          .padding(.horizontal, 14)
          .padding(.top, 8)
          .allowsHitTesting(shown.control?.heldByAgent != true)
          .overlay { if shown.control?.heldByAgent == true, !lock.locked { EdgeLight() } }
          .blur(radius: lock.locked ? 9 : 0)
          .allowsHitTesting(!lock.locked)
          .accessibilityHidden(lock.locked)
        }
        if lock.locked {
          lockedView
        } else if offline {
          PanelEmpty(
            icon: .terminal, title: Text("Waiting for \(host.displayName)"),
            detail: Text(
              "The shells keep running there. The terminal comes back on its own once the computer is online.")
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .background(TerminalPalette.ground)
        } else if shown != nil {
          EmptyView()
        } else if model.loaded, !model.creating {
          empty(model)
        } else {
          ProgressView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: {
        area = $0
      }
      if let shown, !lock.locked {
        if shown.waiting == "password", shown.control?.heldByAgent != true { passwordStrip(shown) }
        endedBar(model, shown)
        controlBar(model, shown)
      }
    }
    .onChange(of: shown?.id, initial: true) { _, id in model.show(id, in: place, by: pageId) }
    .alert("Open this link?", isPresented: Binding(get: { model.link != nil }, set: { if !$0 { model.link = nil } })) {
      Button("Open") { if let link = model.link { openURL(link) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(model.link?.absoluteString ?? "")
    }
    .alert("Rename the terminal", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Terminal name", text: $newName)
      Button("Rename") { if let renaming { Task { await model.rename(renaming.id, to: newName) } } }
      Button("Cancel", role: .cancel) {}
    }
    .alert("End this terminal?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })) {
      Button("End process", role: .destructive) {
        if let closing { Task { await model.close(closing) } }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(closing.map(model.name) ?? "") is still running. Closing the tab ends it.")
    }
    .alert(
      "Something went wrong", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.error ?? "")
    }
  }

  private func tabs(_ model: TerminalsModel, list: [TerminalInfo], shown: TerminalInfo?) -> some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(list) { info in
            TerminalTab(
              agentId: info.owner?.agentId,
              name: model.name(info), exitCode: info.exitCode, stale: model.stale.contains(info.id),
              busy: info.busy && info.exitCode == nil, unseen: model.activity.contains(info.id) && info.id != shown?.id,
              selected: info.id == shown?.id
            ) {
              model.show(info.id, in: place)
            }
            .id(info.id)
            .contextMenu { terminalActions(info, model) }
          }
        }
      }
      .scrollIndicators(.hidden)
      .contentMargins(.horizontal, 14, for: .scrollContent)
      .frame(height: list.isEmpty ? 0 : 44)
      .onChange(of: shown?.id) { _, id in
        if let id { withAnimation { proxy.scrollTo(id) } }
      }
    }
  }

  @ViewBuilder private func endedBar(_ model: TerminalsModel, _ info: TerminalInfo) -> some View {
    let stale = model.stale.contains(info.id)
    if stale || info.exitCode != nil {
      HStack(spacing: 10) {
        Group {
          if stale {
            Text("Terminal stopped unexpectedly").foregroundStyle(Palette.dangerStrong)
          } else {
            Text("Exited with code \(info.exitCode ?? 0)").foregroundStyle(.secondary)
          }
        }
        .font(.footnote)
        Spacer()
        Button {
          Task { await model.restart(info) }
        } label: {
          Label("Restart", image: .refresh)
        }
        .buttonStyle(.secondary(.small, pill: true))
        .disabled(!canType)
      }
      .padding(.horizontal, 20)
      .frame(minHeight: 44)
      .background(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
  }

  /// Over a terminal an agent started: who and when, and Stop while its command runs, which
  /// sends Control-C as the desktop's does.
  private func ownerLine(_ info: TerminalInfo, _ owner: TerminalOwner, _ model: TerminalsModel) -> some View {
    let agent = host.harnessName(owner.agentId)
    let time = Date(timeIntervalSince1970: info.createdAt / 1000).formatted(date: .omitted, time: .shortened)
    return HStack(spacing: 8) {
      AgentMark(owner.agentId, size: 14)
      Group {
        if owner.fromReply == true {
          Text("Run from \(agent)’s reply · \(time)")
        } else {
          Text("Started by \(agent) · \(time)")
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      Spacer(minLength: 0)
      if info.busy, info.exitCode == nil, !model.stale.contains(info.id) {
        DangerStop(height: 28) {
          Task {
            do { try await model.client.input(info.id, data: "\u{03}") } catch { model.failed(error) }
          }
        }
        .disabled(!canType)
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 44)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  /// While its program waits for a password: type it here, unseen by the agent.
  private func passwordStrip(_ info: TerminalInfo) -> some View {
    let agentId = info.owner?.agentId ?? sessionId.flatMap { host.summaries[$0]?.agentId }
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(icon: .lock).font(Typography.icon(16)).foregroundStyle(Palette.att)
      Group {
        if let agentId {
          Text(
            "\(Text("Type the password here and press Enter").fontWeight(.semibold)) · It stays hidden as you type, and \(host.harnessName(agentId)) cannot see it"
          )
        } else {
          Text("\(Text("Type the password here and press Enter").fontWeight(.semibold)) · It stays hidden as you type")
        }
      }
      .font(.footnote)
      .foregroundStyle(Palette.ink)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(Palette.attTint)
  }

  /// Who has the terminal while an agent's turn uses it: the agent with Take over, or the user,
  /// once they took it over, with Hand back.
  @ViewBuilder private func controlBar(_ model: TerminalsModel, _ info: TerminalInfo) -> some View {
    let agentId = info.owner?.agentId ?? sessionId.flatMap { host.summaries[$0]?.agentId } ?? ""
    let agent = host.harnessName(agentId)
    switch info.control {
    case .agent:
      ControlBar(
        agentId: agentId, title: Text("\(agent) is using \(Text("this terminal").fontWeight(.semibold))"),
        note: Text("Typing waits until you take over")
      ) {
        controlButton(Label("Take over", image: .hand), kind: .primary) { control(model, info, take: true) }
          .disabled(switching || !canType)
      }
      .padding(.top, 8)
    case .you:
      ControlBar(
        agentId: agentId, title: Text("You took over this terminal").fontWeight(.semibold),
        note: Text("\(agent) is waiting")
      ) {
        controlButton(Label("Hand back", image: .undo), kind: .secondary) { control(model, info, take: false) }
          .disabled(switching || !canType)
      }
      .padding(.top, 8)
    default: EmptyView()
    }
  }

  private func controlButton(
    _ label: Label<Text, Image>, kind: KettuButtonStyle.Kind, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      if switching {
        ProgressView().controlSize(.mini)
      } else {
        label
      }
    }
    .buttonStyle(KettuButtonStyle(kind: kind, size: .small, pill: true))
  }

  private func control(_ model: TerminalsModel, _ info: TerminalInfo, take: Bool) {
    switching = true
    Task {
      defer { switching = false }
      do {
        _ = take ? try await model.client.takeOver(info.id) : try await model.client.handBack(info.id)
      } catch {
        model.failed(error)
      }
    }
  }

  /// Over the blurred output: Face ID, why it is locked, and Unlock.
  private var lockedView: some View {
    VStack(spacing: 6) {
      Image(systemName: AppLock.biometrySystemImage)
        .font(.system(size: 32))
        .foregroundStyle(Palette.ink)
        .padding(.bottom, 6)
      Text("Terminal locked").font(.headline).foregroundStyle(Palette.ink)
      Text("You were away for more than 5 minutes. The shells kept running on \(host.displayName).")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      if let failure = lock.failure {
        Text(failure).font(.footnote).foregroundStyle(Palette.dangerStrong)
      }
      Button("Unlock") { Task { await lock.unlock() } }
        .buttonStyle(.primary(pill: true))
        .padding(.top, 8)
        .disabled(lock.unlocking)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(TerminalPalette.lockVeil)
  }

  private func empty(_ model: TerminalsModel) -> some View {
    VStack(spacing: 12) {
      Text(whole ? "No terminal is open." : "No terminal in this project.").font(.subheadline).foregroundStyle(
        .secondary)
      if noProject {
        Text("A terminal opens in a project’s folder, and \(host.displayName) has no project to use.")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 40)
      }
      if cwd != nil {
        Button {
          guard let cwd else { return }
          Task { await newTerminal(model, in: cwd) }
        } label: {
          Label("New terminal", image: .plus)
        }
        .buttonStyle(.secondary(.small, pill: true))
        .disabled(!canType)
      }
    }
  }

  // MARK: Actions

  /// Opening in a project without terminals starts one, as the desktop's panel does.
  private func openFirst(_ model: TerminalsModel) {
    guard let cwd, model.terminals(in: place).isEmpty, canType, !model.creating else { return }
    Task { await newTerminal(model, in: cwd) }
  }

  private func newTerminal(_ model: TerminalsModel, in project: String) async {
    let size = TerminalsModel.estimatedSize(width: area.width - 28, height: area.height - 10)
    let info = await model.create(in: project, cols: size.cols, rows: size.rows)
    if let info, let home, SessionLocationInfo.normalizePath(project) != SessionLocationInfo.normalizePath(home) {
      startedElsewhere.insert(info.id)
    }
    if whole, let id = model.shownId { model.show(id, in: nil) }
  }

  /// A running command is ended only after the user confirms, naming it.
  private func close(_ info: TerminalInfo, _ model: TerminalsModel) {
    if info.busy, info.exitCode == nil, !model.stale.contains(info.id) {
      closing = info
    } else {
      Task { await model.close(info) }
    }
  }
}

/// A terminal's tab, named after its process: a green dot while it runs a command, a blue one while
/// it has output the user has not seen, and the exit code once its shell has exited.
private struct TerminalTab: View {
  /// The agent that started it, marked before its name.
  let agentId: String?
  let name: String
  let exitCode: Int?
  let stale: Bool
  let busy: Bool
  let unseen: Bool
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        if let agentId { AgentMark(agentId, size: 13) }
        if busy || unseen { Circle().fill(busy ? Palette.online : Palette.control).frame(width: 6, height: 6) }
        Text(verbatim: name).lineLimit(1)
        if let note = exitCode.map(String.init) ?? (stale ? "!" : nil) {
          Text(verbatim: note).foregroundStyle(Palette.faint)
        }
      }
      .font(Typography.mono(13, relativeTo: .footnote))
      .foregroundStyle(selected ? Palette.ink : Palette.ink3)
      .padding(.horizontal, 12)
      .frame(height: 30)
      .background(
        selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .padding(.vertical, 7)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(accessibilityText)
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
  }

  private var accessibilityText: Text {
    if let exitCode { return Text("\(name), exited with code \(exitCode)") }
    if stale { return Text("\(name), stopped unexpectedly") }
    return unseen ? Text("\(name), new output") : Text(name)
  }
}
