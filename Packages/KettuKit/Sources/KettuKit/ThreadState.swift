import Foundation
import Synchronization

public enum Patch: Hashable, Sendable, Decodable {
  case entryAdd(JSONObject)
  case entryAppendText(id: String, text: String)
  /// 工具调用的增量命令输出片段（对应协议 `entry.appendOutput`）。
  case entryAppendOutput(id: String, text: String)
  case entryUpdate(id: String, changes: JSONObject)
  case sessionUpdate(JSONObject)
  case threadReset
  /// The entry and every one after it leave, as an edit from that message does.
  case threadTruncate(id: String)

  enum CodingKeys: String, CodingKey { case op, entry, id, text, changes }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .op) {
    case "entry.add": self = .entryAdd(try c.decode(JSONObject.self, forKey: .entry))
    case "entry.appendText":
      self = .entryAppendText(
        id: try c.decode(String.self, forKey: .id), text: try c.decode(String.self, forKey: .text))
    case "entry.appendOutput":
      self = .entryAppendOutput(
        id: try c.decode(String.self, forKey: .id), text: try c.decode(String.self, forKey: .text))
    case "entry.update":
      self = .entryUpdate(
        id: try c.decode(String.self, forKey: .id), changes: try c.decode(JSONObject.self, forKey: .changes))
    case "session.update": self = .sessionUpdate(try c.decode(JSONObject.self, forKey: .changes))
    case "thread.reset": self = .threadReset
    case "thread.truncate": self = .threadTruncate(id: try c.decode(String.self, forKey: .id))
    case let op: throw DecodingError.dataCorruptedError(forKey: .op, in: c, debugDescription: "Unknown patch op \(op)")
    }
  }

  /// The patch as the host writes it.
  public var json: JSONValue {
    switch self {
    case .entryAdd(let entry): ["op": "entry.add", "entry": .object(entry)]
    case .entryAppendText(let id, let text): ["op": "entry.appendText", "id": .string(id), "text": .string(text)]
    case .entryAppendOutput(let id, let text): ["op": "entry.appendOutput", "id": .string(id), "text": .string(text)]
    case .entryUpdate(let id, let changes): ["op": "entry.update", "id": .string(id), "changes": .object(changes)]
    case .sessionUpdate(let changes): ["op": "session.update", "changes": .object(changes)]
    case .threadReset: ["op": "thread.reset"]
    case .threadTruncate(let id): ["op": "thread.truncate", "id": .string(id)]
    }
  }
}

public struct PatchBatch: Decodable, Sendable {
  public var sessionId: String
  public var seq: Int
  /// The seq of the first batch, when this one merges several up to `seq`, as a device that asked
  /// for a slower pace gets.
  public var from: Int?
  public var patches: [Patch]

  /// The first seq the batch covers.
  public var first: Int { from ?? seq }
}

/// A session as it is shown: its view and the latest page of its thread.
public struct SessionSnapshot: Decodable, Sendable {
  public var session: JSONObject
  public var entries: [JSONObject]
  public var seq: Int
  /// The cursor for the page before `entries`, or nil when they start the thread.
  public var older: Int?
  /// The latest plan when it lies before `entries`.
  public var plan: JSONObject?
  /// The host's clock when it took this of a live session; hosts before it send none.
  public var hostNow: Double?
}

public struct OlderPage: Decodable, Sendable {
  public var entries: [JSONObject]
  public var older: Int?
}

public struct UnknownEntryError: Error, Equatable {
  public let entryId: String
}

public struct PatchError: Error, Equatable {
  public let message: String
}

/// A batch is missing between the last one applied, `after`, and the next one that came, `seq`.
public struct PatchGap: Error, Equatable {
  public let after: Int
  public let seq: Int
}

/// A session's thread, kept as the host's JSON so patches merge exactly as they do on the
/// desktop, with each entry also decoded for drawing.
public struct ThreadState: Sendable {
  public private(set) var sessionJSON: JSONObject
  public private(set) var session: SessionView
  /// Full Swarm snapshot decoded from `sessionJSON["swarm"]`, updated automatically on `session.update`.
  public private(set) var swarm: SwarmSnapshot?
  public private(set) var order: [String] = []
  public private(set) var raw: [String: JSONObject] = [:]
  public private(set) var byId: [String: ThreadEntry] = [:]
  /// A number for each entry's content, new whenever an entry changes in any thread, so what was
  /// measured of an entry before is known to still hold without comparing the entry.
  public private(set) var versions: [String: Int] = [:]
  private static let lastVersion = Atomic(0)

  /// Builds the thread off the caller's actor, since decoding a long one takes a while.
  @concurrent
  public static func reading(_ snapshot: SessionSnapshot) async throws -> ThreadState {
    try ThreadState(snapshot: snapshot)
  }

  public init(snapshot: SessionSnapshot) throws {
    sessionJSON = snapshot.session
    session = try JSONValue.object(snapshot.session).decode()
    swarm = Self.decodeSwarm(from: snapshot.session)
    for entry in snapshot.entries {
      guard let id = entry["id"]?.stringValue else { continue }
      if raw[id] == nil { order.append(id) }
      put(id, entry)
    }
  }

  /// The thread of a session this device just started, to draw until the host's snapshot replaces
  /// it: the session as created, with the options the device showed, and the first message.
  public init(started summary: SessionSummary, config: [ConfigOption], prompt: [UserContent], at date: Date) throws {
    let now = JSONValue.double(date.timeIntervalSince1970 * 1000)
    let session: JSONObject = [
      "id": .string(summary.id), "agentId": .string(summary.agentId), "projectPath": .string(summary.projectPath),
      "status": .string(summary.status.rawValue), "title": summary.title.map(JSONValue.string) ?? nil,
      "config": try JSONValue(encoding: config), "commands": [], "usage": nil, "error": nil,
      "turnStartedAt": summary.status.isRunning ? now : nil, "turnStartUsed": nil,
      "createdAt": .double(summary.createdAt), "updatedAt": .double(summary.updatedAt),
      "parentId": summary.parentId.map(JSONValue.string) ?? nil, "origin": .string(summary.origin.rawValue),
      "subagent": nil, "queue": [], "queuePaused": false,
      "provider": try summary.provider.map { try JSONValue(encoding: $0) } ?? .null,
    ]
    let first: JSONObject = [
      "kind": "user", "id": "started:prompt", "content": try JSONValue(encoding: prompt), "at": now,
    ]
    try self.init(snapshot: SessionSnapshot(session: session, entries: [first], seq: 0))
  }

  public var entries: [ThreadEntry] { order.compactMap { byId[$0] } }

  /// Applies patches in order. With `partial`, the state holds only the latest pages of the
  /// thread, and a patch for an entry it lacks changes one on an older page, which is skipped.
  /// A patch that fails leaves the state as it was: the entries it changed are put back, or for a
  /// batch that resets or truncates the thread, it is applied to a copy.
  public mutating func apply(_ patches: [Patch], partial: Bool = false) throws {
    let structural = patches.contains {
      switch $0 {
      case .threadReset, .threadTruncate: true
      default: false
      }
    }
    if structural {
      var next = self
      var none: Undo?
      try next.applyInPlace(patches, partial: partial, undo: &none)
      self = next
      return
    }
    // In place, so a long thread is not copied for every batch.
    var kept: Undo? = Undo(count: order.count, sessionJSON: sessionJSON, session: session)
    do {
      try applyInPlace(patches, partial: partial, undo: &kept)
    } catch {
      guard let undo = kept else { throw error }
      for (id, was) in undo.entries {
        raw[id] = was.raw
        byId[id] = was.entry
        versions[id] = was.raw == nil ? nil : Self.nextVersion()
      }
      order.removeSubrange(undo.count...)
      sessionJSON = undo.sessionJSON
      session = undo.session
      swarm = Self.decodeSwarm(from: undo.sessionJSON)
      throw error
    }
  }

  /// What a batch applied in place changed, to put back when one of its patches fails: each entry
  /// as it was before the batch first changed it, and the thread's length, which only grows.
  private struct Undo {
    let count: Int
    let sessionJSON: JSONObject
    let session: SessionView
    var entries: [String: (raw: JSONObject?, entry: ThreadEntry?)] = [:]
  }

  /// Applies the batches that follow `seq` as one, their text appends merged, and returns the last
  /// one's seq; batches up to `seq` are skipped. A missing batch, or a merged one that starts at or
  /// before `seq`, throws `PatchGap`, and a patch that fails throws as `apply(_:partial:)` does;
  /// either leaves the state as it was.
  public mutating func apply(_ batches: [PatchBatch], after seq: Int, partial: Bool = false) throws -> Int {
    var last = seq
    var patches: [Patch] = []
    for batch in batches where batch.seq > last {
      guard batch.first == last + 1 else { throw PatchGap(after: last, seq: batch.first) }
      patches.append(contentsOf: batch.patches)
      last = batch.seq
    }
    if !patches.isEmpty { try apply(coalesce(patches), partial: partial) }
    return last
  }

  private mutating func applyInPlace(_ patches: [Patch], partial: Bool, undo: inout Undo?) throws {
    func put(_ id: String, _ entry: JSONObject) {
      if undo?.entries[id] == nil { undo?.entries[id] = (raw[id], byId[id]) }
      self.put(id, entry)
    }
    for patch in patches {
      switch patch {
      case .entryAdd(let entry):
        guard let id = entry["id"]?.stringValue else { throw PatchError(message: "entry.add without an id") }
        if raw[id] == nil { order.append(id) }
        put(id, entry)
      case .entryAppendText(let id, let text):
        guard let entry = raw[id] else {
          if partial { continue }
          throw UnknownEntryError(entryId: id)
        }
        put(id, try Self.appendText(entry, text))
      case .entryAppendOutput(let id, let text):
        guard let entry = raw[id] else {
          if partial { continue }
          throw UnknownEntryError(entryId: id)
        }
        let next = try Self.appendToolOutput(entry, text)
        if next != entry { put(id, next) }
      case .entryUpdate(let id, let changes):
        guard let entry = raw[id] else {
          if partial { continue }
          throw UnknownEntryError(entryId: id)
        }
        put(id, entry.merging(changes: changes))
      case .sessionUpdate(let changes):
        let merged = sessionJSON.merging(changes: changes)
        session = try JSONValue.object(merged).decode()
        sessionJSON = merged
        swarm = Self.decodeSwarm(from: merged)
      case .threadReset:
        order = []
        raw = [:]
        byId = [:]
        versions = [:]
      case .threadTruncate(let id):
        // One this state lacks is on an older page: the caller reads a snapshot instead.
        guard raw[id] != nil, let at = order.firstIndex(of: id) else { throw UnknownEntryError(entryId: id) }
        for dropped in order[at...] {
          raw[dropped] = nil
          byId[dropped] = nil
          versions[dropped] = nil
        }
        order.removeSubrange(at...)
      }
    }
  }

  /// Puts an entry it has in place of its copy, as one read whole after the host sent a digest of it.
  public mutating func replace(_ entry: JSONObject) {
    guard let id = entry["id"]?.stringValue, raw[id] != nil else { return }
    put(id, entry)
  }

  /// Puts older entries before the thread's own, skipping any it already has.
  public mutating func prepend(_ entries: [JSONObject]) {
    var added: [String] = []
    for entry in entries {
      guard let id = entry["id"]?.stringValue, raw[id] == nil else { continue }
      added.append(id)
      put(id, entry)
    }
    order.insert(contentsOf: added, at: 0)
  }

  /// 将一条本地乐观条目追加到线程末尾；若已存在则原位更新。
  public mutating func upsertLocalEntry(_ entry: JSONObject) {
    guard let id = entry["id"]?.stringValue else { return }
    if raw[id] == nil { order.append(id) }
    put(id, entry)
  }

  /// 移除指定 ID 的条目（用于撤回失败的乐观发送气泡或在原位替换前清理）。
  @discardableResult
  public mutating func removeEntry(id: String) -> Bool {
    guard raw[id] != nil else { return false }
    raw[id] = nil
    byId[id] = nil
    versions[id] = nil
    order.removeAll { $0 == id }
    return true
  }

  /// 将指定的乐观条目 ID 原地替换为真实条目（保持在线程中的相对位置，不闪烁）。
  @discardableResult
  public mutating func replaceEntry(id oldId: String, with entry: JSONObject) -> Bool {
    guard let newId = entry["id"]?.stringValue, let index = order.firstIndex(of: oldId) else { return false }
    raw[oldId] = nil
    byId[oldId] = nil
    versions[oldId] = nil
    if oldId != newId, let existing = order.firstIndex(of: newId) {
      // 目标真实条目若已存在，删除旧占位避免重复 ID
      order.remove(at: index)
      _ = existing
    } else {
      order[index] = newId
    }
    put(newId, entry)
    return true
  }

  private mutating func put(_ id: String, _ entry: JSONObject) {
    raw[id] = entry
    byId[id] = ThreadEntry(json: entry)
    versions[id] = Self.nextVersion()
  }

  private static func nextVersion() -> Int { lastVersion.add(1, ordering: .relaxed).newValue }

  private static func decodeSwarm(from sessionJSON: JSONObject) -> SwarmSnapshot? {
    guard let raw = sessionJSON["swarm"], raw != .null else { return nil }
    return try? raw.decode(as: SwarmSnapshot.self)
  }

  private static func appendText(_ entry: JSONObject, _ text: String) throws -> JSONObject {
    let field: String
    switch entry["kind"]?.stringValue {
    case "agent", "thought": field = "markdown"
    case "compaction": field = "summary"
    case let kind: throw PatchError(message: "entry.appendText does not apply to \(kind ?? "unknown") entries")
    }
    var entry = entry
    entry[field] = .string((entry[field]?.stringValue ?? "") + text)
    return entry
  }

  /// 将 `entry.appendOutput` 增量输出片段应用到工具条目的最后一个 markdown 围栏块，维护 64 KiB 尾窗。
  /// 算法与主机 `src/shared/thread.ts` 的 `appendToolOutput` 逐字节一致。
  public static func appendToolOutput(_ entry: JSONObject, _ text: String) throws -> JSONObject {
    let kind = entry["kind"]?.stringValue
    guard kind == "tool" else {
      throw PatchError(message: "entry.appendOutput does not apply to \(kind ?? "unknown") entries")
    }
    if text.isEmpty { return entry }
    var items: [JSONValue]
    if case .array(let existing)? = entry["content"] {
      items = existing
    } else {
      items = []
    }
    var updated = entry
    if case .object(let last)? = items.last, last["type"]?.stringValue == "markdown",
      let lastMarkdown = last["markdown"]?.stringValue
    {
      let hadTrailingNewline = last["trailingNewline"] == .bool(true)
      let prev = unwrapFencedOutput(lastMarkdown) + (hadTrailingNewline ? "\n" : "")
      let next = cutToolOutput(prev + text)
      var item: JSONObject = [
        "type": "markdown",
        "markdown": .string(fenceToolOutput(next)),
      ]
      if endsWithNewline(next) { item["trailingNewline"] = .bool(true) }
      items[items.count - 1] = .object(item)
    } else {
      let next = cutToolOutput(text)
      var item: JSONObject = [
        "type": "markdown",
        "markdown": .string(fenceToolOutput(next)),
      ]
      if endsWithNewline(next) { item["trailingNewline"] = .bool(true) }
      items.append(.object(item))
    }
    updated["content"] = .array(items)
    return updated
  }
}

/// 流式命令输出在线程中保留的最大字符数（64 KiB 滑窗），与主机 `TOOL_OUTPUT_LIMIT` 一致。
public let toolOutputLimit = 64 * 1024

/// 按 64 KiB 滑窗截断命令输出文本，超长时仅保留末尾 `toolOutputLimit` 字符并在开头加 `…\n`。
public func cutToolOutput(_ text: String) -> String {
  if text.count > toolOutputLimit {
    return "…\n" + String(text.suffix(toolOutputLimit))
  }
  return text
}

/// 裁剪单条 `entry.appendOutput` 合并后的增量文本，避免超长增量占用多余内存。
public func trimToolOutputDelta(_ text: String) -> String {
  let cap = toolOutputLimit + 1
  return text.count > cap ? String(text.suffix(cap)) : text
}

/// 判断文本最后一个 Unicode 标量是否为 `\n`（兼容 `\r\n`，避免 Swift 将其合并为单个字素簇）。
private func endsWithNewline(_ text: String) -> Bool {
  text.unicodeScalars.last == "\n"
}

/// 去掉文本末尾单个 `\n` 标量（对应 JS `.replace(/\n$/, '')`）。
private func droppingSingleTrailingNewline(_ text: String) -> String {
  guard text.unicodeScalars.last == "\n" else { return text }
  return String(text.unicodeScalars.dropLast())
}

/// 将命令输出包装成围栏代码块：找出正文每行开头（忽略行首空白）最长连续反引号数 `longest`（至少为 2），
/// 用 `longest + 1` 个反引号包裹，并去掉正文末尾单个 `\n`。
public func fenceToolOutput(_ text: String) -> String {
  var longest = 2
  var atLineStart = true
  let scalars = text.unicodeScalars
  var index = scalars.startIndex
  while index < scalars.endIndex {
    let scalar = scalars[index]
    if scalar == "\n" {
      atLineStart = true
      index = scalars.index(after: index)
      continue
    }
    if atLineStart {
      if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\u{0B}" || scalar == "\u{0C}"
        || scalar.properties.isWhitespace
      {
        index = scalars.index(after: index)
        continue
      }
      if scalar == "`" {
        var count = 0
        while index < scalars.endIndex && scalars[index] == "`" {
          count += 1
          index = scalars.index(after: index)
        }
        if count >= 3 { longest = max(longest, count) }
        atLineStart = false
        continue
      }
      atLineStart = false
    }
    index = scalars.index(after: index)
  }
  let fence = String(repeating: "`", count: longest + 1)
  return "\(fence)\n\(droppingSingleTrailingNewline(text))\n\(fence)"
}

/// 从围栏代码块还原原始正文；若不匹配 `^(`{3,})\n...\n\1` 则原样返回。
public func unwrapFencedOutput(_ markdown: String) -> String {
  let scalars = markdown.unicodeScalars
  var cursor = scalars.startIndex
  var ticks = 0
  while cursor < scalars.endIndex && scalars[cursor] == "`" {
    ticks += 1
    cursor = scalars.index(after: cursor)
  }
  guard ticks >= 3, cursor < scalars.endIndex, scalars[cursor] == "\n" else { return markdown }
  let bodyStart = scalars.index(after: cursor)
  // 校验结尾是否恰好为 `\n` + `ticks` 个反引号，且不与开头重叠
  var tailCursor = scalars.endIndex
  for _ in 0..<ticks {
    guard tailCursor > bodyStart else { return markdown }
    tailCursor = scalars.index(before: tailCursor)
    guard scalars[tailCursor] == "`" else { return markdown }
  }
  guard tailCursor > bodyStart else { return markdown }
  let bodyEnd = scalars.index(before: tailCursor)
  guard scalars[bodyEnd] == "\n", bodyEnd >= bodyStart else { return markdown }
  return String(scalars[bodyStart..<bodyEnd])
}

/// 从工具调用的内容块中提取最新 1–2 行纯文本尾行预览，供运行中折叠摘要展示。
/// 自动剥离外层围栏与 ANSI 颜色控制序列，过滤纯空行并裁剪过长单行。
public func toolOutputTailPreview(
  from content: [ToolContent], maxLines: Int = 2, maxCharsPerLine: Int = 140
) -> [String] {
  guard maxLines > 0 else { return [] }
  // 倒序找到最后一个 markdown 输出块
  var rawMarkdown: String?
  for item in content.reversed() {
    if case .markdown(let markdown, _) = item {
      rawMarkdown = markdown
      break
    }
  }
  guard let rawMarkdown else { return [] }
  let body = unwrapFencedOutput(rawMarkdown)
  let cleaned = stripANSIControlSequences(body)
  let rawLines = cleaned.split(separator: "\n", omittingEmptySubsequences: false)
  var preview: [String] = []
  for rawLine in rawLines.reversed() {
    let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { continue }
    let line =
      trimmed.count > maxCharsPerLine
      ? String(trimmed.prefix(maxCharsPerLine)) + "…"
      : trimmed
    preview.append(line)
    if preview.count >= maxLines { break }
  }
  return preview.reversed()
}

/// 移除终端输出中常见的 ANSI CSI 转义序列，确保折叠摘要只显示干净纯文本。
private func stripANSIControlSequences(_ text: String) -> String {
  guard text.unicodeScalars.contains("\u{1B}") else { return text }
  var out = String.UnicodeScalarView()
  let scalars = text.unicodeScalars
  var index = scalars.startIndex
  while index < scalars.endIndex {
    let scalar = scalars[index]
    if scalar == "\u{1B}" {
      let next = scalars.index(after: index)
      if next < scalars.endIndex && scalars[next] == "[" {
        var end = scalars.index(after: next)
        while end < scalars.endIndex {
          let v = scalars[end].value
          end = scalars.index(after: end)
          // CSI 序列以 0x40...0x7E 字符结束
          if (0x40...0x7E).contains(v) { break }
        }
        index = end
        continue
      }
    }
    out.append(scalar)
    index = scalars.index(after: index)
  }
  return String(out)
}

/// 合并相邻同条目的文本追加与工具输出追加，与主机刷出前的批合并逻辑保持一致。
public func coalesce(_ patches: [Patch]) -> [Patch] {
  var out: [Patch] = []
  for patch in patches {
    switch (patch, out.last) {
    case (.entryAppendText(let id, let text), .entryAppendText(let lastId, let lastText)?) where lastId == id:
      out[out.count - 1] = .entryAppendText(id: id, text: lastText + text)
    case (.entryAppendOutput(let id, let text), .entryAppendOutput(let lastId, let lastText)?) where lastId == id:
      let combined = lastText + text
      let trimmed = combined.count > toolOutputLimit * 2 ? trimToolOutputDelta(combined) : combined
      out[out.count - 1] = .entryAppendOutput(id: id, text: trimmed)
    default:
      out.append(patch)
    }
  }
  return out
}
