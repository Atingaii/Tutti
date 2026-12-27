import KettuKit
import Observation
import SwiftUI
import WebKit

/// An artifact as the viewer shows it: the version on screen, the latest unless one was picked,
/// read and laid out; its record from the lists; and the sessions using it now.
@Observable
final class ArtifactViewerModel {
  enum Failure: Equatable {
    case notFound, failed(String)
  }

  struct Shown: Equatable {
    enum Kind: Equatable {
      /// One page at the screen's size, which loads the version's other files beside it.
      case page
      /// An older canvas: two or more pages its entry page marks.
      case canvas(CanvasLayout)
      /// A canvas document, shown one of its canvases at a time; `files` are the version's.
      case board(CanvasDocument, files: Set<String>)
      /// A type's content: a document's Markdown, a deck, or a spreadsheet workbook.
      case document(String)
      case slides(SlideDeck)
      case sheet(Workbook)
      /// Made from a type, or a format of one, this app has no viewer for, named by the host or not.
      case unknownType
      /// Its content does not read as its format says.
      case unreadable
    }

    var version: Int
    var title: String
    var kind: Kind
  }

  let host: HostModel
  let id: String
  let handler: ArtifactSchemeHandler
  private(set) var configuration: WKWebViewConfiguration?
  private(set) var summary: ArtifactSummary?
  private(set) var listsRead = false
  private(set) var shown: Shown?
  private(set) var versions: [VersionSummary] = []
  /// An earlier version to show instead of the latest.
  private(set) var picked: Int?
  /// The sessions using it, from the host's activity; nil until the host says.
  private(set) var sessions: [ArtifactSession]?
  /// Its comment threads, oldest first; nil until read.
  private(set) var threads: [CommentThread]?
  /// Whether the host publishes artifacts, and what it published.
  private(set) var publishes = false
  private(set) var sharing: SharingStatus?
  private(set) var failure: Failure?
  /// Whether it was in Recently deleted when it first showed here.
  private(set) var openedDeleted: Bool?
  var stopped = false
  var blocked: URL?
  var actionError: String?
  /// Counts reloads, for the web views to load their page again.
  private(set) var reloads = 0
  /// Whether a page is laid out at a desktop's width, as last chosen for it on this device.
  var desktopView: Bool {
    didSet {
      ArtifactDesktopView.set(desktopView, host.id, id)
      applyDesktopView()
      reloads += 1
    }
  }
  /// What the page asks to use, which the computer asks here, one at a time.
  private(set) var asks: [ArtifactConsentAsk] = []
  /// The ask whose answer is on its way to the computer, which keeps the next one waiting.
  private(set) var answering: String?
  /// Why the last answer to an ask did not reach the computer, said with it until it is answered.
  private(set) var answerFailure: (requestId: String, words: String)?
  /// The page asked the computer while it was out of reach; it loads again once it is back.
  private(set) var waitingForHost = false
  /// The canvas of a canvas document on screen, by its id.
  private(set) var sheet: String?
  /// The canvas on screen, laid out: an older canvas's pages, or the shown canvas of a document.
  private(set) var canvas: CanvasLayout?
  private var announced = 0

  init(host: HostModel, id: String) {
    self.host = host
    self.id = id
    handler = ArtifactSchemeHandler(client: host.client, artifactId: id)
    desktopView = ArtifactDesktopView.isOn(host.id, id)
    handler.runtime = true
    handler.reachable = { [weak host] in host?.state.isConnected ?? false }
    handler.onUnreachable = { [weak self] in self?.waitingForHost = true }
  }

  /// The computer is back: the page's frame there is opened again, and a page that asked while
  /// it was away loads again to read what it could not.
  func reconnected() {
    handler.connectionChanged()
    guard waitingForHost else { return }
    waitingForHost = false
    reloads += 1
  }

  /// The ask to answer now: the first, while the computer is connected and no answer to it is on
  /// its way.
  var shownAsk: ArtifactConsentAsk? {
    guard host.state.isConnected, let first = asks.first, first.requestId != answering else { return nil }
    return first
  }

  /// Why the last answer to `ask` did not go.
  func failure(of ask: ArtifactConsentAsk) -> String? {
    answerFailure.flatMap { $0.requestId == ask.requestId ? $0.words : nil }
  }

  /// The user's answer to the page's first question, which the computer keeps. The ask stays until
  /// the computer has it, and comes back with why when it does not.
  func answer(_ ask: ArtifactConsentAsk, allow: Bool) {
    answering = ask.requestId
    answerFailure = nil
    Task {
      do {
        try await host.client.answerConsent(ask.requestId, allow: allow)
        asks.removeAll { $0.requestId == ask.requestId }
      } catch let error as HostRequestError where error.code == "not_found" {
        // Answered on another device first.
        asks.removeAll { $0.requestId == ask.requestId }
      } catch {
        if let words = host.words(for: error) { answerFailure = (ask.requestId, words) }
      }
      if answering == ask.requestId { answering = nil }
    }
  }

  /// Desktop view is a page's alone: a canvas gives each of its pages its own size.
  private func applyDesktopView() {
    handler.desktopWidth = desktopView && shown?.kind == .page ? ArtifactWeb.desktopWidth : nil
  }

  var head: Int? { max(summary?.version ?? 0, announced) > 0 ? max(summary?.version ?? 0, announced) : nil }
  var earlier: Int? { picked.flatMap { head != nil && $0 < head! ? $0 : nil } }
  var title: String { summary?.title ?? shown?.title ?? "" }
  var inTrash: Bool { summary?.deletedAt != nil && openedDeleted == true }
  /// Deleted while it showed here.
  var gone: Bool { summary?.deletedAt != nil && openedDeleted == false }
  var editing: [String] {
    guard summary?.deletedAt == nil else { return [] }
    return sessions.map { $0.filter(\.editing).map(\.sessionId) } ?? summary?.editing ?? []
  }

  /// Opens it and follows the host's changes while the viewer shows.
  func start() async {
    ArtifactOpens.opened(host.id, id)
    let events = host.events()
    if configuration == nil { configuration = await ArtifactWeb.viewerConfiguration(handler) }
    if configuration == nil { failure = .failed(String(localized: "The page's sandbox could not be set up.")) }
    try? await host.client.watchArtifact(id)
    await refreshSummary()
    await read()
    await loadVersions()
    await loadComments()
    publishes = await ArtifactsModel.publishes(host)
    if publishes { sharing = try? await host.client.sharingStatus() }
    for await json in events {
      if json["type"]?.stringValue == "artifacts.runtime" {
        handler.receive(json)
        continue
      }
      if let ask = ArtifactConsentAsk(event: json) {
        if ask.artifactId == id, !asks.contains(where: { $0.requestId == ask.requestId }) { asks.append(ask) }
        continue
      }
      if json["type"]?.stringValue == "artifacts.consentSettled" {
        asks.removeAll { $0.requestId == json["requestId"]?.stringValue }
        // The page stopped waiting before the user allowed it, so it loads again to use it.
        if json["artifactId"]?.stringValue == id, json["reload"]?.boolValue == true { reloads += 1 }
        continue
      }
      if json["type"]?.stringValue == "sharing.changed" {
        sharing = (try? (json["status"] ?? .null).decode(as: SharingStatus.self)) ?? sharing
        continue
      }
      switch ArtifactEvent(json: json) {
      case .changed:
        await refreshSummary()
        await loadVersions()
      case .version(let id, let version) where id == self.id:
        announced = max(announced, version)
        if picked == nil { await read() }
        await loadVersions()
        // A new version moves the threads' anchors.
        await loadComments()
      case .activity(let id, _, let sessions) where id == self.id:
        self.sessions = sessions
      case .comments(let id) where id == self.id:
        await loadComments()
      default: break
      }
    }
  }

  func loadComments() async {
    threads = (try? await host.client.artifactComments(id)) ?? threads
  }

  /// Its page on Kettu, when it is published there.
  var published: PublishedArtifact? { sharing?.page(id) }

  /// Takes what a sharing call answered, or says why it failed.
  func share(_ action: @escaping () async throws -> SharingStatus) async {
    do {
      sharing = try await action()
    } catch let failure as SharingFailure {
      actionError = ShareSheet.failureText(failure)
    } catch {
      actionError = host.words(for: error)
    }
  }

  /// Runs a comment change and reports a failure; the host's `artifacts.comments` brings the rest.
  @discardableResult
  func comments(_ action: @escaping () async throws -> Void) async -> Bool {
    do {
      try await action()
      await loadComments()
      return true
    } catch {
      actionError = host.words(for: error)
      return false
    }
  }

  /// The session changing it now, if any.
  var activeSession: ArtifactSession? {
    guard summary?.deletedAt == nil else { return nil }
    return sessions?.first { $0.editing }
  }

  func stop() {
    let client = host.client
    let id = id
    handler.closeFrame()
    Task { try? await client.unwatchArtifact(id) }
  }

  func read() async {
    do {
      let content = try await host.client.readArtifact(id, version: picked ?? head)
      handler.remember(content)
      shown = Shown(version: content.version, title: content.title, kind: try await kind(of: content))
      applyDesktopView()
      announced = max(announced, picked == nil ? content.version : 0)
      layOut()
      failure = nil
    } catch let error as HostRequestError where error.code == "not_found" {
      failure = .notFound
    } catch {
      if let words = host.words(for: error) { failure = .failed(words) }
    }
  }

  /// What the version is, from its files: a type's content, a canvas document, or pages its entry
  /// marks. Content that does not read as its format is said so, as the desktop's viewers do.
  private func kind(of content: ArtifactContent) async throws -> Shown.Kind {
    if content.isUnknown { return .unknownType }
    if let name = content.type.flatMap({ ArtifactTypeName(rawValue: $0.name) }) {
      let data = try await handler.file(content.version, path: name.entry)
      switch name {
      case .document: return .document(String(decoding: data, as: UTF8.self))
      case .slides: return (try? SlideDeck.parse(data)).map(Shown.Kind.slides) ?? .unreadable
      case .sheet: return (try? Workbook.parse(data)).map(Shown.Kind.sheet) ?? .unreadable
      }
    }
    if content.isCanvasDocument {
      let data = try await handler.file(content.version, path: ArtifactPaths.canvas)
      guard let doc = try? CanvasDocument.parse(data) else { return .unreadable }
      return .board(doc, files: Set(content.files.map(\.path)))
    }
    let layout = Canvas.layout(Canvas.rows(html: content.html))
    return layout.pages.count >= 2 ? .canvas(layout) : .page
  }

  /// Shows another canvas of the document.
  func show(sheet: String) {
    self.sheet = sheet
    layOut()
  }

  private func layOut() {
    switch shown?.kind {
    case .canvas(let layout):
      canvas = layout
    case .board(let doc, let files):
      // The canvas shown stays while it is still there; the first one at first.
      if sheet == nil || !doc.canvases.contains(where: { $0.id == sheet }) { sheet = doc.canvases.first?.id }
      canvas = sheet.map { doc.layout(canvas: $0, has: files.contains) }
    default:
      canvas = nil
    }
  }

  /// A canvas document's canvases, when it has more than one to switch between.
  var sheets: [CanvasDocument.Sheet] {
    if case .board(let doc, _) = shown?.kind, doc.canvases.count > 1 { doc.canvases } else { [] }
  }

  private func refreshSummary(forceRefresh: Bool = false) async {
    do {
      async let live = host.client.artifacts(forceRefresh: forceRefresh)
      async let gone = host.client.artifacts(deleted: true, forceRefresh: forceRefresh)
      let list = try await live + gone
      summary = list.first { $0.id == id }
      listsRead = true
      if openedDeleted == nil, let summary { openedDeleted = summary.deletedAt != nil }
      if summary == nil { failure = .notFound }
    } catch {
      if shown == nil, let words = host.words(for: error) { failure = .failed(words) }
    }
  }

  private func loadVersions() async {
    versions = (try? await host.client.artifactVersions(id)) ?? versions
  }

  func pick(_ version: Int?) async {
    picked = version == head ? nil : version
    await read()
  }

  func retry() async {
    failure = nil
    stopped = false
    if configuration == nil { configuration = await ArtifactWeb.viewerConfiguration(handler) }
    await refreshSummary(forceRefresh: true)
    await read()
  }

  func reload() {
    stopped = false
    reloads += 1
  }

  func restoreShown() async {
    guard let earlier, let head else { return }
    do {
      let version = try await host.client.restoreArtifactVersion(id, version: earlier, baseVersion: head)
      announced = max(announced, version)
      picked = nil
      await read()
    } catch {
      actionError = host.words(for: error)
    }
  }

  func rename(_ title: String) async {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= Artifacts.titleChars else {
      actionError = String(localized: "Use a title of 1 to 120 characters.")
      return
    }
    do { try await host.client.renameArtifact(id, title: trimmed) } catch { actionError = host.words(for: error) }
  }

  func delete() async -> Bool {
    do {
      try await host.client.deleteArtifact(id)
      return true
    } catch {
      actionError = host.words(for: error)
      return false
    }
  }

  func undelete() async {
    do {
      try await host.client.undeleteArtifact(id)
      openedDeleted = false
      await refreshSummary()
    } catch {
      actionError = host.words(for: error)
    }
  }
}

/// Which sheet the viewer has open over the page.
enum ViewerSheet: String, Identifiable {
  case versions, comments, share

  var id: String { rawValue }
}

/// An artifact, live and isolated from the app: a single page at the screen's size, or a canvas of
/// its pages that pans and zooms. The glass bar floats over it: the title opens the version
/// history, then comments and More; under the bar the published pill opens the share sheet.
struct ArtifactViewer: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.isSplitRoot) private var isSplitRoot
  @State private var model: ArtifactViewerModel
  @State private var controls = CanvasControls()
  @State private var sheet: ViewerSheet?
  /// The color of the page itself, as the web view reads it from the page.
  @State private var pageColor: UIColor?
  @State private var renaming = false
  @State private var showDocumentSource = false
  /// More's menu, open under its button.
  @State private var menuOpen = false
  /// An export's share sheet is up: the menu steps out of sight but stays, since the share sheet
  /// goes with the row that presented it.
  @State private var menuHidden = false
  @State private var topRoom: CGFloat = 0
  @State private var bottomRoom: CGFloat = 0
  /// The share capsule steps aside while the page scrolls down, and comes back on scrolling up.
  @State private var capsuleHidden = false
  @State private var openedSheet = false
  /// 本查看器在 iPhone 上解锁横屏的令牌，离开页面时自动释放并恢复竖屏。
  @State private var orientationToken = UUID()
  /// 当前查看器窗口是否处于横屏比例。
  @State private var isLandscape = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @Environment(\.colorScheme) private var colorScheme

  /// True on portrait-locked phones where a manual rotation override button is helpful
  /// (hidden on iPad and unfolded iPhone Duo where all orientations rotate freely).
  private var needsManualRotation: Bool {
    UIDevice.current.userInterfaceIdiom == .phone
      && !(horizontalSizeClass == .regular && verticalSizeClass == .regular)
  }

  /// A sheet to open once the artifact shows, such as its versions from a card's menu.
  private let opening: ViewerSheet?

  init(host: HostModel, id: String, opening: ViewerSheet? = nil) {
    _model = State(initialValue: ArtifactViewerModel(host: host, id: id))
    self.opening = opening
  }

  private var host: HostModel { model.host }

  /// 单页聚焦放大后自动隐藏顶底控制栏以释放全屏阅读空间；弹窗或菜单打开时强制恢复可见。
  private var chromeHidden: Bool {
    controls.focused != nil && controls.chromeHidden && sheet == nil && !menuOpen
  }

  /// Shows the manual landscape/portrait toggle button on portrait-locked phones.
  private var supportsRotationButton: Bool {
    needsManualRotation && showsPage && (model.canvas != nil || slides || isWorkbookSheet)
  }

  var body: some View {
    GeometryReader { geometry in
      surface(safe: geometry.safeAreaInsets)
    }
    .onGeometryChange(for: Bool.self) {
      $0.size.width > $0.size.height
    } action: {
      isLandscape = $0
    }
    .background(ground)
    .overlay(alignment: .top) {
      topBars.onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        topRoom = $0
      }
      .offset(y: chromeHidden ? -24 : 0)
      .opacity(chromeHidden ? 0 : 1)
      .allowsHitTesting(!chromeHidden)
      .disabled(chromeHidden)
      .accessibilityElement(children: chromeHidden ? .ignore : .contain)
      .accessibilityHidden(chromeHidden)
      .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: chromeHidden)
    }
    .overlay(alignment: .topTrailing) {
      if supportsRotationButton, !isWorkbookSheet, !chromeHidden, !model.inTrash {
        rotationButton
          .padding(.trailing, isLandscape ? 6 : 16)
          .padding(.top, isLandscape ? 2 : 4)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .bottom) {
      if let canvas = model.canvas, !canvas.pages.isEmpty || !canvas.notes.isEmpty, showsPage {
        canvasBar.onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          bottomRoom = $0
        }
        .offset(y: chromeHidden ? 90 : 0)
        .opacity(chromeHidden ? 0 : 1)
        .allowsHitTesting(!chromeHidden)
        .disabled(chromeHidden)
        .accessibilityElement(children: chromeHidden ? .ignore : .contain)
        .accessibilityHidden(chromeHidden)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: chromeHidden)
      } else if showsPage, model.publishes, model.summary != nil, !model.inTrash, !slides, !isWorkbookSheet, !offline {
        publishedPill
          .offset(y: capsuleHidden ? 90 : 0)
          .opacity(capsuleHidden ? 0 : 1)
          .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: capsuleHidden)
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if chromeHidden, model.canvas != nil, showsPage {
        immersivePill
          .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
      }
    }
    .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: chromeHidden)
    .overlay(alignment: .bottom) {
      if offline {
        PageOfflineCapsule(name: host.displayName)
          .padding(.bottom, model.canvas == nil || chromeHidden ? 6 : bottomRoom + 8)
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.2), value: offline)
    // No inline text input here; ignore keyboard bottom insets so bottom overlays stay at the foot.
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .allowsHitTesting(!(menuOpen && !menuHidden))
    .overlay {
      // A tap or drag outside the open menu closes it and does not reach the page.
      if menuOpen && !menuHidden {
        Color.black.opacity(0.06).ignoresSafeArea()
          .onTapGesture(perform: closeMenu)
          .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeMenu() })
          .accessibilityHidden(true)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .topTrailing) {
      if menuOpen, let summary = model.summary {
        GeometryReader { geometry in
          let maxHeight = FloatingMenuLayout.maxHeightBelow(
            containerHeight: geometry.size.height,
            topOffset: 0
          )
          moreMenu(summary, maxHeight: maxHeight)
            .padding(.trailing, 16)
            .offset(y: -8)
            .opacity(menuHidden ? 0 : 1)
            .allowsHitTesting(!menuHidden)
            .accessibilityHidden(menuHidden)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
        }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
      }
    }
    .onChange(of: host.state.isConnected) { _, connected in
      if connected { model.reconnected() }
    }
    .onChange(of: sheet) { _, next in
      if next != nil { controls.setChromeHidden(false, manual: true) }
    }
    .onChange(of: menuOpen) { _, open in
      if open { controls.setChromeHidden(false, manual: true) }
    }
    .alert(
      model.shownAsk.map(consentTitle) ?? Text(verbatim: ""),
      isPresented: Binding(get: { model.shownAsk != nil }, set: { _ in }),
      presenting: model.shownAsk
    ) { ask in
      Button("Don\u{2019}t allow", role: .cancel) { model.answer(ask, allow: false) }
      Button("Allow") { model.answer(ask, allow: true) }
    } message: { ask in
      if let failure = model.failure(of: ask) {
        Text("Your answer could not be saved: \(failure)") + Text(verbatim: "\n\n") + consentMessage(ask)
      } else {
        consentMessage(ask)
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
    .toolbarVisibility(chromeHidden ? .hidden : .visible, for: .navigationBar)
    .statusBarHidden(chromeHidden)
    .kettuScrollEdgeSoftTop()
    .navigationTitle(model.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbar }
    .onDisappear { menuOpen = false }
    .drawer(item: $sheet) { sheet in
      Group {
        switch sheet {
        case .versions: VersionsSheet(model: model)
        case .comments:
          CommentsSheet(model: model, page: commentPage?.page, path: commentPage?.path ?? ArtifactPaths.entry) {
            jumpToSession($0)
          }
        case .share: ShareSheet(model: model)
        }
      }
      .alert(
        "Something went wrong",
        isPresented: Binding(get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.actionError ?? "")
      }
    }
    .task {
      if let opening, !openedSheet {
        openedSheet = true
        sheet = opening
      }
      await model.start()
    }
    .onAppear { OrientationLock.allowLandscape(orientationToken) }
    .onDisappear {
      OrientationLock.disallowLandscape(orientationToken)
      model.stop()
    }
    .textAlert("Rename artifact", isPresented: $renaming, text: model.title, placeholder: "Title", confirm: "Rename") {
      title in Task { await model.rename(title) }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(
        get: { sheet == nil && model.actionError != nil }, set: { if !$0 { model.actionError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
  }

  private var slides: Bool {
    if case .slides = model.shown?.kind { true } else { false }
  }

  private var isWorkbookSheet: Bool {
    if case .sheet = model.shown?.kind { true } else { false }
  }

  /// The page asked the computer while it was away.
  private var offline: Bool {
    showsPage && model.waitingForHost && !host.state.isConnected
  }

  private func consentTitle(_ ask: ArtifactConsentAsk) -> Text {
    if ask.capability == "sample" {
      Text("Let \u{201C}\(ask.title)\u{201D} ask \(ask.agent ?? String(localized: "your agent"))?")
    } else {
      Text("Let \u{201C}\(ask.title)\u{201D} read files in \(host.projectName(ask.project))?")
    }
  }

  /// As the desktop says it, with where to take it back on the computer that keeps the answer.
  private func consentMessage(_ ask: ArtifactConsentAsk) -> Text {
    let name = host.displayName
    return if ask.capability == "sample" {
      Text(
        "Each question runs in a hidden session on \(name) with no tools: it can\u{2019}t read or change files or run commands. It uses your own \(ask.agent ?? String(localized: "your agent")) plan, at most two questions at a time. You can take this back in \(name)\u{2019}s Settings \u{203A} Artifacts."
      )
    } else {
      Text(
        "The page can read any file in this project on \(name), but can\u{2019}t change them or send them anywhere. You can take this back in \(name)\u{2019}s Settings \u{203A} Artifacts."
      )
    }
  }

  /// A page that sets no ground of its own expects white; a type's viewer lies on the page gray.
  private var ground: Color {
    switch model.shown?.kind {
    case .page: Palette.paper
    case .document, .slides, .sheet: Palette.desk
    default: Palette.artifactView
    }
  }

  /// Hides the share capsule while scrolling down, and shows it again on scrolling up.
  private func scrolled(_ delta: CGFloat) {
    if delta > 6, !capsuleHidden { capsuleHidden = true } else if delta < -6, capsuleHidden { capsuleHidden = false }
  }

  private var showsPage: Bool {
    model.failure == nil && !model.gone && !model.stopped && model.configuration != nil
  }

  /// The canvas page on screen, which a new comment is left on, and the file it is in: a canvas
  /// document's page is its own file.
  private var commentPage: (page: CommentAnchor.Page, path: String)? {
    guard let canvas = model.canvas else { return nil }
    let index = controls.focused ?? controls.selected
    guard canvas.pages.indices.contains(index) else { return nil }
    let page = canvas.pages[index].page
    return (CommentAnchor.Page(number: page.number, name: page.name), page.file ?? ArtifactPaths.entry)
  }

  // MARK: The page

  @ViewBuilder private func surface(safe: EdgeInsets) -> some View {
    if let failure = model.failure {
      ContentUnavailableView {
        Label("Could not open this artifact", image: .alert)
      } description: {
        switch failure {
        case .notFound: Text("It is no longer on the host.")
        case .failed(let message): Text(message)
        }
      } actions: {
        Button("Retry") { Task { await model.retry() } }
          .buttonStyle(.secondary)
      }
    } else if model.gone {
      ContentUnavailableView {
        Label("This artifact was deleted", image: .trash)
      } description: {
        Text("It stays in Recently deleted for 30 days.")
      } actions: {
        Button("Restore") { Task { await model.undelete() } }
          .buttonStyle(.secondary)
      }
    } else if model.stopped {
      ContentUnavailableView {
        Text("The page stopped")
      } description: {
        Text("Its process ended. Reload to show it again.")
      } actions: {
        Button("Reload") { model.reload() }
          .buttonStyle(.secondary)
      }
    } else if let shown = model.shown, let configuration = model.configuration {
      switch shown.kind {
      case .canvas, .board:
        if let canvas = model.canvas, !canvas.pages.isEmpty || !canvas.notes.isEmpty {
          CanvasRepresentable(
            layout: canvas, version: shown.version, controls: controls,
            safe: safe, topBar: topRoom, bottomBar: bottomRoom, chromeHidden: chromeHidden,
            author: { authorName($0) }
          ) { page in
            page.blank ? nil : pageFrame(configuration, url: model.handler.url(version: shown.version, page: page))
          }
          // Each canvas of a document opens fitted, as a canvas of its own.
          .id("\(model.reloads)/\(model.sheet ?? "")")
          .overlay(alignment: .topLeading) { drawingMarks }
          .ignoresSafeArea()
          .onChange(of: drawingIndex(canvas), initial: true) { controls.drawing = drawingIndex(canvas) }
        } else {
          ContentUnavailableView {
            Label("This page has no frames yet", image: .dashed)
          } description: {
            Text("Ask an agent in a session to draw one.")
          }
          .padding(.top, topRoom)
        }
      case .page:
        // On white: a page that sets no ground of its own expects one.
        ArtifactPage(
          configuration: configuration, origin: model.handler.origin, url: model.handler.url(version: shown.version),
          onBlocked: { model.blocked = $0 }, onStopped: { model.stopped = true }, onScroll: scrolled,
          onColor: { pageColor = $0 },
          pins: sheet == .comments ? Comments.pins(model.threads ?? []) : [],
          mark: { [handler = model.handler] in handler.marks[ArtifactPaths.entry] }
        )
        .id(model.reloads)
        // The page scrolls under the glass bar; the web view keeps its top clear of it.
        .ignoresSafeArea()
      case .document(let markdown):
        DocumentViewer(
          markdown: markdown, version: shown.version, files: model.handler, byline: byline(shown),
          showSource: showDocumentSource, onScroll: scrolled
        )
        .contentMargins(.top, topRoom, for: .scrollContent)
      case .slides(let deck):
        SlidesViewer(deck: deck, version: shown.version, files: model.handler, top: topRoom)
      case .sheet(let workbook):
        SheetArtifactView(
          workbook: workbook, top: topRoom,
          rotated: supportsRotationButton && !model.inTrash ? isLandscape : nil)
      case .unknownType:
        ContentUnavailableView {
          Label("This Tutti can't show it yet", image: .alert)
        } description: {
          Text("It was made with a newer Tutti. Update this app to see it, or open it on your computer.")
        }
      case .unreadable:
        ContentUnavailableView {
          Label("Could not open this artifact", image: .alert)
        } description: {
          Text("This content could not be read.")
        }
      }
    } else {
      ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func pageFrame(_ configuration: WKWebViewConfiguration, url: URL) -> CanvasFrame {
    let guardian = ArtifactWebGuard(origin: model.handler.origin)
    guardian.home = url
    guardian.onBlocked = { model.blocked = $0 }
    guardian.onStopped = { model.stopped = true }
    let view = ArtifactWeb.webView(configuration, guard: guardian)
    view.load(URLRequest(url: url))
    return CanvasFrame(view: view, guardian: guardian)
  }

  // MARK: Bars

  /// What the title lies on: the page's own color, or the app's where the title could not be read on it.
  private var titleGround: Color {
    guard case .page? = model.shown?.kind else { return Palette.desk }
    guard let pageColor, pageColor.isDark == (colorScheme == .dark) else { return Palette.app }
    return Color(pageColor)
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .principal) {
      Button {
        sheet = .versions
      } label: {
        VStack(spacing: 1) {
          HStack(spacing: 6) {
            Text(model.title).font(.headline).foregroundStyle(Palette.ink).lineLimit(1)
            Image(icon: .chevronDown)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.ink2)
              .frame(width: Typography.iconSpace(18), height: Typography.iconSpace(18))
              .background(Palette.selected, in: Circle())
          }
          if let shown = model.shown {
            Group {
              if let earlier = model.earlier, let head = model.head {
                Text("v\(earlier) of \(head) · \(placeName)")
              } else if case .slides(let deck) = shown.kind {
                Text("\(deck.slides.count) slides · \(placeName)")
              } else if case .sheet(let workbook) = shown.kind {
                Text("^[\(workbook.sheets.count) sheet](inflect: true) · \(placeName)")
              } else {
                Text(verbatim: "v\(shown.version) · \(placeName)")
              }
            }
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          }
        }
        .modifier(TitleGround(color: titleGround))
        .frame(maxWidth: 232)
      }
      .buttonStyle(.plain)
      .disabled(model.summary == nil)
      .accessibilityHint("Shows the version history")
    }
    if let summary = model.summary {
      if summary.deletedAt == nil {
        // The kit's glass buttons, since the bar's own glass would clip the count on its corner.
        ToolbarItem(placement: .topBarTrailing) {
          let open = model.threads?.count { !$0.isResolved } ?? 0
          GlassButton {
            sheet = .comments
          } label: {
            Image(icon: .comment).font(Typography.icon(21))
          }
          .overlay(alignment: .topTrailing) {
            if open > 0 { CountBadge(count: open, blue: true).offset(x: 3, y: -3).allowsHitTesting(false) }
          }
          .accessibilityLabel("Comments")
          .accessibilityValue(Text("\(open) open"))
        }
        .kettuSharedBackgroundHidden()
        KettuToolbarSpacer(placement: .topBarTrailing)
      }
      ToolbarItem(placement: .topBarTrailing) {
        GlassButton {
          withAnimation(.snappy(duration: 0.25)) {
            menuOpen = !menuOpen || menuHidden
            menuHidden = false
          }
        } label: {
          Image(icon: .more).font(Typography.icon(22))
        }
        .accessibilityLabel("More")
      }
      .kettuSharedBackgroundHidden()
    }
  }

  private func closeMenu() {
    withAnimation(.easeOut(duration: 0.15)) { menuOpen = false }
    menuHidden = false
  }

  /// The canvas page selected, or the first, as a PNG for the share sheet.
  private func selectedPNG(_ summary: ArtifactSummary) -> ArtifactPNG? {
    guard let shown = model.shown, let canvas = model.canvas else { return nil }
    let index = controls.focused ?? controls.selected
    let pages = canvas.pages.map(\.page)
    guard let page = pages.indices.contains(index) ? pages[index] : pages.first, !page.blank else { return nil }
    let name = page.name.map { "\(summary.title) - \($0)" } ?? "\(summary.title) - \(page.number)"
    return ArtifactPNG(client: host.client, id: model.id, version: shown.version, page: page, title: name)
  }

  private var placeName: String {
    guard let summary = model.summary else { return host.displayName }
    return summary.scratch ? String(localized: "No project") : host.projectName(summary.project)
  }

  /// More (`.menu`): a page's Desktop view, Open in Safari while it is published, its exports, and
  /// Move to Recently deleted; in Recently deleted, Restore alone. Rename and its session stay in a
  /// card's long press.
  private func moreMenu(_ summary: ArtifactSummary, maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      if summary.deletedAt != nil {
        MenuButton(title: Text("Restore")) {
          closeMenu()
          Task { await model.undelete() }
        } lead: {
          MenuIcon(.undo)
        }
      } else {
        if model.shown?.kind == .page {
          MenuButton(title: Text("Desktop view")) {
            model.desktopView.toggle()
          } lead: {
            MenuIcon(.computer)
          } trail: {
            if model.desktopView {
              Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
            }
          }
          .accessibilityAddTraits(model.desktopView ? .isSelected : [])
        }
        if case .document = model.shown?.kind {
          MenuButton(title: Text("Show source")) {
            showDocumentSource.toggle()
          } lead: {
            MenuIcon(.code)
          } trail: {
            if showDocumentSource {
              Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
            }
          }
          .accessibilityAddTraits(showDocumentSource ? .isSelected : [])
        }
        if supportsRotationButton {
          MenuButton(title: isLandscape ? Text("Portrait view") : Text("Landscape view")) {
            closeMenu()
            OrientationLock.toggleOrientation()
          } lead: {
            MenuIcon(.screenRotate)
          }
        }
        if let published = model.published {
          MenuButton(title: Text("Open in Safari")) {
            closeMenu()
            Task { await openInSafari(published) }
          } lead: {
            MenuIcon(.safari)
          }
          MenuButton(title: Text("Copy link")) {
            closeMenu()
            UIPasteboard.general.string = published.url
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            app.toast = Toast(message: String(localized: "Copied link"), action: String(localized: "OK"), seconds: 2.0)
            {}
          } lead: {
            MenuIcon(.link)
          }
        }
        if model.publishes {
          MenuButton(title: Text("Share…")) {
            closeMenu()
            sheet = .share
          } lead: {
            MenuIcon(.share)
          }
        }
        MenuButton(title: Text("Version history")) {
          closeMenu()
          sheet = .versions
        } lead: {
          MenuIcon(.history)
        }
        if model.shown?.kind != .unknownType { exports(summary) }
        MenuRule()
        MenuButton(title: Text("Rename…")) {
          closeMenu()
          renaming = true
        } lead: {
          MenuIcon(.edit)
        }
        if host.summaries[summary.sessionId] != nil {
          MenuButton(title: Text("Open its session")) {
            jumpToSession(SessionRef(hostId: host.id, sessionId: summary.sessionId))
          } lead: {
            MenuIcon(.chat)
          }
        }
        if model.shown?.kind != .unknownType {
          MenuButton(title: Text("Reload")) {
            closeMenu()
            if model.shown?.kind == .page || model.canvas != nil {
              model.reload()
            } else {
              Task { await model.retry() }
            }
          } lead: {
            MenuIcon(.refresh)
          }
        }
        MenuRule()
        MenuButton(title: Text("Move to Recently deleted"), tint: Palette.dangerStrong) {
          closeMenu()
          moveToTrash(summary)
        } lead: {
          Image(icon: .trash).font(Typography.icon(18)).foregroundStyle(Palette.dangerStrong)
        }
      }
    }
    .frame(minWidth: 262)
    .fixedSize(horizontal: true, vertical: false)
  }

  /// A page's or a canvas's PDF, a canvas page's PNG, a document's Word and Markdown, a deck's
  /// PowerPoint, and a sheet's Excel, CSV, and PDF, each handed to the share sheet once it is made.
  @ViewBuilder private func exports(_ summary: ArtifactSummary) -> some View {
    let version = model.shown?.version ?? summary.version
    switch summary.kind {
    case .document:
      exportRow(
        ArtifactConversion(
          client: host.client, id: model.id, version: version, kind: summary.kind, format: .word,
          title: summary.title),
        summary, Text("Export as Word…"), .file)
      exportRow(
        ArtifactConversion(
          client: host.client, id: model.id, version: version, kind: summary.kind, format: .markdown,
          title: summary.title),
        summary, Text("Export as Markdown…"), .file)
    case .slides:
      exportRow(
        ArtifactConversion(
          client: host.client, id: model.id, version: version, kind: summary.kind, format: .powerPoint,
          title: summary.title),
        summary, Text("Export as PowerPoint…"), .slides)
    case .sheet:
      exportRow(
        ArtifactConversion(
          client: host.client, id: model.id, version: version, kind: summary.kind, format: .excel,
          title: summary.title),
        summary, Text("Export as Excel…"), .table)
      exportRow(
        ArtifactConversion(
          client: host.client, id: model.id, version: version, kind: summary.kind, format: .csv,
          title: summary.title),
        summary, Text("Export as CSV…"), .file)
      exportRow(
        ArtifactTypedPDF(
          client: host.client, id: model.id, version: version, kind: summary.kind, title: summary.title),
        summary, Text("Export as PDF…"), .pdf)
    case .web, .canvas:
      if let png = selectedPNG(summary) {
        exportRow(png, summary, Text("Save as PNG…"), .image)
      }
      exportRow(
        ArtifactPDF(client: host.client, id: model.id, version: version, title: summary.title), summary,
        Text("Export as PDF…"), .pdf)
    }
  }

  private func exportRow<Item: Transferable>(
    _ item: Item, _ summary: ArtifactSummary, _ title: Text, _ icon: ImageResource
  ) -> some View {
    ShareLink(item: item, preview: SharePreview(summary.title)) {
      MenuRow(title: title) { MenuIcon(icon) }
    }
    .buttonStyle(MenuCardRowStyle())
    .simultaneousGesture(TapGesture().onEnded { withAnimation(.easeOut(duration: 0.15)) { menuHidden = true } })
  }

  /// A private page opens through a one-time address the host asks for, so Safari needs no sign-in.
  private func openInSafari(_ page: PublishedArtifact) async {
    let url = (try? await host.client.openSharedLink(model.id)) ?? URL(string: page.url)
    if let url { openURL(url) }
  }

  /// Moves it to Recently deleted and leaves; a toast offers Undo.
  private func moveToTrash(_ summary: ArtifactSummary) {
    let host = host
    let id = model.id
    Task {
      guard await model.delete() else { return }
      dismiss()
      app.toast = Toast(message: String(localized: "Moved \u{201C}\(summary.title)\u{201D} to Recently deleted")) {
        Task { try? await host.client.undeleteArtifact(id) }
      }
    }
  }

  /// 顶部悬浮区：回收站提示、画布页面切换胶囊、Agent 正在写入标签与外链拦截提示。
  private var topBars: some View {
    VStack(spacing: isLandscape ? 4 : 8) {
      if model.inTrash, let deletedAt = model.summary?.deletedAt {
        let days = Artifacts.daysLeft(deletedAt: deletedAt, now: host.clock.hostMs())
        StatusCapsule(lead: Text("In Recently deleted · \(days) days left"), action: Text("Restore")) {
          Task { await model.undelete() }
        }
      } else if showsPage, !model.sheets.isEmpty {
        sheetMenu
      }
      // On a canvas the page being drawn carries the agent's mark instead.
      if let active = model.activeSession, showsPage, controls.drawingRect == nil || controls.focused != nil {
        writingTag(active)
      }
      if let blocked = model.blocked, let name = blocked.host() {
        HStack(spacing: 10) {
          Text("This page tried to open \(name)")
            .font(.footnote)
            .foregroundStyle(Palette.ink2)
            .lineLimit(2)
          Button("Open in browser") {
            openURL(blocked)
            model.blocked = nil
          }
          .font(.footnote.weight(.medium))
          Button {
            model.blocked = nil
          } label: {
            Image(icon: .close).font(Typography.icon(17)).frame(width: 32, height: 32)
          }
          .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 44)
        .kettuGlass(in: Capsule())
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, isLandscape ? 2 : 4)
    .padding(.bottom, isLandscape ? 4 : 10)
  }

  /// iPhone 右上角快捷横竖屏切换按钮，系统开启竖排锁定时也能一键横屏预览宽稿。
  /// A sheet has it at the end of its formula bar instead, which lies in the same corner.
  private var rotationButton: some View {
    Button {
      OrientationLock.toggleOrientation()
    } label: {
      Image(icon: .screenRotate)
        .font(Typography.icon(17))
        .foregroundStyle(isLandscape ? Palette.control : Palette.ink2)
        .frame(width: 34, height: 34)
        .kettuGlass(in: Circle(), interactive: true)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isLandscape ? Text("Portrait view") : Text("Landscape view"))
  }

  /// A canvas document's canvases, which the interface calls pages, to show one at a time.
  private var sheetMenu: some View {
    PopButton {
      model.sheets.map { sheet in
        .row(Self.name(sheet), on: sheet.id == model.sheet) {
          controls.focus(nil)
          model.show(sheet: sheet.id)
        }
      }
    } label: {
      HStack(spacing: 4) {
        Image(icon: .layers).font(Typography.icon(13)).accessibilityHidden(true)
        Text(shownSheet)
          .lineLimit(1)
          .frame(maxWidth: 120, alignment: .leading)
          .fixedSize(horizontal: true, vertical: false)
        Image(icon: .chevronDown).font(Typography.icon(13)).accessibilityHidden(true)
          .foregroundStyle(Palette.ink3)
      }
      .font(.footnote.weight(.medium))
      .foregroundStyle(Palette.ink2)
      .padding(.leading, 10)
      .padding(.trailing, 10)
      .frame(height: 30)
      .kettuGlass(in: Capsule(), interactive: true)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Pages")
    .accessibilityValue(Text(shownSheet))
  }

  private var shownSheet: String { model.sheets.first { $0.id == model.sheet }.map(Self.name) ?? "" }

  private static func name(_ sheet: CanvasDocument.Sheet) -> String {
    sheet.name.isEmpty ? String(localized: "Untitled page") : sheet.name
  }

  /// A note's author, an agent's session, by the agent's name.
  private func authorName(_ sessionId: String) -> String {
    host.harnessName(host.summaries[sessionId]?.agentId)
  }

  /// A quiet capsule at the foot (`.chip-float`): published and who can open it, or Share while it
  /// isn't; it opens the share sheet.
  private var publishedPill: some View {
    Button {
      sheet = .share
    } label: {
      HStack(spacing: 7) {
        if let page = model.published {
          Image(icon: Self.symbol(page.access)).font(Typography.icon(15))
          Text(
            "\(Text("Published").foregroundStyle(Palette.ink)) \(Text(verbatim: "· " + Self.level(page.access)).fontWeight(.regular).foregroundStyle(Palette.ink3))"
          )
        } else {
          Image(icon: .share).font(Typography.icon(15))
          Text("Share")
        }
      }
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink)
      .lineLimit(1)
      .padding(.horizontal, 12)
      .frame(height: 34)
      .kettuGlass(in: Capsule(), interactive: true)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens sharing")
  }

  /// The share sheet's word for each level: Private, Access code, Public.
  static func level(_ access: ShareAccess) -> String {
    switch access {
    case .private: String(localized: "Private")
    case .code: String(localized: "Access code")
    case .public: String(localized: "Public")
    }
  }

  static func symbol(_ access: ShareAccess) -> ImageResource {
    switch access {
    case .private: .user
    case .code: .lock
    case .public: .globe
    }
  }

  /// The document's line under its title: the kind, the version, who wrote it and when.
  private func byline(_ shown: ArtifactViewerModel.Shown) -> String {
    var parts = [ArtifactKind.document.shortName, "v\(shown.version)"]
    if let summary = model.summary {
      if let agentId = host.summaries[summary.sessionId]?.agentId { parts.append(host.agentName(agentId)) }
      if shown.version == summary.version { parts.append(ArtifactTime.card(summary.updatedAt)) }
    }
    return parts.joined(separator: " · ")
  }

  /// Routes session jumps through the single root NavigationStack path instead of a nested
  /// `.navigationDestination(item:)` modifier, closing any open overlay or drawer first so iOS 18
  /// navigation transitions never wedge on concurrent presentation state changes.
  private func jumpToSession(_ ref: SessionRef) {
    menuOpen = false
    let hasBack = !isSplitRoot
    if sheet != nil {
      sheet = nil
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(50))
        app.openSessionFromArtifact(hostId: ref.hostId, sessionId: ref.sessionId, hasBackButton: hasBack)
      }
    } else {
      app.openSessionFromArtifact(hostId: ref.hostId, sessionId: ref.sessionId, hasBackButton: hasBack)
    }
  }

  /// The agent changing it now, as an ink name tag; it opens the agent's session.
  private func writingTag(_ active: ArtifactSession) -> some View {
    let summary = host.summaries[active.sessionId]
    return Button {
      jumpToSession(SessionRef(hostId: host.id, sessionId: active.sessionId))
    } label: {
      HStack(spacing: 5) {
        if let agentId = summary?.agentId {
          AgentMark(agentId, size: 12)
            .frame(width: 18, height: 18)
            .background(Palette.card, in: Circle())
        }
        Text(host.harnessName(summary?.agentId)).fontWeight(.semibold)
        Text(Self.doing(active.doing)).opacity(0.7)
      }
      .font(.caption)
      .foregroundStyle(Palette.ink)
      .padding(.leading, 4)
      .padding(.trailing, 10)
      .frame(height: 28)
      .kettuGlass(in: Capsule())
    }
    .buttonStyle(.plain)
    .disabled(summary == nil)
    .accessibilityHint(summary == nil ? Text(verbatim: "") : Text("Opens the session"))
  }

  private static func doing(_ doing: String?) -> String {
    switch doing {
    case "read": String(localized: "· reading")
    case "draw": String(localized: "· adding a page")
    case "move": String(localized: "· moving pages")
    default: String(localized: "· writing")
    }
  }

  /// The canvas page the agent changing it is on, by its id.
  private func drawingIndex(_ canvas: CanvasLayout) -> Int? {
    guard let page = model.activeSession?.focus?.page else { return nil }
    return canvas.pages.firstIndex { $0.page.id == page }
  }

  /// Over the page an agent is drawing: what it does, at the end of the page's name line, and its
  /// pointer with its name on the page.
  @ViewBuilder private var drawingMarks: some View {
    if let rect = controls.drawingRect, controls.focused == nil, let active = model.activeSession {
      let agentId = host.summaries[active.sessionId]?.agentId
      let name = host.harnessName(agentId)
      // At the end of the page's name line, in what the name leaves; the dots alone when the words
      // do not fit.
      let room = max(0, rect.width - (controls.drawingName > 0 ? controls.drawingName + 8 : 0))
      ZStack(alignment: .topLeading) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 5) {
            DotMatrix(phase: .write, size: 10)
            Text(active.doing == "draw" ? "\(name) is drawing this frame" : "\(name) is writing this frame")
          }
          .fixedSize()
          DotMatrix(phase: .write, size: 10)
        }
        .lineLimit(1)
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.att)
        .frame(width: room, height: 20, alignment: .trailing)
        .offset(x: rect.maxX - room, y: rect.minY - 20)
        if rect.width >= 120 {
          AgentPointer(agentId: agentId, name: name)
            .offset(x: rect.minX + 28, y: rect.minY + 24)
        }
      }
      .allowsHitTesting(false)
    }
  }

  /// 底部玻璃控制栏：画布总览与单页聚焦模式均支持实时缩放控制、翻页与模式切换。
  private var canvasBar: some View {
    let index = controls.focused ?? controls.selected
    let percent = Int((controls.displayZoom * 100).rounded())
    return HStack(spacing: 4) {
      PopButton {
        var items: [PopItem] = []
        if controls.focused != nil {
          items.append(.row(String(localized: "Fit page")) { controls.fitAll() })
          if controls.canFillHeight {
            items.append(.row(String(localized: "Fill height")) { controls.fillHeight() })
          }
        } else {
          items.append(.row(String(localized: "Fit all")) { controls.fitAll() })
        }
        items.append(.row("100%") { controls.actualSize() })
        return items
      } label: {
        HStack(spacing: 6) {
          Image(icon: .zoomArea).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
          Text(verbatim: "\(percent)%").monospacedDigit()
          Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.iconInk)
        }
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
      }
      .accessibilityLabel("Zoom")
      .accessibilityValue(Text(verbatim: "\(percent)%"))
      // A canvas of notes alone has no page to step through or focus.
      if controls.count > 0 {
        Spacer(minLength: 0)
        separator
        Spacer(minLength: 0)
        HStack(spacing: 0) {
          Button {
            controls.step(-1)
          } label: {
            Image(icon: .chevronLeft).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .disabled(index == 0)
          .accessibilityLabel("Previous page")
          Text(verbatim: "\(index + 1) / \(controls.count)")
            .monospacedDigit()
            .fixedSize()
            .padding(.horizontal, 2)
            .accessibilityLabel(Text("Page \(index + 1) of \(controls.count)"))
          Button {
            controls.step(1)
          } label: {
            Image(icon: .chevronRight).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .disabled(index >= controls.count - 1)
          .accessibilityLabel("Next page")
        }
        Spacer(minLength: 0)
        separator
        Spacer(minLength: 0)
        Button {
          controls.focus(controls.focused == nil ? controls.selected : nil)
        } label: {
          HStack(spacing: 6) {
            Image(icon: controls.focused == nil ? .focus : .shrink).font(Typography.icon(19))
              .foregroundStyle(Palette.iconInk)
            controls.focused == nil ? Text("Focus") : Text("Canvas")
          }
          .fixedSize()
          .padding(.horizontal, 12)
          .frame(minHeight: 44)
          .background(controls.focused == nil ? .clear : Palette.selected, in: Capsule())
          .contentShape(Capsule())
        }
        .accessibilityLabel(controls.focused == nil ? Text("Focus the page") : Text("Back to the canvas"))
      }
    }
    .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink)
    .lineLimit(1)
    .buttonStyle(.plain)
    .padding(6)
    .frame(maxWidth: isLandscape ? 420 : (controls.count > 0 ? .infinity : nil))
    .kettuGlass(in: Capsule(), interactive: true)
    .padding(.horizontal, 16)
    .padding(.bottom, isLandscape ? 4 : -8)
  }

  /// 沉浸放大态右下角微缩胶囊：一键还原整页适配、快捷横竖屏或展开完整控制栏。
  private var immersivePill: some View {
    let percent = Int((controls.displayZoom * 100).rounded())
    return HStack(spacing: 2) {
      Button {
        controls.fitAll()
      } label: {
        Text(verbatim: "\(percent)%")
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .monospacedDigit()
          .foregroundStyle(Palette.ink)
          .padding(.leading, 12)
          .padding(.trailing, 8)
          .frame(minHeight: 36)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("Fit page")
      .accessibilityValue(Text(verbatim: "\(percent)%"))
      if needsManualRotation {
        Rectangle().fill(Palette.lineStrong).frame(width: 0.5, height: 16)
        Button {
          OrientationLock.toggleOrientation()
        } label: {
          Image(icon: .screenRotate)
            .font(Typography.icon(16))
            .foregroundStyle(Palette.iconInk)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Rotate screen")
      }
      Rectangle().fill(Palette.lineStrong).frame(width: 0.5, height: 16)
      Button {
        controls.setChromeHidden(false, manual: true)
      } label: {
        Image(icon: .chevronUp)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.iconInk)
          .frame(width: 36, height: 36)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("Show controls")
    }
    .buttonStyle(.plain)
    .kettuGlass(in: Capsule(), interactive: true)
    .opacity(0.94)
    .padding(.trailing, 16)
    .padding(.bottom, isLandscape ? 8 : 4)
  }

  private var separator: some View {
    Rectangle().fill(Palette.lineStrong).frame(width: 0.5, height: 22)
  }
}

/// An agent's pointer on the page it draws (`.cur`): the arrow in ink and its name on an ink tag.
private struct AgentPointer: View {
  let agentId: String?
  let name: String

  var body: some View {
    let tag = UnevenRoundedRectangle(
      topLeadingRadius: 4, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 10)
    HStack(alignment: .top, spacing: -2) {
      Image(icon: .cursor).font(Typography.icon(20, .semibold)).foregroundStyle(Palette.inkFill)
        .shadow(color: .white, radius: 0.6)
        .shadow(color: .white, radius: 0.6)
      HStack(spacing: 4) {
        if let agentId {
          if AgentMark.hasMark(agentId) {
            AgentMark(agentId, size: 12, mono: true)
          } else {
            Text(verbatim: String(agentId.prefix(1)).uppercased()).font(.system(size: 10, weight: .bold))
          }
        }
        Text(verbatim: name)
      }
      .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
      .foregroundStyle(Palette.onFill)
      .padding(.leading, 6)
      .padding(.trailing, 7)
      .frame(height: 20)
      .background(Palette.inkFill, in: tag)
      .overlay(tag.strokeBorder(.white.opacity(0.9), lineWidth: 1))
      .padding(.top, 13)
    }
    // It lies on the page's own colors, so it stays the dark tag with a white edge in either
    // appearance.
    .environment(\.colorScheme, .light)
    .accessibilityHidden(true)
  }
}

/// A bar over the page: what shows instead of the latest, and the action that restores it.
/// At the page's foot while the computer keeping the artifact is away: what the page asked for
/// comes back empty until it is back.
private struct PageOfflineCapsule: View {
  let name: String

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: .wifiOff).font(Typography.icon(14)).foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text("\(Text("\(name) is offline").foregroundStyle(Palette.ink)) · the page can\u{2019}t read files")
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
    .font(.subheadline)
    .padding(.horizontal, 16)
    .frame(minHeight: 40)
    .kettuGlass(in: Capsule())
    .padding(.horizontal, 16)
  }
}

private struct StatusCapsule: View {
  let lead: Text
  let action: Text
  let perform: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      lead.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
      Button(action: perform) {
        Label {
          action
        } icon: {
          Image(icon: .undo).accessibilityHidden(true)
        }
      }
      .buttonStyle(.secondary(.small, pill: true))
    }
    .padding(.leading, 16)
    .padding(.trailing, 5)
    .frame(minHeight: 44)
    .kettuGlass(in: Capsule())
  }
}

extension UIColor {
  /// Whether light words are the ones to read on it.
  fileprivate var isDark: Bool {
    var white: CGFloat = 1
    getWhite(&white, alpha: nil)
    return white < 0.5
  }
}

/// A single page filling the screen, live and interactive.
struct ArtifactPage: UIViewRepresentable {
  let configuration: WKWebViewConfiguration
  let origin: String
  let url: URL
  let onBlocked: (URL) -> Void
  let onStopped: () -> Void
  /// How far the page moved down since the last call; up is negative.
  var onScroll: ((CGFloat) -> Void)?
  /// The page's own color, once it draws and whenever it changes.
  var onColor: ((UIColor) -> Void)?
  /// The open comments' pins, while the comments show.
  var pins: [CommentPinPlace] = []
  /// The mark the page's elements were served with.
  var mark: () -> String? = { nil }

  func makeCoordinator() -> ArtifactWebGuard { ArtifactWebGuard(origin: origin) }

  func makeUIView(context: Context) -> WKWebView {
    let view = ArtifactWeb.webView(configuration, guard: context.coordinator)
    // The app's ground until the page draws, so a dark viewer does not flash white while it loads.
    view.isOpaque = false
    view.backgroundColor = UIColor(Palette.app)
    if #available(iOS 26.0, *) { view.scrollView.topEdgeEffect.style = .soft }
    let guardian = context.coordinator
    guardian.coloring = view.observe(\.underPageBackgroundColor) { view, _ in
      MainActor.assumeIsolated { if let color = view.underPageBackgroundColor { guardian.onColor?(color) } }
    }
    var last: CGFloat = 0
    guardian.scrolling = view.scrollView.observe(\.contentOffset, options: [.new]) { scrollView, _ in
      let y = scrollView.contentOffset.y
      // Rubber-banding past either end is not a scroll.
      guard y >= 0, y <= scrollView.contentSize.height - scrollView.bounds.height else { return }
      let delta = y - last
      last = y
      MainActor.assumeIsolated { guardian.onScroll?(delta) }
    }
    load(view, guardian)
    return view
  }

  func updateUIView(_ view: WKWebView, context: Context) {
    context.coordinator.onBlocked = onBlocked
    context.coordinator.onStopped = onStopped
    context.coordinator.onScroll = onScroll
    context.coordinator.onColor = onColor
    context.coordinator.pinMark = mark
    if context.coordinator.home != url { load(view, context.coordinator) }
    let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
    if context.coordinator.pins != pins || context.coordinator.pinStyle != style {
      context.coordinator.pins = pins
      context.coordinator.pinStyle = style
      context.coordinator.showPins(view)
    }
  }

  static func dismantleUIView(_ view: WKWebView, coordinator: ArtifactWebGuard) {
    coordinator.coloring?.invalidate()
    coordinator.coloring = nil
    coordinator.scrolling?.invalidate()
    coordinator.scrolling = nil
    coordinator.onBlocked = nil
    coordinator.onStopped = nil
    coordinator.onScroll = nil
    coordinator.onColor = nil
    coordinator.onLoaded = nil
    view.navigationDelegate = nil
    view.uiDelegate = nil
    view.stopLoading()
  }

  private func load(_ view: WKWebView, _ guardian: ArtifactWebGuard) {
    guardian.home = url
    guardian.onBlocked = onBlocked
    guardian.onStopped = onStopped
    // Once loaded, the page's own ground runs under the glass bar instead of white, and the pins
    // come back on the page's new document.
    guardian.onLoaded = { [weak view, weak guardian] in
      guard let view else { return }
      view.isOpaque = true
      guardian?.showPins(view)
    }
    view.load(URLRequest(url: url))
  }
}

/// The artifacts shown in Desktop view, kept on this device by host and id.
enum ArtifactDesktopView {
  private static let key = "artifactDesktopView"

  static func isOn(_ hostId: String, _ id: String) -> Bool {
    (UserDefaults.standard.stringArray(forKey: key) ?? []).contains("\(hostId)/\(id)")
  }

  static func set(_ on: Bool, _ hostId: String, _ id: String) {
    var all = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    if on { all.insert("\(hostId)/\(id)") } else { all.remove("\(hostId)/\(id)") }
    UserDefaults.standard.set(all.sorted(), forKey: key)
  }
}
