import KettuKit
import SwiftUI

// A workflow listing's flow before it is added (`.flowcard`, `.vflow`): its steps as tiles in a
// row with who does each, a legend and notes on what can go back or end early; and the steps top
// to bottom on a page of their own, as the task page's Flowchart draws them.

/// What the flow says, for the facts, the legend and the notes.
struct WorkflowShape {
  let workflow: Workflow

  var waits: Int { workflow.steps.count { $0.youReview || $0.by == .you } }
  var agents: Bool { workflow.steps.contains { $0.by != .you } }
  var reviews: [WorkflowStep] { workflow.steps.filter(\.youReview) }
  var yours: Bool { workflow.steps.contains { $0.by == .you } }

  /// Arrows back: from a step to an earlier one or itself, with the outcome and its limit.
  var backs: [(from: WorkflowStep, to: String, outcome: String, limit: Int)] {
    workflow.steps.flatMap { step in
      step.outcomes.filter { workflow.isBack(from: step.id, $0) }.flatMap { outcome in
        outcome.to.map { (step, $0, outcome.name, outcome.limit ?? workflow.sendBackLimit) }
      }
    }
  }

  /// Outcomes that end the task without it being done.
  var drops: [(from: WorkflowStep, outcome: String)] {
    workflow.steps.flatMap { step in
      step.outcomes.filter { $0.end == .dropped }.map { (step, $0.name) }
    }
  }

  func name(_ stepId: String) -> String { workflow.shownName(stepId) }
}

// MARK: The row

/// The flow as a row of tiles (`.flowrow.sm`), a step that can end the task marked above it, and
/// the legend under them.
struct MarketFlowCard: View {
  let flow: ListingFlow
  /// The listing's step names, and those that wait, for when the file can't be read.
  let names: [String]
  let waits: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ScrollView(.horizontal) {
        HStack(spacing: 0) {
          tiles
          MarketFlowEndMark(stop: false, size: 20).padding(.trailing, 28)
        }
        .padding(.top, drops ? 26 : 4)
        .padding(.bottom, 6)
        .padding(.leading, 14)
      }
      .scrollIndicators(.hidden)
      .mask {
        HStack(spacing: 0) {
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 34)
        }
      }
      MarketFlowLegend(items: legend)
        .padding(.top, 10)
        .padding(.horizontal, 14)
    }
    .padding(.top, 12)
    .padding(.bottom, 13)
    .kitCard(padding: nil)
    .formBareRow()
  }

  private var drops: Bool {
    if case .flow(let workflow, _) = flow { return !WorkflowShape(workflow: workflow).drops.isEmpty }
    return false
  }

  @ViewBuilder private var tiles: some View {
    switch flow {
    case .flow(let workflow, _):
      let dropped = Set(WorkflowShape(workflow: workflow).drops.map(\.from.id))
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        if index > 0 { MarketFlowArrow() }
        MarketFlowTile(
          name: workflow.shownName(step.id), who: step.by == .you ? .you : .auto,
          line: Self.line(step), waits: step.youReview || step.by == .you
        )
        .overlay(alignment: .topLeading) {
          if dropped.contains(step.id) { MarketFlowDrop().offset(x: 44, y: -21) }
        }
      }
      MarketFlowArrow()
    case .names:
      ForEach(Array(names.enumerated()), id: \.offset) { index, name in
        if index > 0 { MarketFlowArrow() }
        MarketFlowTile(
          name: name, who: nil, line: waits.contains(name) ? Text("Waits for you") : nil,
          waits: waits.contains(name))
      }
      MarketFlowArrow()
    }
  }

  /// "Auto", "You review", or the user's own step.
  static func line(_ step: WorkflowStep) -> Text {
    if step.by == .you { return Text(String(localized: "Step the user does", defaultValue: "Yours")) }
    return step.youReview ? Text("You review") : Text("Auto")
  }

  private var legend: [MarketFlowLegend.Item] {
    switch flow {
    case .flow(let workflow, _):
      let shape = WorkflowShape(workflow: workflow)
      var items: [MarketFlowLegend.Item] = []
      if shape.agents { items.append(.auto) }
      if shape.yours { items.append(.yours) }
      if shape.waits > 0 { items.append(.waits(Text("Waits for you"))) }
      if !shape.backs.isEmpty { items.append(.back) }
      return items
    case .names:
      return waits.isEmpty ? [] : [.waits(Text("Waits for you"))]
    }
  }
}

/// Who does a step (`.who`): the sparkle of an agent picked when it starts, or the user.
enum MarketFlowWho {
  case auto, you
}

/// One step in the row (`.ft`): who does it, its name and a line under it; an amber edge when it
/// waits for the user.
struct MarketFlowTile: View {
  let name: String
  let who: MarketFlowWho?
  let line: Text?
  var waits = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    HStack(spacing: 7) {
      if let who { MarketFlowWhoTile(who: who, size: 22) }
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: name)
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let line {
          line
            .font(Typography.scaled(11, relativeTo: .caption2))
            .foregroundStyle(waits ? Palette.warning : Palette.ink3)
            .lineLimit(1)
        }
      }
    }
    .padding(.leading, who == nil ? 10 : 6)
    .padding(.trailing, 10)
    .frame(maxWidth: 150, minHeight: 42, maxHeight: 42, alignment: .leading)
    .fixedSize(horizontal: true, vertical: false)
    .raised(.card, in: shape)
    .overlay {
      if waits { shape.strokeBorder(Palette.limitWarn.opacity(0.55), lineWidth: 1) }
    }
    .accessibilityElement(children: .combine)
  }
}

struct MarketFlowWhoTile: View {
  let who: MarketFlowWho
  var size: CGFloat = 24

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
    Group {
      switch who {
      case .auto:
        Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
          .frame(width: size, height: size).background(Palette.violetTint, in: shape)
      case .you:
        Image(icon: .user).font(Typography.icon(14)).foregroundStyle(Palette.warning)
          .frame(width: size, height: size).background(Palette.warningTint, in: shape)
      }
    }
    .accessibilityHidden(true)
  }
}

/// The row's arrow (`.fa`), 15 points.
private struct MarketFlowArrow: View {
  var body: some View {
    WorkflowArrow().frame(width: 15).accessibilityHidden(true)
  }
}

/// Over a step that can end the task (`.drop`): a dashed line up and across to the end's circle
/// and Dropped.
private struct MarketFlowDrop: View {
  var body: some View {
    HStack(alignment: .top, spacing: 3) {
      Canvas { context, size in
        var line = Path()
        line.move(to: CGPoint(x: 0.6, y: size.height))
        line.addLine(to: CGPoint(x: 0.6, y: 7.6))
        line.addArc(
          tangent1End: CGPoint(x: 0.6, y: 0.6), tangent2End: CGPoint(x: size.width, y: 0.6), radius: 7)
        line.addLine(to: CGPoint(x: size.width, y: 0.6))
        context.stroke(line, with: .color(Palette.lineStrong), style: StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
      }
      .frame(width: 30, height: 17)
      .padding(.top, 8)
      HStack(spacing: 5) {
        MarketFlowEndMark(stop: true, size: 16)
        Text("Dropped").font(.system(size: 11)).foregroundStyle(Palette.ink3).fixedSize()
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Can end the task"))
  }
}

/// Where a flow ends: a ring with a check, or with a small square for an early end.
struct MarketFlowEndMark: View {
  let stop: Bool
  var size: CGFloat = 28

  var body: some View {
    ZStack {
      Circle().fill(Palette.card)
      Circle().strokeBorder(Palette.lineStrong, lineWidth: size > 20 ? 1.5 : 1.25)
      if stop {
        RoundedRectangle(cornerRadius: size / 8, style: .continuous).fill(Palette.ink3)
          .frame(width: size * 0.3, height: size * 0.3)
      } else {
        Image(icon: .check).font(.system(size: size / 2)).foregroundStyle(Palette.ink3)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// What the marks mean (`.legend`): under a hairline, one line each.
struct MarketFlowLegend: View {
  enum Item: Identifiable {
    case auto, yours, back, stop
    case waits(Text)

    var id: String {
      switch self {
      case .auto: "auto"
      case .yours: "yours"
      case .back: "back"
      case .stop: "stop"
      case .waits: "waits"
      }
    }
  }

  let items: [Item]

  var body: some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 7) {
        ForEach(items) { item in
          HStack(spacing: 9) {
            mark(item).frame(width: 20, height: 20)
            text(item)
          }
        }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 11)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
  }

  @ViewBuilder private func mark(_ item: Item) -> some View {
    switch item {
    case .auto: MarketFlowWhoTile(who: .auto, size: 20)
    case .yours: MarketFlowWhoTile(who: .you, size: 20)
    case .waits:
      RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.card)
        .overlay(
          RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(
            Palette.limitWarn.opacity(0.55), lineWidth: 1)
        )
        .frame(width: 18, height: 14)
    case .back:
      Canvas { context, size in
        var line = Path()
        line.move(to: CGPoint(x: 0, y: size.height / 2))
        line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        context.stroke(line, with: .color(Palette.lineStrong), style: StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
      }
    case .stop: MarketFlowEndMark(stop: true, size: 16)
    }
  }

  private func text(_ item: Item) -> Text {
    switch item {
    case .auto: Text("An agent does it, picked when the step starts")
    case .yours: Text("You do it yourself")
    case .back: Text("Can send work back")
    case .stop: Text("Ends the task early")
    case .waits(let text): text
    }
  }
}

/// What can go back, where the user reviews, and what ends the task early (`.flownote`), on
/// the sunk gray.
struct MarketFlowNotes: View {
  let workflow: Workflow
  /// The steps page names the reviews too.
  var reviews = false

  var body: some View {
    let shape = WorkflowShape(workflow: workflow)
    let lines = notes(shape)
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
          HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(icon: line.icon).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
              .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(line.text).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(2)
      .padding(.vertical, 12)
      .padding(.horizontal, 14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.selected, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .formBareRow()
    }
  }

  private func notes(_ shape: WorkflowShape) -> [(icon: ImageResource, text: AttributedString)] {
    var lines: [(ImageResource, AttributedString)] = []
    for back in shape.backs {
      let from = shape.name(back.from.id)
      let to = shape.name(back.to)
      let text =
        back.outcome.isEmpty
        ? AttributedString(localized: "**\(from)** can send it back to **\(to)**, up to \(back.limit) times.")
        : AttributedString(
          localized: "**\(from)** can send it back to **\(to)** (\(back.outcome)), up to \(back.limit) times.")
      lines.append((.reply, Self.strong(text)))
    }
    if reviews, !shape.reviews.isEmpty {
      let names = shape.reviews.map { shape.name($0.id) }
      let list = names.map { "**\($0)**" }.formatted(.list(type: .and).locale(ShownLanguage.locale))
      let text = AttributedString(localized: "At \(list) you approve, or send it back with a note.")
      lines.append((.eye, Self.strong(text)))
    }
    for drop in shape.drops {
      let text = AttributedString(localized: "**\(shape.name(drop.from.id))** can end the task: \(drop.outcome).")
      lines.append((.stop, Self.strong(text)))
    }
    return lines.map { (icon: $0.0, text: $0.1) }
  }

  /// A step's name in the note's ink, a little heavier than the words around it.
  static func strong(_ text: AttributedString) -> AttributedString {
    var text = text
    for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
      text[run.range].inlinePresentationIntent = nil
      text[run.range].font = Typography.scaled(13.5, .medium, relativeTo: .footnote)
      text[run.range].foregroundColor = Palette.ink
    }
    return text
  }
}

// MARK: The steps page

/// Every step of a workflow listing top to bottom (`.vflow`), before it is added: who does each,
/// where the user reviews, arrows back with their limits and early ends; Add at the foot.
struct MarketWorkflowSteps<Bar: View>: View {
  let workflow: Workflow
  let version: String
  /// An MCP server's or Skill's title for the name the workflow uses.
  var title: (String) -> String = { $0 }
  @ViewBuilder var bar: Bar

  var body: some View {
    let shape = WorkflowShape(workflow: workflow)
    Form {
      Section {
        VStack(spacing: 0) {
          MarketStepChart(workflow: workflow, title: title)
          MarketFlowLegend(items: legend(shape))
            .padding(.top, 4)
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 14)
        .kitCard(padding: nil)
        .formBareRow()
        MarketFlowNotes(workflow: workflow, reviews: true)
          .padding(.top, 10)
      } header: {
        HStack(spacing: 6) {
          Text("\(workflow.steps.count) steps")
          if shape.waits > 0 {
            Text("\(shape.waits) wait for you").fontWeight(.regular).foregroundStyle(Palette.faint)
          }
        }
      }
    }
    .formPage(
      Text(verbatim: workflow.text(locale: WorkflowLocale.code).name),
      subtitle: Text("Version \(version) · Read-only preview")
    )
    .contentMargins(.top, -13, for: .scrollContent)
    .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    .ignoresSafeArea(.keyboard, edges: .bottom)
  }

  private func legend(_ shape: WorkflowShape) -> [MarketFlowLegend.Item] {
    var items: [MarketFlowLegend.Item] = []
    if shape.agents { items.append(.auto) }
    if shape.yours { items.append(.yours) }
    if !shape.reviews.isEmpty { items.append(.waits(Text("Waits for your review"))) }
    if !shape.backs.isEmpty { items.append(.back) }
    if !shape.drops.isEmpty { items.append(.stop) }
    return items
  }
}

/// The steps on a dotted ground, laid out as the task page's Flowchart lays them: each a card with
/// who does it and a line under its name, arrows down between them, arrows back dashed on a lane at
/// the right with their words and limits, an early end out of its step's side, and the end.
private struct MarketStepChart: View {
  let workflow: Workflow
  let title: (String) -> String
  /// The canvas puts the column 28 points in; the card wants it 18 in.
  private static let shift: CGFloat = 10

  var body: some View {
    let layout = TaskFlowLayout.of(workflow) { Self.height(step($0)) }
    ScrollView(.horizontal) {
      ZStack(alignment: .topLeading) {
        arrows(layout)
        ForEach(layout.edges) { edge in label(edge, layout: layout) }
        ForEach(layout.outs) { out in
          VStack(spacing: 4) {
            MarketFlowEndMark(stop: true)
            Text(out.outcomes.formatted(.list(type: .or).locale(ShownLanguage.locale)))
              .font(.system(size: 11.5)).foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
              .frame(width: 64)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(width: 80)
          .position(x: out.center.x, y: out.center.y + 22)
          .offset(y: -8)
        }
        ForEach(layout.nodes, id: \.id) { node in
          if let step = step(node.id) {
            MarketStepNode(workflow: workflow, step: step, first: step.id == workflow.steps.first?.id, title: title)
              .frame(width: node.width, height: node.height)
              .position(x: node.x + node.width / 2, y: node.y + node.height / 2)
          }
        }
        ForEach(layout.ends, id: \.end) { end in
          VStack(spacing: 3) {
            MarketFlowEndMark(stop: end.end != .done)
            Text(TaskWords.ended(end.end == .done ? .done : .dropped))
              .font(.system(size: 11.5)).foregroundStyle(Palette.ink3).fixedSize()
          }
          .position(x: end.x, y: end.y + 8)
        }
      }
      .frame(width: layout.width - Self.shift, height: layout.height, alignment: .topLeading)
      .offset(x: -Self.shift)
      .frame(width: layout.width - Self.shift, alignment: .leading)
      .padding(.top, 8)
    }
    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    .scrollIndicators(.hidden)
    .background { MarketDots() }
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18, style: .continuous))
  }

  private func step(_ id: String) -> WorkflowStep? { workflow.steps.first { $0.id == id } }

  /// A card's height: its name and line, and the review's line under them.
  static func height(_ step: WorkflowStep?) -> CGFloat { step?.youReview == true ? 88 : 64 }

  private func arrows(_ layout: TaskFlowLayout) -> some View {
    Canvas { context, _ in
      for edge in layout.edges {
        var points = edge.points
        guard let last = points.popLast(), let before = points.last else { continue }
        let dx = last.x - before.x
        let dy = last.y - before.y
        let length = max(1, hypot(dx, dy))
        let tip = CGPoint(x: last.x - dx / length, y: last.y - dy / length)
        points.append(tip)
        let line = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round, dash: edge.back ? [4, 3] : [])
        let color = Palette.lineStrong
        context.stroke(Self.path(points, radius: edge.back ? 10 : 8), with: .color(color), style: line)
        var head = Path()
        head.move(to: CGPoint(x: -4.6, y: -4.6))
        head.addLine(to: .zero)
        head.addLine(to: CGPoint(x: -4.6, y: 4.6))
        context.stroke(
          head.applying(CGAffineTransform(translationX: tip.x, y: tip.y).rotated(by: atan2(dy, dx))),
          with: .color(edge.back ? Palette.faint : color), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
      }
      for out in layout.outs {
        var stub = Path()
        stub.move(to: out.start)
        stub.addLine(to: CGPoint(x: out.center.x - TaskFlowLayout.endSize / 2, y: out.center.y))
        context.stroke(stub, with: .color(Palette.lineStrong), style: StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
      }
    }
    .frame(width: layout.width, height: layout.height)
    .accessibilityHidden(true)
  }

  /// Down, across and down, with rounded corners.
  private static func path(_ points: [CGPoint], radius: CGFloat) -> Path {
    var kept: [CGPoint] = []
    for point in points where kept.last != point { kept.append(point) }
    var path = Path()
    guard let first = kept.first else { return path }
    path.move(to: first)
    for index in kept.indices.dropFirst() {
      let point = kept[index]
      if index < kept.count - 1 {
        let next = kept[index + 1]
        let previous = kept[index - 1]
        let room = min(hypot(point.x - previous.x, point.y - previous.y), hypot(next.x - point.x, next.y - point.y))
        path.addArc(tangent1End: point, tangent2End: next, radius: min(radius, room / 2))
      } else {
        path.addLine(to: point)
      }
    }
    return path
  }

  /// An arrow back's outcome and limit beside its lane; a step's ways forward by name.
  @ViewBuilder private func label(_ edge: TaskFlowLayout.Edge, layout: TaskFlowLayout) -> some View {
    let name = edge.outcomes.formatted(.list(type: .or).locale(ShownLanguage.locale))
    if edge.back {
      let step = step(edge.from)
      let limit = step?.outcomes.first { edge.outcomes.contains($0.name) }?.limit ?? workflow.sendBackLimit
      VStack(alignment: edge.rightLane ? .leading : .trailing, spacing: 1) {
        if !name.isEmpty { Text(name).lineLimit(1) }
        Text("up to \(limit)").monospacedDigit()
      }
      .font(.system(size: 11.5))
      .foregroundStyle(Palette.ink3)
      .fixedSize()
      .frame(width: 140, alignment: edge.rightLane ? .leading : .trailing)
      .position(x: edge.label.x + (edge.rightLane ? 77 : -77), y: edge.label.y)
    } else if layout.edges.count(where: { !$0.back && $0.from == edge.from }) > 1 {
      Text(name)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .frame(maxWidth: 140)
        .fixedSize()
        .background(Palette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
        .position(edge.label)
    }
  }
}

/// A step's card on the steps page (`.node`): who does it and its name, how its agent is picked,
/// and You review in amber when the user approves what it hands in.
private struct MarketStepNode: View {
  let workflow: Workflow
  let step: WorkflowStep
  let first: Bool
  let title: (String) -> String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        MarketFlowWhoTile(who: step.by == .you ? .you : .auto)
        Text(verbatim: workflow.shownName(step.id))
          .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
      }
      Text(line)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .padding(.leading, 32)
        .padding(.top, 3)
      if step.youReview {
        Label {
          Text("You review")
        } icon: {
          Image(icon: .eye).font(Typography.icon(13))
        }
        .labelStyle(MarketTightLabel())
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.warning)
        .padding(.leading, 32)
        .padding(.top, 7)
      }
    }
    .padding(.vertical, 10)
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .raised(.card, in: shape)
    .overlay {
      if step.youReview || step.by == .you {
        shape.strokeBorder(Palette.limitWarn.opacity(0.55), lineWidth: 1)
      }
    }
    .accessibilityElement(children: .combine)
  }

  /// "Auto · First step", how its agent is picked otherwise, or the user's own step.
  private var line: String {
    if step.by == .you { return String(localized: "Step the user does", defaultValue: "Yours") }
    let tools = step.tools.mcp + step.tools.skills
    let detail: String =
      if first {
        String(localized: "First step")
      } else if !step.reviewOf.isEmpty {
        String(localized: "Another agent")
      } else if !tools.isEmpty {
        String(localized: "Uses \(TaskWords.list(tools.map(title)))")
      } else {
        String(localized: "Picked when it starts")
      }
    return String(localized: "Auto · \(detail)")
  }
}

/// An icon and its words 4 points apart.
private struct MarketTightLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 4) {
      configuration.icon
      configuration.title
    }
  }
}

/// The steps page's dotted ground (`.vchart::before`).
private struct MarketDots: View {
  var body: some View {
    Canvas { context, size in
      // 将全部点阵合并为单个 Path 一次 fill，避免循环内上千次独立绘制调用。
      var path = Path()
      let step: CGFloat = 18
      var y: CGFloat = 2
      while y < size.height {
        var x: CGFloat = 4
        while x < size.width {
          path.addEllipse(in: CGRect(x: x, y: y, width: 1.8, height: 1.8))
          x += step
        }
        y += step
      }
      context.fill(path, with: .color(Palette.lineStrong))
    }
    .opacity(0.7)
    .accessibilityHidden(true)
  }
}
