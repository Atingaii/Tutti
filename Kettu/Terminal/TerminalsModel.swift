import KettuKit
import KettuTerminal
import Observation
import SwiftUI
import UIKit

/// A host's terminals while the host is on the device. It outlives the sheet, so each terminal
/// keeps its screen and scrollback, as the desktop keeps a terminal's view for its whole life, and
/// the channel's one stream of events is read once.
@Observable
final class TerminalsModel {
  private struct Entry {
    weak var host: HostModel?
    let model: TerminalsModel
  }

  @ObservationIgnored private static var models: [ObjectIdentifier: Entry] = [:]

  /// The host's model, made the first time; nil when the host allows no terminals on devices.
  static func of(_ host: HostModel) -> TerminalsModel? {
    models = models.filter { $0.value.host != nil }
    if let entry = models[ObjectIdentifier(host)] { return entry.model }
    guard host.terminalAllowed else { return nil }
    let model = TerminalsModel(channel: host.terminalChannel, messages: host.terminalMessages())
    models[ObjectIdentifier(host)] = Entry(host: host, model: model)
    return model
  }

  let client: TerminalClient
  private var tabs = TerminalTabs()
  /// Every terminal on the host, oldest first.
  var terminals: [TerminalInfo] { tabs.terminals }
  /// Terminals that printed while their tab was not shown.
  private(set) var activity: Set<String> = []
  /// Terminals that ended under this device, as when the terminal host restarted; their output
  /// stays, with Restart.
  var stale: Set<String> { tabs.stale }
  /// The user's names for tabs, kept while the app runs.
  private(set) var names: [String: String] = [:]
  private(set) var connection: ConnectionState = .connecting
  @ObservationIgnored private var everConnected = false
  private(set) var loaded = false
  private(set) var creating = false
  var error: String?
  /// A link a terminal's output asked to open, waiting for the user to confirm.
  var link: URL?

  /// The tab shown in each project, by the project's folder.
  private var selection: [String: String] = [:]
  @ObservationIgnored private var sessions: [String: TerminalSession] = [:]
  @ObservationIgnored private var task: Task<Void, Never>?
  /// The terminal on screen, which gets the resizes; output to any other marks its tab.
  @ObservationIgnored private(set) var shownId: String?
  /// Whether typing reaches the host: an offline host is read-only.
  @ObservationIgnored var canType = true
  /// The device's port to the terminal host ended; the next action opens a new one.
  @ObservationIgnored private var portEnded = false
  /// The host kept the session through the drop, terminals and their output included.
  @ObservationIgnored private var resuming = false

  private init(channel: any HostChannel, messages: AsyncStream<ChannelMessage>) {
    client = TerminalClient(channel: channel)
    task = Task { [weak self] in
      for await message in messages {
        guard let self else { return }
        await self.handle(message)
      }
    }
  }

  isolated deinit {
    task?.cancel()
  }

  private func handle(_ message: ChannelMessage) async {
    switch message {
    case .state(let state):
      let back = state == .connected && connection != .connected && everConnected
      connection = state
      guard state == .connected else { return }
      if resuming {
        resuming = false
        return
      }
      everConnected = true
      portEnded = false
      await reload()
      // Output written while the host was away reaches a screen only through a new replay.
      if back { await reattachRunning() }
    case .event(let json):
      guard let event = try? TerminalEvent(json: json) else { return }
      switch event {
      case .data(let id, let data):
        sessions[id]?.receive(data)
        // 先判断集合是否已包含该 id，避免后台终端高频刷屏每秒触发数十次 @Observable 无效刷新。
        if id != shownId, !activity.contains(id) { activity.insert(id) }
      case .replay(let id, let replay): sessions[id]?.replay(replay)
      case .info(let info): upsert(info)
      case .removed(let id): forget(id)
      case .other: break
      }
    case .terminal(let allowed):
      // The device's port closed with it; the terminals run on, and are read again when allowed.
      if !allowed { turnedOff() }
    case .terminalsRestarted(let ids):
      // Ended at once rather than at the next keystroke; the next action opens a new port.
      tabs.restarted(ids)
      portEnded = true
    case .resumed: resuming = true
    case .closing, .deviceName, .host, .features, .resync, .reach, .waiting: break
    }
  }

  /// The owner stopped letting devices use the terminal: the screens close, and the next sheet
  /// starts from the host's list again.
  private func turnedOff() {
    sessions = [:]
    tabs = TerminalTabs()
    activity = []
    selection = [:]
    shownId = nil
    loaded = false
    portEnded = false
    error = nil
  }

  /// Reads the list again; a terminal the screen knew that the host lost is kept as stale.
  func reload() async {
    do {
      tabs.listed(try await client.list())
      error = nil
    } catch {
      failed(error)
    }
    loaded = true
  }

  /// After the device's port to the terminal host ended, as when the terminal host restarted, the
  /// next action opens a new one: the list read again and each screen attached again.
  func reopenIfNeeded() async {
    guard portEnded, connection == .connected else { return }
    portEnded = false
    await reload()
    await reattachRunning()
  }

  /// Draws each running terminal's screen again from the host; a stale one keeps what it showed.
  private func reattachRunning() async {
    for session in sessions.values where !stale.contains(session.id) { await session.reattach() }
  }

  /// A request failed: said in the sheet, except where the sheet says it otherwise.
  func failed(_ error: any Error, quietly: Bool = false) {
    let code = (error as? HostRequestError)?.code
    if code == "host_restarted" { portEnded = true }
    // The sheet closes and says why.
    if code == "terminal_not_allowed" || quietly { return }
    self.error = FailureWords.of(error)
  }

  func terminals(in project: String?) -> [TerminalInfo] {
    terminals.filter { project == nil || $0.projectPath == project }
  }

  /// A session's terminals, oldest first.
  func terminals(of sessionId: String) -> [TerminalInfo] {
    terminals.filter { $0.sessionId == sessionId }
  }

  /// The tab last shown in a session, or its first.
  func selected(of sessionId: String) -> TerminalInfo? {
    let list = terminals(of: sessionId)
    return list.first { $0.id == selection[sessionId] } ?? list.first
  }

  func selected(in project: String?) -> TerminalInfo? {
    let list = terminals(in: project)
    return list.first { $0.id == selection[project ?? ""] } ?? list.first
  }

  func name(_ info: TerminalInfo) -> String { names[info.id] ?? info.name }

  /// Shows a tab: its output counts as seen and it takes the screen's size. `place` is the session
  /// or the project folder whose tab it is.
  func show(_ id: String?, in place: String?) {
    if let id { selection[place ?? ""] = id }
    shownId = id
    guard let id else { return }
    activity.remove(id)
    sessions[id]?.shown()
  }

  /// The terminal's screen, attached the first time.
  func session(for id: String) -> TerminalSession {
    if let session = sessions[id] { return session }
    let session = TerminalSession(id: id, client: client, model: self)
    sessions[id] = session
    Task { await session.attach() }
    return session
  }

  /// A new terminal in `project`, shown; with `command`, typed into it as its first input. A
  /// session's terminal starts in `folder` and belongs to `sessionId`.
  func create(
    in project: String, folder: String? = nil, sessionId: String? = nil, cols: Int, rows: Int,
    command: TerminalCommand? = nil
  ) async {
    creating = true
    defer { creating = false }
    await reopenIfNeeded()
    do {
      let info = try await client.create(
        projectPath: project, cols: cols, rows: rows, command: command, folder: folder, sessionId: sessionId)
      upsert(info)
      show(info.id, in: sessionId ?? project)
      error = nil
    } catch {
      failed(error)
    }
  }

  /// Ends the terminal's shell and removes its tab.
  func close(_ info: TerminalInfo) async {
    if stale.contains(info.id) { return forget(info.id) }
    await reopenIfNeeded()
    do {
      try await client.kill(info.id)
      forget(info.id)
    } catch {
      failed(error)
    }
  }

  /// A new shell in the same tab; a stale terminal gets a new terminal in its place.
  func restart(_ info: TerminalInfo) async {
    await reopenIfNeeded()
    do {
      if stale.contains(info.id) {
        let size = sessions[info.id]?.size ?? (cols: 80, rows: 24)
        let created = try await client.create(
          projectPath: info.projectPath, cols: size.cols, rows: size.rows, sessionId: info.sessionId)
        upsert(created)
        if let name = names[info.id] { names[created.id] = name }
        forget(info.id)
        show(created.id, in: info.sessionId ?? info.projectPath)
      } else {
        upsert(try await client.restart(info.id))
      }
      error = nil
    } catch {
      failed(error)
    }
  }

  /// Names the tab on the host, for every client; an empty name goes back to what it runs. A host
  /// before 0.1.14 keeps no names, so the name stays on this device while the app runs.
  func rename(_ id: String, to name: String) async {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    do {
      upsert(try await client.rename(id, name: trimmed))
      names[id] = nil
    } catch  where (error as? HostRequestError)?.code == "unknown_method" {
      names[id] = trimmed.isEmpty ? nil : trimmed
    } catch {
      failed(error)
    }
  }

  func markStale(_ id: String) { tabs.markStale(id) }

  private func upsert(_ info: TerminalInfo) { tabs.upsert(info) }

  private func forget(_ id: String) {
    tabs.remove(id)
    sessions[id] = nil
    activity.remove(id)
    names[id] = nil
    for (project, selected) in selection where selected == id { selection[project] = nil }
    if shownId == id { shownId = nil }
  }

  /// A size for a new terminal before its screen has laid out: the sheet's width in this font.
  static func estimatedSize(width: CGFloat, height: CGFloat) -> (cols: Int, rows: Int) {
    let font = TerminalSession.font()
    let cell = ("W" as NSString).size(withAttributes: [.font: font])
    let safeWidth = GeometrySafety.nonNegativeFinite(width)
    let safeHeight = GeometrySafety.nonNegativeFinite(height)
    let cols = GeometrySafety.safeInt(safeWidth / max(1, cell.width), rounding: .towardZero, in: 20...1000)
    let rows = GeometrySafety.safeInt(safeHeight / max(1, font.lineHeight), rounding: .towardZero, in: 8...500)
    return (cols, rows)
  }
}

/// One terminal's screen: SwiftTerm's view, fed the replay and then the terminal's data, with
/// acknowledgements for what it has drawn, and the keys it sends going to the host in order.
final class TerminalSession: NSObject, TerminalViewDelegate {
  let id: String
  let view: TerminalView
  private let client: TerminalClient
  private weak var model: TerminalsModel?
  private let inputs: AsyncStream<String>.Continuation
  private let sender: Task<Void, Never>
  private var replayed = false
  /// Counts attaches, so a replay that a later attach replaced is dropped.
  private var attaches = 0
  private var early: [String] = []
  private var pendingOutput = ""
  private var flushTask: Task<Void, Never>?
  private var resizeTask: Task<Void, Never>?
  private var unacked = 0
  private var sentSize: (cols: Int, rows: Int)?
  private var observers: [NSObjectProtocol] = []

  var size: (cols: Int, rows: Int) { (view.getTerminal().cols, view.getTerminal().rows) }

  init(id: String, client: TerminalClient, model: TerminalsModel) {
    self.id = id
    self.client = client
    self.model = model
    let (stream, continuation) = AsyncStream<String>.makeStream()
    inputs = continuation
    sender = Task { [weak model] in
      // One at a time, so keys arrive in the order they were typed.
      for await data in stream {
        await model?.reopenIfNeeded()
        do {
          try await client.input(id, data: data)
        } catch {
          model?.failed(error, quietly: true)
        }
      }
    }
    let options = TerminalOptions(
      cursorStyle: UIAccessibility.isReduceMotionEnabled ? .steadyBlock : .blinkBlock,
      scrollback: TerminalFlow.scrollback)
    view = TerminalView(frame: CGRect(x: 0, y: 0, width: 360, height: 480), font: Self.font(), options: options)
    super.init()
    Self.applyFonts(to: view)
    view.terminalDelegate = self
    view.inputAccessoryView = KeyBarHost(terminal: view)
    view.inputAssistantItem.leadingBarButtonGroups = []
    view.inputAssistantItem.trailingBarButtonGroups = []
    TerminalPalette.apply(to: view)
    view.registerForTraitChanges([UITraitUserInterfaceStyle.self, KettuThemeGenerationTrait.self]) {
      (view: TerminalView, _: UITraitCollection) in
      TerminalPalette.apply(to: view)
    }
    observers.append(
      NotificationCenter.default.addObserver(
        forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          Self.applyFonts(to: self.view)
        }
      })
  }

  isolated deinit {
    inputs.finish()
    sender.cancel()
    flushTask?.cancel()
    resizeTask?.cancel()
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  /// The system's mono face at a size that follows Dynamic Type, cascaded with Symbols Nerd Font Mono.
  static func font() -> UIFont {
    let base = baseFont()
    return TerminalFontFallback.addingNerdFontFallback(to: base) as UIFont
  }

  private static func baseFont() -> UIFont {
    Typography.scale(.monospacedSystemFont(ofSize: 12, weight: .regular), like: .footnote, maximumPointSize: 24)
  }

  /// Applies normal, bold, italic, and bold-italic variants with Symbols Nerd Font Mono cascaded onto
  /// each face, because `UIFontDescriptor.withSymbolicTraits` drops custom cascade lists.
  private static func applyFonts(to view: TerminalView) {
    let base = baseFont()
    let boldBase = base.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? base
    let italicBase =
      base.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 0) } ?? base
    let boldItalicBase =
      base.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]).map { UIFont(descriptor: $0, size: 0) }
      ?? (italicBase != base ? italicBase : boldBase)
    view.setFonts(
      normal: TerminalFontFallback.addingNerdFontFallback(to: base) as UIFont,
      bold: TerminalFontFallback.addingNerdFontFallback(to: boldBase) as UIFont,
      italic: TerminalFontFallback.addingNerdFontFallback(to: italicBase) as UIFont,
      boldItalic: TerminalFontFallback.addingNerdFontFallback(to: boldItalicBase) as UIFont)
  }

  /// Shows the output so far, then what arrived meanwhile; output written before the replay
  /// arrives would be repeated by it, so it waits.
  func attach() async {
    attaches += 1
    let attach = attaches
    do {
      let replay = try await client.attach(id)
      guard attach == attaches else { return }
      if !replay.isEmpty { view.feed(text: replay) }
    } catch {
      guard attach == attaches else { return }
      // With the port gone the terminal may well be there; reading the list again tells.
      if (error as? HostRequestError)?.code == "host_restarted" {
        model?.failed(error, quietly: true)
      } else {
        model?.markStale(id)
      }
    }
    replayed = true
    if !early.isEmpty {
      let joined = early.joined()
      early = []
      writeNow(joined)
    }
  }

  /// Draws the screen again from the host's replay, after a time away from the host.
  func reattach() async {
    replayed = false
    early = []
    pendingOutput = ""
    flushTask?.cancel()
    flushTask = nil
    unacked = 0
    view.getTerminal().resetToInitialState()
    await attach()
  }

  func receive(_ data: String) {
    if replayed {
      // 按 16ms 帧周期合批终端输出再一次性 feed，避免高频日志逐包解析与 CoreText 重绘卡顿。
      pendingOutput += data
      if flushTask == nil {
        flushTask = Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(16))
          guard let self else { return }
          self.flushPending()
        }
      }
    } else {
      early.append(data)
    }
  }

  private func flushPending() {
    flushTask = nil
    guard !pendingOutput.isEmpty else { return }
    let chunk = pendingOutput
    pendingOutput = ""
    writeNow(chunk)
  }

  /// Starts the screen again from the host's replay after this device fell behind; a replay is
  /// never acknowledged. One that comes while attaching is the attach's own replay's to give.
  func replay(_ replay: String) {
    guard replayed else { return }
    pendingOutput = ""
    flushTask?.cancel()
    flushTask = nil
    unacked = 0
    view.getTerminal().resetToInitialState()
    view.feed(text: replay)
  }

  private func writeNow(_ data: String) {
    view.feed(text: data)
    unacked += TerminalFlow.count(data)
    guard unacked >= TerminalFlow.ackChars else { return }
    let chars = unacked
    unacked = 0
    Task { [client, id, weak model] in
      do { try await client.ack(id, chars: chars) } catch { model?.failed(error, quietly: true) }
    }
  }

  /// The tab came on screen: the host learns the size it is drawn at.
  func shown() {
    sendSize(cols: view.getTerminal().cols, rows: view.getTerminal().rows, immediate: true)
  }

  private func sendSize(cols: Int, rows: Int, immediate: Bool = false) {
    guard model?.shownId == id, sentSize?.cols != cols || sentSize?.rows != rows else { return }
    resizeTask?.cancel()
    if immediate {
      sentSize = (cols, rows)
      Task { [client, id, weak model] in
        do { try await client.resize(id, cols: cols, rows: rows) } catch { model?.failed(error, quietly: true) }
      }
      return
    }
    // 键盘升降与分屏拖拽期间防抖 120ms，避免每变化一行就发远端 resize RPC 触发反复 SIGWINCH。
    resizeTask = Task { [weak self, client, id, weak model] in
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled, let self, model?.shownId == id else { return }
      guard self.sentSize?.cols != cols || self.sentSize?.rows != rows else { return }
      self.sentSize = (cols, rows)
      do { try await client.resize(id, cols: cols, rows: rows) } catch { model?.failed(error, quietly: true) }
    }
  }

  // MARK: TerminalViewDelegate

  func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    sendSize(cols: newCols, rows: newRows)
  }

  func send(source: TerminalView, data: ArraySlice<UInt8>) {
    guard model?.canType == true else { return }
    inputs.yield(String(decoding: data, as: UTF8.self))
  }

  func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
    guard let url = URL(string: link), url.scheme == "https" || url.scheme == "http" else { return }
    model?.link = url
  }

  func setTerminalTitle(source: TerminalView, title: String) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func scrolled(source: TerminalView, position: Double) {}
  func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
  // A bell plays nothing: haptics are kept for selections and answers.
  func bell(source: TerminalView) {}
}
