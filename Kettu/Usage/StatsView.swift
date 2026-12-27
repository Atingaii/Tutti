import KettuKit
import SwiftUI

/// The statistics under the range bar: the four figures, the trend, the breakdown, the activity
/// and the hours of the day.
struct StatsView: View {
  let model: UsagePageModel
  let hosts: [HostModel]
  @Environment(AppModel.self) private var app

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      if let progress = model.importing {
        UsageImporting(progress: progress, logs: model.status?.logs ?? [], names: UsageNames(hosts: hosts))
      }
      if let board = model.board, !(model.isImporting && board.empty) {
        if board.empty {
          empty(board)
        } else {
          Group {
            UsageFigureGrid(board: board, metric: model.metric) { model.choose(metric: $0) }
            UsageTrendCard(board: board, rangeText: rangeText(board))
            UsageBreakdownCard(
              board: board, group: Binding(get: { model.group }, set: { model.group = $0 }), drill: drill)
            UsageActivityCard(board: board)
            if let hours = board.hours {
              UsageHoursCard(hours: hours, board: board, rangeText: periodText(board))
            }
          }
          .opacity(model.behind ? 0.5 : 1)
          .animation(.easeOut(duration: 0.15), value: model.behind)
          UsageEndNote(text: Text(verbatim: note(board)))
        }
      } else if model.error == nil, hosts.contains(where: \.mayAnswer) {
        UsageWaiting()
      } else {
        UsageNothing(
          icon: .chartLine, title: model.error == nil ? Text("No computer is online") : Text("Couldn’t read usage"),
          note: model.error.map { Text(verbatim: $0) } ?? Text("Usage shows here once one of them is back.")
        ) {
          if model.error != nil { UsageAction(title: Text("Try again")) { model.load() } }
        }
      }
    }
  }

  // MARK: Nothing to show

  @ViewBuilder private func empty(_ board: UsageBoard) -> some View {
    let never = board.first == nil && board.ask.plain && model.focus == nil
    if never {
      let off = hosts.first { $0.state.isConnected && model.status?.fromComputer == false }
      UsageNothing(
        icon: .chartLine, title: Text("No usage yet"),
        note: off.map { host in
          Text(
            "Tutti counts the tokens of every turn it runs from now on. To include what the agents used before, and in a terminal, count from their logs on \(host.displayName)."
          )
        } ?? Text("Tutti counts the tokens of every turn it runs from now on.")
      ) {
        if let off { UsageCountLogs(host: off, model: model) }
      }
    } else {
      UsageNothing(
        icon: .chartLine, title: Text("No usage in this range"),
        note: Text("Pick a longer range, or take a filter off."))
    }
  }

  // MARK: Drill

  private func drill(_ group: UsageGroup, _ row: UsageBoard.Row) {
    switch group {
    case .model: model.choose(model: row.id)
    case .project: model.choose(project: row.id)
    case .agent:
      model.choose(focus: row.on ? nil : UsageFocus.agent(row.id, name: row.name ?? row.id, hosts: hosts))
    case .type: break
    }
  }

  // MARK: Words

  /// The dates the trend covers.
  private func rangeText(_ board: UsageBoard) -> String {
    // The note above says a window's hours; the days are enough here.
    if let window = model.window {
      let (from, to) = (UsageFormat.date(window.span.from), UsageFormat.date(window.span.to))
      return Calendar.current.isDate(from, inSameDayAs: to)
        ? UsageWindowNote.text(window.span)
        : "\(UsageFormat.day(window.span.from)) – \(UsageFormat.day(window.span.to))"
    }
    if board.dayCount <= 1 {
      return board.current
        ? String(localized: "Today, \(UsageFormat.day(board.range.from))") : UsageFormat.weekdayDay(board.range.from)
    }
    return UsageWords.span(board.range, board.calendar)
  }

  /// The range by name: "Last 30 days".
  private func periodText(_ board: UsageBoard) -> String {
    if let window = model.window { return window.name }
    switch board.ask.range {
    case .days(1) where board.current: return String(localized: "Today")
    case .days(let n): return String(localized: "Last \(n) days")
    case .all: return String(localized: "All time")
    case .custom: return UsageWords.span(board.range, board.calendar)
    }
  }

  private func note(_ board: UsageBoard) -> String {
    var parts: [String] = []
    let day = board.pricesAsOf.split(separator: "-").compactMap { Int($0) }
    if day.count == 3,
      let date = Calendar.current.date(from: DateComponents(year: day[0], month: day[1], day: day[2]))
    {
      parts.append(
        String(
          localized: "Costs are estimates at API prices as of \(UsageFormat.day(date.timeIntervalSince1970 * 1000))."))
    } else {
      parts.append(String(localized: "Costs are estimates at API prices."))
    }
    let names = UsageNames(hosts: hosts)
    let logs = names.order.filter { board.sources[$0] == .log }.map(names.agentName)
    if board.ask.scope == .kettu {
      parts.append(String(localized: "Only turns run in Tutti."))
    } else if !logs.isEmpty {
      parts.append(
        logs.count < board.sources.count
          ? String(
            localized: "\(logs.formatted(.list(type: .and))) from their own logs, the others from Tutti’s record.")
          : String(localized: "\(logs.formatted(.list(type: .and))) from their own logs."))
    }
    if !model.missing.isEmpty {
      parts.append(String(localized: "Not counted, because offline: \(model.missing.formatted(.list(type: .and)))."))
    }
    let zone = board.calendar.calendar.timeZone
    if let name = zone.localizedName(for: .generic, locale: .current) {
      parts.append(String(localized: "Times in \(name)."))
    }
    return parts.joined(separator: " ")
  }
}

extension UsageFocus {
  /// One agent on every computer that has it.
  static func agent(_ id: String, name: String, hosts: [HostModel]) -> UsageFocus {
    UsageFocus(
      agentId: id, name: name,
      tier: hosts.lazy.flatMap(\.agents).first { $0.id == id }?.account?.planTier, card: nil,
      places: Dictionary(hosts.map { ($0.id, [id]) }, uniquingKeysWith: { first, _ in first }))
  }

  /// The agents signed in to one account.
  static func account(_ card: PlanCard, name: String) -> UsageFocus {
    var places: [String: Set<String>] = [:]
    for place in card.places { places[place.hostId, default: []].insert(place.agentId) }
    return UsageFocus(agentId: card.agentId, name: name, tier: card.tier, card: card.key, places: places)
  }
}

/// Turns on counting from the logs of a computer that only keeps Kettu's own record.
private struct UsageCountLogs: View {
  let host: HostModel
  let model: UsagePageModel
  @State private var busy = false

  var body: some View {
    UsageAction(title: Text("Count usage on \(host.displayName)"), busy: busy) {
      Task {
        busy = true
        await model.countLogs(on: host)
        busy = false
      }
    }
  }
}

// MARK: Tools

/// The ranges in one bar and the dates beside them, which stay at the top while the page scrolls.
struct UsageRangeBar: View {
  let model: UsagePageModel
  let dates: () -> Void

  var body: some View {
    let custom = if case .custom = model.range, model.window == nil { true } else { false }
    HStack(spacing: 8) {
      Segmented(
        selection: Binding(
          get: { model.window == nil ? model.range : .custom(from: 0, to: 0) }, set: { model.choose(range: $0) }),
        options: UsageRange.segments, height: 34
      ) { Text(verbatim: UsageWords.segment($0)) }
      // Six ranges share one line, so they stop growing before the words are cut.
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      Button(action: dates) {
        Image(icon: .calendar).font(Typography.icon(19))
          .foregroundStyle(custom ? Palette.primaryInk : Palette.ink2)
          .frame(width: 38, height: 38)
          .background(custom ? Palette.primaryBg : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          .overlay {
            if !custom {
              RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 1)
            }
          }
          .padding(.vertical, 3)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Choose dates"))
      .accessibilityAddTraits(custom ? .isSelected : [])
      .accessibilityIdentifier("usage-dates")
    }
    .padding(.bottom, 4)
  }
}

/// Which agents and which record, a chosen account's window, the export and the filters that a
/// tap in the breakdown set.
struct UsageTools: View {
  let model: UsagePageModel
  let hosts: [HostModel]
  /// The chosen account's windows under way.
  let windows: [UsageWindow]
  let export: (UsageExport.Format) -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
    return VStack(alignment: .leading, spacing: 0) {
      layout {
        if let focus = model.focus {
          UsageChip {
            model.choose(focus: nil)
          } label: {
            AgentMark(focus.agentId, size: 15)
            Text(verbatim: focus.name).fontWeight(.medium)
            if let tier = focus.tier { Text(verbatim: tier).opacity(0.75) }
          }
          .layoutPriority(1)
          if !windows.isEmpty { windowPick }
        } else {
          agentPick
          scopePick
        }
        Spacer(minLength: 0)
        PopButton {
          UsageExport.Format.allCases.map { format in
            .row(format.name, icon: format.icon, value: format.note) { export(format) }
          }
        } label: {
          Image(icon: .download).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .padding(.trailing, -12)
        .disabled(model.board?.empty != false)
        .opacity(model.board?.empty != false ? 0.35 : 1)
        .accessibilityLabel(Text("Export"))
        .accessibilityIdentifier("usage-export")
      }
      .buttonStyle(.plain)
      if let window = model.window { UsageWindowNote(window: window) }
      if model.modelFilter != nil || model.projectFilter != nil { drills }
    }
    .padding(.bottom, 4)
  }

  private var agentPick: some View {
    PopButton {
      let names = UsageNames(hosts: hosts)
      let used = Set(model.used.values.flatMap(\.self))
      let ids = names.order.filter(used.contains) + used.subtracting(names.order).sorted()
      return [.row(String(localized: "All agents"), icon: .layers, on: true) {}, .line]
        + ids.map { id in
          let focus = UsageFocus.agent(id, name: names.agentName(id), hosts: hosts)
          return .row(focus.name, art: AgentMark(id, size: 18), value: focus.tier) { model.choose(focus: focus) }
        }
    } label: {
      UsagePick(icon: .filter, text: Text("All agents"))
    }
    .accessibilityIdentifier("usage-agents")
  }

  @ViewBuilder private var scopePick: some View {
    if model.status?.fromComputer == true || model.scope == .kettu {
      PopButton {
        [
          .row(String(localized: "Logs + Tutti"), icon: .databaseCylinder, on: model.scope == .computer) {
            model.choose(scope: .computer)
          },
          .row(String(localized: "Tutti only"), icon: .bot, on: model.scope == .kettu) { model.choose(scope: .kettu) },
        ]
      } label: {
        UsagePick(icon: .databaseCylinder, text: model.scope == .kettu ? Text("Tutti only") : Text("Logs + Tutti"))
      }
      .accessibilityIdentifier("usage-source")
    }
  }

  private var windowPick: some View {
    PopButton {
      windows.map { window in
        .row(window.name, icon: .timer, on: model.window?.id == window.id) { model.choose(window: window) }
      }
        + (model.window == nil
          ? []
          : [.line, .row(String(localized: "Back to 30 days"), icon: .calendar) { model.choose(window: nil) }])
    } label: {
      UsagePick(icon: .timer, text: model.window.map { Text(verbatim: $0.name) } ?? Text("Plan window"))
    }
    .accessibilityIdentifier("usage-window")
  }

  private var drills: some View {
    UsageWrap(spacing: 8) {
      if let id = model.modelFilter {
        UsageChip {
          model.choose(model: id)
        } label: {
          Text("Model")
          Text(verbatim: id.isEmpty ? String(localized: "Unknown model") : id).fontWeight(.medium)
        }
      }
      if let path = model.projectFilter {
        UsageChip {
          model.choose(project: path)
        } label: {
          Text("Project")
          Text(verbatim: path.isEmpty ? String(localized: "No project") : UsageNames(hosts: hosts).projectName(path))
            .fontWeight(.medium)
        }
      }
    }
    .padding(.bottom, 6)
  }
}

/// When the chosen plan window started and when it resets.
struct UsageWindowNote: View {
  let window: UsageWindow

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: .info).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      Text("\(Self.text(window.span)) (reset)").font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
    }
    .padding(.bottom, 10)
    .accessibilityElement(children: .combine)
  }

  /// "Today 5:05 – 10:05", "Thu, Dec 17, 21:00 – Thu, Dec 24, 21:00".
  static func text(_ span: DayRange) -> String {
    let (from, to) = (UsageFormat.date(span.from), UsageFormat.date(span.to))
    let calendar = Calendar.current
    if calendar.isDate(from, inSameDayAs: to) {
      let hours = "\(UsageFormat.clock(span.from)) – \(UsageFormat.clock(span.to))"
      return calendar.isDateInToday(from) ? String(localized: "Today \(hours)") : hours
    }
    return
      "\(UsageFormat.weekdayDay(span.from)), \(UsageFormat.clock(span.from)) – \(UsageFormat.weekdayDay(span.to)), \(UsageFormat.clock(span.to))"
  }
}

/// Chips in a row that go on to the next line.
struct UsageWrap: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(proposal.width ?? .infinity, subviews)
    return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height })
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in rows(bounds.width, subviews) {
      var x = bounds.minX
      for (index, size) in row.items {
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
        x += size.width + spacing
      }
      y += row.height
    }
  }

  private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(
    items: [(Int, CGSize)], width: CGFloat, height: CGFloat
  )] {
    var rows: [(items: [(Int, CGSize)], width: CGFloat, height: CGFloat)] = []
    for (index, subview) in subviews.enumerated() {
      var size = subview.sizeThatFits(.unspecified)
      size.width = min(size.width, width)
      if let last = rows.last, last.width + spacing + size.width <= width {
        rows[rows.count - 1].items.append((index, size))
        rows[rows.count - 1].width += spacing + size.width
        rows[rows.count - 1].height = max(last.height, size.height)
      } else {
        rows.append(([(index, size)], size.width, size.height))
      }
    }
    return rows
  }
}

// MARK: Figures

/// Tokens, requests and cost, which choose what every chart counts, and the share from the cache.
struct UsageFigureGrid: View {
  let board: UsageBoard
  let metric: UsageMetric
  let choose: (UsageMetric) -> Void
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .title2) private var savedHeight: CGFloat = 24
  /// The bar a finger reads on each card.
  @State private var read: [UsageMetric: Int] = [:]
  @State private var width: CGFloat = 0

  var body: some View {
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
    LazyVGrid(columns: columns, spacing: 8) {
      ForEach(UsageMetric.allCases, id: \.self) { figure($0) }
      cache
    }
    .padding(.bottom, 8)
    .sensoryFeedback(.selection, trigger: metric)
  }

  private func figure(_ its: UsageMetric) -> some View {
    let on = its == metric
    let figure = board.figures[its]
    let bars = figure?.spark ?? []
    let bar = read[its].flatMap { bars.indices.contains($0) ? bars[$0] : nil }
    let kind = its.kind(board.ask.scope)
    return Button {
      // Lifting the finger that read a bar is not a tap on the card.
      if bar == nil { choose(its) }
    } label: {
      UsageFigureBox(icon: icon(its), name: name(its), on: on, change: figure?.change) {
        value((bar?.value ?? figure?.value).map { UsageWords.value($0, kind) } ?? "–")
        Spacer(minLength: 6)
        UsageSpark(values: bars.map(\.value), current: board.current, height: 34, read: read[its])
        (bar.map { Text(verbatim: UsageWords.bar($0, board.calendar)) } ?? line(its)).modifier(FigureLine())
      }
    }
    .buttonStyle(.plain)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .usageReading(Binding(get: { read[its] }, set: { read[its] = $0 }), count: bars.count, width: width)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }

  private func icon(_ metric: UsageMetric) -> ImageResource {
    switch metric {
    case .tokens: .activity
    case .requests: .external
    case .cost: .money
    }
  }

  private func name(_ metric: UsageMetric) -> Text {
    switch metric.kind(board.ask.scope) {
    case .tokens: Text("Tokens")
    case .requests: Text("Requests")
    case .turns: Text("Turns")
    case .cost: Text("Est. cost")
    }
  }

  private func value(_ text: String) -> some View {
    Text(verbatim: text).font(Typography.scaled(26, .semibold, relativeTo: .title2)).tracking(-0.78)
      .monospacedDigit().foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.6)
  }

  private func line(_ metric: UsageMetric) -> Text {
    let units = Double(board.units)
    let tokens = Double(board.parts.total)
    let requests = board.figures[.requests]?.value ?? 0
    switch metric {
    case .tokens:
      let each = Text.figure(UsageFormat.tokenFigure(tokens / units))
      return board.hourly
        ? Text("\(each) an hour") : Text("\(each) a day · \(board.activeDays)/\(board.dayCount) days")
    case .requests:
      let each = Text.figure(UsageFormat.figure(requests / units))
      let size = Text.figure(UsageFormat.tokenFigure(requests > 0 ? tokens / requests : 0))
      return board.hourly ? Text("\(each) an hour · \(size) each") : Text("\(each) a day · \(size) each")
    case .cost:
      guard let cost = board.parts.cost, requests > 0 else { return Text("No prices known") }
      let each = Text.figure(UsageFormat.usd(cost / requests))
      return board.ask.scope == .kettu ? Text("\(each) a turn") : Text("\(each) a request")
    }
  }

  // MARK: Cache

  private var cache: some View {
    let parts = board.parts
    let share = parts.total > 0 ? Double(parts.cacheRead) / Double(parts.total) : 0
    let kinds = [parts.cacheRead, parts.cacheWrite, parts.input, parts.output, parts.reasoning]
    return UsageFigureBox(icon: .databaseCylinder, name: Text("From cache"), on: false, change: nil) {
      HStack(alignment: .lastTextBaseline, spacing: 6) {
        value(UsageFormat.percent(share))
        Spacer(minLength: 0)
        if parts.cacheSaved >= 0.01 {
          // It stands on the number's line without pushing it down.
          Text("\(UsageFormat.usdShort(parts.cacheSaved))\nsaved")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption)).tracking(-0.25)
            .foregroundStyle(Palette.success).multilineTextAlignment(.trailing)
            .lineLimit(2).fixedSize().frame(height: savedHeight, alignment: .bottom)
        }
      }
      Spacer(minLength: 6)
      HStack(spacing: 4) {
        ForEach([2, 3, 4], id: \.self) { index in
          if index > 2 { Spacer(minLength: 0) }
          HStack(spacing: 3) {
            dot(index)
            Text(verbatim: UsageWords.part(index))
          }
        }
      }
      .font(Typography.scaled(11, relativeTo: .caption2)).tracking(-0.22).foregroundStyle(Palette.ink3)
      .lineLimit(1).minimumScaleFactor(0.75)
      UsageMixBar(values: kinds.map(Double.init)).padding(.top, 7)
      HStack(spacing: 4) {
        dot(0)
        Text("\(Text.figure(UsageFormat.tokenFigure(Double(parts.cacheRead)))) read")
        if parts.cacheWrite > 0 {
          dot(1).padding(.leading, 5)
          Text("\(Text.figure(UsageFormat.tokenFigure(Double(parts.cacheWrite)))) write")
        }
      }
      .modifier(FigureLine())
    }
    .accessibilityElement(children: .combine)
  }

  private func dot(_ index: Int) -> some View {
    RoundedRectangle(cornerRadius: 2).fill(Palette.usagePart(index)).frame(width: 6, height: 6)
      .accessibilityHidden(true)
  }
}

private struct FigureLine: ViewModifier {
  func body(content: Content) -> some View {
    content.font(Typography.scaled(12.5, relativeTo: .caption)).tracking(-0.19).monospacedDigit()
      .foregroundStyle(Palette.ink3).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 9)
  }
}

private struct UsageFigureBox<Content: View>: View {
  let icon: ImageResource
  let name: Text
  let on: Bool
  let change: Double?
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Image(icon: icon).font(Typography.icon(15)).foregroundStyle(on ? Palette.ink : Palette.faint)
        name.font(Typography.scaled(13.5, relativeTo: .footnote)).tracking(-0.14)
          .foregroundStyle(on ? Palette.ink : Palette.ink3)
        Spacer(minLength: 0)
        if let change {
          Text(verbatim: Self.change(change)).font(Typography.scaled(12.5, relativeTo: .caption)).monospacedDigit()
            .foregroundStyle(Palette.ink2)
        }
      }
      .lineLimit(1).minimumScaleFactor(0.8)
      .frame(minHeight: 18)
      .padding(.bottom, 4)
      content
    }
    .padding(.horizontal, 14).padding(.vertical, 12)
    .frame(maxWidth: .infinity, minHeight: 152, maxHeight: .infinity, alignment: .topLeading)
    .background(on ? Palette.subtle : .clear, in: shape)
    .overlay { if !on { shape.strokeBorder(Palette.line, lineWidth: 1) } }
    .contentShape(shape)
  }

  /// "+42%", "−5%"; more than tenfold reads as how many times.
  private static func change(_ change: Double) -> String {
    let percent = (change * 100).rounded()
    if percent >= 1000 { return "×\((change + 1).formatted(.number.precision(.fractionLength(0))))" }
    return (percent < 0 ? "−" : "+") + UsageFormat.wholePercent(abs(percent))
  }
}

/// The kinds of token as one bar.
struct UsageMixBar: View {
  let values: [Double]

  var body: some View {
    Canvas { context, size in
      let shown = values.enumerated().filter { $0.element > 0 }
      let total = shown.reduce(0) { $0 + $1.element }
      guard total > 0 else { return }
      let gap: CGFloat = 1.5
      let room = size.width - gap * CGFloat(shown.count - 1) - 2 * CGFloat(shown.count)
      context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3))
      var x: CGFloat = 0
      for (index, value) in shown {
        let width = 2 + max(0, room) * CGFloat(value / total)
        context.fill(
          Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(Palette.usagePart(index)))
        x += width + gap
      }
    }
    .frame(height: 8)
    .accessibilityHidden(true)
  }
}

// MARK: While it reads

/// The first read of the agents' logs: how far it has come, and from when each agent's go back.
struct UsageImporting: View {
  let progress: ScanProgress
  let logs: [UsageLogStatus]
  let names: UsageNames

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Reading the agents’ logs: \(progress.doneFiles) of \(progress.files)")
        .font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).tracking(-0.22).monospacedDigit()
        .foregroundStyle(Palette.ink).frame(minHeight: 22)
      let share = Double(min(max(0, progress.doneBytes), max(progress.bytes, 1))) / Double(max(progress.bytes, 1))
      GeometryReader { proxy in
        Capsule().fill(Palette.control.opacity(0.18))
          .overlay(alignment: .leading) { Capsule().fill(Palette.control).frame(width: proxy.size.width * share) }
      }
      .frame(height: 6)
      .padding(.vertical, 10)
      .animation(.easeOut(duration: 0.3), value: share)
      .accessibilityHidden(true)
      Text(verbatim: since).font(Typography.scaled(13.5, relativeTo: .footnote)).lineSpacing(3)
        .foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 16).padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .padding(.bottom, 8)
    .accessibilityElement(children: .combine)
  }

  private var since: String {
    var seen: Set<String> = []
    let found = logs.compactMap { log in log.first.map { (names.agentName(log.agentId), $0) } }
      .filter { seen.insert($0.0).inserted }
    guard let earliest = found.map(\.1).min() else {
      return String(localized: "The page fills in when the logs are read.")
    }
    let agents = found.map(\.0).formatted(.list(type: .and))
    return String(
      localized: "\(agents), since \(UsageFormat.day(earliest)). The page fills in when the logs are read.")
  }
}

/// The figures and the trend before the first answer.
struct UsageWaiting: View {
  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
      ForEach(0..<4, id: \.self) { _ in
        VStack(alignment: .leading) {
          UsagePulse(width: 58)
          Spacer(minLength: 0)
          UsagePulse(width: 92, height: 24)
          Spacer(minLength: 0)
          UsagePulse(height: 32)
          Spacer(minLength: 0)
          UsagePulse(width: 112)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(height: 152)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
      }
    }
    .padding(.bottom, 8)
    VStack(alignment: .leading, spacing: 18) {
      UsagePulse(width: 110)
      UsagePulse(height: 150, radius: 8)
    }
    .padding(14)
    .background(Palette.usageWell, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement()
    .accessibilityLabel(Text("Reading…"))
  }
}
