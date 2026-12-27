import KettuKit
import SwiftUI

/// The panel's Requests: every request the session made to its model, by turn, read from the
/// agent's own record. The totals and the system prompt come first; a row opens what it sent and
/// received, its tokens and its raw records. Earlier turns load as the list is scrolled up.
struct RequestsPage: View {
  let session: SessionModel
  @State private var overview: ModelRequestsOverview?
  @State private var turns: [RequestTurn] = []
  @State private var source: RequestsSource?
  @State private var before: String?
  @State private var state: Loaded = .loading
  @State private var loadingOlder = false
  /// The user scrolled, so reaching the top loads the turns before.
  @State private var scrolled = false
  @State private var openId: String?

  private enum Loaded: Equatable {
    case loading, shown, unavailable
    case failed(String)
  }

  private var host: HostModel { session.host }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        switch state {
        case .loading:
          ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        case .unavailable:
          PanelEmpty(
            icon: .activity, title: Text("Not available for this agent yet"),
            detail: Text("Tutti can't read this agent's record of its sessions yet."))
        case .failed(let message):
          PanelEmpty(icon: .activity, title: Text("Couldn't read the requests"), detail: Text(message)) {
            Button("Retry") { Task { await load() } }
          }
        case .shown:
          content
        }
      }
      .padding(.bottom, 24)
    }
    .onScrollPhaseChange { _, phase in
      if phase == .interacting { scrolled = true }
    }
    .panelPage(Text("Requests"), subtitle: subtitle)
    .task { await load() }
  }

  private var subtitle: String? {
    guard let count = overview?.requests ?? (state == .shown ? turns.reduce(0) { $0 + $1.requests.count } : nil)
    else { return nil }
    return String(localized: "\(count) requests")
  }

  @ViewBuilder private var content: some View {
    if let source {
      Text("Read from \(Self.sourceName(source)).")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
    totals
    if let system = overview?.system { systemRow(system) }
    if turns.isEmpty {
      PanelEmpty(
        icon: .activity, title: Text("No requests yet"),
        detail: Text("Each request to the model shows here once the session sends its first message."))
    } else {
      olderLine
      // One stack per turn: an agent that reports by turn gives its one request the turn's id.
      ForEach(Array(turns.enumerated()), id: \.element.id) { index, turn in
        VStack(alignment: .leading, spacing: 0) {
          turnHead(turn)
          if index == 0 { columns }
          ForEach(turn.requests) { request in
            row(request)
            if openId == request.id {
              RequestDetail(session: session, request: request, source: source ?? "")
            }
          }
        }
      }
    }
  }

  // MARK: Totals and system

  private var totals: some View {
    let tokens = overview?.tokens
    let cells: [(Text, String?, Bool)] = [
      (Text("Requests"), overview?.requests.map { $0.formatted() }, false),
      (Text("Input"), tokens?.inputTotal.map(Self.tokens), false),
      (Text("Cached"), tokens?.cacheRead.map(Self.tokens), false),
      (Text("Output"), tokens?.output.map(Self.tokens), false),
      (Text("Cost"), overview?.costUsd.map { $0.formatted(.currency(code: "USD")) }, true),
    ]
    return HStack(spacing: 0) {
      ForEach(cells.indices, id: \.self) { index in
        let cell = cells[index]
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 3) {
            cell.0
            if cell.2 {
              Text(verbatim: "API").font(Typography.scaled(10.5, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.faint)
            }
          }
          .font(Typography.scaled(11.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          Text(verbatim: cell.1 ?? "\u{2014}")
            .font(Typography.scaled(16, .semibold, relativeTo: .headline))
            .tracking(-0.3)
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .overlay(alignment: .leading) {
          if index > 0 { Rectangle().fill(Palette.line).frame(width: 0.5) }
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.horizontal, 6)
    .padding(.top, 12)
    .padding(.bottom, 11)
    .kitCard()
    .padding(.horizontal, 16)
  }

  private func systemRow(_ system: RequestsSystem) -> some View {
    NavigationLink {
      RequestsSystemPage(system: system, source: source ?? "")
    } label: {
      HStack(spacing: 11) {
        Tile(icon: .doc, size: .small, white: true)
        VStack(alignment: .leading, spacing: 1) {
          Text(system.kind == "instructions" ? "Instructions" : "System prompt and tools")
            .font(Typography.scaled(15.5, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
          Text(Self.systemLine(system))
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
        Spacer(minLength: 0)
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
      }
      .padding(.leading, 13)
      .padding(.trailing, 12)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .kitCard(padding: 0)
    .padding(.horizontal, 16)
    .padding(.top, 10)
  }

  private static func systemLine(_ system: RequestsSystem) -> String {
    let chars = system.blocks.reduce(0) { $0 + $1.chars }
    let tools = system.toolCount ?? system.groups.reduce(0) { $0 + $1.tools.count }
    return String(localized: "\(system.blocks.count) blocks · \(compact(chars)) chars · \(tools) tools")
  }

  // MARK: Turns

  @ViewBuilder private var olderLine: some View {
    Group {
      if before == nil {
        Text("The session starts here")
      } else if loadingOlder {
        Text("Loading earlier turns…")
      } else {
        Button("Earlier turns load as you scroll up") { Task { await loadOlder() } }
          .buttonStyle(.plain)
          .onAppear { if scrolled { Task { await loadOlder() } } }
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .frame(maxWidth: .infinity)
    .padding(.top, 16)
  }

  private func turnHead(_ turn: RequestTurn) -> some View {
    let index = turn.index ?? overview?.turns?[turn.id]
    let took = Self.took(turn)
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      Group {
        if let index {
          Text("Turn \(index)")
        } else if let start = turn.startedAt {
          Text("Turn at \(Date(timeIntervalSince1970: start / 1000).formatted(date: .omitted, time: .shortened))")
        } else {
          Text("Earlier turn")
        }
      }
      .fontWeight(.semibold)
      .foregroundStyle(Palette.ink)
      .fixedSize()
      Text(turn.prompt.isEmpty ? "" : "You: \(turn.prompt)")
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(
        took.map { String(localized: "\(turn.requests.count) requests") + " \u{00B7} " + $0 }
          ?? String(localized: "\(turn.requests.count) requests")
      )
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .monospacedDigit()
      .fixedSize()
    }
    .font(Typography.scaled(13.5, relativeTo: .subheadline))
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 4)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private var columns: some View {
    // The labels keep one size and may run past their narrow columns.
    RequestColumns(
      time: Text(verbatim: ""), what: Text("Request"), input: Text("Input").fixedSize(),
      output: Text("Output").fixedSize(), cached: Text("Cached").fixedSize(), took: Text("Took").fixedSize()
    )
    .font(Typography.scaled(11, relativeTo: .caption))
    .foregroundStyle(Palette.faint)
    .frame(height: 22)
    .accessibilityHidden(true)
  }

  private func row(_ request: ModelRequest) -> some View {
    let hit = Self.hit(request.tokens)
    return Button {
      withAnimation(.snappy(duration: 0.25)) { openId = openId == request.id ? nil : request.id }
    } label: {
      RequestColumns(
        time: Text(verbatim: request.sentAt.map(Self.clock) ?? "")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3),
        what: RequestAction(request: request),
        input: Text(verbatim: request.tokens.inputTotal.map(Self.tokens) ?? "\u{2014}"),
        output: Text(
          verbatim: request.status == .running ? "\u{2026}" : request.tokens.output.map(Self.tokens) ?? "\u{2014}"),
        cached: Text(verbatim: hit.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "\u{2014}")
          .foregroundStyle(Self.hitColor(hit)),
        took: Text(verbatim: Self.took(request) ?? (request.status == .running ? "\u{2026}" : "\u{2014}"))
          .foregroundStyle(Palette.faint)
      )
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .monospacedDigit()
      .frame(height: 32)
      .background(openId == request.id ? Palette.hover : .clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(openId == request.id ? .isSelected : [])
  }

  // MARK: Reading

  private func load() async {
    state = .loading
    do {
      async let overview = host.client.modelRequestsOverview(session.id)
      guard let page = try await host.client.modelRequests(session.id) else {
        state = .unavailable
        return
      }
      self.overview = try? await overview
      source = page.source
      turns = page.turns
      before = page.before
      state = .shown
    } catch let error as HostRequestError where error.code == "unknown_method" {
      state = .unavailable
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  private func loadOlder() async {
    guard let cursor = before, !loadingOlder else { return }
    loadingOlder = true
    defer { loadingOlder = false }
    guard let page = try? await host.client.modelRequests(session.id, before: cursor) else { return }
    var older = page.turns
    // A turn that straddles the pages is one turn.
    if let last = older.last, let first = turns.first, last.id == first.id {
      older[older.count - 1].requests += first.requests
      turns.removeFirst()
    }
    turns = older + turns
    before = page.before
  }

  // MARK: Words

  static func sourceName(_ source: RequestsSource) -> String {
    switch source {
    case "claude": String(localized: "Claude Code's session file")
    case "codex": String(localized: "Codex's session file")
    case "opencode": String(localized: "OpenCode's session file")
    case "cline": String(localized: "Cline's session file")
    case "antigravity": String(localized: "Antigravity's session file")
    case "pi": String(localized: "Pi's session file")
    case "omp": String(localized: "OMP's session file")
    case "acp": String(localized: "messages since Tutti started")
    // Every source but `acp` is an agent's own record, also one a newer desktop adds.
    default: String(localized: "the agent's session file")
    }
  }

  /// `compact` for tokens: in the unit this device shows them in.
  static func tokens(_ count: Int) -> String {
    TokenUnitStore.shared.unit.text(Double(count)) { _ in compact(count) }
  }

  /// A count, compactly: "980", "41.6k", "1.91M".
  static func compact(_ count: Int) -> String {
    count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
  }

  /// The time a request was sent, on the 24-hour clock that logs use: "9:31:40".
  static func clock(_ ms: Double) -> String {
    Date(timeIntervalSince1970: ms / 1000).formatted(
      Date.VerbatimFormatStyle(
        format:
          "\(hour: .defaultDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
        timeZone: .current, calendar: .current))
  }

  /// The share of a request's input read from the cache.
  static func hit(_ tokens: RequestTokens) -> Double? {
    guard let read = tokens.cacheRead else { return nil }
    let all = (tokens.input ?? 0) + read + (tokens.cacheWrite ?? 0)
    return all > 0 ? Double(read) / Double(all) : nil
  }

  static func hitColor(_ hit: Double?) -> Color {
    guard let hit else { return Palette.ink2 }
    return hit >= 0.8 ? Palette.success : hit >= 0.4 ? Palette.warning : Palette.danger
  }

  static func took(_ request: ModelRequest) -> String? {
    guard let sent = request.sentAt, let ended = request.endedAt, ended >= sent else { return nil }
    let seconds = (ended - sent) / 1000
    return seconds < 10
      ? seconds.formatted(.number.precision(.fractionLength(1))) + "s" : Elapsed.text(seconds)
  }

  static func took(_ turn: RequestTurn) -> String? {
    guard let start = turn.startedAt ?? turn.requests.first?.sentAt,
      let end = turn.requests.compactMap(\.endedAt).max(), end >= start
    else { return nil }
    return Elapsed.text((end - start) / 1000)
  }
}

/// The columns of the requests table: the time, what it did, input, output, the share cached and
/// how long it took.
private struct RequestColumns<Time: View, What: View, Input: View, Output: View, Cached: View, Took: View>: View {
  let time: Time
  let what: What
  let input: Input
  let output: Output
  let cached: Cached
  let took: Took

  var body: some View {
    HStack(spacing: 7) {
      time.frame(width: 50, alignment: .leading)
      // What it did is cut short, never shrunk.
      what.minimumScaleFactor(1).frame(maxWidth: .infinity, alignment: .leading)
      input.frame(width: 40, alignment: .trailing)
      output.frame(width: 36, alignment: .trailing)
      cached.frame(width: 38, alignment: .trailing)
      took.frame(width: 28, alignment: .trailing)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .padding(.horizontal, 20)
  }
}

/// What a request did in one line: the icon of its main action, the words of its first tool
/// call or else its reply or thinking, and how many more calls it made.
private struct RequestAction: View {
  let request: ModelRequest

  var body: some View {
    let actions = request.actions
    let calls = actions.filter { $0.kind != "thinking" && $0.kind != "reply" }
    let main = calls.first ?? actions.first { $0.kind == "reply" } ?? actions.first
    let others = calls.dropFirst().reduce(0) { $0 + $1.count } + max(0, (calls.first?.count ?? 1) - 1)
    HStack(spacing: 6) {
      if request.status == .failed {
        Image(icon: .alert).font(Typography.icon(14)).foregroundStyle(Palette.dangerStrong)
      } else if let main {
        Image(icon: Self.icon(main.kind)).font(Typography.icon(14)).foregroundStyle(Palette.iconInk)
      }
      Group {
        if let main {
          switch main.kind {
          case "thinking": Text("Thinking (request part)")
          case "reply": Text("Reply")
          default: Text(verbatim: main.label)
          }
        } else {
          Text(request.status == .failed ? "Failed" : "\u{2026}")
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink)
      .lineLimit(1)
      if others > 0 {
        Text(verbatim: "+\(others)").font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.faint)
          .fixedSize()
      }
    }
  }

  static func icon(_ kind: String) -> ImageResource {
    switch kind {
    case "thinking": .think
    case "read": .fileView
    case "search": .search
    case "edit": .fileEdit
    case "run": .terminal
    case "web": .web
    case "agent": .bot
    case "reply": .reply
    default: .sparkles
    }
  }
}

/// An opened request: its model and parameters, its tokens as a bar, what it sent and received,
/// and its raw records with Show in full and Copy JSON.
private struct RequestDetail: View {
  let session: SessionModel
  let request: ModelRequest
  let source: RequestsSource
  @State private var raw: ModelRequestRaw?
  @State private var rawError: String?
  @State private var full = false
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      facts
      if let error = request.error {
        Label(error, image: .alert)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.dangerStrong)
          .padding(.top, 10)
      }
      tokenSplit
      label(Text("Sent this time"))
      if let kept = request.kept, let added = request.added {
        Text("\(kept.formatted()) kept from the request before, \(added.formatted()) added")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.bottom, 3)
      }
      if request.sent.isEmpty {
        none(Text("Nothing new"))
      } else {
        ForEach(request.sent.indices, id: \.self) { PartLine(part: request.sent[$0]) }
      }
      label(Text("Received"))
      if request.received.isEmpty {
        none(Text("Nothing yet"))
      } else {
        ForEach(request.received.indices, id: \.self) { PartLine(part: request.received[$0]) }
      }
      rawSection
    }
    .padding(12)
    .kitCard(padding: 0)
    .padding(.horizontal, 16)
    .padding(.top, 2)
    .padding(.bottom, 8)
    .task(id: full) { await readRaw() }
  }

  private var facts: some View {
    var items: [(String, String)] = []
    if let model = request.model { items.append((String(localized: "Model"), model)) }
    items += request.params.map { ($0.name, $0.value) }
    if let stop = request.stop { items.append((String(localized: "stop"), stop)) }
    return WrapLayout(spacing: 6) {
      ForEach(items.indices, id: \.self) { index in
        HStack(spacing: 4) {
          Text(verbatim: items[index].0).foregroundStyle(Palette.ink2)
          Text(verbatim: items[index].1).fontWeight(.medium).foregroundStyle(Palette.ink)
        }
        .font(Typography.pill)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(minHeight: 22)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      }
    }
  }

  private static let series: [Color] = [
    Color(hex: 0x14B8A6), Color(hex: 0xF59E0B), Color(hex: 0x2F6BFF), Color(hex: 0x8B5CF6),
  ]

  @ViewBuilder private var tokenSplit: some View {
    let tokens = request.tokens
    let parts: [(Text, Int?)] = [
      (Text("Cache read"), tokens.cacheRead), (Text("Cache write"), tokens.cacheWrite),
      (Text("New input"), tokens.input), (Text("Output"), tokens.output),
    ]
    let total = parts.reduce(0) { $0 + ($1.1 ?? 0) }
    if total > 0 {
      label(Text("Tokens"), end: Text("\(total.formatted()) in all"))
      GeometryReader { proxy in
        let shown = parts.indices.filter { (parts[$0].1 ?? 0) > 0 }
        let room = max(0, GeometrySafety.nonNegativeFinite(proxy.size.width) - CGFloat(max(0, shown.count - 1)) * 2)
        HStack(spacing: 2) {
          ForEach(shown, id: \.self) { index in
            Self.series[index].frame(width: max(3, room * CGFloat(parts[index].1 ?? 0) / CGFloat(total)))
          }
        }
      }
      .frame(height: 8)
      .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
      .accessibilityHidden(true)
      Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
        GridRow {
          legend(parts[0].0, parts[0].1, Self.series[0])
          legend(parts[1].0, parts[1].1, Self.series[1])
        }
        GridRow {
          legend(parts[2].0, parts[2].1, Self.series[2])
          legend(parts[3].0, parts[3].1, Self.series[3])
        }
      }
      .padding(.top, 9)
    }
  }

  private func legend(_ name: Text, _ value: Int?, _ color: Color) -> some View {
    HStack(spacing: 6) {
      RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(color).frame(width: 8, height: 8)
      name.foregroundStyle(Palette.ink2)
      Spacer(minLength: 4)
      Text(verbatim: value.map { $0.formatted() } ?? "\u{2014}").fontWeight(.medium).foregroundStyle(Palette.ink)
        .monospacedDigit()
    }
    .font(Typography.scaled(12.5, relativeTo: .footnote))
    .lineLimit(1)
    .frame(maxWidth: .infinity)
  }

  @ViewBuilder private var rawSection: some View {
    HStack(spacing: 8) {
      Text("Raw").font(Typography.scaled(12.5, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
      Spacer(minLength: 0)
      if raw?.folded == true, !full {
        Button("Show in full") { full = true }
          .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
      }
      Button {
        copy()
      } label: {
        Label(copied ? "Copied" : "Copy JSON", image: copied ? .check : .copy)
      }
      .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
      .disabled(raw == nil)
    }
    .padding(.top, 14)
    .padding(.bottom, 5)
    Group {
      if let raw {
        Text(verbatim: RawJSON.text(raw.records))
          .textSelection(.enabled)
          .lineLimit(full ? nil : 14)
      } else if let rawError {
        Text(rawError).foregroundStyle(Palette.dangerStrong)
      } else {
        Text("Reading…").foregroundStyle(Palette.ink3)
      }
    }
    .font(Typography.mono(11.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }

  private func label(_ text: Text, end: Text? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      text.fontWeight(.medium)
      Spacer(minLength: 0)
      end
    }
    .font(Typography.scaled(12.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.top, 14)
    .padding(.bottom, 5)
  }

  private func none(_ text: Text) -> some View {
    text.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
  }

  private func readRaw() async {
    do {
      raw = try await session.host.client.modelRequestRaw(session.id, raw: request.raw, full: full)
      rawError = nil
    } catch {
      rawError = error.localizedDescription
    }
  }

  /// Copies every record in full, reading them again when the shown ones are folded.
  private func copy() {
    Task {
      var records = raw
      if raw?.folded == true {
        records = try? await session.host.client.modelRequestRaw(session.id, raw: request.raw, full: true)
      }
      guard let records else { return }
      UIPasteboard.general.string = RawJSON.text(records.records)
      copied = true
      try? await Task.sleep(for: .seconds(1.5))
      copied = false
    }
  }
}

/// A line of what a request sent or received: its kind's icon, what it is, a preview and its size.
private struct PartLine: View {
  let part: ModelRequest.Part

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(
        part.error == true ? Palette.dangerStrong : Palette.iconInk)
      name.fontWeight(.medium).foregroundStyle(Palette.ink).fixedSize()
      Text(verbatim: part.preview).foregroundStyle(Palette.ink2).lineLimit(1).frame(
        maxWidth: .infinity, alignment: .leading)
      if let bytes = part.bytes, bytes > 0 {
        Text(verbatim: bytes.formatted(.byteCount(style: .file)))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
          .fixedSize()
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .subheadline))
    .frame(minHeight: 28)
  }

  private var name: Text {
    switch part.kind {
    case "tool-call", "attachment": Text(verbatim: part.label)
    case "prompt": Text("You")
    case "tool-result": Text("Tool result")
    case "thinking": Text("Thinking (request part)")
    case "text": Text("Reply")
    default: Text("Message (request part)")
    }
  }

  private var icon: ImageResource {
    switch part.kind {
    case "prompt": .user
    case "tool-result": .terminal
    case "attachment": .attach
    case "thinking": .think
    case "tool-call": .sparkles
    default: .message
    }
  }
}

/// What every request starts with: the system prompt's blocks and the tools by group.
private struct RequestsSystemPage: View {
  let system: RequestsSystem
  let source: RequestsSource

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        SectionTitle(
          text: system.kind == "instructions" ? Text("Instructions") : Text("System (request part)"),
          count: system.blocks.count
        ) { EmptyView() }
        .padding(.top, -10)
        ForEach(system.blocks.indices, id: \.self) { index in
          let block = system.blocks[index]
          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: block.preview)
              .font(Typography.mono(12, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(6)
            Text("\(RequestsPage.compact(block.chars)) chars")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(12)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .padding(.horizontal, 16)
          .padding(.bottom, 8)
        }
        ForEach(system.groups.indices, id: \.self) { index in
          let group = system.groups[index]
          SectionTitle(
            text: group.kind == "builtin"
              ? Text("Built-in") : group.kind == "mcp" ? Text("MCP · \(group.name)") : Text(verbatim: group.name),
            count: group.tools.count
          ) { EmptyView() }
          Text(verbatim: group.tools.joined(separator: ", "))
            .font(Typography.mono(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 20)
        }
      }
      .padding(.bottom, 24)
    }
    .panelPage(Text("System prompt and tools"), subtitle: RequestsPage.sourceName(source))
  }
}

/// The raw records as indented JSON: keys sorted, and a string folded by the host written as how
/// much it holds.
enum RawJSON {
  static func text(_ records: [JSONValue]) -> String {
    write(.array(records), indent: 0)
  }

  private static func write(_ value: JSONValue, indent: Int) -> String {
    let pad = String(repeating: "  ", count: indent)
    let inner = String(repeating: "  ", count: indent + 1)
    switch value {
    case .null: return "null"
    case .bool(let flag): return flag ? "true" : "false"
    case .int(let number): return String(number)
    case .double(let number): return number.formatted(.number.grouping(.never))
    case .string(let text): return quote(text)
    case .bytes(let data): return quote(data.base64EncodedString())
    case .array(let items):
      if items.isEmpty { return "[]" }
      return "[\n" + items.map { inner + write($0, indent: indent + 1) }.joined(separator: ",\n") + "\n" + pad + "]"
    case .object(let object):
      if let bytes = object["\u{0}folded"]?.intValue, object.count == 1 {
        return quote(String(localized: "… \(bytes.formatted(.byteCount(style: .file))) folded"))
      }
      if object.isEmpty { return "{}" }
      return "{\n"
        + object.keys.sorted().map { key in inner + quote(key) + ": " + write(object[key] ?? .null, indent: indent + 1)
        }
        .joined(separator: ",\n") + "\n" + pad + "}"
    }
  }

  private static func quote(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default:
        if scalar.value < 0x20 {
          out += String(format: "\\u%04x", scalar.value)
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    return out + "\""
  }
}
