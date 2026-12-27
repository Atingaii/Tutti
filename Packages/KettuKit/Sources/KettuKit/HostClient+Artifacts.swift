import Foundation

extension HostClient {
  /// Every artifact, newest first, or those in Recently deleted, the latest deletion first. An
  /// entry this version cannot read is left out rather than failing the list.
  ///
  /// Concurrent calls coalesce onto one RPC and recent results are reused until invalidated by
  /// `artifacts.changed`, a reconnect, a local mutation, or the cache freshness window.
  public func artifacts(deleted: Bool = false, forceRefresh: Bool = false) async throws -> [ArtifactSummary] {
    try await artifactCache.list(deleted: deleted, forceRefresh: forceRefresh) {
      let list: [JSONValue] = try await self.call("artifacts.list", deleted ? ["deleted": true] : [:])
      return list.compactMap { try? $0.decode(as: ArtifactSummary.self) }
    }
  }

  /// Marks cached artifact lists stale so the next `artifacts(deleted:)` call fetches from the host.
  public func invalidateArtifactLists() {
    artifactCache.invalidateLists()
  }

  /// The latest version without `version`.
  public func readArtifact(_ id: String, version: Int? = nil) async throws -> ArtifactContent {
    try await artifactCache.content(id: id, version: version) {
      var params: JSONObject = ["id": .string(id)]
      if let version { params["version"] = .int(version) }
      return try await self.call("artifacts.read", .object(params))
    }
  }

  /// The bytes of one file of a version, as `artifacts.read` lists them.
  public func artifactFile(_ id: String, version: Int, path: String) async throws -> Data {
    try await artifactCache.file(id: id, version: version, path: path) {
      let result = try await self.channel.request(
        "artifacts.file", ["id": .string(id), "version": .int(version), "path": .string(path)])
      if let data = result["bytes"]?.bytesValue { return data }
      // A window's port gives base64 where a channel gives a stream.
      if let data = result["bytes"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) { return data }
      throw HostRequestError(code: "failed", message: "The host sent no bytes for \(path)")
    }
  }

  /// Newest first.
  public func artifactVersions(_ id: String) async throws -> [VersionSummary] {
    let list: [JSONValue] = try await call("artifacts.versions", ["id": .string(id)])
    return list.compactMap { try? $0.decode(as: VersionSummary.self) }
  }

  public func renameArtifact(_ id: String, title: String) async throws {
    try await send("artifacts.rename", ["id": .string(id), "title": .string(title)])
    artifactCache.invalidateContent(id: id)
  }

  /// Moves it to Recently deleted, or erases it from there when `permanently`.
  public func deleteArtifact(_ id: String, permanently: Bool = false) async throws {
    var params: JSONObject = ["id": .string(id)]
    if permanently { params["permanently"] = true }
    try await send("artifacts.delete", .object(params))
    artifactCache.invalidateLists()
  }

  public func undeleteArtifact(_ id: String) async throws {
    try await send("artifacts.undelete", ["id": .string(id)])
    artifactCache.invalidateLists()
  }

  /// Writes `version` again as the newest, authored by the user; fails with `conflict` when
  /// `baseVersion` is no longer the latest. Returns the new version.
  public func restoreArtifactVersion(_ id: String, version: Int, baseVersion: Int) async throws -> Int {
    let result = try await channel.request(
      "artifacts.restoreVersion", ["id": .string(id), "version": .int(version), "baseVersion": .int(baseVersion)])
    artifactCache.invalidateLists()
    return result["version"]?.intValue ?? baseVersion + 1
  }

  /// Counts this device as a viewer, which brings `artifacts.version` and `artifacts.activity`.
  public func watchArtifact(_ id: String) async throws {
    try await send("artifacts.watch", ["id": .string(id)])
  }

  public func unwatchArtifact(_ id: String) async throws {
    try await send("artifacts.unwatch", ["id": .string(id)])
  }

  // MARK: Comments

  /// The artifact's threads, oldest first, anchored in its latest version.
  public func artifactComments(_ id: String) async throws -> [CommentThread] {
    let list: [JSONValue] = try await call("artifacts.comments", ["id": .string(id)])
    return list.compactMap { try? $0.decode(as: CommentThread.self) }
  }

  /// The user's new thread.
  public func comment(_ id: String, anchor: CommentAnchor, body: String) async throws -> CommentThread {
    try await call(
      "artifacts.comment", ["id": .string(id), "anchor": try JSONValue(encoding: anchor), "body": .string(body)])
  }

  public func reply(_ id: String, threadId: String, body: String) async throws -> CommentThread {
    try await call("artifacts.reply", ["id": .string(id), "threadId": .string(threadId), "body": .string(body)])
  }

  public func resolve(_ id: String, threadId: String, resolved: Bool) async throws -> CommentThread {
    try await call(
      "artifacts.resolve", ["id": .string(id), "threadId": .string(threadId), "resolved": .bool(resolved)])
  }

  /// The user sent the threads to a session.
  public func markSent(_ id: String, threadIds: [String], sessionId: String) async throws {
    try await send(
      "artifacts.markSent",
      ["id": .string(id), "threadIds": .array(threadIds.map(JSONValue.string)), "sessionId": .string(sessionId)])
  }

  // MARK: Export

  /// A typed version printed by its viewer, as PDF bytes, as documents, slides, and sheets export
  /// to PDF. Only a desktop app prints: a daemon throws `unavailable`.
  public func printArtifactPdf(_ id: String, version: Int) async throws -> Data {
    let result = try await channel.request("artifacts.printPdf", ["id": .string(id), "version": .int(version)])
    if let pdf = result.bytesValue { return pdf }
    guard let pdf = result.stringValue.flatMap({ Data(base64Encoded: $0) }) else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
    }
    return pdf
  }

  /// A typed version converted on the host to one of its non-PDF formats: "docx" or "md" for a
  /// document, "pptx" for a deck, "xlsx" or "csv" for a sheet. PDF exports for typed artifacts
  /// must use `printArtifactPdf`.
  public func exportArtifact(_ id: String, version: Int, format: String) async throws -> ArtifactExportFiles {
    let result = try await channel.request(
      "artifacts.export", ["id": .string(id), "version": .int(version), "format": .string(format)])
    let files: [(path: String, data: Data)] =
      (result["files"].flatMap { value -> [JSONValue]? in
        if case .array(let list) = value { list } else { nil }
      } ?? []).compactMap { file in
        guard let path = file["path"]?.stringValue else { return nil }
        if let data = file["bytes"]?.bytesValue { return (path, data) }
        // A window's port gives base64 where a channel gives a stream.
        return file["bytes"]?.stringValue.flatMap { Data(base64Encoded: $0) }.map { (path, $0) }
      }
    return ArtifactExportFiles(title: result["title"]?.stringValue ?? "", files: files)
  }

  /// Exports a typed artifact (`document`, `slides`, or `sheet`) to `format` along the matching
  /// host RPC: `.pdf` always calls `artifacts.printPdf`, while non-PDF formats call
  /// `artifacts.export`. Never calls `artifacts.export` with `format: "pdf"`.
  public func exportTypedArtifact(
    _ id: String,
    version: Int,
    kind: ArtifactKind,
    format: ArtifactExportFormat,
    title: String
  ) async throws -> ArtifactExportedFile {
    guard let route = kind.exportRoute(for: format) else {
      throw HostRequestError(
        code: "invalid_params",
        message: "A \(kind.rawValue) artifact does not export to \(format.rawValue) on the host.")
    }
    switch route {
    case .hostPrintPdf:
      let pdf = try await printArtifactPdf(id, version: version)
      return ArtifactExportedFile(title: title, data: pdf, fileExtension: format.fileExtension)
    case .hostExport:
      let result = try await exportArtifact(id, version: version, format: format.rawValue)
      let suffix = "." + format.fileExtension
      // Markdown comes with its pictures beside it; the primary text file goes to the share sheet.
      guard
        let file = result.files.first(where: { $0.path.lowercased().hasSuffix(suffix) }) ?? result.files.first
      else {
        throw HostRequestError(code: "export_failed", message: "The artifact couldn't be exported.")
      }
      let resolvedTitle = result.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? title : result.title
      return ArtifactExportedFile(title: resolvedTitle, data: file.data, fileExtension: format.fileExtension)
    case .localWebViewPdf:
      throw HostRequestError(
        code: "invalid_params",
        message: "A \(kind.rawValue) artifact prints to PDF locally on the device.")
    }
  }
}

/// Export formats supported across desktop and mobile artifact viewers.
public enum ArtifactExportFormat: String, Hashable, Sendable, CaseIterable {
  case word = "docx"
  case markdown = "md"
  case powerPoint = "pptx"
  case excel = "xlsx"
  case csv = "csv"
  case pdf = "pdf"

  /// File extension written for the exported file.
  public var fileExtension: String { rawValue }
}

/// Execution route for exporting an artifact version in a requested format.
public enum ArtifactExportRoute: Hashable, Sendable {
  /// Render a web page or canvas locally on device and print to PDF.
  case localWebViewPdf
  /// Request a typed artifact's viewer-printed PDF via `artifacts.printPdf`.
  case hostPrintPdf
  /// Request a typed artifact's host-side format conversion via `artifacts.export`.
  case hostExport
}

extension ArtifactKind {
  /// Resolves how exporting this artifact kind to `format` must be executed.
  ///
  /// - `web` and `canvas` PDF exports stay local (never calling the typed-only `artifacts.printPdf`).
  /// - Typed (`document`, `slides`, `sheet`) PDF exports route to `artifacts.printPdf` because the
  ///   host's `artifacts.export` rejects `"pdf"`.
  /// - Typed non-PDF formats route to `artifacts.export`.
  public func exportRoute(for format: ArtifactExportFormat) -> ArtifactExportRoute? {
    switch format {
    case .pdf:
      switch self {
      case .web, .canvas: .localWebViewPdf
      case .document, .slides, .sheet: .hostPrintPdf
      }
    case .word, .markdown:
      self == .document ? .hostExport : nil
    case .powerPoint:
      self == .slides ? .hostExport : nil
    case .excel, .csv:
      self == .sheet ? .hostExport : nil
    }
  }
}

/// What an export gave: the artifact's title and its files.
public struct ArtifactExportFiles: Sendable {
  public var title: String
  public var files: [(path: String, data: Data)]
}

/// One exported artifact file ready for the share sheet.
public struct ArtifactExportedFile: Equatable, Sendable {
  public var title: String
  public var data: Data
  public var fileExtension: String

  public init(title: String, data: Data, fileExtension: String) {
    self.title = title
    self.data = data
    self.fileExtension = fileExtension
  }
}

// MARK: Page permissions

/// What the user allowed an artifact's page on the host: reading the project's files, asking an
/// agent, or both.
public struct ArtifactConsent: Codable, Hashable, Sendable, Identifiable {
  public enum Capability: String, Codable, Hashable, Sendable {
    case files, sample
    case other

    public init(from decoder: any Decoder) throws {
      self = Capability(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
  }

  public var artifactId: String
  public var title: String
  /// The project's folder; empty when the artifact has none.
  public var project: String
  public var capabilities: [Capability]
  /// The agent `sample` asks now, or nil when none can answer.
  public var agent: String?

  public var id: String { artifactId }
}

extension HostClient {
  /// The artifacts the user allowed something, as Settings › Artifacts lists them. An entry this
  /// version cannot read is left out.
  public func artifactConsents() async throws -> [ArtifactConsent] {
    let list: [JSONValue] = try await call("artifacts.consents")
    return list.compactMap { try? $0.decode(as: ArtifactConsent.self) }
  }

  /// Takes back everything the user allowed the artifact; its page asks again next time.
  public func revokeConsent(_ artifactId: String) async throws {
    try await send("artifacts.revokeConsent", ["id": .string(artifactId)])
  }
}

// MARK: Page runtime

/// What an artifact's page asks the user to allow, which the host asks outside the page, on the
/// client the page asked from.
public struct ArtifactConsentAsk: Decodable, Hashable, Sendable, Identifiable {
  public var requestId: String
  public var artifactId: String
  public var title: String
  /// The project's folder, which the question names by its last segment.
  public var project: String
  /// `files` or `sample`.
  public var capability: String
  /// For `sample`: the agent that answers the page's questions.
  public var agent: String?

  public var id: String { requestId }

  /// The ask an `artifacts.consentAsked` event carries.
  public init?(event json: JSONValue) {
    guard json["type"]?.stringValue == "artifacts.consentAsked",
      let ask = try? (json["ask"] ?? .null).decode(as: Self.self)
    else { return nil }
    self = ask
  }
}

/// The path the page runtime posts its messages to on the artifact's origin.
public enum ArtifactRuntime {
  public static let path = "/_kettu/v1"
  public static let version = 1
  /// The most a page's message may be, as JSON.
  public static let messageBytes = 8 * 1024 * 1024

  /// The message's version and id, as the answers must carry them; the host's defaults otherwise.
  public static func header(_ message: JSONValue) -> (v: Int, id: String) {
    let v = message["v"]?.intValue.flatMap { $0 >= 1 ? $0 : nil } ?? version
    return (v, message["id"]?.stringValue ?? "")
  }

  /// An error answer to the message.
  public static func error(_ message: JSONValue, code: String, _ text: String) -> JSONValue {
    let (v, id) = header(message)
    return ["v": .int(v), "id": .string(id), "ok": false, "error": ["code": .string(code), "message": .string(text)]]
  }

  /// `use` answered with null: the capability is not there for this page now.
  public static func unavailable(_ message: JSONValue) -> JSONValue {
    let (v, id) = header(message)
    return ["v": .int(v), "id": .string(id), "ok": true, "value": .null]
  }

  /// The answer as the page gets it, with its own version and id whatever the host put there.
  public static func stamped(_ answer: JSONValue, for message: JSONValue) -> JSONValue {
    guard case .object(var object) = answer else { return error(message, code: "failed", "The host did not answer.") }
    let (v, id) = header(message)
    object["v"] = .int(v)
    object["id"] = .string(id)
    return .object(object)
  }

  /// The last answer of a stream: any answer that is not an event, as the hosts read it.
  public static func isLast(_ answer: JSONValue) -> Bool {
    answer["event"] == nil
  }
}

extension HostClient {
  /// Opens a frame for the artifact on the host's remote side, which a page's runtime messages
  /// then name; its path, as `/_kettu/frames/<token>/`.
  public func openFrame(_ artifactId: String) async throws -> String {
    let result = try await channel.request("artifacts.openFrame", ["id": .string(artifactId)])
    guard let path = result["path"]?.stringValue else {
      throw HostRequestError(code: "invalid", message: "The host did not open a frame.")
    }
    return path
  }

  public func closeFrame(_ path: String) async throws {
    try await send("artifacts.closeFrame", ["path": .string(path)])
  }

  /// A page's message to the runtime, as it came, for the frame at `path`; a stream's events come
  /// as `artifacts.runtime` events under `stream`, and the result is its end.
  public func frameRuntime(path: String, message: JSONValue, stream: String? = nil) async throws -> JSONValue {
    var params: JSONObject = ["path": .string(path), "message": message]
    if let stream { params["stream"] = .string(stream) }
    return try await channel.request("artifacts.frameRuntime", .object(params))
  }

  /// The user's answer to an `artifacts.consentAsked`; the first answer from any client counts.
  public func answerConsent(_ requestId: String, allow: Bool) async throws {
    try await send("artifacts.consent", ["requestId": .string(requestId), "allow": .bool(allow)])
  }
}
