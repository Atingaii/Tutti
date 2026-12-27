import KettuKit
import SwiftUI

/// The statistics as a file, with every row the page folds: the same files as the desktop's, so a
/// sheet made for one takes the other.
struct UsageExport {
  enum Format: String, CaseIterable {
    case csv, json

    var name: String { rawValue.uppercased() }
    var note: String { self == .csv ? String(localized: "Details") : String(localized: "Full summary") }
    var icon: ImageResource { self == .csv ? .file : .code }
  }

  let page: UsagePage
  let board: UsageBoard
  let window: UsageWindow?
  let focus: UsageFocus?
  let metric: UsageMetric
  let place: String
  let names: UsageNames

  /// Writes the file into the temporary folder.
  func write(_ format: Format) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "usage-export", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "\(stem).\(format.rawValue)")
    try (format == .csv ? csv() : json()).write(to: file, options: .completeFileProtection)
    return file
  }

  private var scope: UsageScope { board.ask.scope }
  private var calendar: UsageCalendar { page.calendar }
  private var dayEnds: (String, String) {
    let last = window == nil ? calendar.add(days: -1, to: page.range.to) : page.range.to - 1
    return (Self.day(page.range.from), Self.day(max(page.range.from, last)))
  }
  private var stem: String {
    let (from, to) = dayEnds
    return from == to ? "kettu-usage-\(from)" : "kettu-usage-\(from)-to-\(to)"
  }

  private static func day(_ at: Double) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: UsageFormat.date(at))
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  private static func hour(_ at: Double) -> String {
    let date = UsageFormat.date(at)
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    let offset = TimeZone.current.secondsFromGMT(for: date) / 60
    return String(
      format: "%@ %02d:%02d%@%02d:%02d", day(at), parts.hour ?? 0, parts.minute ?? 0, offset < 0 ? "-" : "+",
      abs(offset) / 60, abs(offset) % 60)
  }

  // MARK: Rows

  private struct Row {
    var key: String
    var name: String
    var agents: [String]
    var parts: TokenParts
    var share: Double
  }

  private func rows(_ list: [(key: String, name: String, agent: String, parts: TokenParts)]) -> [Row] {
    var rows: [String: Row] = [:]
    for (key, name, agent, parts) in list {
      var row = rows[key] ?? Row(key: key, name: name, agents: [], parts: TokenParts(), share: 0)
      if !row.agents.contains(agent) { row.agents.append(agent) }
      row.parts.add(parts)
      rows[key] = row
    }
    let total = rows.values.reduce(0) { $0 + (metric.value($1.parts, scope) ?? 0) }
    return rows.values
      .map { row in
        var row = row
        row.share = total > 0 ? (metric.value(row.parts, scope) ?? 0) / total : 0
        return row
      }
      .sorted { $0.share == $1.share ? $0.key < $1.key : $0.share > $1.share }
  }

  private var models: [Row] {
    rows(
      page.summary.models.map {
        ($0.model, $0.model.isEmpty ? String(localized: "Unknown model") : $0.model, $0.agentId, $0.parts)
      })
  }

  private var projects: [Row] {
    rows(
      page.summary.projects.map { row in
        let path = row.scratch ? "" : row.project ?? ""
        return (
          path, path.isEmpty ? String(localized: "No project") : names.projectName(path), row.agentId, row.parts
        )
      })
  }

  private var agents: [Row] {
    rows(page.summary.models.map { ($0.agentId, names.agentName($0.agentId), $0.agentId, $0.parts) })
  }

  /// The hours of one day, or the days.
  private var points: (hourly: Bool, days: [DayTotal]) {
    if let hours = page.hourTotals(agent: nil) { return (board.hourly, hours) }
    return (false, page.days(agent: nil).filter { $0.day >= page.range.from && $0.day < page.range.to })
  }

  // MARK: CSV

  private static let columns = [
    "section", "name", "key", "agents", "total_tokens", "input_tokens", "output_tokens", "reasoning_tokens",
    "cache_read_tokens", "cache_write_tokens", "requests", "turns", "estimated_cost_usd", "cache_saved_usd",
    "unpriced_tokens", "share_percent",
  ]

  private func csv() -> Data {
    var lines = [Self.columns.joined(separator: ",")]
    func add(_ section: String, _ name: String, _ key: String, _ agents: [String], _ parts: TokenParts, _ share: Double)
    {
      let words = [section, name, key, agents.map(names.agentName).joined(separator: "; ")].map(Self.cell)
      let counts = [
        parts.total, parts.input, parts.output, parts.reasoning, parts.cacheRead, parts.cacheWrite, parts.requests,
        parts.turns,
      ].map(String.init)
      let money = [Self.number(parts.cost, 6), Self.number(parts.cacheSaved, 6)]
      lines.append(
        (words + counts + money + [String(parts.unpricedTokens), Self.number(share * 100, 2)]).joined(separator: ","))
    }
    let (from, to) = dayEnds
    let agents = agents
    add(
      "summary", place, from == to ? from : "\(from)..\(to)", agents.map(\.key), board.parts,
      board.parts.total > 0 ? 1 : 0)
    for row in models { add("model", row.name, row.key, row.agents, row.parts, row.share) }
    for row in projects { add("project", row.name, row.key, row.agents, row.parts, row.share) }
    for row in agents { add("agent", row.name, row.key, row.agents, row.parts, row.share) }
    let (hourly, points) = points
    let total = metric.value(board.parts, scope) ?? 0
    for point in points {
      let at = hourly ? Self.hour(point.day) : Self.day(point.day)
      add(
        hourly ? "hourly" : "daily", at, at,
        point.byAgent.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map(\.key),
        point.parts, total > 0 ? (metric.value(point.parts, scope) ?? 0) / total : 0)
    }
    return Data(("\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n").utf8)
  }

  /// A cell that a sheet neither splits nor runs as a formula.
  private static func cell(_ text: String) -> String {
    let safe = text.first.map { "=+-@\t\r".contains($0) } == true ? "'\(text)" : text
    guard safe.contains(where: { ",\"\r\n".contains($0) }) else { return safe }
    return "\"\(safe.replacing("\"", with: "\"\""))\""
  }

  private static func number(_ value: Double?, _ digits: Int) -> String {
    guard let value, value.isFinite else { return "" }
    return rounded(value, digits).formatted(
      .number.grouping(.never).precision(.fractionLength(0...digits)).locale(Locale(identifier: "en_US_POSIX")))
  }

  private static func rounded(_ value: Double, _ digits: Int) -> Double {
    let scale = pow(10, Double(digits))
    return (value * scale).rounded() / scale
  }

  // MARK: JSON

  private func json() throws -> Data {
    func money(_ value: Double?) -> JSONValue { value.map { .double(Self.rounded($0, 6)) } ?? .null }
    func fields(_ parts: TokenParts) -> JSONObject {
      [
        "tokens": .int(parts.total), "input": .int(parts.input), "output": .int(parts.output),
        "reasoning": .int(parts.reasoning), "cacheRead": .int(parts.cacheRead), "cacheWrite": .int(parts.cacheWrite),
        "requests": .int(parts.requests), "turns": .int(parts.turns), "estimatedCostUsd": money(parts.cost),
        "cacheSavedUsd": money(parts.cacheSaved), "unpricedTokens": .int(parts.unpricedTokens),
      ]
    }
    func entries(_ rows: [Row]) -> JSONValue {
      .array(
        rows.map { row in
          var entry = fields(row.parts)
          entry["key"] = .string(row.key)
          entry["name"] = .string(row.name)
          entry["agents"] = .array(row.agents.map(JSONValue.string))
          entry["share"] = .double(Self.rounded(row.share, 4))
          return .object(entry)
        })
    }
    let (from, to) = dayEnds
    var range: JSONObject = ["from": .string(from), "to": .string(to)]
    if let window {
      range["window"] = [
        "id": .string(window.id), "startsAt": .string(UsageFormat.date(window.span.from).ISO8601Format()),
        "resetsAt": .string(UsageFormat.date(window.span.to).ISO8601Format()),
      ]
    }
    var totals = fields(board.parts)
    totals["activeDays"] = .int(board.activeDays)
    totals["days"] = .int(board.dayCount)
    let (hourly, points) = points
    let kinds = [
      ("cacheRead", board.parts.cacheRead), ("cacheWrite", board.parts.cacheWrite), ("input", board.parts.input),
      ("output", board.parts.output), ("reasoning", board.parts.reasoning),
    ]
    let payload: JSONObject = [
      "schemaVersion": 1, "exportedAt": .string(Date.now.ISO8601Format()),
      "timezone": .string(TimeZone.current.identifier), "pricesAsOf": .string(page.summary.pricesAsOf),
      "filters": [
        "host": .string(place), "scope": .string(scope.rawValue), "metric": .string(metric.rawValue),
        "agent": focus.map { .string($0.agentId) } ?? .null, "model": board.ask.model.map(JSONValue.string) ?? .null,
        "project": board.ask.project.map(JSONValue.string) ?? .null, "range": .object(range),
      ],
      "totals": .object(totals),
      "breakdowns": [
        "models": entries(models), "projects": entries(projects), "agents": entries(agents),
        "tokenTypes": .array(
          kinds.map { kind, tokens in
            [
              "type": .string(kind), "tokens": .int(tokens),
              "share": .double(Self.rounded(Double(tokens) / Double(max(1, board.parts.total)), 4)),
            ]
          }),
      ],
      "series": [
        "unit": .string(hourly ? "hour" : "day"),
        "points": .array(
          points.map { point in
            var entry = fields(point.parts)
            entry["at"] = .string(hourly ? Self.hour(point.day) : Self.day(point.day))
            entry["timestamp"] = .double(point.day)
            return .object(entry)
          }),
      ],
      "timeOfDay": .array(
        (0..<24).map { hour in
          let parts = page.summary.clock.filter { $0.hour == hour }.reduce(into: TokenParts()) { $0.add($1.parts) }
          return [
            "hour": .int(hour), "tokens": .int(parts.total), "requests": .int(parts.requests),
            "turns": .int(parts.turns), "estimatedCostUsd": money(parts.cost),
          ]
        }),
    ]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(JSONValue.object(payload))
  }

  /// Hands a file to the system's share sheet, from the window's top.
  static func share(_ file: URL) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard let window = scene?.keyWindow, var top = window.rootViewController else { return }
    while let next = top.presentedViewController { top = next }
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = window
    sheet.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.maxX - 40, y: 320, width: 1, height: 1)
    top.present(sheet, animated: true)
  }
}
