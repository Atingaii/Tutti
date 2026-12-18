import Foundation
import Observation

/// A session's browser tab reported by a desktop window to the owning agent host so paired
/// devices can list and reference it.
public struct SessionBrowserTab: Codable, Hashable, Sendable, Identifiable {
  /// Who opened the tab: the session's agent or the user.
  public enum Opener: String, Codable, Hashable, Sendable {
    case agent
    case user
    /// A value a newer host may report.
    case other

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .other)
    }
  }

  /// Who controls the browser tab right now: the agent, a step asked of the user, the user who
  /// took over, or idle.
  public enum Control: String, Codable, Hashable, Sendable {
    case idle, agent, asks, you
    case other

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .other)
    }
  }

  /// A step the agent asked the user to complete on this tab (for example signing in).
  public struct AskPrompt: Codable, Hashable, Sendable {
    public var entryId: String?
    public var title: String
    public var reason: String?

    public init(entryId: String? = nil, title: String, reason: String? = nil) {
      self.entryId = entryId
      self.title = title
      self.reason = reason
    }
  }

  /// Logical viewport dimensions reported for a fixed-size browser page.
  public struct Viewport: Codable, Hashable, Sendable {
    public var name: String?
    public var width: Int
    public var height: Int
    public var mobile: Bool?

    public init(name: String? = nil, width: Int, height: Int, mobile: Bool? = nil) {
      self.name = name
      self.width = width
      self.height = height
      self.mobile = mobile
    }
  }

  public var id: String
  public var url: String?
  public var title: String?
  /// Whether this tab is currently selected in the desktop browser pane.
  public var active: Bool
  /// Who opened the tab: the agent or the user.
  public var by: Opener
  /// For a user-opened tab, whether the session's agent is allowed to use it.
  public var allowed: Bool
  /// True when the desktop released the tab's renderer to save memory.
  public var released: Bool
  /// Live surface operator when reported by a newer host.
  public var control: Control?
  /// Active sign-in or user-step prompt on this tab, if any.
  public var asks: AskPrompt?
  /// Viewport size reported for this tab, if fixed.
  public var viewport: Viewport?
  public var canGoBack: Bool?
  public var canGoForward: Bool?
  public var loading: Bool?

  public init(
    id: String,
    url: String? = nil,
    title: String? = nil,
    active: Bool = false,
    by: Opener = .agent,
    allowed: Bool = true,
    released: Bool = false,
    control: Control? = nil,
    asks: AskPrompt? = nil,
    viewport: Viewport? = nil,
    canGoBack: Bool? = nil,
    canGoForward: Bool? = nil,
    loading: Bool? = nil
  ) {
    self.id = id
    self.url = url
    self.title = title
    self.active = active
    self.by = by
    self.allowed = allowed
    self.released = released
    self.control = control
    self.asks = asks
    self.viewport = viewport
    self.canGoBack = canGoBack
    self.canGoForward = canGoForward
    self.loading = loading
  }

  enum CodingKeys: String, CodingKey {
    case id, url, title, active, by, allowed, released, control, asks, viewport, canGoBack, canGoForward, loading
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let id = try container.decode(String.self, forKey: .id)
    guard !id.isEmpty else {
      throw DecodingError.dataCorruptedError(
        forKey: .id, in: container, debugDescription: "Browser tab id must not be empty.")
    }
    let rawUrl = try container.decodeIfPresent(String.self, forKey: .url)
    let rawTitle = try container.decodeIfPresent(String.self, forKey: .title)
    self.id = id
    self.url = rawUrl.flatMap { $0.isEmpty ? nil : $0 }
    self.title = rawTitle.flatMap { $0.isEmpty ? nil : $0 }
    self.active = try container.decode(Bool.self, forKey: .active)
    self.by = try container.decode(Opener.self, forKey: .by)
    self.allowed = try container.decode(Bool.self, forKey: .allowed)
    self.released = try container.decodeIfPresent(Bool.self, forKey: .released) ?? false
    self.control = try container.decodeIfPresent(Control.self, forKey: .control)
    self.asks = try container.decodeIfPresent(AskPrompt.self, forKey: .asks)
    self.viewport = try container.decodeIfPresent(Viewport.self, forKey: .viewport)
    self.canGoBack = try container.decodeIfPresent(Bool.self, forKey: .canGoBack)
    self.canGoForward = try container.decodeIfPresent(Bool.self, forKey: .canGoForward)
    self.loading = try container.decodeIfPresent(Bool.self, forKey: .loading)
  }

  /// Primary label shown for the tab: non-empty title, else URL, else its id.
  public var displayName: String {
    if let title, !title.isEmpty { return title }
    if let url, !url.isEmpty { return url }
    return id
  }

  /// Parsed HTTP/HTTPS URL when `url` is a valid web address.
  public var webURL: URL? {
    guard let url, !url.isEmpty,
      let components = URLComponents(string: url),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = components.percentEncodedHost, !host.isEmpty,
      let parsed = URL(string: url)
    else { return nil }
    return parsed
  }

  /// Compact address without scheme (e.g. "localhost:5173/app").
  public var shortAddress: String? {
    guard let url, !url.isEmpty else { return nil }
    return Self.formatAddress(url)
  }

  /// Secondary line shown beside or under `displayName` when it adds information beyond the title.
  public var subtitle: String? {
    guard let address = shortAddress ?? url, !address.isEmpty, address != displayName else { return nil }
    return address
  }

  /// Short alphanumeric identifier segment used in `@page:<shortId>` tokens.
  public var shortId: String {
    Self.shortId(for: id)
  }

  /// Mention word without its leading `@`, e.g. `page:t1`.
  public var mention: String {
    "page:\(shortId)"
  }

  /// Full mention token inserted into a prompt, e.g. `@page:t1`.
  public var mentionToken: String {
    "@\(mention)"
  }

  /// Prompt reference carried alongside `mentionToken` so the host shares the tab with the agent.
  public var ref: ContentRef {
    .page(tabId: id, name: displayName)
  }

  /// Whether this tab matches a composer `@` mention query by title, URL, mention token, or keywords.
  public func matches(_ query: String) -> Bool {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return true }
    let haystack = "\(displayName)\n\(url ?? "")\n\(mention)\npage browser tab".lowercased()
    return haystack.contains(needle)
  }

  /// Extracts the compact surface token identifier: substring after the last `:`, ASCII
  /// alphanumerics only, up to 8 characters.
  public static func shortId(for id: String) -> String {
    let tail: Substring
    if let colon = id.lastIndex(of: ":") {
      tail = id[id.index(after: colon)...]
    } else {
      tail = id[...]
    }
    return String(tail.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
  }

  /// Formats an HTTP/HTTPS URL without its scheme and without a bare trailing `/`.
  public static func formatAddress(_ raw: String) -> String? {
    guard let components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let rawHost = components.percentEncodedHost, !rawHost.isEmpty
    else { return nil }
    let host = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
    var authority = host
    if let port = components.port {
      let defaultPort = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
      if !defaultPort { authority += ":\(port)" }
    }
    let path = components.percentEncodedPath
    let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
    let fragment = components.percentEncodedFragment.map { "#\($0)" } ?? ""
    let rest = "\(path)\(query)\(fragment)"
    if rest.isEmpty || rest == "/" {
      return authority
    }
    return authority + rest
  }

  /// Decodes a `browser.tabs` watched-session event, or returns nil for any other event.
  public static func event(_ json: JSONValue) -> (sessionId: String, tabs: [SessionBrowserTab])? {
    guard json["type"]?.stringValue == "browser.tabs",
      let sessionId = json["sessionId"]?.stringValue, !sessionId.isEmpty,
      case .array(let list) = json["tabs"]
    else { return nil }
    let tabs = list.compactMap { try? $0.decode(as: SessionBrowserTab.self) }
    return (sessionId, tabs)
  }
}

/// Named page-size presets matching `PAGE_SIZES` in `src/shared/browser.ts`.
public enum BrowserPageSizePreset: String, CaseIterable, Hashable, Sendable, Identifiable {
  case desktop, tablet, phone

  public var id: String { rawValue }

  public var width: Int {
    switch self {
    case .desktop: 1280
    case .tablet: 768
    case .phone: 390
    }
  }

  public var height: Int {
    switch self {
    case .desktop: 800
    case .tablet: 1024
    case .phone: 844
    }
  }

  public var dimensionsText: String { "\(width) \u{00D7} \(height)" }
}

/// Computes uniform down-scaling of a fixed browser viewport inside a stage container.
public struct BrowserViewportFit: Hashable, Sendable {
  public var width: Double
  public var height: Double
  public var scale: Double

  public var percent: Int { max(1, Int((scale * 100).rounded())) }

  public static func fit(
    viewportWidth: Double, viewportHeight: Double, containerWidth: Double, containerHeight: Double
  ) -> BrowserViewportFit {
    guard viewportWidth > 0, viewportHeight > 0, containerWidth > 0, containerHeight > 0 else {
      return BrowserViewportFit(width: max(1, containerWidth), height: max(1, containerHeight), scale: 1)
    }
    let scale = min(1, min(containerWidth / viewportWidth, containerHeight / viewportHeight))
    return BrowserViewportFit(
      width: max(1, (viewportWidth * scale).rounded()),
      height: max(1, (viewportHeight * scale).rounded()),
      scale: scale)
  }
}

extension HostClient {
  /// Lists a session's open browser tabs reported to the host by a desktop window.
  /// Older hosts that do not implement `browser.tabs` throw `HostRequestError` with
  /// `code == "unknown_method"`.
  public func browserTabs(_ sessionId: String) async throws -> [SessionBrowserTab] {
    let result = try await channel.request("browser.tabs", ["sessionId": .string(sessionId)])
    guard case .array(let list) = result["tabs"] else { return [] }
    return list.compactMap { try? $0.decode(as: SessionBrowserTab.self) }
  }

  /// Answers a surface ask-user step (such as signing in to a browser tab): `"done"` or `"skipped"`.
  public func answerControlAsk(sessionId: String, entryId: String, done: Bool) async throws {
    try await send(
      "control.answerAsk",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "outcome": .string(done ? "done" : "skipped")])
  }

  /// Takes over the desktop app the session's agent is using; calls pause until `handBackComputer`.
  public func takeOverComputer(_ sessionId: String) async throws {
    try await send("computer.takeOver", ["sessionId": .string(sessionId)])
  }

  /// Updates the host's Computer use switch when the host permits remote owner edits (D2).
  public func setComputerUseEnabled(_ enabled: Bool) async throws -> HostSettings {
    try await call("settings.update", ["patch": ["computerUse": ["enabled": .bool(enabled)]]])
  }

  /// Optional live browser control RPCs forwarded when supported by a newer host; throws
  /// `unknown_method` on older hosts so the UI can fall back gracefully.
  public func browserTakeOver(_ sessionId: String, tabId: String) async throws {
    try await send("browser.takeOver", ["sessionId": .string(sessionId), "tabId": .string(tabId)])
  }

  public func browserHandBack(_ sessionId: String, durationMs: Int = 0) async throws {
    try await send("browser.handedBack", ["sessionId": .string(sessionId), "durationMs": .int(max(0, durationMs))])
  }

  public func browserSelectTab(_ sessionId: String, tabId: String) async throws {
    try await send("browser.selectTab", ["sessionId": .string(sessionId), "tabId": .string(tabId)])
  }

  public func browserNewTab(_ sessionId: String, url: String? = nil) async throws {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if let url, !url.isEmpty { params["url"] = .string(url) }
    try await send("browser.newTab", .object(params))
  }

  public func browserCloseTab(_ sessionId: String, tabId: String) async throws {
    try await send("browser.closeTab", ["sessionId": .string(sessionId), "tabId": .string(tabId)])
  }

  public func browserNavigate(_ sessionId: String, tabId: String, url: String) async throws {
    try await send(
      "browser.navigate", ["sessionId": .string(sessionId), "tabId": .string(tabId), "url": .string(url)])
  }

  public func browserReload(_ sessionId: String, tabId: String) async throws {
    try await send("browser.reload", ["sessionId": .string(sessionId), "tabId": .string(tabId)])
  }

  public func browserSetPageSize(_ sessionId: String, tabId: String, preset: BrowserPageSizePreset) async throws {
    try await send(
      "browser.resize",
      [
        "sessionId": .string(sessionId),
        "tabId": .string(tabId),
        "size": .string(preset.rawValue),
      ])
  }

  public func browserRevokeAccess(_ sessionId: String, tabId: String) async throws {
    try await send("browser.revokeAccess", ["sessionId": .string(sessionId), "tabId": .string(tabId)])
  }
}

/// Tracks reported desktop browser tabs per session for one host connection:
/// applies live `browser.tabs` watched-session events, coalesces on-demand `browser.tabs` RPC
/// reads, gracefully falls back to an empty list on older hosts (`unknown_method`), and clears
/// state on disconnect, reconnect, or session removal.
@Observable
@MainActor
public final class SessionBrowserTabs {
  private struct InFlightLoad {
    let token: UInt64
    let task: Task<[SessionBrowserTab], Never>
  }

  /// Reported browser tabs keyed by session id; empty sessions are omitted.
  public private(set) var bySession: [String: [SessionBrowserTab]] = [:]

  /// Sessions that have already been synced from the host during the current connection.
  @ObservationIgnored private var synced: Set<String> = []
  /// Whether the host answered `browser.tabs` with `unknown_method` on the current connection.
  @ObservationIgnored private var unsupported = false
  /// Monotonic connection generation invalidating responses from a prior connection.
  @ObservationIgnored private var connectionGeneration: UInt64 = 0
  /// Monotonic request identifier for cleaning up `inFlight` entries safely.
  @ObservationIgnored private var nextRequestToken: UInt64 = 0
  /// Concurrent `browser.tabs` reads per session, deduplicated.
  @ObservationIgnored private var inFlight: [String: InFlightLoad] = [:]
  /// Per-session revision bumped on live events or `forget` so stale RPC answers never overwrite
  /// newer live `browser.tabs` events that arrived while the RPC was in flight.
  @ObservationIgnored private var sessionRevision: [String: UInt64] = [:]

  public init() {}

  /// Current reported browser tabs for `sessionId`.
  public func tabs(for sessionId: String) -> [SessionBrowserTab] {
    bySession[sessionId] ?? []
  }

  /// Matching tabs for a composer `@` mention query.
  public func matching(_ query: String, for sessionId: String) -> [SessionBrowserTab] {
    tabs(for: sessionId).filter { $0.matches(query) }
  }

  /// Applies a session's reported tabs from a live `browser.tabs` event.
  public func receive(_ tabs: [SessionBrowserTab], for sessionId: String) {
    sessionRevision[sessionId, default: 0] &+= 1
    apply(tabs, for: sessionId)
  }

  /// Applies a raw host event JSON when it is `browser.tabs`; returns true if handled.
  @discardableResult
  public func handleEvent(_ json: JSONValue) -> Bool {
    guard let (sessionId, tabs) = SessionBrowserTab.event(json) else { return false }
    receive(tabs, for: sessionId)
    return true
  }

  /// Drops cached tabs for a removed session.
  public func forget(_ sessionId: String) {
    sessionRevision[sessionId, default: 0] &+= 1
    synced.remove(sessionId)
    inFlight.removeValue(forKey: sessionId)?.task.cancel()
    if bySession[sessionId] != nil {
      bySession.removeValue(forKey: sessionId)
    }
  }

  /// Clears cached tabs and connection-scoped sync/unsupported markers after a disconnect or reconnect.
  public func clear() {
    connectionGeneration &+= 1
    unsupported = false
    synced.removeAll()
    sessionRevision.removeAll()
    let pending = inFlight.values
    inFlight.removeAll()
    for entry in pending { entry.task.cancel() }
    if !bySession.isEmpty {
      bySession = [:]
    }
  }

  /// Loads `sessionId`'s reported tabs once per connection when not yet synced.
  public func ensureLoaded(_ sessionId: String, using client: HostClient) async {
    guard !unsupported, !synced.contains(sessionId) else { return }
    _ = await load(sessionId, using: client)
  }

  /// Fetches `sessionId`'s current reported tabs from the host, coalescing concurrent reads.
  /// Gracefully returns an empty list when talking to an older host without `browser.tabs`.
  @discardableResult
  public func load(_ sessionId: String, using client: HostClient) async -> [SessionBrowserTab] {
    guard !unsupported else { return [] }
    if let existing = inFlight[sessionId] {
      return await existing.task.value
    }
    let generation = connectionGeneration
    let revisionAtStart = sessionRevision[sessionId, default: 0]
    nextRequestToken &+= 1
    let token = nextRequestToken
    let task = Task { @MainActor [weak self] () -> [SessionBrowserTab] in
      guard let self else { return [] }
      do {
        let fetched = try await client.browserTabs(sessionId)
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        if self.sessionRevision[sessionId, default: 0] == revisionAtStart {
          self.apply(fetched, for: sessionId)
          return fetched
        }
        return self.tabs(for: sessionId)
      } catch let error as HostRequestError where error.unknownMethod {
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        self.unsupported = true
        self.apply([], for: sessionId)
        return []
      } catch {
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        return self.tabs(for: sessionId)
      }
    }
    inFlight[sessionId] = InFlightLoad(token: token, task: task)
    let result = await task.value
    if connectionGeneration == generation, inFlight[sessionId]?.token == token {
      inFlight.removeValue(forKey: sessionId)
    }
    return result
  }

  private func apply(_ tabs: [SessionBrowserTab], for sessionId: String) {
    synced.insert(sessionId)
    if tabs.isEmpty {
      if bySession[sessionId] != nil {
        bySession.removeValue(forKey: sessionId)
      }
      return
    }
    if bySession[sessionId] != tabs {
      bySession[sessionId] = tabs
    }
  }
}
