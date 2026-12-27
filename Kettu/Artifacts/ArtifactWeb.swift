import KettuKit
import UIKit
import WebKit

/// How an artifact's page runs: each artifact on an origin of its own under the app's scheme, in a
/// web view that keeps no data, has no channel to the app, loads only from the CDN list and cannot
/// navigate away.
enum ArtifactWeb {
  static let scheme = "kettu-artifact"
  /// The width Desktop view lays a page out at: wide enough for desktop breakpoints up to 1024,
  /// narrow enough that its text stays readable once fitted to a phone.
  static let desktopWidth = 1024

  /// The rule list that blocks every load but the page's own origin and the CDNs, compiled once.
  private static var rules: Task<WKContentRuleList?, Never>?

  static func ruleList() async -> WKContentRuleList? {
    if let rules { return await rules.value }
    let task = Task { () -> WKContentRuleList? in
      let escaped = Artifacts.cdns.map { "^" + NSRegularExpression.escapedPattern(for: $0 + "/") }
      let allowed = ["^\(scheme):", "^data:", "^blob:", "^about:"] + escaped
      let list: [[String: Any]] =
        [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        + allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
      guard let data = try? JSONSerialization.data(withJSONObject: list), let json = String(data: data, encoding: .utf8)
      else { return nil }
      return try? await WKContentRuleListStore.default()?.compileContentRuleList(
        forIdentifier: "artifact-cdns", encodedContentRuleList: json)
    }
    rules = task
    return await task.value
  }

  /// The rule list for an artifact whose page read the project's files or asked an agent: only
  /// its own origin loads from then on, so what it read cannot leave through a CDN's address.
  private static var ownRules: Task<WKContentRuleList?, Never>?

  static func ownRuleList() async -> WKContentRuleList? {
    if let ownRules { return await ownRules.value }
    let task = Task { () -> WKContentRuleList? in
      let allowed = ["^\(scheme):", "^data:", "^blob:", "^about:"]
      let list: [[String: Any]] =
        [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        + allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
      guard let data = try? JSONSerialization.data(withJSONObject: list), let json = String(data: data, encoding: .utf8)
      else { return nil }
      return try? await WKContentRuleListStore.default()?.compileContentRuleList(
        forIdentifier: "artifact-own", encodedContentRuleList: json)
    }
    ownRules = task
    return await task.value
  }

  /// The hosts' page runtime, which gives a page `kettu.use`; bundled with the app.
  static let runtimeScript: String? = Bundle.main.url(forResource: "page-runtime", withExtension: "js")
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

  /// The page with the runtime first, after any doctype, so it runs before the page's own scripts
  /// and any policy the page sets, posting to its own origin; the script removes itself once run.
  static func withRuntime(_ html: String, path: String, mark: String) -> String {
    guard let runtimeScript else { return html }
    let config: JSONValue = [
      "v": .int(ArtifactRuntime.version), "transport": "fetch", "path": .string(path), "mark": .string(mark),
    ]
    let json =
      (try? String(decoding: JSONEncoder().encode(config), as: UTF8.self))?
      .replacingOccurrences(of: "<", with: "\\u003c") ?? "{}"
    let script =
      "<script>(()=>{\(runtimeScript);__kettuRuntime.start(\(json));document.currentScript?.remove()})()</script>"
    let at = SafeTextParsers.htmlDoctypeEndIndex(in: html)
    return String(html[..<at]) + script + String(html[at...])
  }

  /// The world the viewer's comment pins are drawn from, apart from the page's own scripts.
  static let pinsWorld = WKContentWorld.world(name: "kettu-pins")

  /// Draws the open comments' pins over a page, as the desktop's page runtime does, in a closed
  /// shadow root that takes no touches: each on its element's upper right, found by its source
  /// mark, else on the page's upper left, following the page as it scrolls.
  static let pinsScript = """
    (() => {
      let host = null, root = null, pins = [], mark = '', frame = 0
      function layer() {
        if (host && host.isConnected) return
        if (!host) {
          host = document.createElement('kettu-pins')
          root = host.attachShadow({ mode: 'closed' })
          const style = document.createElement('style')
          style.textContent = ':host{all:initial!important;position:fixed!important;inset:0!important;' +
            'pointer-events:none!important;z-index:2147483647!important;display:block!important}' +
            '.pin{position:fixed;box-sizing:border-box;width:22px;height:22px;border-radius:11px 11px 11px 3px;' +
            'background:var(--accent);color:#fff;font:600 12px/22px -apple-system,system-ui,sans-serif;' +
            'text-align:center;font-variant-numeric:tabular-nums;' +
            'box-shadow:0 0 0 2px var(--ring),0 2px 6px rgb(0 0 0 / 22%)}'
          root.append(style)
        }
        document.documentElement.append(host)
      }
      function element(src) {
        return src === null ? null : document.querySelector('[data-kettu-src="' + mark + ':' + src + '"]')
      }
      function draw() {
        frame = 0
        if (!pins.length) { if (host) host.remove(); return }
        layer()
        const at = new Map()
        while (root.children.length - 1 > pins.length) root.lastChild.remove()
        pins.forEach((pin, i) => {
          const rect = element(pin.src)?.getBoundingClientRect()
          const x = rect ? Math.min(innerWidth - 24, Math.max(2, rect.right - 11)) : 8
          const y = rect ? Math.min(innerHeight - 24, Math.max(2, rect.top - 11)) : 8
          const key = Math.round(x) + ',' + Math.round(y)
          const stacked = at.get(key) || 0
          at.set(key, stacked + 1)
          let node = root.children[i + 1]
          if (!node) { node = document.createElement('div'); node.className = 'pin'; root.append(node) }
          const label = String(pin.n)
          if (node.textContent !== label) node.textContent = label
          const left = (x - stacked * 24) + 'px'
          const top = y + 'px'
          if (node.style.left !== left) node.style.left = left
          if (node.style.top !== top) node.style.top = top
        })
      }
      function schedule() {
        if (!frame && pins.length) frame = requestAnimationFrame(draw)
      }
      let observing = false
      function watch() {
        if (observing) return
        observing = true
        addEventListener('scroll', schedule, { capture: true, passive: true })
        addEventListener('resize', schedule, { passive: true })
        if (typeof ResizeObserver !== 'undefined') {
          new ResizeObserver(schedule).observe(document.documentElement)
        }
        if (typeof MutationObserver !== 'undefined') {
          new MutationObserver(schedule).observe(document.body || document.documentElement, {
            childList: true, subtree: true, attributes: true, attributeFilter: ['style', 'class']
          })
        }
      }
      window.__kettuPins = (next, nextMark, accent, ring) => {
        pins = next
        mark = nextMark
        layer()
        host.style.setProperty('--accent', accent)
        host.style.setProperty('--ring', ring)
        watch()
        schedule()
      }
    })()
    """

  /// The viewer's configuration: the shared one with the pins script in its own world.
  static func viewerConfiguration(_ handler: ArtifactSchemeHandler) async -> WKWebViewConfiguration? {
    guard let configuration = await configuration(handler) else { return nil }
    configuration.userContentController.addUserScript(
      WKUserScript(source: pinsScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: pinsWorld))
    return configuration
  }

  /// WebRTC's connections pass no content rule or policy, so a page loses it before it runs.
  private static let noPeerConnections = """
    ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'RTCIceCandidate',
     'RTCSessionDescription', 'RTCRtpSender', 'RTCRtpReceiver', 'RTCRtpTransceiver'].forEach(function (name) {
      try { Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false }) } catch (e) {}
    })
    """

  /// A configuration for one artifact's web views; nil when the rule list cannot compile, since
  /// a page must never show without it.
  static func configuration(_ handler: ArtifactSchemeHandler) async -> WKWebViewConfiguration? {
    guard let configuration = await walledConfiguration() else { return nil }
    configuration.setURLSchemeHandler(handler, forURLScheme: scheme)
    return configuration
  }

  /// What any page that is not the app's own runs in, an artifact's or a delivered file's; nil
  /// when the rule list cannot compile.
  static func walledConfiguration() async -> WKWebViewConfiguration? {
    guard let rules = await ruleList() else { return nil }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.add(rules)
    configuration.userContentController.addUserScript(
      WKUserScript(source: noPeerConnections, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.preferences.isElementFullscreenEnabled = false
    configuration.preferences.isFraudulentWebsiteWarningEnabled = false
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.allowsInlineMediaPlayback = true
    configuration.allowsAirPlayForMediaPlayback = false
    configuration.allowsPictureInPictureMediaPlayback = false
    configuration.dataDetectorTypes = []
    configuration.upgradeKnownHostsToHTTPS = true
    return configuration
  }

  static func webView(_ configuration: WKWebViewConfiguration, guard: ArtifactWebGuard) -> WKWebView {
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.navigationDelegate = `guard`
    view.uiDelegate = `guard`
    view.allowsLinkPreview = false
    view.allowsBackForwardNavigationGestures = false
    view.isInspectable = false
    view.isFindInteractionEnabled = false
    return view
  }
}

/// Serves one artifact on its own origin, `kettu-artifact://<random>/`, as the desktop serves it:
/// each version's files under `/_kettu/v/<n>/`, so a page loads the styles, scripts and pictures
/// beside it by relative paths, its HTML with the policy at its head; an older canvas's page alone
/// with `?page=<group>.<index>` on its entry; and the document a canvas's thumbnail lays its pages
/// out in. Versions never change, so each file is read from the host once.
final class ArtifactSchemeHandler: NSObject, WKURLSchemeHandler {
  let origin = UUID().uuidString.lowercased()
  private let client: HostClient
  let artifactId: String
  private var running: Set<ObjectIdentifier> = []
  private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
  /// Lays its pages out this wide instead of at the screen's width, for Desktop view.
  var desktopWidth: Int?
  /// The mark each HTML file was last served with, which its elements carry with their offsets.
  private(set) var marks: [String: String] = [:]
  /// Answers a page's `kettu.use` through the computer that keeps the artifact; off for thumbnails
  /// and exports, where no capability is there.
  var runtime = false
  /// Whether the computer can be asked now.
  var reachable: () -> Bool = { false }
  /// A page asked while the computer was out of reach.
  var onUnreachable: (() -> Void)?
  /// The frame the computer's remote side opened for this artifact, which a page's messages name.
  private var frame: Task<String, any Error>?
  /// The streams the pages hold open, by the name the computer's events give them.
  private var streams: [String: (task: any WKURLSchemeTask, message: JSONValue)] = [:]
  private var streamNames: [ObjectIdentifier: String] = [:]
  /// Whether a page read beyond the artifact, after which only its own origin loads.
  private var reading = false

  private static let thumbnailPath = "/\(ArtifactPaths.reserved)/thumbnail"

  /// Unique scope identifying this host cache and artifact, used to isolate decoded image caches.
  var cacheScope: String { "\(ObjectIdentifier(client.artifactCache))/\(artifactId)" }

  init(client: HostClient, artifactId: String) {
    self.client = client
    self.artifactId = artifactId
  }

  /// A version's entry page, or one page of a canvas: an older one's by its place on the entry,
  /// a canvas document's by its own file.
  func url(version: Int, page: CanvasPage? = nil) -> URL {
    var components = URLComponents()
    components.scheme = ArtifactWeb.scheme
    components.host = origin
    components.percentEncodedPath = ArtifactPaths.urlPath(version: version, path: page?.file ?? ArtifactPaths.entry)
    if let page, page.file == nil {
      components.queryItems = [URLQueryItem(name: "page", value: "\(page.group).\(page.index)")]
    }
    return components.url!
  }

  func thumbnailURL(version: Int) -> URL {
    URL(string: "\(ArtifactWeb.scheme)://\(origin)\(Self.thumbnailPath)?v=\(version)")!
  }

  func remember(_ content: ArtifactContent) {
    client.artifactCache.remember(content, for: artifactId)
  }

  /// A version as the host lists it, served from the shared per-host cache when available.
  func content(_ version: Int) async throws -> ArtifactContent {
    try await client.readArtifact(artifactId, version: version)
  }

  /// A file of a version, served from the shared per-host memory/disk cache with in-flight
  /// coalescing across thumbnails, viewers, and frames.
  func file(_ version: Int, path: String) async throws -> Data {
    try await client.artifactFile(artifactId, version: version, path: path)
  }

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    let key = ObjectIdentifier(task)
    guard let url = task.request.url, url.scheme == ArtifactWeb.scheme, url.host == origin,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return respond(task, .missing) }
    running.insert(key)
    if components.percentEncodedPath == ArtifactRuntime.path {
      guard task.request.httpMethod == "POST" else {
        running.remove(key)
        return respond(task, .missing)
      }
      return runtimeMessage(task, in: webView)
    }
    tasks[key] = Task {
      defer { tasks.removeValue(forKey: key) }
      let answer: Answer
      do {
        answer = try await self.answer(components)
      } catch {
        answer = .missing
      }
      guard running.remove(key) != nil else { return }
      respond(task, answer)
    }
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
    let key = ObjectIdentifier(task)
    running.remove(key)
    tasks.removeValue(forKey: key)?.cancel()
    // A page that stops reading a stream ends it on the computer too.
    if let name = streamNames.removeValue(forKey: key), let open = streams.removeValue(forKey: name) {
      let (v, id) = ArtifactRuntime.header(open.message)
      let cancel: JSONValue = ["v": .int(v), "id": .string(id), "kind": "cancel"]
      Task { [weak self] in _ = try? await self?.send(cancel, stream: name) }
    }
  }

  // MARK: Page runtime

  /// The computer's `artifacts.runtime` event: one answer of a stream a page holds open.
  func receive(_ json: JSONValue) {
    guard json["type"]?.stringValue == "artifacts.runtime", let name = json["stream"]?.stringValue,
      let answer = json["answer"]
    else { return }
    write(answer, to: name, last: ArtifactRuntime.isLast(answer))
  }

  /// The frame is gone with the connection that opened it; the next message opens another.
  func connectionChanged() {
    frame = nil
  }

  /// Closes the frame on the computer once the viewer leaves.
  func closeFrame() {
    guard let frame else { return }
    self.frame = nil
    let client = client
    Task { if let path = try? await frame.value { try? await client.closeFrame(path) } }
  }

  private func framePath() async throws -> String {
    if let frame { return try await frame.value }
    let opening = Task { [client, artifactId] in try await client.openFrame(artifactId) }
    frame = opening
    do {
      return try await opening.value
    } catch {
      frame = nil
      throw error
    }
  }

  /// A message to the computer for the frame, once more with a new frame when the computer no
  /// longer knows the one it had.
  private func send(_ message: JSONValue, stream: String? = nil) async throws -> JSONValue {
    let path = try await framePath()
    do {
      return try await client.frameRuntime(path: path, message: message, stream: stream)
    } catch let error as HostRequestError where error.code == "not_found" {
      frame = nil
      return try await client.frameRuntime(path: try await framePath(), message: message, stream: stream)
    }
  }

  private func runtimeMessage(_ task: any WKURLSchemeTask, in webView: WKWebView) {
    let key = ObjectIdentifier(task)
    guard let body = Self.body(task.request) else {
      return answer(task, ArtifactRuntime.error(.null, code: "too_large", "The message is too large."), status: 413)
    }
    guard let message = try? JSONDecoder().decode(JSONValue.self, from: body) else {
      return answer(task, ArtifactRuntime.error(.null, code: "invalid", "The message is not JSON."), status: 400)
    }
    let kind = message["kind"]?.stringValue ?? ""
    guard ["use", "call", "stream", "cancel"].contains(kind) else {
      return answer(task, ArtifactRuntime.error(message, code: "invalid", "Unknown kind."), status: 400)
    }
    // Closing a stream's request is its cancel; a cancel message has nothing left to end here.
    if kind == "cancel" { return answer(task, ArtifactRuntime.unavailable(message)) }
    guard runtime else {
      return answer(
        task,
        kind == "use"
          ? ArtifactRuntime.unavailable(message)
          : ArtifactRuntime.error(message, code: "unsupported", "Nothing is offered here."))
    }
    guard reachable() else {
      onUnreachable?()
      return answer(
        task,
        kind == "use"
          ? ArtifactRuntime.unavailable(message)
          : ArtifactRuntime.error(message, code: "failed", "The computer is offline."))
    }
    Task {
      let cap = message["cap"]?.stringValue
      if cap == "files" || cap == "sample" { await readBeyond(webView) }
      guard running.contains(key) else { return }
      if kind == "stream" { return await streamed(task, message) }
      let result: JSONValue
      do {
        result =
          try await withThrowingTaskGroup(of: JSONValue?.self) { group in
            group.addTask { try await self.send(message) }
            // A question to the user waits under this; a stream has none.
            group.addTask {
              try await Task.sleep(for: .seconds(60))
              return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
          } ?? ArtifactRuntime.error(message, code: "failed", "Tutti took too long to answer.")
      } catch {
        result = ArtifactRuntime.error(message, code: "failed", "The host did not answer.")
      }
      answer(task, ArtifactRuntime.stamped(result, for: message))
    }
  }

  /// A stream's answers, one JSON line each, until its last.
  private func streamed(_ task: any WKURLSchemeTask, _ message: JSONValue) async {
    let name = "\(origin.prefix(8)):\(ArtifactRuntime.header(message).id)"
    guard let url = task.request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: "HTTP/1.1",
        headerFields: Self.headers.merging(["Content-Type": "application/x-ndjson; charset=utf-8"]) { $1 })
    else { return }
    task.didReceive(response)
    streams[name] = (task, message)
    streamNames[ObjectIdentifier(task)] = name
    let last: JSONValue
    do {
      last = try await send(message, stream: name)
    } catch {
      last = ArtifactRuntime.error(message, code: "failed", "The host did not answer.")
    }
    write(last, to: name, last: true)
  }

  private func write(_ answer: JSONValue, to name: String, last: Bool) {
    guard let open = streams[name] else { return }
    let key = ObjectIdentifier(open.task)
    if last {
      streams[name] = nil
      streamNames[key] = nil
    }
    guard running.contains(key),
      let data = try? JSONEncoder().encode(ArtifactRuntime.stamped(answer, for: open.message))
    else { return }
    open.task.didReceive(data + Data("\n".utf8))
    if last {
      running.remove(key)
      open.task.didFinish()
    }
  }

  /// From the first read beyond the artifact, its pages load only from their own origin.
  private func readBeyond(_ webView: WKWebView) async {
    guard !reading, let rules = await ArtifactWeb.ownRuleList() else { return }
    reading = true
    let controller = webView.configuration.userContentController
    controller.removeAllContentRuleLists()
    controller.add(rules)
  }

  private func answer(_ task: any WKURLSchemeTask, _ value: JSONValue, status: Int = 200) {
    guard running.remove(ObjectIdentifier(task)) != nil, let url = task.request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1",
        headerFields: Self.headers.merging(["Content-Type": "application/json; charset=utf-8"]) { $1 })
    else { return }
    task.didReceive(response)
    task.didReceive((try? JSONEncoder().encode(value)) ?? Data())
    task.didFinish()
  }

  /// The posted message, at most the largest a page may send.
  private static func body(_ request: URLRequest) -> Data? {
    if let data = request.httpBody { return data.count <= ArtifactRuntime.messageBytes ? data : nil }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count < 0 { return nil }
      if count == 0 { break }
      data.append(buffer, count: count)
      if data.count > ArtifactRuntime.messageBytes { return nil }
    }
    return data
  }

  private enum Answer {
    case html(String)
    case file(Data, type: String)
    case missing
  }

  private func answer(_ components: URLComponents) async throws -> Answer {
    let query = components.queryItems ?? []
    if components.percentEncodedPath == Self.thumbnailPath {
      guard let raw = query.first(where: { $0.name == "v" })?.value, let version = Int(raw), version > 0 else {
        return .missing
      }
      return try await thumbnail(version)
    }
    guard let served = ArtifactPaths.served(percentEncodedPath: components.percentEncodedPath, query: query) else {
      return .missing
    }
    let content = try await content(served.version)
    // A typed version's page is its viewer, which this app draws itself.
    guard content.type == nil, content.has(served.path) else { return .missing }
    guard ArtifactPaths.isHTML(served.path) else {
      return .file(try await file(served.version, path: served.path), type: ArtifactPaths.contentType(served.path))
    }
    let text =
      served.path == ArtifactPaths.entry && (content.files.isEmpty || !content.html.isEmpty)
      ? content.html : String(decoding: try await file(served.version, path: served.path), as: UTF8.self)
    // Each start tag is marked with its offset, as every client serves a page, before anything is added.
    let mark = ArtifactSource.newMark()
    marks[served.path] = mark
    var page = ArtifactWeb.withRuntime(
      Artifacts.withHeadStart(ArtifactSource.markSources(text, mark: mark), Self.headStart), path: served.path,
      mark: mark)
    if let desktopWidth, served.page == nil {
      // The last viewport a page declares wins, so this one after its own decides the width.
      page = Artifacts.withHeadEnd(page, "<meta name=\"viewport\" content=\"width=\(desktopWidth)\">")
    }
    return .html(
      served.page.map { Artifacts.withStyle(page, css: Artifacts.pageStyle(group: $0.group, index: $0.index)) } ?? page)
  }

  /// The document a canvas's thumbnail is taken from: an older canvas's pages as its entry marks
  /// them, a canvas document's first canvas.
  private func thumbnail(_ version: Int) async throws -> Answer {
    let content = try await content(version)
    let pages: [PlacedPage]
    if content.isCanvasDocument {
      let doc = try CanvasDocument.parse(try await file(version, path: ArtifactPaths.canvas))
      pages = doc.thumbnailPages(has: content.has) ?? []
    } else {
      pages = Canvas.layout(Canvas.rows(html: content.html)).pages
    }
    return .html(Self.thumbnailDocument(pages: pages, url: { self.url(version: version, page: $0) }))
  }

  private func respond(_ task: any WKURLSchemeTask, _ answer: Answer) {
    let (status, body, type): (Int, Data, String) =
      switch answer {
      case .html(let text): (200, Data(text.utf8), "text/html; charset=utf-8")
      case .file(let data, let type): (200, data, type)
      case .missing: (404, Data(), "text/plain; charset=utf-8")
      }
    var headers = Self.headers
    headers["Content-Type"] = type
    guard let url = task.request.url,
      let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
    else { return }
    task.didReceive(response)
    task.didReceive(body)
    task.didFinish()
  }

  private static let headers = [
    "Content-Security-Policy": Artifacts.contentSecurityPolicy, "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Cross-Origin-Resource-Policy": "same-origin",
  ]

  /// The policy again in the page itself, and no DNS prefetching to carry data out in names. A
  /// delivered file's page, which has no response headers, takes its policy from this alone.
  static var headStart: String {
    "<meta http-equiv=\"Content-Security-Policy\" content=\"\(Artifacts.contentSecurityPolicy)\">"
      + "<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"
  }

  /// Each page of a canvas in a frame at its own size, scaled to fit the thumbnail, on a clear
  /// ground; every value in it is a number or the origin's own address. A blank page has no file
  /// to load, so it is left out.
  private static func thumbnailDocument(pages: [PlacedPage], url: (CanvasPage) -> URL) -> String {
    let fit = Canvas.thumbnailFit(pages)
    let frames = pages.prefix(Artifacts.thumbnailPages).filter { !$0.page.blank }.map { placed in
      let left = fit.x + placed.x * fit.scale
      let top = fit.y + placed.y * fit.scale
      return "<iframe src=\"\(url(placed.page).absoluteString)\" sandbox=\"allow-scripts allow-same-origin\" "
        + "referrerpolicy=\"no-referrer\" style=\"left:\(left)px;top:\(top)px;width:\(placed.page.width)px;"
        + "height:\(placed.page.height)px;transform:scale(\(fit.scale))\"></iframe>"
    }.joined()
    return "<!doctype html><html><head><meta charset=\"utf-8\">"
      + "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; frame-src 'self'\">"
      + "<meta name=\"viewport\" content=\"width=\(Int(Artifacts.thumbnailWidth))\">"
      + "<style>html,body{margin:0;overflow:hidden;background:transparent}"
      + "iframe{position:absolute;left:0;top:0;border:0;background:white;transform-origin:0 0}</style>"
      + "</head><body>\(frames)</body></html>"
  }
}

/// Keeps a page in its artifact: it opens no window, moves to no address off the artifact's own
/// origin, plays nothing it was not asked to, and gets no permission. A page that tries to open a
/// website says which.
final class ArtifactWebGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
  private let origin: String
  /// The address the view was told to load.
  var home: URL?
  var onBlocked: ((URL) -> Void)?
  var onLoaded: (() -> Void)?
  var onStopped: (() -> Void)?
  /// The page itself could not be loaded: its file did not come, or the load was cut off.
  var onFailed: (() -> Void)?
  /// The comment pins the viewer's page shows, and the mark its elements were served with.
  var pins: [CommentPinPlace] = []
  var pinMark: () -> String? = { nil }
  /// The appearance the pins are colored for, since the page's colors are set once per call.
  var pinStyle = UIUserInterfaceStyle.unspecified
  /// The viewer's page reports how far it scrolled, so the share capsule can step aside.
  var onScroll: ((CGFloat) -> Void)?
  var scrolling: NSKeyValueObservation?
  /// The viewer's page reports its own color, for the title over it.
  var onColor: ((UIColor) -> Void)?
  var coloring: NSKeyValueObservation?

  init(origin: String) {
    self.origin = origin
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = action.request.url else { return decisionHandler(.cancel) }
    let allowed: Bool
    if let frame = action.targetFrame, frame.isMainFrame {
      // Another file of the artifact, as a link between its pages opens, stays on its origin.
      allowed = url.scheme == ArtifactWeb.scheme && url.host == origin
    } else if action.targetFrame != nil {
      allowed =
        ["about", "data", "blob"].contains(url.scheme ?? "") || (url.scheme == ArtifactWeb.scheme && url.host == origin)
    } else {
      allowed = false
    }
    if !allowed, url.scheme == "https" || url.scheme == "http" { onBlocked?(url) }
    decisionHandler(allowed ? .allow : .cancel)
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
  ) {
    // Nothing downloads to the device.
    decisionHandler(response.canShowMIMEType ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoaded?() }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onStopped?() }

  /// Draws `pins` on the page, in the pins script's own world.
  func showPins(_ view: WKWebView) {
    let list = pins.map { "{n:\($0.number),src:\($0.source.map(String.init) ?? "null")}" }.joined(separator: ",")
    let mark = (pinMark() ?? "").filter { $0.isLetter || $0.isNumber }
    let traits = pinStyle == .unspecified ? view.traitCollection : UITraitCollection(userInterfaceStyle: pinStyle)
    let accent = Self.css(UIColor(Palette.control).resolvedColor(with: traits))
    let ring = Self.css(UIColor(Palette.paper).resolvedColor(with: traits))
    view.evaluateJavaScript(
      "window.__kettuPins && window.__kettuPins([\(list)], '\(mark)', '\(accent)', '\(ring)')", in: nil,
      in: ArtifactWeb.pinsWorld, completionHandler: nil)
  }

  private static func css(_ color: UIColor) -> String {
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    return "rgb(\(Int(r * 255)) \(Int(g * 255)) \(Int(b * 255)))"
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onFailed?() }
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
  ) { onFailed?() }

  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let url = action.request.url, url.scheme == "https" || url.scheme == "http" { onBlocked?(url) }
    return nil
  }

  func webView(
    _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    decisionHandler(.deny)
  }

  func webView(
    _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    decisionHandler(.deny)
  }
}
