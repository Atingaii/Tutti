import KettuKit
import SwiftUI
import UIKit

/// A terminal, a device, or the session's open desktop browser tabs.
enum SessionSurface: Hashable {
  case terminal(String)
  case device(String)
  case browser
}

/// Who operates a surface, drawn on its whole tab: the agent using it, a step it asks of the user,
/// or the user, who took it over.
enum SurfaceTabState {
  case plain, on, agent, asks, you
}

/// The surface each session showed last, while the app runs.
private var lastShown: [String: SessionSurface] = [:]

/// A session's terminals and devices on one page: one row of tabs, with who operates each drawn
/// on its tab, over the shown one, which fills the page. Plus opens a terminal or one of the
/// computer's devices. A terminal asks for Face ID after five minutes away, as the project's does.
struct SurfacesPage: View {
  let session: SessionModel
  var initialFocus: SurfacesFocus?

  @Environment(AppModel.self) private var app: AppModel?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openBotPage) private var openBotPage
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var terminals: TerminalsModel?
  @State private var devices: MobileDevicesModel
  @State private var choice: SessionSurface?
  @State private var lock = TerminalLock()
  /// This page among those that show the computer's terminals.
  @State private var pageId = UUID()
  @State private var adding = false
  @State private var renaming: TerminalInfo?
  @State private var newName = ""
  @State private var closing: TerminalInfo?
  @State private var area = CGSize(width: 360, height: 480)
  /// The owner stopped letting devices use the terminal while the page was open.
  @State private var turnedOff = false
  /// A Take over or Hand back on its way.
  @State private var switching = false
  @State private var startedFirst = false
  @State private var keyboard = false
  @State private var keysOpen = false
  /// Anchored tap-guard bubble location when user taps a device while the agent operates it.
  @State private var deviceTapBubble: CGPoint?
  /// When the recording of the device shown began, while it records.
  @State private var recordingSince: Date?
  /// The shown device's appearance, `light` or `dark`; nil where the host can't set it.
  @State private var appearance: String?
  @State private var toast: MarketToast?
  @State private var deviceListWatchToken = UUID()
  @State private var isOnScreen = false

  init(session: SessionModel, initialFocus: SurfacesFocus? = nil) {
    self.session = session
    self.initialFocus = initialFocus
    _devices = State(initialValue: MobileDevicesModel.of(session.host))
    _terminals = State(initialValue: TerminalsModel.of(session.host))
  }

  private var host: HostModel { session.host }
  private var sessionId: String { session.id }
  private var folder: String? { session.folder }
  private var agentId: String { host.summaries[sessionId]?.agentId ?? session.session?.agentId ?? "" }

  private var terminalList: [TerminalInfo] { terminals?.terminals(of: sessionId) ?? [] }
  private var deviceList: [MobileDevice] { devices.devices(of: sessionId) }
  private var browserTabList: [SessionBrowserTab] { host.browserTabs.tabs(for: sessionId) }
  private var devicesOffered: Bool { devices.offered == true }

  private var canType: Bool { host.state.isConnected && terminals?.connection == .connected }
  private var appLocked: Bool { app?.lock.locked == true || app?.lock.unlocking == true }
  private var guardsTerminal: Bool { terminals != nil && shownTerminal != nil }

  private var offline: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }

  /// The surface on screen: the one chosen while it is still there, else honoring `initialFocus`,
  /// else the one shown last, the first terminal, the first device, then the session's browser tabs.
  private var shown: SessionSurface? {
    var surfaces = terminalList.map { SessionSurface.terminal($0.id) } + deviceList.map { .device($0.id) }
    if !browserTabList.isEmpty { surfaces.append(.browser) }
    let opening = devices.opening[sessionId].map(SessionSurface.device)
    if let choice, surfaces.contains(choice) || choice == opening { return choice }
    if let initialFocus {
      switch initialFocus {
      case .device:
        // The one tapped or shown last, so a page built again as an iPad turns stays on it.
        if let device = devices.selected(in: sessionId) { return .device(device.id) }
        if let opening { return opening }
        if devicesOffered { return nil }
      case .terminal:
        // The one shown last, so a page built again as an iPad turns stays on it with its keyboard.
        if let terminal = terminals?.selected(of: sessionId) { return .terminal(terminal.id) }
      case .chatTerminals:
        // No device or browser in a terminal's place: those are a tap away in the row of tabs.
        var last: String?
        if case .terminal(let id) = lastShown[sessionId] { last = id }
        return SurfacesFocus.chatTerminal(among: terminalList.map(\.id), last: last).map(SessionSurface.terminal)
      }
    }
    if let last = lastShown[sessionId], surfaces.contains(last) { return last }
    return surfaces.first
  }

  private var shownTerminal: TerminalInfo? {
    guard case .terminal(let id) = shown else { return nil }
    return terminalList.first { $0.id == id }
  }

  /// The device being opened, while it is the one shown.
  private var openingShown: String? {
    guard let opening = devices.opening[sessionId], shown == .device(opening) else { return nil }
    return opening
  }

  private var shownDevice: MobileDevice? {
    guard openingShown == nil, case .device(let id) = shown else { return nil }
    return deviceList.first { $0.id == id }
  }

  /// The device whose screen can stream now.
  private var streaming: MobileDevice? {
    guard let device = shownDevice, device.state == .booted || device.state == .connected else { return nil }
    return device
  }

  private var showsDevicePicker: Bool {
    guard openingShown == nil, shownTerminal == nil, shownDevice == nil, shown != .browser else { return false }
    if terminals == nil && devicesOffered { return true }
    if initialFocus == .device && deviceList.isEmpty && devicesOffered && choice == nil { return true }
    return false
  }

  /// Whether a host device list or device surface is currently visible on this page.
  private var watchesDeviceList: Bool {
    shownDevice != nil || openingShown != nil || showsDevicePicker || (adding && devicesOffered)
  }

  private func syncDeviceListWatch() {
    if isOnScreen && watchesDeviceList {
      let wasRetained = devices.listWatcher.isRetained(deviceListWatchToken)
      devices.listWatcher.retain(deviceListWatchToken)
      if !wasRetained {
        Task { await devices.load() }
      }
    } else {
      devices.listWatcher.release(deviceListWatchToken)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      if !terminalList.isEmpty || !deviceList.isEmpty || !browserTabList.isEmpty || devices.opening[sessionId] != nil
        || canAdd
      {
        tabRow.disabled(lock.locked && shownTerminal != nil)
      }
      surface
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .allowsHitTesting(!adding)
    .overlay(alignment: .topTrailing) {
      if adding {
        GeometryReader { geometry in
          let maxHeight = FloatingMenuLayout.maxHeightBelow(
            containerHeight: geometry.size.height,
            topOffset: 42
          )
          ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle())
              .onTapGesture { closeAdd() }
              .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeAdd() })
            addMenu(maxHeight: maxHeight)
              // Opaque under the glass, so the menu reads the same over a dark terminal.
              .background(Palette.raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
              .frame(width: 300)
              .padding(.trailing, 12)
              .padding(.top, 42)
              .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
      }
    }
    .onDisappear { adding = false }
    .overlay(alignment: .bottom) {
      if let toast {
        MarketToastView(toast: toast) { self.toast = nil }
          .padding(.bottom, 80)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(2.5))
            self.toast = nil
          }
      }
    }
    .animation(.easeOut(duration: 0.2), value: toast)
    .panelPage(
      Text("Terminals and devices"), subtitle: host.summaries[sessionId].map { host.projectName($0.projectPath) },
      gradient: false
    )
    .toolbar {
      if let device = shownDevice {
        ToolbarItem(placement: .topBarTrailing) { deviceMenu(device) }
      }
    }
    .drawer(isPresented: $keysOpen) {
      if let device = streaming {
        DeviceKeysPanel(device: device) { devices.stream?.send(.button($0)) }
      }
    }
    .task {
      if guardsTerminal {
        _ = lock.arrive(phase: scenePhase, appLocked: appLocked)
      }
      async let loaded: Void = devices.load()
      async let loadedBrowserTabs: [SessionBrowserTab] = host.refreshBrowserTabs(for: sessionId)
      if let model = terminals {
        await model.reopenIfNeeded()
        if !model.loaded { await model.reload() }
      }
      _ = await (loaded, loadedBrowserTabs)
      startFirst()
      if guardsTerminal {
        _ = lock.arrive(phase: scenePhase, appLocked: appLocked)
        await lock.unlock(automatic: true)
      }
    }
    .onChange(of: terminals?.turnTo[sessionId], initial: true) { _, id in
      guard let id else { return }
      choose(.terminal(id))
      terminals?.turned(of: sessionId)
    }
    .onChange(of: shown, initial: true) { _, surface in
      if let surface { lastShown[sessionId] = surface }
      switch surface {
      case .terminal(let id): terminals?.show(id, in: sessionId, by: pageId)
      case .device(let id):
        terminals?.show(nil, in: sessionId, by: pageId)
        devices.select(id, in: sessionId)
      case .browser, nil: terminals?.show(nil, in: sessionId, by: pageId)
      }
    }
    .onChange(of: streaming?.id, initial: true) { _, id in
      keyboard = false
      if recordingSince != nil { stopRecording() }
      if id == nil { keysOpen = false }
      if let id { _ = devices.startStream(id, in: sessionId) } else { devices.endStream() }
    }
    .task(id: streaming?.id) {
      appearance = nil
      guard let device = streaming else { return }
      appearance = try? await devices.client.appearance(device.id, sessionId: sessionId)
    }
    .onChange(of: host.terminalAllowed) { _, allowed in
      if !allowed && shownTerminal != nil { turnedOff = true }
    }
    .onChange(of: guardsTerminal) { _, showsTerminal in
      if showsTerminal, lock.arrive(phase: scenePhase, appLocked: appLocked) {
        Task { await lock.unlock(automatic: true) }
      }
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
      if phase == .background {
        // Frames decoded in the background would be thrown away, and the system ends the decoder.
        devices.stream?.stop()
      }
      if phase == .active {
        if let stream = devices.stream, !stream.watching { stream.start() }
      }
    }
    .onAppear {
      isOnScreen = true
      syncDeviceListWatch()
    }
    .onChange(of: watchesDeviceList) { _, _ in
      syncDeviceListWatch()
    }
    .onDisappear {
      isOnScreen = false
      devices.listWatcher.release(deviceListWatchToken)
      lock.leave()
      terminals?.show(nil, in: sessionId, by: pageId)
      if recordingSince != nil { stopRecording() }
      devices.endStream()
    }
    .onChange(of: canType, initial: true) { terminals?.canType = canType }
    .modifier(surfaceAlerts)
  }

  private var surfaceAlerts: SurfaceAlertsModifier {
    SurfaceAlertsModifier(
      turnedOff: $turnedOff,
      renaming: $renaming,
      newName: $newName,
      closing: $closing,
      terminals: terminals,
      devices: devices,
      dismiss: dismiss,
      openURL: openURL
    )
  }

  // MARK: Tabs

  /// A terminal can be opened, or a device.
  private var canAdd: Bool { terminals != nil || devicesOffered }

  private var tabRow: some View {
    HStack(spacing: 4) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            if let terminals {
              ForEach(terminalList) { info in
                terminalTab(info, terminals).id(SessionSurface.terminal(info.id))
              }
            }
            ForEach(deviceList) { device in
              deviceTab(device).id(SessionSurface.device(device.id))
            }
            if let opening = devices.opening[sessionId], !deviceList.contains(where: { $0.id == opening }) {
              SurfaceTab(
                icon: .phone, name: devices.devices.first { $0.id == opening }?.name ?? "", state: .on, busy: true)
            }
            if !browserTabList.isEmpty {
              browserTab.id(SessionSurface.browser)
            }
          }
          .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .onChange(of: shown, initial: true) { _, surface in
          if let surface { withAnimation { proxy.scrollTo(surface) } }
        }
      }
      if terminals?.creating == true {
        ProgressView().controlSize(.small).frame(width: 32, height: 32).accessibilityLabel("Starting…")
          .padding(.trailing, 12)
      } else if canAdd {
        Button {
          withAnimation(.snappy(duration: 0.2)) { adding.toggle() }
        } label: {
          Image(icon: .plus)
            .font(Typography.icon(18))
            .foregroundStyle(adding ? Palette.ink : Palette.iconInk)
            .frame(width: 32, height: 32)
            .background(adding ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 12)
        .accessibilityLabel("New terminal or device")
      }
    }
    .frame(height: 40)
  }

  private func terminalTab(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
    let selected = shown == .terminal(info.id)
    let stale = model.stale.contains(info.id)
    let state: SurfaceTabState =
      switch info.control {
      case .agent: .agent
      case .you: .you
      case .asks: .asks
      default: info.waiting == "password" ? .asks : selected ? .on : .plain
      }
    let unseen = model.activity.contains(info.id) && !selected
    return Button {
      choose(.terminal(info.id))
    } label: {
      SurfaceTab(
        icon: .terminal, name: model.name(info), state: state,
        dot: state == .asks
          ? Palette.attDot : info.busy && info.exitCode == nil ? Palette.online : unseen ? Palette.control : nil,
        note: info.exitCode.map(String.init) ?? (stale ? "!" : nil))
    }
    .buttonStyle(.plain)
    .contextMenu { terminalActions(info, model) }
    .accessibilityLabel(terminalLabel(info, model, unseen: unseen))
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
  }

  private func terminalLabel(_ info: TerminalInfo, _ model: TerminalsModel, unseen: Bool) -> Text {
    let name = model.name(info)
    if let exitCode = info.exitCode { return Text("\(name), exited with code \(exitCode)") }
    if model.stale.contains(info.id) { return Text("\(name), stopped unexpectedly") }
    return unseen ? Text("\(name), new output") : Text(name)
  }

  private func deviceTab(_ device: MobileDevice) -> some View {
    let selected = shown == .device(device.id)
    let state: SurfaceTabState =
      if let driver = device.operatedBy { driver.user ? .you : .agent } else { selected ? .on : .plain }
    return Button {
      choose(.device(device.id))
    } label: {
      SurfaceTab(icon: .phone, name: device.name, state: state)
    }
    .buttonStyle(.plain)
    .contextMenu { deviceActions(device) }
    .accessibilityLabel(Text("\(device.name), \(device.kindName)"))
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
  }

  private var browserTab: some View {
    let selected = shown == .browser
    let count = browserTabList.count
    return Button {
      choose(.browser)
    } label: {
      SurfaceTab(
        icon: .browser,
        name: String(localized: "Browser tabs"),
        state: selected ? .on : .plain,
        note: count > 1 ? "\(count)" : nil
      )
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Browser tabs, \(count)"))
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
  }

  private func choose(_ surface: SessionSurface) {
    choice = surface
    lastShown[sessionId] = surface
  }

  /// Rename, Reference in conversation, Stop the agent using one the user opened, Restart once it
  /// ended, and Close, on a terminal tab's long press.
  @ViewBuilder private func terminalActions(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
    Button {
      newName = model.name(info)
      renaming = info
    } label: {
      Label("Rename", image: .edit)
    }
    Button {
      reference(SessionResource(id: info.id, name: model.name(info), kind: .terminal, byUser: info.owner == nil))
    } label: {
      Label("Reference in conversation", image: .chatAdd)
    }
    if info.owner == nil, info.agentAllowed == true {
      Button {
        Task {
          do { try await host.client.revokeTerminalAccess(sessionId, terminalId: info.id) } catch {
            model.failed(error)
          }
        }
      } label: {
        Label("Stop \(host.harnessName(agentId)) using it", image: .unavailable)
      }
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

  @ViewBuilder private func deviceActions(_ device: MobileDevice) -> some View {
    Button {
      reference(SessionResource(id: device.id, name: device.name, kind: .device))
    } label: {
      Label("Reference in conversation", image: .chatAdd)
    }
    disconnect(device)
  }

  private func disconnect(_ device: MobileDevice) -> some View {
    Button {
      Task { await devices.close(device, in: sessionId, shutdown: false) }
    } label: {
      Label("Disconnect", image: .unlink)
      if device.bootedByHost {
        Text("Tutti started it, so it shuts down")
      } else if device.isVirtual {
        Text("It stays on")
      } else {
        Text("It stays connected")
      }
    }
  }

  /// Mentions the terminal or device in the session's draft, which lets the agent use it, then
  /// goes back to the session, past the overview of a Bot whose chat it is.
  private func reference(_ resource: SessionResource) {
    session.attachments.attachSurface(resource.ref, token: resource.token)
    let draft = session.draft
    let space = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
    session.draft = draft + space + resource.token + " "
    if initialFocus == .chatTerminals, openBotPage == nil, let app { app.goBackToBotChat() } else { dismiss() }
  }

  // MARK: Plus

  /// A new terminal, the computer's devices with what each is doing, and where pages go.
  private func addMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      if terminals != nil {
        MenuButton(title: Text("New terminal")) {
          closeAdd()
          Task { await newTerminal() }
        } lead: {
          Image(icon: .terminal).font(Typography.icon(19))
        }
        .disabled(!canType)
      }
      if devicesOffered {
        if terminals != nil { MenuRule() }
        Text("Devices on \(host.displayName)")
          .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 12)
          .padding(.top, 8)
          .padding(.bottom, 4)
        let list = devices.available(to: sessionId, on: .ios) + devices.available(to: sessionId, on: .android)
        let others = list.filter { $0.sessionId != sessionId }
        if others.isEmpty {
          Text("No other devices")
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
        }
        ForEach(others) { device in
          Button {
            closeAdd()
            choose(.device(device.id))
            Task { await devices.open(device.id, in: sessionId) }
          } label: {
            HStack(spacing: 11) {
              PlatformMark(platform: device.platform).foregroundStyle(Palette.iconInk).frame(width: 20)
              VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(Typography.body).foregroundStyle(Palette.ink)
                Text(device.addDetail)
                  .font(Typography.scaled(12.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
              }
              .lineLimit(1)
              Spacer(minLength: 12)
              Text(deviceState(device))
                .font(Typography.scaled(14.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink3)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
          .disabled(device.state == .unavailable)
        }
      }
    }
  }

  /// What a device in the plus menu is doing now.
  private func deviceState(_ device: MobileDevice) -> String {
    switch device.state {
    case .shutdown: String(localized: "Shut down (device state)")
    case .unavailable: String(localized: "Plug in")
    case .booting: String(localized: "Starting")
    default: device.kind == .physical ? String(localized: "Connected") : String(localized: "Running")
    }
  }

  private func closeAdd() {
    withAnimation(.easeOut(duration: 0.15)) { adding = false }
  }

  // MARK: Surface

  @ViewBuilder private var surface: some View {
    if let opening = openingShown {
      VStack(spacing: 12) {
        ProgressView()
        Text("Starting \(devices.devices.first { $0.id == opening }?.name ?? String(localized: "the device"))…")
          .font(.headline)
          .foregroundStyle(Palette.ink)
        Text("A simulator or emulator can take a minute to boot.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center)
      .padding(32)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if let info = shownTerminal, let terminals {
      terminalSurface(info, terminals)
    } else if let device = shownDevice {
      deviceSurface(device)
    } else if shown == .browser {
      BrowserTabsSurface(
        hostName: host.displayName,
        tabs: browserTabList,
        reference: { reference(SessionResource(browserTab: $0)) },
        copyLink: { raw in
          UIPasteboard.general.string = raw
          toast = MarketToast(text: String(localized: "Copied the link"), ok: true)
        }
      )
    } else if terminals == nil && devices.offered == false {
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
    } else if terminals == nil && devicesOffered {
      DevicePicker(host: host, model: devices, sessionId: sessionId)
    } else if initialFocus == .device && deviceList.isEmpty && devicesOffered && choice == nil {
      DevicePicker(host: host, model: devices, sessionId: sessionId)
    } else if terminals == nil || terminals?.loaded == false || terminals?.creating == true {
      ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      empty
    }
  }

  private var empty: some View {
    VStack(spacing: 12) {
      Group {
        if initialFocus == .chatTerminals {
          Text(
            "A command you run or put in the terminal from a reply opens here. You can also open a terminal yourself."
          )
          .multilineTextAlignment(.center)
        } else {
          Text("Nothing is open in this session.")
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      if terminals != nil {
        Button {
          Task { await newTerminal() }
        } label: {
          Label("New terminal", image: .plus)
        }
        .buttonStyle(.secondary(.small, pill: true))
        .disabled(!canType)
      }
    }
    .padding(.horizontal, 32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder private func terminalSurface(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
    let agentHolds = info.control?.heldByAgent == true
    if let owner = info.owner, !lock.locked { startedBy(info, owner, model) }
    if info.waiting == "password", !agentHolds, !lock.locked { askStrip(info) }
    ZStack {
      TerminalPalette.ground.ignoresSafeArea(.container, edges: .bottom)
      // Locked, the tabs stay so the user knows where they are, and the output stays blurred and
      // takes no typing until they unlock.
      TerminalScreen(
        session: model.session(for: info.id),
        focus: !lock.locked && canType && info.exitCode == nil && !model.stale.contains(info.id) && !agentHolds,
        locked: lock.locked
      )
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .allowsHitTesting(!agentHolds && !lock.locked)
      .blur(radius: lock.locked ? 9 : 0)
      .accessibilityHidden(lock.locked)
      if agentHolds, !lock.locked {
        EdgeLight().ignoresSafeArea(.container, edges: .bottom)
      }
      if lock.locked {
        lockedView
      } else if offline {
        PanelEmpty(
          icon: .terminal, title: Text("Waiting for \(host.displayName)"),
          detail: Text("The shells keep running there. The terminal comes back on its own once the computer is online.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.app)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      area = $0
    }
    .overlay(alignment: .bottom) {
      if !lock.locked { terminalBar(info, model) }
    }
    if !lock.locked { endedBar(info, model) }
  }

  /// Over a terminal an agent started: who and when, and Stop while its command runs, which
  /// sends Control-C as the desktop's does.
  private func startedBy(_ info: TerminalInfo, _ owner: TerminalOwner, _ model: TerminalsModel) -> some View {
    let agent = host.harnessName(owner.agentId)
    let time = Date(timeIntervalSince1970: info.createdAt / 1000).formatted(date: .omitted, time: .shortened)
    return HStack(spacing: 7) {
      AgentMark(owner.agentId, size: 15)
      Group {
        if owner.fromReply == true {
          Text("Run from \(agent)’s reply · \(time)")
        } else {
          Text("Started by \(agent) · \(time)")
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      Spacer(minLength: 0)
      if info.busy, info.exitCode == nil, !model.stale.contains(info.id) {
        DangerStop(height: 30) {
          Task {
            do { try await model.client.input(info.id, data: "\u{03}") } catch { model.failed(error) }
          }
        }
        .disabled(!canType)
      }
    }
    .padding(.leading, 20)
    .padding(.trailing, 12)
    .frame(height: 42)
  }

  /// While its program waits for a password: type it here, unseen by the agent.
  private func askStrip(_ info: TerminalInfo) -> some View {
    let agentId = info.owner?.agentId ?? self.agentId
    return HStack(alignment: .top, spacing: 10) {
      Image(icon: .lockPassword).font(Typography.icon(18)).padding(.top, 1)
      VStack(alignment: .leading, spacing: 1) {
        Text("Type the password here and press Enter")
          .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
        Group {
          if agentId.isEmpty {
            Text("It stays hidden as you type")
          } else {
            Text("It stays hidden as you type, and \(host.harnessName(agentId)) cannot see it")
          }
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .foregroundStyle(Palette.att)
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 10)
    .padding(.bottom, 11)
    .background(Palette.attTint)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func endedBar(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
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

  /// Who has the terminal while an agent's turn uses it: the agent with Take over, or the user,
  /// once they took it over, with Hand back.
  @ViewBuilder private func terminalBar(_ info: TerminalInfo, _ model: TerminalsModel) -> some View {
    let agent = host.harnessName(info.owner?.agentId ?? agentId)
    switch info.control {
    case .agent:
      SurfaceOperatorCard(
        mode: .agent(
          title: Text("\(agent) is using this terminal"),
          subtitle: Text("Take over to type here"),
          busy: switching,
          onStop: {
            Task {
              do { try await model.client.input(info.id, data: "\u{03}") } catch { model.failed(error) }
            }
          },
          onTakeOver: { control(model, info, take: true) }
        )
      )
    case .you:
      SurfaceOperatorCard(
        mode: .you(
          title: Text("You have this terminal"),
          subtitle: Text("\(agent) is waiting"),
          busy: switching,
          onHandBack: { control(model, info, take: false) }
        )
      )
    default: EmptyView()
    }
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
        .foregroundStyle(TerminalPalette.text)
        .padding(.bottom, 6)
      Text("Terminal locked").font(.headline).foregroundStyle(TerminalPalette.text)
      Text("You were away for more than 5 minutes. The shells kept running on \(host.displayName).")
        .font(.subheadline)
        .foregroundStyle(TerminalPalette.text.opacity(0.7))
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
    .background(TerminalPalette.ground.opacity(0.3))
  }

  // MARK: Device

  private func deviceSurface(_ device: MobileDevice) -> some View {
    let driverAgent =
      device.operatedBy?.agentName
      ?? host.agentName(
        device.operatedBy?.sessionId.flatMap { host.summaries[$0]?.agentId } ?? agentId)
    return GeometryReader { geo in
      ZStack {
        DeviceStage(
          host: host, model: devices, device: device, sessionId: sessionId, agentName: driverAgent,
          keyboard: $keyboard,
          onAgentTap: { point in
            withAnimation(.snappy(duration: 0.18)) {
              deviceTapBubble = CGPoint(
                x: min(max(point.x, 130), max(130, geo.size.width - 130)),
                y: min(max(point.y + 44, 72), max(72, geo.size.height - 100))
              )
            }
          }
        )
        if let loc = deviceTapBubble, device.operatedBy?.user == false {
          SurfaceTapGuardBubble(
            title: Text("\(driverAgent) is using \(device.name)"),
            detail: Text("Take over to touch and type on it yourself."),
            busy: switching,
            onTakeOver: {
              deviceTapBubble = nil
              Task { await takeOverDevice(device) }
            },
            onDismiss: {
              withAnimation(.easeOut(duration: 0.15)) { deviceTapBubble = nil }
            }
          )
          .position(loc)
          .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
      }
    }
    .onChange(of: device.operatedBy?.user) { _, isUser in
      if isUser != false { deviceTapBubble = nil }
    }
    // Under the screen rather than over it, so the bar hides none of what the agent does.
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if recordingSince != nil {
        recordingBar
      } else if let device = streaming {
        deviceBar(device)
      }
    }
  }

  /// Who acts on the device: separated Stop (cancels turn) and Take over (hands control to user),
  /// or compact Hand back bar once taken over.
  @ViewBuilder private func deviceBar(_ device: MobileDevice) -> some View {
    if let driver = device.operatedBy {
      let agent = driver.agentName ?? host.agentName(driver.sessionId.flatMap { host.summaries[$0]?.agentId })
      if driver.user {
        SurfaceOperatorCard(
          mode: .you(
            title: Text("You took over \(device.name)"),
            subtitle: Text("\(agent) is waiting"),
            busy: switching,
            onHandBack: { Task { await handBackDevice(device) } }
          )
        )
      } else {
        SurfaceOperatorCard(
          mode: .agent(
            title: Text("\(agent) is using \(device.name)"),
            subtitle: Text("Take over to touch and type on it yourself"),
            busy: switching,
            onStop: { Task { await stopSessionTurn() } },
            onTakeOver: { Task { await takeOverDevice(device) } }
          )
        )
      }
    }
  }

  private func takeOverDevice(_ device: MobileDevice) async {
    switching = true
    defer { switching = false }
    await devices.takeOver(device, in: sessionId)
  }

  private func handBackDevice(_ device: MobileDevice) async {
    switching = true
    defer { switching = false }
    await devices.handBack(device, in: sessionId)
  }

  private func stopSessionTurn() async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.cancel(sessionId)
    } catch {
      devices.error = host.words(for: error) ?? error.localizedDescription
    }
  }

  /// While the screen records: how long, and Stop, which saves it to Photos.
  private var recordingBar: some View {
    OperatorBar(
      lead: {
        Circle().fill(Palette.dangerStrong).frame(width: 10, height: 10)
          .background(Circle().fill(Palette.dangerStrong.opacity(0.18)).padding(-4))
          .padding(.horizontal, 4)
      },
      title: TimelineView(.periodic(from: .now, by: 1)) { context in
        let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(recordingSince ?? context.date)))
        Text("Recording · \(Text(elapsed.formatted(.time(pattern: .minuteSecond))).monospacedDigit())")
      }
    ) {
      DangerStop(height: 36) { stopRecording() }
    }
  }

  /// Screenshot and Record, which save to Photos, typing, the hardware keys, the appearance and
  /// disconnecting.
  private func deviceMenu(_ device: MobileDevice) -> some View {
    PopButton(items: { deviceItems(device) }) {
      Image(icon: .more)
    }
    .accessibilityLabel("More")
  }

  private func deviceItems(_ device: MobileDevice) -> [PopItem] {
    var items: [PopItem] = []
    if let device = streaming {
      items.append(.row(String(localized: "Screenshot"), icon: .screenshot) { takeScreenshot(device) })
      if let since = recordingSince {
        let length = Duration.seconds(max(0, Date.now.timeIntervalSince(since)))
        items.append(
          .row(
            String(localized: "Stop recording"), icon: .stopCircle,
            value: length.formatted(.time(pattern: .minuteSecond))
          ) { stopRecording() })
      } else {
        items.append(.row(String(localized: "Record"), icon: .record) { startRecording() })
      }
      if device.input {
        items.append(
          .row(
            keyboard ? String(localized: "Hide the keyboard") : String(localized: "Type on the device"), icon: .keyboard
          ) { keyboard.toggle() })
      }
      items.append(.row(String(localized: "Hardware keys"), icon: .phone) { keysOpen = true })
      if let appearance {
        items.append(.head(String(localized: "Appearance")))
        items.append(
          .row(String(localized: "Light"), icon: .sun, on: appearance == "light") { setAppearance(device, dark: false) }
        )
        items.append(
          .row(String(localized: "Dark"), icon: .moon, on: appearance == "dark") { setAppearance(device, dark: true) })
      }
      items.append(.line)
    }
    items.append(
      .row(String(localized: "Disconnect"), icon: .unlink) {
        Task { await devices.close(device, in: sessionId, shutdown: false) }
      })
    if device.isVirtual && device.state != .shutdown {
      items.append(
        .row(String(localized: "Shut down"), icon: .power, danger: true) {
          Task { await devices.close(device, in: sessionId, shutdown: true) }
        })
    }
    return items
  }

  /// Takes the screen as the host captures it and adds it to Photos.
  private func takeScreenshot(_ device: MobileDevice) {
    Task {
      do {
        let png = try await devices.client.screenshot(device.id, sessionId: sessionId)
        guard let image = UIImage(data: png) else { return }
        try await PhotoSaver.save(image: image)
        toast = MarketToast(text: String(localized: "Screenshot saved to Photos"), ok: true)
      } catch {
        devices.error = host.words(for: error)
      }
    }
  }

  private func startRecording() {
    guard let stream = devices.stream else { return }
    stream.decoder.startRecording()
    recordingSince = .now
  }

  private func stopRecording() {
    recordingSince = nil
    guard let stream = devices.stream else { return }
    stream.decoder.stopRecording { result in
      Task {
        do {
          try await PhotoSaver.save(video: try result.get())
          toast = MarketToast(text: String(localized: "Recording saved to Photos"), ok: true)
        } catch {
          devices.error = host.words(for: error)
        }
      }
    }
  }

  private func setAppearance(_ device: MobileDevice, dark: Bool) {
    let before = appearance
    appearance = dark ? "dark" : "light"
    Task {
      do {
        try await devices.client.setAppearance(device.id, sessionId: sessionId, dark: dark)
      } catch {
        appearance = before
        devices.error = host.words(for: error)
      }
    }
  }

  // MARK: Actions

  /// A session with nothing open starts a terminal, as the desktop's panel does, unless opened
  /// specifically for Devices or for the terminals a Bot's chat has.
  private func startFirst() {
    guard SurfacesFocus.startsTerminal(initialFocus) else { return }
    guard !startedFirst, terminalList.isEmpty, deviceList.isEmpty, browserTabList.isEmpty,
      terminals != nil, canType
    else { return }
    startedFirst = true
    Task { await newTerminal() }
  }

  private func newTerminal() async {
    guard let terminals, let folder else { return }
    let size = TerminalsModel.estimatedSize(width: area.width - 24, height: area.height - 10)
    await terminals.create(in: folder, sessionId: sessionId, cols: size.cols, rows: size.rows)
    if let made = terminals.terminals(of: sessionId).last { choose(.terminal(made.id)) }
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

/// A tab of the live surfaces row (Terminal, Devices, Browser): unified 9-dot `DotMatrix` in the
/// icon slot when agent uses it (orange) or asks you (purple), and kind icon/favicon otherwise
/// (tinted sky blue when you took over).
struct SurfaceTab: View {
  let icon: ImageResource
  let name: String
  var state: SurfaceTabState = .plain
  var dot: Color?
  var note: String?
  var busy = false
  var favicon: UIImage?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    HStack(spacing: 6) {
      if busy {
        ProgressView().controlSize(.mini).frame(width: 15)
      } else if state == .agent {
        DotMatrix(phase: .chase, size: 12, tint: Palette.paneAgent)
      } else if state == .asks {
        DotMatrix(phase: .chase, size: 12, tint: Palette.paneAsks)
      } else if let favicon {
        Image(uiImage: favicon)
          .resizable()
          .scaledToFit()
          .frame(width: 14, height: 14)
          .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
      } else {
        Image(icon: icon).font(Typography.icon(15)).opacity(0.9)
      }
      Text(verbatim: Self.short(name)).lineLimit(1)
      if let note { Text(verbatim: note).foregroundStyle(Palette.ink3) }
      if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
    }
    .font(Typography.scaled(13.5, relativeTo: .subheadline))
    .foregroundStyle(ink)
    .padding(.leading, 8)
    .padding(.trailing, 10)
    .frame(height: 32)
    .background {
      switch state {
      case .plain: Color.clear
      case .on: shape.fill(Palette.selected)
      case .agent: lit(Palette.paneAgent, fill: 0.2, glow: true)
      case .asks: lit(Palette.paneAsks, fill: 0.26, glow: true)
      case .you: lit(Palette.paneYou, fill: 0.16, glow: false)
      }
    }
    .contentShape(Rectangle())
  }

  /// A long command cut in its middle, so a tab stays short.
  static func short(_ name: String) -> String {
    guard name.count > 22 else { return name }
    return name.prefix(12) + "\u{2026}" + name.suffix(8)
  }

  private var ink: Color {
    switch state {
    case .plain: Palette.ink2
    case .on: Palette.ink
    case .agent: Palette.paneAgentInk
    case .asks: Palette.paneAsksInk
    case .you: Palette.paneYouInk
    }
  }

  /// The tab tinted in its state's color with an edge of it, and a soft light around it while the
  /// agent uses it or asks for a step.
  private func lit(_ color: Color, fill: Double, glow: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return shape.fill(color.opacity(fill))
      .overlay(shape.strokeBorder(color.opacity(0.45), lineWidth: 1))
      .shadow(color: glow ? color.opacity(0.3) : .clear, radius: 5)
  }
}

/// Who operates a surface, on glass at the foot of the page: what is going on in a line and a
/// quieter one under it, and the one thing to do about it.
struct OperatorBar<Lead: View, Title: View, Actions: View>: View {
  @ViewBuilder var lead: Lead
  var title: Title
  var note: Text?
  @ViewBuilder var actions: Actions

  var body: some View {
    HStack(spacing: 10) {
      lead
      VStack(alignment: .leading, spacing: 1) {
        title
          .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
          .tracking(-0.2)
          .foregroundStyle(Palette.ink)
        if let note {
          note.font(Typography.scaled(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)
      .minimumScaleFactor(0.85)
      Spacer(minLength: 0)
      actions
    }
    .padding(.leading, 14)
    .padding(.trailing, 8)
    .padding(.vertical, 8)
    .frame(minHeight: 56)
    .kettuGlass(in: Capsule(), fallback: .tray)
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
    .transition(.opacity)
  }
}

extension OperatorBar where Lead == EmptyView, Title == Text {
  init(title: Text, note: Text?, @ViewBuilder actions: () -> Actions) {
    self.init(lead: { EmptyView() }, title: title, note: note, actions: actions)
  }
}

extension MobileDevice {
  /// The kind and system under the name in the plus menu.
  var addDetail: String {
    var parts = [kind == .physical ? (model ?? kindName) : kindName]
    if let osVersion { parts.append((platform == .android ? "Android " : "iOS ") + osVersion) }
    return parts.joined(separator: " · ")
  }
}

/// Lists a session's open desktop browser tabs so the user can reference any page in the
/// conversation, open it in a browser, or copy its address.
private struct BrowserTabsSurface: View {
  let hostName: String
  let tabs: [SessionBrowserTab]
  let reference: (SessionBrowserTab) -> Void
  let copyLink: (String) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        VStack(spacing: 0) {
          ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
            if index > 0 {
              Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 48)
            }
            tabRow(tab)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
        Text("Pages the agent opens are in Tutti's browser on \(hostName).")
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 6)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.app)
    .task(id: tabs.compactMap(\.webURL)) {
      let urls = tabs.compactMap(\.webURL)
      if !urls.isEmpty { await SiteIcons.shared.load(urls) }
    }
  }

  private func tabRow(_ tab: SessionBrowserTab) -> some View {
    let url = tab.webURL
    let detail = tabDetail(tab)
    return Button {
      reference(tab)
    } label: {
      HStack(spacing: 12) {
        Group {
          if let url, let icon = SiteIcons.shared.icon(for: url) {
            Image(uiImage: icon).resizable().frame(width: 18, height: 18)
          } else {
            Image(icon: .browser).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
          }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: tab.displayName)
              .font(Typography.body.weight(tab.active ? .medium : .regular))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if tab.active {
              Circle().fill(Palette.online).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            }
          }
          if let detail {
            Text(verbatim: detail)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        Spacer(minLength: 8)
        Image(icon: .chatAdd)
          .font(Typography.icon(17))
          .foregroundStyle(Palette.ink3)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
    .contextMenu {
      Button {
        reference(tab)
      } label: {
        Label("Reference in conversation", image: .chatAdd)
      }
      if let url {
        Button {
          _ = LinkConfirmation.shared.ask(url)
        } label: {
          Label("Open in browser", image: .external)
        }
      }
      if let raw = tab.url, !raw.isEmpty {
        Button {
          copyLink(raw)
        } label: {
          Label("Copy link", image: .copy)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(accessibilityLabel(for: tab, detail: detail))
    .accessibilityHint(Text("Reference in conversation"))
  }

  private func tabDetail(_ tab: SessionBrowserTab) -> String? {
    var parts: [String] = []
    if let subtitle = tab.subtitle { parts.append(subtitle) }
    if tab.by == .user { parts.append(String(localized: "Opened by you")) }
    return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
  }

  private func accessibilityLabel(for tab: SessionBrowserTab, detail: String?) -> Text {
    var parts = [tab.displayName]
    if let detail { parts.append(detail) }
    if tab.active { parts.append(String(localized: "Active")) }
    return Text(verbatim: parts.joined(separator: ", "))
  }
}

/// Keeps the page's alert stack out of `SurfacesPage.body` so Swift 6.3 type-checks cleanly.
private struct SurfaceAlertsModifier: ViewModifier {
  @Binding var turnedOff: Bool
  @Binding var renaming: TerminalInfo?
  @Binding var newName: String
  @Binding var closing: TerminalInfo?
  let terminals: TerminalsModel?
  let devices: MobileDevicesModel
  let dismiss: DismissAction
  let openURL: OpenURLAction

  private var renamingPresented: Binding<Bool> {
    Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
  }

  private var closingPresented: Binding<Bool> {
    Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })
  }

  private var linkPresented: Binding<Bool> {
    Binding(get: { terminals?.link != nil }, set: { if !$0 { terminals?.link = nil } })
  }

  private var errorPresented: Binding<Bool> {
    Binding(
      get: { terminals?.error != nil || devices.error != nil },
      set: {
        if !$0 {
          terminals?.error = nil
          devices.error = nil
        }
      }
    )
  }

  func body(content: Content) -> some View {
    content
      .alert("Terminal turned off", isPresented: $turnedOff) {
        Button("OK") { dismiss() }
      } message: {
        Text("The owner of this computer stopped letting devices use its terminal. Its terminals keep running there.")
      }
      .alert("Rename the terminal", isPresented: renamingPresented) {
        TextField("Terminal name", text: $newName)
        Button("Rename") {
          if let renaming, let terminals { Task { await terminals.rename(renaming.id, to: newName) } }
        }
        Button("Cancel", role: .cancel) {}
      }
      .alert("End this terminal?", isPresented: closingPresented) {
        Button("End process", role: .destructive) {
          if let closing, let terminals { Task { await terminals.close(closing) } }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("\(closing.flatMap { terminals?.name($0) } ?? "") is still running. Closing the tab ends it.")
      }
      .alert("Open this link?", isPresented: linkPresented) {
        Button("Open") { if let link = terminals?.link { openURL(link) } }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(terminals?.link?.absoluteString ?? "")
      }
      .alert("Something went wrong", isPresented: errorPresented) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(terminals?.error ?? devices.error ?? "")
      }
  }
}
