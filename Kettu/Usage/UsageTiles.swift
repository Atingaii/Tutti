import KettuKit
import SwiftUI

/// The two cards on top, each its part's answer in short and the switch to it.
struct UsageTiles: View {
  let part: UsagePart
  let select: (UsagePart) -> Void
  let tile: UsageTile?
  let reading: Bool
  let quota: QuotaBoard
  let displayMode: PlanLimitDisplayMode
  @Environment(\.dynamicTypeSize) private var typeSize
  /// The day and the account a finger reads.
  @State private var day: Int?
  @State private var account: String?
  @State private var width: CGFloat = 0
  @State private var ringPlaces = RingPlaces()

  var body: some View {
    // Side by side as long as their words fit: without the icons in a narrow window, and one
    // under the other where the text is large for the width.
    ViewThatFits(in: .horizontal) {
      if !typeSize.isAccessibilitySize {
        HStack(alignment: .top, spacing: 8) { cards(icons: true, wraps: false) }.usageRoom(300)
        HStack(alignment: .top, spacing: 8) { cards(icons: false, wraps: true) }.usageRoom(240)
      }
      VStack(spacing: 8) { cards(icons: true, wraps: true) }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.top, 8)
    .padding(.bottom, 14)
    .sensoryFeedback(.selection, trigger: part)
  }

  @ViewBuilder private func cards(icons: Bool, wraps: Bool) -> some View {
    card(.stats, icon: icons ? .chartLine : nil, name: "Usage statistics") { stats }
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        width = $0
      }
      .usageReading($day, count: tile.map { $0.month > 0 ? $0.spark.count : 0 } ?? 0, width: width)
      .environment(\.tileWraps, wraps)
    card(.quota, icon: icons ? .speed : nil, name: "Plan quota") { plans }
      .coordinateSpace(.named(RingPlaces.space))
      .modifier(UsageReader(read: $account) { ringPlaces.nearest($0.x) })
      .environment(\.tileWraps, wraps)
  }

  private func card<Content: View>(
    _ its: UsagePart, icon: ImageResource?, name: LocalizedStringKey, @ViewBuilder content: () -> Content
  ) -> some View {
    let on = part == its
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    return Button {
      // Lifting the finger that read a bar is not a tap on the card.
      if day == nil, account == nil { select(its) }
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          if let icon {
            Image(icon: icon).font(Typography.icon(16)).foregroundStyle(on ? Palette.ink : Palette.faint)
          }
          Text(name).font(Typography.scaled(13.5, relativeTo: .footnote)).tracking(-0.14)
            .foregroundStyle(on ? Palette.ink : Palette.ink3).modifier(TileFit(least: 0.8))
        }
        .frame(minHeight: 18)
        content()
      }
      .padding(EdgeInsets(top: 13, leading: 14, bottom: 12, trailing: 14))
      .frame(maxWidth: .infinity, minHeight: 170, maxHeight: .infinity, alignment: .topLeading)
      .background(on ? Palette.subtle : .clear, in: shape)
      .overlay { if !on { shape.strokeBorder(Palette.line, lineWidth: 1) } }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }

  // MARK: Statistics

  @ViewBuilder private var stats: some View {
    if let tile, let day, tile.spark.indices.contains(day) {
      let bar = tile.spark[day]
      HStack(spacing: 8) {
        number(UsageFormat.tokenFigure(bar.value))
        Text(verbatim: UsageFormat.dayInTwo(bar.from)).modifier(TileWords())
      }
      .frame(minHeight: 34)
      .padding(.top, 8)
      (bar.value > 0 ? Text(verbatim: bar.cost.map(UsageFormat.usd) ?? " ") : Text("No usage")).modifier(TileFoot())
      Spacer(minLength: 8)
      UsageSpark(values: tile.spark.map(\.value), read: day)
    } else if let tile, tile.month > 0 || tile.today > 0 {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { today(tile, words: String(localized: "today’s\ntokens")) }
        VStack(alignment: .leading, spacing: 0) {
          today(tile, words: String(localized: "today’s\ntokens").replacing("\n", with: " "))
        }
      }
      .frame(minHeight: 34)
      .padding(.top, 8)
      Group {
        if let cost = tile.cost {
          Text(
            "30d \(Text.figure(UsageFormat.tokenFigure(Double(tile.month)))) · \(Text.figure(UsageFormat.usd(cost)))")
        } else {
          Text("30d \(Text.figure(UsageFormat.tokenFigure(Double(tile.month))))")
        }
      }
      .modifier(TileFoot())
      Spacer(minLength: 8)
      UsageSpark(values: tile.spark.map(\.value))
    } else {
      (reading ? Text("Reading the logs…") : Text("No usage yet"))
        .font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
        .frame(minHeight: 34)
        .padding(.top, 8)
      Text("Last 30 days").modifier(TileFoot())
      Spacer(minLength: 8)
      UsageSpark(values: Array(repeating: 0, count: 30), current: false)
    }
  }

  @ViewBuilder private func today(_ tile: UsageTile, words: String) -> some View {
    number(UsageFormat.tokenFigure(Double(tile.today)))
    Text(verbatim: words).modifier(TileWords())
  }

  /// A number whose unit is small: "105M". A script that puts more than a letter there keeps one
  /// size.
  private func number(_ text: String, color: Color = Palette.ink) -> some View {
    let unit = text.last.map { $0.isLetter ? String($0) : "" } ?? ""
    let digits = unit.isEmpty ? text : String(text.dropLast())
    let big = Text(verbatim: digits).font(Typography.scaled(29, .semibold, relativeTo: .title)).tracking(-1)
    let small = Text(verbatim: unit).font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
    return Text("\(big)\(small)").foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      .layoutPriority(1)
  }

  // MARK: Plan quota

  @ViewBuilder private var plans: some View {
    if let account, let ring = quota.rings.first(where: { $0.id == account }) {
      reading(ring)
    } else {
      summary
    }
    Spacer(minLength: 8)
    rings
  }

  /// The account under the finger: its tightest window, and what comes next for it.
  @ViewBuilder private func reading(_ ring: QuotaBoard.Ring) -> some View {
    let window = ring.rings.max { $0.percent < $1.percent }
    let color = window?.tone == .bad ? Palette.usageBad : window?.tone == .warn ? Palette.usageWarn : Palette.ink
    HStack(spacing: 8) {
      number(percent(ring), color: color)
      Text(
        verbatim: [ring.name, window.map { QuotaWindowRow.name($0.limit) }].compactMap(\.self).joined(separator: "\n")
      )
      .modifier(TileWords())
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(minHeight: 34)
    .padding(.top, 8)
    Text(verbatim: window.map { QuotaWindowRow.status($0, now: quota.now) } ?? " ").modifier(TileFoot())
  }

  @ViewBuilder private var summary: some View {
    Group {
      switch quota.summary {
      case .none:
        Text("No plan accounts").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
      case .reading:
        Text("Reading…").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
      case .unread:
        Text("Couldn't read").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2)
      case .used(let count, _, _):
        HStack(spacing: 8) {
          number("\(count)", color: Palette.usageBad)
          (count == 1 ? Text("window used up") : Text("windows used up")).modifier(TileWords())
        }
      case .early(let count, _):
        HStack(spacing: 8) {
          number("\(count)", color: Palette.usageWarn)
          (count == 1 ? Text("window will run out early") : Text("windows will run out early")).modifier(TileWords())
        }
      case .fine:
        Text("All good").font(Typography.scaled(22, .semibold, relativeTo: .title2)).tracking(-0.66)
          .foregroundStyle(Palette.ink).lineLimit(1)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(minHeight: 34)
    .padding(.top, 8)
    Group {
      switch quota.summary {
      case .none: Text("Sign in with a plan")
      case .reading, .unread: Text(verbatim: " ")
      case .used(_, let early, let next?) where early > 0:
        Text("\(Text.figure("\(early)")) early · resets in \(Text.figure(UsageFormat.left(next - quota.now)))")
      case .used(_, _, let next?), .early(_, let next?):
        Text("Resets in \(Text.figure(UsageFormat.left(next - quota.now)))")
      case .used, .early: Text(verbatim: " ")
      case .fine(let tightest?):
        Text("Tightest window \(Text.figure(UsageFormat.wholePercent(Double(tightest))))")
      case .fine: Text("No window has started")
      }
    }
    .modifier(TileFoot())
  }

  private var rings: some View {
    ViewThatFits(in: .horizontal) {
      ForEach([8, 6, 4, 3, 2], id: \.self) { count in
        if quota.rings.count > count {
          ringRow(Array(quota.rings.prefix(count - 1)), more: quota.rings.count - count + 1)
        } else {
          ringRow(quota.rings, more: 0)
        }
      }
    }
  }

  private func ringRow(_ rings: [QuotaBoard.Ring], more: Int) -> some View {
    HStack(alignment: .top, spacing: 5.6) {
      if rings.isEmpty {
        UsageRings(rings: [], mark: nil)
      }
      ForEach(rings) { ring in
        VStack(spacing: 2) {
          UsageRings(rings: ring.rings, mark: ring.agentId, showsRemaining: displayMode.showsRemaining)
          Text(verbatim: percent(ring)).font(Typography.scaled(11, relativeTo: .caption2)).monospacedDigit()
            .foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
        }
        .opacity(account != nil && account != ring.id ? 0.32 : ring.state == .failed ? 0.45 : 1)
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .named(RingPlaces.space)).midX
        } action: {
          ringPlaces.all[ring.id] = $0
        }
        .onDisappear { ringPlaces.all[ring.id] = nil }
      }
      if more > 0 {
        RingsMore(count: more)
      }
    }
    .accessibilityHidden(true)
  }

  private func percent(_ ring: QuotaBoard.Ring) -> String {
    if ring.rings.isEmpty { return ring.state == .reading ? "…" : "–" }
    let most = ring.rings.map(\.percent).max() ?? 0
    return "\(displayMode.shownPercent(usedPercent: most))%"
  }
}

/// Where the shown rings are in their tile, for the finger that reads them.
private final class RingPlaces {
  static let space = "quota tile"
  var all: [String: CGFloat] = [:]
  nonisolated init() {}

  func nearest(_ x: CGFloat) -> String? { all.min { abs($0.value - x) < abs($1.value - x) }?.key }
}

extension EnvironmentValues {
  /// A tile's words take another line rather than shrink.
  @Entry fileprivate var tileWraps = false
}

/// One line of a tile: a little smaller where it is just too long, or on to a second line.
private struct TileFit: ViewModifier {
  let least: CGFloat
  @Environment(\.tileWraps) private var wraps

  func body(content: Content) -> some View {
    content.lineLimit(wraps ? nil : 1).minimumScaleFactor(wraps ? 1 : least)
      .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: wraps)
  }
}

/// How many rings had no room. It takes a ring's width, or only its own in a narrow tile.
private struct RingsMore: View {
  let count: Int
  @Environment(\.tileWraps) private var wraps

  var body: some View {
    Text(verbatim: "+\(count)").font(Typography.scaled(12, .medium, relativeTo: .caption))
      .foregroundStyle(Palette.ink3).fixedSize().frame(minWidth: wraps ? 0 : 34, minHeight: 34)
  }
}

/// The two gray lines beside a tile's number.
private struct TileWords: ViewModifier {
  @Environment(\.tileWraps) private var wraps

  func body(content: Content) -> some View {
    content.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(wraps ? nil : 2).lineSpacing(-1)
      .minimumScaleFactor(wraps ? 1 : 0.8).multilineTextAlignment(.leading)
  }
}

private struct TileFoot: ViewModifier {
  func body(content: Content) -> some View {
    content.font(Typography.scaled(12.5, relativeTo: .caption)).tracking(-0.12).monospacedDigit()
      .foregroundStyle(Palette.ink3).modifier(TileFit(least: 0.75)).padding(.top, 4)
  }
}

/// An account's windows as rings around its agent's mark, the longest window outermost.
struct UsageRings: View {
  let rings: [QuotaWindow]
  let mark: String?
  var showsRemaining = false

  var body: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      let line: CGFloat = 3
      // Nothing signed in keeps both rings empty; an account that has not reported keeps one.
      let shown: [QuotaWindow?] =
        rings.isEmpty ? Array(repeating: nil, count: mark == nil ? 2 : 1) : rings.prefix(3).map { $0 }
      for (index, window) in shown.enumerated() {
        let radius = (size.width - line) / 2 - CGFloat(index) * 4.4
        guard radius > 3 else { break }
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        context.stroke(
          Path {
            $0.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
          },
          with: .color(Palette.ringTrack), style: style)
        guard let window else { continue }
        let share = Double(showsRemaining ? 100 - window.percent : window.percent) / 100
        guard share > 0 else { continue }
        context.stroke(
          Path {
            $0.addArc(
              center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(share, 1)),
              clockwise: false)
          }, with: .color(Palette.quota(window.tone)), style: style)
      }
    }
    .frame(width: 34, height: 34)
    .overlay {
      if let mark {
        AgentMark(mark, size: 12)
      } else if !rings.isEmpty {
        Image(icon: .serverStack).font(.system(size: 11)).foregroundStyle(Palette.iconInk)
      }
    }
  }
}
