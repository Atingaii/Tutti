import KettuKit
import SwiftUI

/// Where the metric went: by model, project, agent or kind of token, as a ring and a table. A row
/// keeps the whole page to it, and another tap takes that back.
struct UsageBreakdownCard: View {
  let board: UsageBoard
  @Binding var group: UsageGroup
  let drill: (UsageGroup, UsageBoard.Row) -> Void
  @State private var all = false
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .subheadline) private var amountWidth: CGFloat = 50
  @ScaledMetric(relativeTo: .subheadline) private var shareWidth: CGFloat = 38

  /// The kinds of token count tokens, whatever the metric: a cost is not known by kind.
  private var kind: UsageMetric.Kind { group == .type ? .tokens : board.kind }
  private var rows: [UsageBoard.Row] { board.rows[group] ?? [] }
  private var unsplit: Bool { group == .type && (board.kind == .requests || board.kind == .turns) }

  var body: some View {
    let rows = rows
    let top = group == .type ? rows.count : rows.count > 6 ? 5 : 6
    let first = Array(rows.prefix(top))
    let rest = Array(rows.dropFirst(top))
    let total = max(rows.reduce(0) { $0 + $1.value }, .leastNonzeroMagnitude)
    let chosen = rows.contains(where: \.on)
    UsageCard(title: Text("Breakdown")) {
      EmptyView()
    } content: {
      Segmented(selection: $group, options: UsageGroup.allCases, track: Palette.selected, height: 34) { name($0) }
        .padding(.top, 12)
      if unsplit {
        Text("Requests don’t split by token type. Switch the metric to Tokens or Cost.")
          .font(Typography.scaled(14, relativeTo: .subheadline)).lineSpacing(2).foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 16).padding(.bottom, 4)
      } else if rows.isEmpty {
        Text("Not known for this range while the computer is offline.")
          .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 16).padding(.bottom, 4)
      } else {
        summary(rows, first: first, rest: rest, total: total, chosen: chosen)
        VStack(spacing: 0) {
          header
          ForEach(Array(first.enumerated()), id: \.element.id) { index, row in
            line(row, color: color(row, index), total: total, chosen: chosen)
          }
          if !rest.isEmpty {
            if all {
              ForEach(rest) { line($0, color: Palette.usageRest, total: total, chosen: chosen) }
              Button {
                withAnimation(.snappy(duration: 0.25)) { all = false }
              } label: {
                Text("Show top \(top)").foregroundStyle(Palette.primaryInk)
                  .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                  .overlay(alignment: .top) { hairline }
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            } else {
              others(rest, total: total)
            }
          }
        }
        .font(Typography.scaled(14, relativeTo: .subheadline)).tracking(-0.21).monospacedDigit()
        .padding(.bottom, -8)
      }
    }
    .onChange(of: group) { all = false }
  }

  private func name(_ group: UsageGroup) -> Text {
    switch group {
    case .model: Text("Model")
    case .project: Text("Project")
    case .agent: Text("Agent")
    case .type: Text("Type")
    }
  }

  private func color(_ row: UsageBoard.Row, _ rank: Int) -> Color {
    guard let color = row.color else { return Palette.usageRank(rank) }
    return group == .type ? Palette.usagePart(color) : Palette.usageAgent(color)
  }

  // MARK: The ring

  private func summary(
    _ rows: [UsageBoard.Row], first: [UsageBoard.Row], rest: [UsageBoard.Row], total: Double, chosen: Bool
  ) -> some View {
    let mine = chosen ? rows.filter(\.on) : rows
    let value = mine.reduce(0) { $0 + $1.value }
    let tokens = mine.reduce(0) { $0 + $1.tokens }
    let costs = mine.compactMap(\.cost)
    return HStack(spacing: 20) {
      UsageDonut(
        parts: first.enumerated().map { index, row in
          (row.value, color(row, index).opacity(chosen && !row.on ? 0.25 : 1))
        }
          + (rest.isEmpty
            ? []
            : [
              (
                rest.reduce(0) { $0 + $1.value },
                Palette.usageRest.opacity(chosen && !rest.contains(where: \.on) ? 0.5 : 1)
              )
            ])
      )
      .frame(width: 104, height: 104)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: UsageWords.value(value, kind)).font(Typography.scaled(26, .semibold, relativeTo: .title2))
          .tracking(-0.78).foregroundStyle(Palette.ink)
        Group {
          if chosen { Text("of \(UsageWords.value(total, kind))") } else { count(rows.count) }
          if kind == .cost {
            Text("\(Text.figure(UsageFormat.tokenFigure(Double(tokens)))) tokens")
          } else if group == .type {
            if let cost = board.parts.cost { Text("\(Text.figure(UsageFormat.usd(cost))) at API prices") }
          } else if !costs.isEmpty {
            Text("\(Text.figure(UsageFormat.usd(costs.reduce(0, +)))) at API prices")
          }
        }
        .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .padding(.top, 2)
      }
      .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
      Spacer(minLength: 0)
    }
    .padding(.top, 16).padding(.bottom, 8).padding(.leading, 2)
    .accessibilityElement(children: .combine)
  }

  private func count(_ count: Int) -> Text {
    switch group {
    case .model: Text("in \(count) models")
    case .project: Text("in \(count) projects")
    case .agent: Text("from \(count) agents")
    case .type: Text("in \(count) kinds of token")
    }
  }

  // MARK: The table

  private var showsCost: Bool { group != .type && !typeSize.isAccessibilitySize }

  private var header: some View {
    HStack(spacing: 9) {
      name(group).frame(maxWidth: .infinity, alignment: .leading)
      (kind == .requests ? Text("Requests") : kind == .turns ? Text("Turns") : Text("Tokens"))
        .frame(minWidth: amountWidth, alignment: .trailing).fixedSize()
      if showsCost { Text("Cost").frame(width: amountWidth + 2, alignment: .trailing) }
      Text(LocalizedStringResource("Usage share", defaultValue: "Share")).frame(width: shareWidth, alignment: .trailing)
    }
    .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
    .lineLimit(1).minimumScaleFactor(0.7)
    .frame(minHeight: 30)
    .accessibilityHidden(true)
  }

  private var hairline: some View { Rectangle().fill(Palette.line).frame(height: 0.5) }

  private func line(_ row: UsageBoard.Row, color: Color, total: Double, chosen: Bool) -> some View {
    Button {
      drill(group, row)
    } label: {
      cells(
        color: color, tokens: row.tokens, requests: row.requests, cost: row.cost, share: row.value / total
      ) {
        let name = row.name ?? (group == .model ? String(localized: "Unknown model") : String(localized: "No project"))
        Text(verbatim: name)
          .font(
            group == .model && row.name != nil
              ? Typography.mono(13, relativeTo: .footnote)
              : Typography.scaled(14, row.on ? .semibold : .regular, relativeTo: .subheadline)
          )
          .tracking(group == .model ? -0.4 : -0.21)
          .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
          .truncationMode(group == .project ? .middle : .tail)
      }
      .opacity(chosen && !row.on ? 0.4 : 1)
    }
    .buttonStyle(.plain)
    .allowsHitTesting(group != .type)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(group == .type ? [] : row.on ? [.isButton, .isSelected] : .isButton)
    .accessibilityRemoveTraits(group == .type ? .isButton : [])
    .sensoryFeedback(.selection, trigger: row.on)
  }

  private func others(_ rest: [UsageBoard.Row], total: Double) -> some View {
    let costs = rest.compactMap(\.cost)
    return Button {
      withAnimation(.snappy(duration: 0.25)) { all = true }
    } label: {
      cells(
        color: Palette.usageRest, tokens: rest.reduce(0) { $0 + $1.tokens },
        requests: rest.reduce(0) { $0 + $1.requests }, cost: costs.isEmpty ? nil : costs.reduce(0, +),
        share: rest.reduce(0) { $0 + $1.value } / total
      ) {
        HStack(spacing: 4) {
          switch group {
          case .model: Text("\(rest.count) other models")
          case .project: Text("\(rest.count) other projects")
          default: Text("\(rest.count) other agents")
          }
          Image(icon: .chevronDown).font(Typography.icon(13, .medium)).foregroundStyle(Palette.faint)
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }

  private func cells<Name: View>(
    color: Color, tokens: Int, requests: Int, cost: Double?, share: Double, @ViewBuilder name: () -> Name
  ) -> some View {
    let amount = kind == .requests || kind == .turns ? requests : tokens
    return HStack(spacing: 9) {
      RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 9, height: 9)
      name().foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
      Text(
        verbatim: kind == .requests || kind == .turns
          ? UsageFormat.figure(Double(amount)) : UsageFormat.tokenFigure(Double(amount))
      )
      .fontWeight(kind == .cost ? .regular : .medium).foregroundStyle(kind == .cost ? Palette.ink3 : Palette.ink)
      .frame(minWidth: amountWidth, alignment: .trailing).fixedSize()
      if showsCost {
        Text(verbatim: cost.map(UsageFormat.usdShort) ?? "–")
          .fontWeight(kind == .cost ? .medium : .regular).foregroundStyle(kind == .cost ? Palette.ink : Palette.ink3)
          .frame(width: amountWidth + 2, alignment: .trailing)
      }
      Text(verbatim: UsageFormat.share(share)).foregroundStyle(Palette.ink3)
        .frame(width: shareWidth, alignment: .trailing)
    }
    .lineLimit(1).minimumScaleFactor(0.75)
    .frame(minHeight: 44)
    .overlay(alignment: .top) { hairline }
    .contentShape(Rectangle())
  }
}

/// Parts of a whole as a ring.
struct UsageDonut: View {
  let parts: [(value: Double, color: Color)]

  var body: some View {
    Canvas { context, size in
      let total = parts.reduce(0) { $0 + $1.value }
      guard total > 0 else { return }
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      let radius = min(size.width, size.height) / 2 - 7
      let gap = parts.count > 1 ? 1.6 / radius : 0
      var at = -Double.pi / 2
      for part in parts {
        let angle = part.value / total * 2 * .pi
        let shown = max(0.5 / radius, angle - gap)
        context.stroke(
          Path {
            $0.addArc(
              center: center, radius: radius, startAngle: .radians(at), endAngle: .radians(at + shown),
              clockwise: false)
          }, with: .color(part.color), lineWidth: 14)
        at += angle
      }
    }
    .accessibilityHidden(true)
  }
}
