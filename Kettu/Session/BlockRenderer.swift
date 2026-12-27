import KettuKit
import SwiftUI
import UIKit
import WebKit

/// Formulas, Mermaid diagrams and SVG pictures drawn as images by the desktop's own KaTeX and
/// Mermaid, bundled with the app, in one web view nobody sees. It loads with the first reply that
/// has such a block, draws one at a time, keeps up to 64 off-screen results within 64 MB, and
/// protects on-screen views from cache eviction.
@Observable
final class BlockRenderer: NSObject, WKNavigationDelegate {
  static let shared = BlockRenderer()

  nonisolated enum Kind: Hashable, Sendable {
    case math(display: Bool)
    case mermaid
    case svg
  }

  /// What is drawn: the source, and the appearance and type size it was drawn for.
  nonisolated struct Key: Hashable, Sendable {
    let kind: Kind
    let source: String
    let dark: Bool
    var size: CGFloat = 16
  }

  enum Drawn {
    /// The picture, its size in points, and for an inline formula the baseline's distance from
    /// its top; `title` is an SVG's own.
    case image(UIImage, size: CGSize, baseline: CGFloat, title: String?)
    /// Where the source went wrong: KaTeX's message and the character it stopped at, or Mermaid's.
    case failed(message: String, start: Int)
  }

  private struct TimeoutError: Error {}

  private struct ScriptResponse: Sendable {
    let ok: Bool
    let width: Double
    let height: Double
    let baseline: Double?
    let title: String?
    let message: String
    let start: Int
  }

  private enum DrawAttempt {
    case rendered(Drawn)
    case windowUnavailable
    case webViewFailure
  }

  private enum DrawOutcome {
    case drawn(Drawn)
    case unavailable
  }

  /// By key, so a picture drawn draws again only the views that show it.
  @ObservationIgnored let drawn = ObservedByKey<Key, Drawn>()
  @ObservationIgnored private var cache = BlockRenderCacheIndex<Key>(
    maxKept: 64,
    maxBytes: 64 * 1024 * 1024
  )
  @ObservationIgnored private var webView: WKWebView?
  @ObservationIgnored private var loaded: CheckedContinuation<Bool, Never>?
  @ObservationIgnored private var loadTimeoutTask: Task<Void, Never>?
  @ObservationIgnored private var ready = false
  @ObservationIgnored private var queue: [Key] = []
  @ObservationIgnored private var inFlightKey: Key?
  @ObservationIgnored private var waiters: [Key: [CheckedContinuation<Drawn?, Never>]] = [:]
  @ObservationIgnored private var deferred: [Key] = []
  @ObservationIgnored private var working = false
  @ObservationIgnored private var retryTask: Task<Void, Never>?
  @ObservationIgnored private var becomeActiveObserver: NSObjectProtocol?

  /// The largest side a picture is drawn at, in points.
  private static let largest = CGFloat(BlockSnapshotSizing.largestPointSide)
  private static let defaultViewportSide = CGFloat(BlockViewportSizing.defaultSide)
  private static let offscreenOrigin = CGPoint(x: -largest - 100, y: 0)
  private static let loadTimeout: Duration = .seconds(10)
  private static let scriptTimeout: Duration = .seconds(15)
  private static let viewportSyncTimeout: Duration = .seconds(3)
  private static let snapshotTimeout: Duration = .seconds(10)

  override init() {
    super.init()
    becomeActiveObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.retryDeferred()
      }
    }
  }

  /// What is drawn for `key`, asking for it when it is not.
  func drawing(_ key: Key) -> Drawn? {
    if let drawn = drawn[key] {
      cache.touch(key)
      return drawn
    }
    request(key)
    return nil
  }

  /// Retains `key` while its view is on screen so cache eviction and memory trims never clear a
  /// visible diagram back to a stuck placeholder.
  func keepAlive(_ key: Key) async {
    retain(key)
    request(key)
    defer { release(key) }
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(3600))
    }
  }

  /// Retains a set of keys (such as inline formulas in one text block) while on screen.
  func keepAlive(_ keys: [Key]) async {
    var unique: [Key] = []
    var seen: Set<Key> = []
    for key in keys where seen.insert(key).inserted {
      unique.append(key)
      retain(key)
      request(key)
    }
    defer {
      for key in unique { release(key) }
    }
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(3600))
    }
  }

  /// Holds an incrementally updated set of retained keys for one on-screen view so adding new
  /// formulas while streaming never unpins or evicts already-rendered formulas in the same block.
  @MainActor final class Retention {
    private var keys: Set<Key> = []

    func update(_ next: [Key]) {
      let target = Set(next)
      let renderer = BlockRenderer.shared
      for key in next where !keys.contains(key) {
        renderer.retain(key)
        renderer.request(key)
      }
      for key in keys where !target.contains(key) {
        renderer.release(key)
      }
      keys = target
    }

    func clear() {
      guard !keys.isEmpty else { return }
      let renderer = BlockRenderer.shared
      let toRelease = keys
      keys.removeAll()
      for key in toRelease {
        renderer.release(key)
      }
    }
  }

  private func retain(_ key: Key) {
    cache.retain(key)
  }

  private func release(_ key: Key) {
    let evicted = cache.release(key)
    for victim in evicted {
      drawn[victim] = nil
    }
  }

  /// Renders an SVG document off-screen and returns its rasterized image and point size, serialized
  /// through the shared render queue so concurrent callers never race on the WebView or `#stage`.
  func renderSvg(_ source: String) async -> (image: UIImage, size: CGSize)? {
    let key = Key(kind: .svg, source: source, dark: false)
    if let existing = drawn[key] {
      cache.touch(key)
      if case .image(let image, let size, _, _) = existing { return (image, size) }
      return nil
    }
    let result = await renderAndWait(key)
    if case .image(let image, let size, _, _) = result { return (image, size) }
    return nil
  }

  func request(_ key: Key) {
    if drawn[key] != nil {
      cache.touch(key)
      return
    }
    enqueue(key)
  }

  private func renderAndWait(_ key: Key) async -> Drawn? {
    if let existing = drawn[key] {
      cache.touch(key)
      return existing
    }
    return await withCheckedContinuation { continuation in
      waiters[key, default: []].append(continuation)
      enqueue(key)
    }
  }

  private func enqueue(_ key: Key) {
    guard drawn[key] == nil, inFlightKey != key, !queue.contains(key) else { return }
    deferred.removeAll { $0 == key }
    queue.append(key)
    drainQueue()
  }

  private func drainQueue() {
    guard !working else { return }
    working = true
    Task {
      while !queue.isEmpty {
        let next = queue.removeFirst()
        if let existing = drawn[next] {
          cache.touch(next)
          resumeWaiters(for: next, with: existing)
          continue
        }
        // A fling or a jump asks for all it passes. What is off screen again is asked for anew when it
        // comes back, and does not hold up what the user sees now.
        guard cache.isActive(next) || waiters[next] != nil else { continue }
        inFlightKey = next
        let outcome = await drawWithRetry(next)
        inFlightKey = nil
        switch outcome {
        case .drawn(let result):
          drawn[next] = result
          let evicted = cache.record(next, bytes: Self.bytes(result))
          for victim in evicted {
            drawn[victim] = nil
          }
          resumeWaiters(for: next, with: result)
        case .unavailable:
          // Do not cache transient environment unavailability as a permanent failure.
          resumeWaiters(for: next, with: nil)
          if cache.isActive(next), !deferred.contains(next) {
            deferred.append(next)
            scheduleDeferredRetry()
          }
        }
      }
      working = false
      shrinkWebViewToDefaultIfNeeded()
    }
  }

  private func resumeWaiters(for key: Key, with result: Drawn?) {
    guard let pending = waiters.removeValue(forKey: key) else { return }
    for continuation in pending {
      continuation.resume(returning: result)
    }
  }

  private func scheduleDeferredRetry() {
    guard retryTask == nil, !deferred.isEmpty else { return }
    retryTask = Task {
      try? await Task.sleep(for: .milliseconds(250))
      retryTask = nil
      guard activeWindow() != nil, UIApplication.shared.applicationState != .background else { return }
      retryDeferred()
    }
  }

  private func retryDeferred() {
    retryTask?.cancel()
    retryTask = nil
    guard !deferred.isEmpty else { return }
    let pending = deferred
    deferred.removeAll()
    for key in pending where drawn[key] == nil && (cache.isActive(key) || waiters[key] != nil) {
      enqueue(key)
    }
  }

  /// Releases older off-screen pictures under memory pressure while keeping on-screen views intact.
  func trimMemory() {
    for victim in cache.trimMemory(keepingRecent: 8) {
      drawn[victim] = nil
    }
    shrinkWebViewToDefaultIfNeeded()
  }

  private static func bytes(_ drawn: Drawn) -> Int {
    guard case .image(let image, _, _, _) = drawn, let picture = image.cgImage else { return 0 }
    return picture.bytesPerRow * picture.height
  }

  private func drawWithRetry(_ key: Key) async -> DrawOutcome {
    for attempt in 0..<2 {
      switch await drawOnce(key, allowViewportFallback: attempt > 0) {
      case .rendered(let result):
        return .drawn(result)
      case .windowUnavailable:
        return .unavailable
      case .webViewFailure:
        resetWebView()
        if attempt == 0 { continue }
        if activeWindow() == nil || UIApplication.shared.applicationState == .background {
          return .unavailable
        }
        return .drawn(.failed(message: "", start: 0))
      }
    }
    return .drawn(.failed(message: "", start: 0))
  }

  private func drawOnce(_ key: Key, allowViewportFallback: Bool) async -> DrawAttempt {
    guard activeWindow() != nil else { return .windowUnavailable }
    guard let webView = await prepared() else {
      return activeWindow() == nil ? .windowUnavailable : .webViewFailure
    }
    resetScrollState(of: webView)
    let script: String
    var arguments: [String: Any] = ["source": key.source]
    switch key.kind {
    case .math(let display):
      script = "return await kettuMath(source, display, color, size)"
      arguments["display"] = display
      arguments["color"] = Self.hex(Palette.ink, dark: key.dark)
      arguments["size"] = Double(key.size)
    case .mermaid:
      script = "return await kettuMermaid(source, variables)"
      arguments["variables"] = Self.diagramColors(dark: key.dark)
    case .svg:
      script = "return await kettuSvg(source)"
    }
    let response: ScriptResponse
    do {
      response = try await withTimeout(Self.scriptTimeout) {
        let answer = try await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
        return Self.parseResponse(answer)
      }
    } catch {
      return .webViewFailure
    }
    guard response.ok, response.width > 0, response.height > 0 else {
      return .rendered(.failed(message: response.message, start: response.start))
    }
    let isMath: Bool = if case .math = key.kind { true } else { false }
    let displayScale = Double(webView.window?.screen.scale ?? 2)
    let plan = BlockSnapshotSizing.plan(
      width: response.width,
      height: response.height,
      displayScale: displayScale,
      isMath: isMath
    )
    let size = CGSize(width: plan.pointWidth, height: plan.pointHeight)
    let viewportMatched: Bool
    do {
      viewportMatched = try await synchronizeViewport(of: webView, for: size)
    } catch {
      return .webViewFailure
    }
    guard webView === self.webView, ready, webView.window != nil else {
      return activeWindow() == nil ? .windowUnavailable : .webViewFailure
    }
    if !viewportMatched && !allowViewportFallback {
      return .webViewFailure
    }
    let configuration = WKSnapshotConfiguration()
    configuration.rect = CGRect(origin: .zero, size: size)
    configuration.snapshotWidth = NSNumber(value: plan.snapshotWidth)
    configuration.afterScreenUpdates = true
    let image: UIImage
    do {
      image = try await withTimeout(Self.snapshotTimeout) {
        try await webView.takeSnapshot(configuration: configuration)
      }
    } catch {
      return .webViewFailure
    }
    let baseline = response.baseline.map { CGFloat($0) } ?? size.height
    return .rendered(.image(image, size: size, baseline: baseline, title: response.title))
  }

  /// Resizes the off-screen WebView without implicit animations, flushes UIKit layout to WebKit,
  /// and waits until WebContent reports the updated viewport bounds and completes paint frames.
  private func synchronizeViewport(of webView: WKWebView, for contentSize: CGSize) async throws -> Bool {
    let viewportPlan = BlockViewportSizing.plan(
      currentWidth: Double(webView.frame.width),
      currentHeight: Double(webView.frame.height),
      contentWidth: Double(contentSize.width),
      contentHeight: Double(contentSize.height)
    )
    let targetFrame = CGRect(
      origin: Self.offscreenOrigin,
      size: CGSize(width: viewportPlan.width, height: viewportPlan.height)
    )
    let originChanged =
      abs(webView.frame.origin.x - targetFrame.origin.x) > 0.5
      || abs(webView.frame.origin.y - targetFrame.origin.y) > 0.5
    if viewportPlan.needsResize || originChanged {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      webView.frame = targetFrame
      resetScrollState(of: webView)
      webView.setNeedsLayout()
      webView.layoutIfNeeded()
      webView.scrollView.setNeedsLayout()
      webView.scrollView.layoutIfNeeded()
      CATransaction.commit()
      CATransaction.flush()
    } else {
      resetScrollState(of: webView)
    }
    let minWidth = Double(ceil(contentSize.width))
    let minHeight = Double(ceil(contentSize.height))
    let matched = try await withTimeout(Self.viewportSyncTimeout) {
      let answer = try await webView.callAsyncJavaScript(
        "return await kettuWaitForPaint(minWidth, minHeight)",
        arguments: ["minWidth": minWidth, "minHeight": minHeight],
        contentWorld: .page
      )
      return (answer as? [String: Any])?["matched"] as? Bool ?? false
    }
    resetScrollState(of: webView)
    return matched
  }

  private func resetScrollState(of webView: WKWebView) {
    if abs(webView.pageZoom - 1) > 0.001 {
      webView.pageZoom = 1
    }
    let scrollView = webView.scrollView
    if scrollView.contentInset != .zero {
      scrollView.contentInset = .zero
    }
    if scrollView.contentOffset != .zero {
      scrollView.contentOffset = .zero
    }
    if scrollView.maximumZoomScale < 1 {
      scrollView.maximumZoomScale = 1
    }
    if scrollView.minimumZoomScale > 1 {
      scrollView.minimumZoomScale = 1
    }
    if abs(scrollView.zoomScale - 1) > 0.001 {
      scrollView.zoomScale = 1
    }
    if abs(scrollView.minimumZoomScale - 1) > 0.001 {
      scrollView.minimumZoomScale = 1
    }
    if abs(scrollView.maximumZoomScale - 1) > 0.001 {
      scrollView.maximumZoomScale = 1
    }
  }

  private func shrinkWebViewToDefaultIfNeeded() {
    guard !working, inFlightKey == nil, let webView, ready else { return }
    guard
      webView.frame.width > Self.defaultViewportSide + 0.5
        || webView.frame.height > Self.defaultViewportSide + 0.5
    else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    webView.frame = CGRect(
      origin: Self.offscreenOrigin,
      size: CGSize(width: Self.defaultViewportSide, height: Self.defaultViewportSide)
    )
    resetScrollState(of: webView)
    webView.setNeedsLayout()
    webView.layoutIfNeeded()
    CATransaction.commit()
  }

  private static func parseResponse(_ answer: Any?) -> ScriptResponse {
    guard let result = answer as? [String: Any] else {
      return ScriptResponse(ok: false, width: 0, height: 0, baseline: nil, title: nil, message: "", start: 0)
    }
    return ScriptResponse(
      ok: result["ok"] as? Bool ?? false,
      width: (result["width"] as? NSNumber)?.doubleValue ?? 0,
      height: (result["height"] as? NSNumber)?.doubleValue ?? 0,
      baseline: (result["baseline"] as? NSNumber)?.doubleValue,
      title: result["title"] as? String,
      message: result["message"] as? String ?? "",
      start: (result["start"] as? NSNumber)?.intValue ?? 0
    )
  }

  /// Races an async MainActor operation against a bounded deadline without blocking on a hung WebKit callback.
  private func withTimeout<T: Sendable>(
    _ duration: Duration,
    operation: @escaping @MainActor () async throws -> T
  ) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      var finished = false
      let finish: @MainActor (Result<T, any Error>) -> Void = { result in
        guard !finished else { return }
        finished = true
        continuation.resume(with: result)
      }
      let timer = Task { @MainActor in
        try? await Task.sleep(for: duration)
        guard !Task.isCancelled else { return }
        finish(.failure(TimeoutError()))
      }
      Task { @MainActor in
        do {
          let value = try await operation()
          timer.cancel()
          finish(.success(value))
        } catch {
          timer.cancel()
          finish(.failure(error))
        }
      }
    }
  }

  /// Finds an attached host window even during transient sheet transitions when `isKeyWindow` may be nil.
  private func activeWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
    if let key = activeScenes.flatMap(\.windows).first(where: \.isKeyWindow) { return key }
    if let key = scenes.flatMap(\.windows).first(where: \.isKeyWindow) { return key }
    if let visible = activeScenes.flatMap(\.windows).first(where: { !$0.isHidden }) { return visible }
    let inactiveScenes = scenes.filter { $0.activationState == .foregroundInactive }
    if let visible = inactiveScenes.flatMap(\.windows).first(where: { !$0.isHidden }) { return visible }
    return scenes.flatMap(\.windows).first
  }

  /// The web view, its page loaded: off screen in the app's window, where WebKit still draws it.
  private func prepared() async -> WKWebView? {
    if let webView, ready, webView.window != nil { return webView }
    if webView != nil {
      resetWebView()
    }
    guard
      let bundle = Bundle.main.url(forResource: "Render", withExtension: "bundle"),
      let window = activeWindow()
    else { return nil }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.suppressesIncrementalRendering = true
    let view = WKWebView(
      frame: CGRect(
        origin: Self.offscreenOrigin,
        size: CGSize(width: Self.defaultViewportSide, height: Self.defaultViewportSide)
      ),
      configuration: configuration
    )
    view.isOpaque = false
    view.backgroundColor = .clear
    view.pageZoom = 1
    view.scrollView.backgroundColor = .clear
    // In the window the page would start under the safe area's inset, out of the snapshot's rect.
    view.scrollView.contentInsetAdjustmentBehavior = .never
    view.scrollView.isScrollEnabled = false
    view.scrollView.bounces = false
    view.scrollView.bouncesZoom = false
    resetScrollState(of: view)
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    view.navigationDelegate = self
    window.insertSubview(view, at: 0)
    webView = view
    let ok = await loadPage(view, in: bundle)
    guard ok, ready, webView === view else {
      if webView === view { resetWebView() }
      return nil
    }
    // Kept off the screen whatever the frame's size.
    view.frame.origin = Self.offscreenOrigin
    resetScrollState(of: view)
    return view
  }

  private func loadPage(_ view: WKWebView, in bundle: URL) async -> Bool {
    await withCheckedContinuation { continuation in
      resumeLoaded(false)
      loaded = continuation
      loadTimeoutTask = Task { @MainActor [weak self, weak view] in
        try? await Task.sleep(for: Self.loadTimeout)
        guard !Task.isCancelled, let self, let view, self.webView === view, !self.ready else { return }
        self.resetWebView()
      }
      view.loadFileURL(bundle.appending(path: "render.html"), allowingReadAccessTo: bundle)
    }
  }

  private func resumeLoaded(_ value: Bool) {
    loadTimeoutTask?.cancel()
    loadTimeoutTask = nil
    guard let pending = loaded else { return }
    loaded = nil
    pending.resume(returning: value)
  }

  private func resetWebView() {
    ready = false
    resumeLoaded(false)
    if let view = webView {
      view.navigationDelegate = nil
      view.stopLoading()
      view.removeFromSuperview()
      webView = nil
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === self.webView else { return }
    ready = true
    resumeLoaded(true)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
    guard webView === self.webView else { return }
    resetWebView()
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
  ) {
    guard webView === self.webView else { return }
    resetWebView()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard webView === self.webView else { return }
    resetWebView()
  }

  /// Only its own page; nothing it draws may navigate.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    webView === self.webView && action.request.url?.isFileURL == true && !ready ? .allow : .cancel
  }

  /// Soft semantic diagram palette aligned with the desktop renderer in light and dark appearance.
  private static func diagramColors(dark: Bool) -> [String: String] {
    let surface = dark ? "#141416" : "#FFFFFF"
    let text = hex(Palette.ink, dark: dark)
    let nodeBg = dark ? "#202026" : "#FFFFFF"
    let nodeBorder = dark ? "#34363F" : "#D5DAE3"
    let primaryBg = dark ? "#1B2538" : "#EEF4FE"
    let primaryBorder = dark ? "#324D78" : "#ADC9F7"
    let primaryInk = dark ? "#9BC0FB" : "#164999"
    let clusterBg = dark ? "#1A1B20" : "#F7F8FA"
    let edge = dark ? "#626977" : "#9CA5B4"
    return [
      "background": surface, "mainBkg": nodeBg, "primaryColor": primaryBg, "secondaryColor": nodeBg,
      "tertiaryColor": clusterBg, "primaryBorderColor": primaryBorder, "secondaryBorderColor": nodeBorder,
      "tertiaryBorderColor": nodeBorder, "nodeBorder": nodeBorder, "clusterBkg": clusterBg,
      "clusterBorder": nodeBorder, "primaryTextColor": primaryInk, "secondaryTextColor": text,
      "tertiaryTextColor": text, "textColor": text, "titleColor": text, "edgeLabelBackground": surface,
      "lineColor": edge, "fontFamily": "-apple-system, system-ui, sans-serif", "fontSize": "13px",
    ]
  }

  /// A color as `#RRGGBB` in light or dark, over the card for a translucent one.
  static func hex(_ color: Color, dark: Bool) -> String {
    let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
    let ground: CGFloat = dark ? 0x21 / 255 : 1
    func channel(_ value: CGFloat) -> Int { Int(((value * a + ground * (1 - a)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", channel(r), channel(g), channel(b))
  }
}
