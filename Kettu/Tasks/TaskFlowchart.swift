import KettuKit
import SwiftUI

/// A task's Flowchart: its workflow top to bottom on a dotted canvas that pans and pinches, each
/// step a card with who does it, the model and who picked it, and its state; solid arrows where
/// the task went and quiet ones for the rest, arrows back dashed at the right with how often they
/// may be taken. A card opens its step's session; a step not started yet that Auto picks for opens
/// the picker. Out, in and fit sit at the bottom left, with `accessory` at the right.
struct TaskFlowchart<Accessory: View>: View {
  let view: TaskView
  let host: HostModel
  let actions: TaskActions
  /// A step to bring to the top, such as the one the dock answers for.
  var focus: String?
  /// Hides the zoom buttons and the accessory while the dock covers them.
  var controls = true
  @ViewBuilder var accessory: Accessory
  @State private var zoom: CGFloat = 1
  @State private var pinchFrom: CGFloat?
  @State private var position = ScrollPosition(edge: .top)
  /// 非观察矩形盒子：仅在捏合/按钮缩放计算锚点时读取，彻底消除滚动每帧写入 `@State` 驱动无效状态更新。
  @State private var visibleBox = RectBox()
  @State private var viewport: CGSize = .zero
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static var zooms: ClosedRange<CGFloat> { 0.35...1.5 }
  /// Over the zoom buttons.
  private static var bottom: CGFloat { 76 }

  var body: some View {
    let layout = TaskFlowLayout.of(view.workflow) { TaskStepFacts(view, $0)?.height ?? 64 }
    ScrollView([.horizontal, .vertical]) {
      TaskFlowCanvas(view: view, host: host, layout: layout, actions: actions)
        .scaleEffect(zoom, anchor: .topLeading)
        .frame(width: layout.width * zoom, height: layout.height * zoom, alignment: .topLeading)
        .frame(minWidth: viewport.width, alignment: .leading)
    }
    .scrollPosition($position)
    .scrollIndicators(.hidden)
    // The column starts just under the view switch, as the canvas sits under it.
    .contentMargins(.top, -20, for: .scrollContent)
    .contentMargins(.bottom, Self.bottom, for: .scrollContent)
    .onScrollGeometryChange(for: CGRect.self) {
      $0.visibleRect
    } action: { _, rect in
      if GeometrySafety.isValidRect(rect) { visibleBox.rect = rect }
    }
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: { size in
      guard GeometrySafety.isValidSize(size) else { return }
      if GeometrySafety.valueChangedMeaningfully(from: viewport.width, to: size.width)
        || GeometrySafety.valueChangedMeaningfully(from: viewport.height, to: size.height)
      {
        viewport = size
      }
    }
    .simultaneousGesture(pinch)
    .background { TaskFlowDots().ignoresSafeArea(edges: .bottom) }
    // 用顶部 14pt 纯色渐变叠加替代整屏 .mask，视觉一致且消除滚动时全屏 GPU 离屏遮罩合成。
    .overlay(alignment: .top) {
      LinearGradient(colors: [Palette.app, Palette.app.opacity(0)], startPoint: .top, endPoint: .bottom)
        .frame(height: 14)
        .allowsHitTesting(false)
    }
    .background(Palette.app.ignoresSafeArea())
    .overlay(alignment: .bottom) {
      if controls {
        HStack(spacing: 6) {
          zoomButtons(layout)
          Spacer(minLength: 0)
          accessory
        }
        .padding(.horizontal, 16)
        .transition(.opacity)
      }
    }
    .onChange(of: focus, initial: true) { _, id in
      guard let id, let node = layout.nodes.first(where: { $0.id == id }) else { return }
      withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
        // The arrow into it shows above it.
        position.scrollTo(y: max(0, node.y * zoom - 30))
      }
    }
  }

  private var pinch: some Gesture {
    MagnifyGesture()
      .onChanged { value in
        if pinchFrom == nil { pinchFrom = zoom }
        set((pinchFrom ?? zoom) * value.magnification, around: value.startLocation)
      }
      .onEnded { _ in pinchFrom = nil }
  }

  /// Zooms keeping the point under `anchor`, in the screen's coordinates, where it is.
  private func set(_ next: CGFloat, around anchor: CGPoint) {
    let next = min(max(next, Self.zooms.lowerBound), Self.zooms.upperBound)
    guard abs(next - zoom) > 0.001 else { return }
    let ratio = next / zoom
    let visible = visibleBox.rect
    let point = CGPoint(
      x: max(0, (visible.minX + anchor.x) * ratio - anchor.x), y: max(0, (visible.minY + anchor.y) * ratio - anchor.y))
    zoom = next
    position.scrollTo(point: point)
  }

  private func step(by factor: CGFloat) {
    let centre = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { set(zoom * factor, around: centre) }
  }

  /// The whole chart on the screen, no larger than 100%.
  private func fit(_ layout: TaskFlowLayout) {
    let availableWidth = GeometrySafety.nonNegativeFinite(viewport.width)
    let availableHeight = GeometrySafety.nonNegativeFinite(viewport.height - Self.bottom)
    guard availableWidth > 0, availableHeight > 0, layout.width > 0, layout.height > 0 else { return }
    let next = min(
      1,
      GeometrySafety.fitScale(
        contentWidth: layout.width,
        contentHeight: layout.height,
        containerWidth: availableWidth,
        containerHeight: availableHeight
      )
    )
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
      zoom = GeometrySafety.clamped(next, min: Self.zooms.lowerBound, max: Self.zooms.upperBound)
      position.scrollTo(point: .zero)
    }
  }

  /// Out, in and fit, for a hand that does not pinch.
  private func zoomButtons(_ layout: TaskFlowLayout) -> some View {
    HStack(spacing: 0) {
      zoomButton("Zoom out", icon: .minus) { step(by: 1 / 1.25) }
        .disabled(zoom <= Self.zooms.lowerBound)
      zoomButton("Zoom in", icon: .plus) { step(by: 1.25) }
        .disabled(zoom >= Self.zooms.upperBound)
      zoomButton("Fit to screen", icon: .fit) { fit(layout) }
    }
    .padding(.horizontal, 3)
    .frame(height: 38)
    .kettuGlass(in: Capsule(), interactive: true)
  }

  private func zoomButton(_ label: LocalizedStringKey, icon: ImageResource, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon)
        .font(Typography.icon(17))
        .foregroundStyle(Palette.ink2)
        .frame(width: 34, height: 34)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(label))
  }
}

private final class RectBox {
  var rect: CGRect = .zero
}

/// The canvas's dotted ground, still while the chart moves over it.
private struct TaskFlowDots: View {
  var body: some View {
    Canvas { context, size in
      guard GeometrySafety.isValidSize(size), size.width > 0, size.height > 0 else { return }
      // Batch background dots into a single Path fill to minimize draw calls.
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
    .accessibilityHidden(true)
  }
}

/// The chart at 100%: arrows, their words, the steps and where the task ends.
private struct TaskFlowCanvas: View {
  let view: TaskView
  let host: HostModel
  let layout: TaskFlowLayout
  let actions: TaskActions

  var body: some View {
    ZStack(alignment: .topLeading) {
      TaskFlowArrows(view: view, layout: layout)
      ForEach(layout.edges) { edge in
        TaskFlowLabel(
          view: view, edge: edge, several: layout.edges.count { !$0.back && $0.from == edge.from } > 1)
      }
      ForEach(layout.outs) { out in
        TaskFlowOut(view: view, out: out)
      }
      ForEach(layout.nodes, id: \.id) { node in
        TaskFlowNode(view: view, host: host, stepId: node.id, width: node.width, height: node.height, actions: actions)
          .position(x: node.x + node.width / 2, y: node.y + node.height / 2)
      }
      ForEach(layout.ends, id: \.end) { end in
        TaskFlowEnd(end: end.end, reached: view.end == end.end)
          .position(x: end.x, y: end.y)
      }
    }
    .frame(width: layout.width, height: layout.height, alignment: .topLeading)
  }
}

// MARK: Arrows

/// Whether the task took an arrow, and how often: the arrows it took that an edge stands for, by
/// its outcomes.
private enum TaskFlowTaken {
  static func arrows(_ view: TaskView, _ edge: TaskFlowLayout.Edge) -> [ArrowView] {
    let names = edge.outcomes.isEmpty ? [""] : edge.outcomes
    return view.arrows.filter { $0.from == edge.from && names.contains($0.outcome) }
  }

  static func taken(_ view: TaskView, _ edge: TaskFlowLayout.Edge) -> Bool {
    arrows(view, edge).contains { $0.taken > 0 }
  }

  /// How often an arrow back was taken, and how often it may be.
  static func uses(_ view: TaskView, _ edge: TaskFlowLayout.Edge) -> (taken: Int, limit: Int) {
    let arrow = arrows(view, edge).first
    let step = view.workflow.steps.first { $0.id == edge.from }
    let limit =
      arrow?.limit ?? step?.outcomes.first { edge.outcomes.contains($0.name) }?.limit ?? view.workflow.sendBackLimit
    return (arrow?.taken ?? 0, limit)
  }

  static func color(_ view: TaskView, _ edge: TaskFlowLayout.Edge) -> Color {
    guard taken(view, edge) else { return Palette.lineStrong }
    return edge.back ? TaskInk.amber : Palette.control
  }
}

private struct TaskFlowArrows: View {
  let view: TaskView
  let layout: TaskFlowLayout

  var body: some View {
    // Quiet arrows first, so the way the task went is drawn over them.
    let edges = layout.edges.sorted { !TaskFlowTaken.taken(view, $0) && TaskFlowTaken.taken(view, $1) }
    Canvas { context, _ in
      for edge in edges {
        var points = edge.points
        guard let last = points.popLast(), let before = points.last else { continue }
        // The head stops just short of the card it points at.
        let dx = last.x - before.x
        let dy = last.y - before.y
        let length = max(1, hypot(dx, dy))
        let tip = CGPoint(x: last.x - dx / length, y: last.y - dy / length)
        points.append(tip)
        let taken = TaskFlowTaken.taken(view, edge)
        let width: CGFloat = taken && !edge.back ? 1.6 : 1.25
        let color = TaskFlowTaken.color(view, edge)
        let line = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: edge.back ? [4, 3] : [])
        let head = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        context.stroke(Self.path(points, radius: edge.back ? 10 : 8), with: .color(color), style: line)
        context.stroke(Self.head(at: tip, angle: atan2(dy, dx)), with: .color(color), style: head)
        if edge.join, !edge.back, points.count > 2 {
          let bus = points[points.count - 2]
          let dot = CGPoint(x: tip.x, y: bus.y + (tip.y - bus.y) * 0.35)
          context.fill(
            Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)), with: .color(color))
        }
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
  static func path(_ points: [CGPoint], radius: CGFloat) -> Path {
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

  /// A chevron at the tip, as the kit's arrows end.
  static func head(at tip: CGPoint, angle: CGFloat) -> Path {
    var head = Path()
    head.move(to: CGPoint(x: -4.6, y: -4.6))
    head.addLine(to: .zero)
    head.addLine(to: CGPoint(x: -4.6, y: 4.6))
    return head.applying(CGAffineTransform(translationX: tip.x, y: tip.y).rotated(by: angle))
  }
}

/// An arrow's words: an arrow back says its outcome and how often it may still be taken beside
/// its lane, amber once it is used up; a step with more than one way forward names each way.
private struct TaskFlowLabel: View {
  let view: TaskView
  let edge: TaskFlowLayout.Edge
  /// One of several arrows forward out of its step.
  let several: Bool

  private var labelled: Bool { edge.back || several }

  private var name: String { edge.outcomes.formatted(.list(type: .or).locale(ShownLanguage.locale)) }

  var body: some View {
    if labelled {
      if edge.back {
        let uses = TaskFlowTaken.uses(view, edge)
        let hot = uses.taken >= uses.limit
        VStack(alignment: edge.rightLane ? .leading : .trailing, spacing: 1) {
          Text(name).lineLimit(1)
          Group {
            if uses.taken == 0 {
              Text("up to \(uses.limit)")
            } else {
              Text("\(uses.taken) of \(uses.limit) used")
            }
          }
          .monospacedDigit()
        }
        .font(.system(size: 11.5))
        .foregroundStyle(hot ? Palette.warning : Palette.ink3)
        .padding(.horizontal, hot ? 7 : 0)
        .padding(.vertical, hot ? 4 : 0)
        .background {
          if hot { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.warningTint) }
        }
        .fixedSize()
        .frame(width: 140, alignment: edge.rightLane ? .leading : .trailing)
        .position(x: edge.label.x + (edge.rightLane ? 77 : -77), y: edge.label.y)
      } else {
        let color: Color = TaskFlowTaken.taken(view, edge) ? Palette.ink2 : Palette.ink3
        Text(name)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(color)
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
}

/// Where the task ends: a ring with a check, its word under it, filled once it got there.
private struct TaskFlowEnd: View {
  let end: TaskEnd
  let reached: Bool

  var body: some View {
    VStack(spacing: 3) {
      TaskEndCircle(end: end, reached: reached)
      Text(TaskWords.ended(end == .done ? .done : .dropped))
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink3)
        .fixedSize()
    }
    .offset(y: 8)
    .accessibilityElement(children: .combine)
  }
}

private struct TaskEndCircle: View {
  let end: TaskEnd
  let reached: Bool

  var body: some View {
    ZStack {
      if reached {
        Circle().fill(end == .done ? Palette.ok : Palette.ink3)
      } else {
        Circle().fill(Palette.card)
        Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
      Image(icon: end == .done ? .check : .minus)
        .font(Typography.icon(14))
        .foregroundStyle(reached ? .white : Palette.ink3)
    }
    .frame(width: TaskFlowLayout.endSize, height: TaskFlowLayout.endSize)
  }
}

/// An outcome that ends the task early: its name over the stub, the end's circle and word.
private struct TaskFlowOut: View {
  let view: TaskView
  let out: TaskFlowLayout.Out

  var body: some View {
    let size = TaskFlowLayout.endSize
    ZStack(alignment: .topLeading) {
      Text(out.outcomes.formatted(.list(type: .or).locale(ShownLanguage.locale)))
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .fixedSize()
        .offset(x: out.start.x + 7, y: out.start.y - 26)
      TaskEndCircle(end: out.end, reached: view.end == out.end && isLast)
        .offset(x: out.center.x - size / 2, y: out.center.y - size / 2)
      Text(TaskWords.ended(out.end == .done ? .done : .dropped))
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink3)
        .fixedSize()
        .frame(width: 80)
        .offset(x: out.center.x - 40, y: out.center.y + size / 2 + 2)
    }
    .accessibilityElement(children: .combine)
  }

  /// The task ended through this step's outcome.
  private var isLast: Bool {
    view.rounds.last { $0.endedAt != nil }.map { $0.stepId == out.from && out.outcomes.contains($0.outcome ?? "") }
      ?? false
  }
}

// MARK: Steps

/// What a step's card shows, as the desktop gathers it.
struct TaskStepFacts {
  let step: WorkflowStep
  let state: StepState
  let round: RoundView?
  let waiting: WaitingView?
  /// Who does it or will: the round's agent, a pick made ahead, or this task's pin.
  let pick: StepPick?
  /// A round that can still go on, so the step cannot be pinned.
  let live: Bool
  /// The person reviews it, and is the first to see the task's work there.
  let sees: Bool
  let seesFirst: Bool
  /// What the step reported, when it sent the work back.
  let reportedBack: String?

  private static let going: Set<RoundState> = [.queued, .starting, .working, .picking, .reviewing, .person, .stuck]

  init?(_ view: TaskView, _ stepId: String) {
    guard let index = view.workflow.stepIndex(stepId) else { return nil }
    let step = view.workflow.steps[index]
    self.step = step
    state = view.steps.first { $0.id == stepId }?.state ?? .notReached
    let rounds = view.rounds.filter { $0.stepId == stepId }
    round = rounds.last
    waiting = view.waiting.first { $0.stepId == stepId }
    let current = round.flatMap { $0.state == .stopped ? nil : $0 }
    pick = current?.by ?? waiting?.pick?.by ?? view.pins[stepId] ?? round?.by
    live = rounds.contains { Self.going.contains($0.state) }
    sees = step.youReview && state != .done
    seesFirst = !view.workflow.steps.prefix(index).contains { $0.by == .you || $0.youReview }
    let said = rounds.last?.outcome
    let outcome = step.outcomes.first { $0.name == said }
    let back = outcome.map { view.workflow.isBack(from: stepId, $0) } ?? false
    reportedBack = state == .done && back ? outcome?.name : nil
  }

  /// A round past the first that is still at work or waits.
  var round2: Int? {
    guard let round, round.n > 1, state != .done else { return nil }
    return round.n
  }

  /// A third line when there is something to say on it.
  var height: CGFloat { sees || round2 != nil || reportedBack != nil ? 90 : 64 }
}

private struct TaskFlowNode: View {
  let view: TaskView
  let host: HostModel
  let stepId: String
  let width: CGFloat
  let height: CGFloat
  let actions: TaskActions
  private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

  var body: some View {
    if let facts = TaskStepFacts(view, stepId) {
      if let round = facts.round, round.isNoteOnlyReview {
        // A note-only round has no document to open, so its review is answered in the dock.
        Button {
          actions.openReview(round.id)
        } label: {
          card(facts)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the answer"))
      } else if let session = facts.round?.sessionId {
        Button {
          actions.openSession(session)
        } label: {
          card(facts)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the step's session"))
      } else if view.status == .running, facts.step.by == .agent, !facts.live {
        Button {
          actions.pick(stepId)
        } label: {
          card(facts)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Chooses who does it"))
      } else {
        card(facts)
      }
    }
  }

  private func card(_ facts: TaskStepFacts) -> some View {
    let idle = facts.state == .notReached && facts.round == nil
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        who(facts)
        Text(TaskWords.step(view, stepId))
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(idle ? Palette.ink3 : Palette.ink)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        TaskFlowState(view: view, facts: facts, host: host)
      }
      .frame(height: 24)
      Text(picked(facts))
        .font(.system(size: 12.5))
        .foregroundStyle(facts.step.by == .you ? Palette.warning : Palette.ink3)
        .lineLimit(1)
        .minimumScaleFactor(0.88)
        .padding(.leading, 32)
        .padding(.top, 3)
      third(facts)
    }
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .frame(width: width, height: height, alignment: .topLeading)
    .background(Palette.card, in: shape)
    .overlay { ring(facts) }
    .shadow(color: .black.opacity(0.04), radius: 1.5, y: 1)
    .contentShape(shape)
    .accessibilityElement(children: .combine)
  }

  /// Waiting for the person in amber, at work in blue, stuck in red, each with a soft halo.
  @ViewBuilder private func ring(_ facts: TaskStepFacts) -> some View {
    let tone: Color? =
      switch facts.state {
      case .needsYou: Palette.limitWarn
      case .running: Palette.control
      case .error: Palette.dangerStrong
      default: nil
      }
    if let tone {
      shape.strokeBorder(tone, lineWidth: 1.5)
        .background(shape.inset(by: -3.5).stroke(tone.opacity(0.14), lineWidth: 5))
    } else {
      shape.strokeBorder(Palette.line, lineWidth: 0.5)
    }
  }

  /// The 24-point tile of who does it: the agent's mark, Auto's violet sparkle, or the person.
  private func who(_ facts: TaskStepFacts) -> some View {
    let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return Group {
      if facts.step.by == .you {
        Image(icon: .user).font(Typography.icon(14)).foregroundStyle(Palette.warning)
          .frame(width: 24, height: 24).background(Palette.warningTint, in: tile)
      } else if let pick = facts.pick {
        AgentMark(pick.agentId, size: 15).frame(width: 24, height: 24).background(Palette.subtle, in: tile)
      } else {
        Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
          .frame(width: 24, height: 24).background(Palette.violetTint, in: tile)
      }
    }
    .accessibilityHidden(true)
  }

  /// What a waiting step waits on: the steps leading to it still at work.
  private func waitsOn() -> [String] {
    view.workflow.steps
      .filter { step in step.id != stepId && step.outcomes.contains { $0.to.contains(stepId) } }
      .filter { step in
        let state = view.steps.first { $0.id == step.id }?.state
        return state == .running || state == .needsYou || state == .waiting
      }
      .map { TaskWords.step(view, $0.id) }
  }

  /// "Opus 5.5 · Picked by Research", "Auto · Picked when it starts".
  private func picked(_ facts: TaskStepFacts) -> String {
    if facts.step.by == .you { return String(localized: "You choose the outcome") }
    if facts.state == .waiting {
      let on = waitsOn()
      return on.isEmpty ? String(localized: "Waiting to start") : String(localized: "Waiting on \(TaskWords.list(on))")
    }
    let how: String? =
      if let round = facts.round, round.state != .stopped {
        TaskWords.pickedBy(firstPick(round), view)
      } else if let pick = facts.waiting?.pick {
        TaskWords.pickedBy(pick.pickedBy, view)
      } else if view.pins[stepId] != nil {
        String(localized: "Pinned for this task")
      } else {
        nil
      }
    if let pick = facts.pick, let how {
      let model = host.pickNames(pick).model?.words ?? host.agentName(pick.agentId)
      return [model, how].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    let auto = String(localized: "Auto")
    return facts.step.reviewOf.isEmpty
      ? "\(auto) · \(String(localized: "Picked when it starts"))" : "\(auto) · \(String(localized: "Another agent"))"
  }

  /// A round that kept the one before's agent says who picked that one, as the step's card names
  /// whoever chose it.
  private func firstPick(_ round: RoundView) -> PickedBy {
    var pick = round.pickedBy
    var seen: Set<String> = [round.id]
    while case .previous(let id) = pick, seen.insert(id).inserted,
      let before = view.rounds.first(where: { $0.id == id })
    {
      pick = before.pickedBy
    }
    return pick
  }

  @ViewBuilder private func third(_ facts: TaskStepFacts) -> some View {
    if facts.height > 64 {
      HStack(spacing: 10) {
        if facts.sees {
          HStack(spacing: 4) {
            Image(icon: .eye).font(Typography.icon(13))
            Text(facts.seesFirst ? String(localized: "You see it first") : String(localized: "You see it"))
          }
          .foregroundStyle(Palette.warning)
        }
        if let round = facts.round2 {
          Text("Round \(round)")
        }
        if let back = facts.reportedBack {
          Text("Reported \(back)")
        }
      }
      .font(.system(size: 12.5))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .padding(.leading, 32)
      .padding(.top, 7)
    }
  }
}

/// A step's state at the card's top right: done and at work with their time in a pill, waiting
/// for the person in amber, stuck in red, not started in a quiet word.
private struct TaskFlowState: View {
  let view: TaskView
  let facts: TaskStepFacts
  let host: HostModel

  var body: some View {
    switch facts.state {
    case .done:
      pill(.ok) {
        Image(icon: .check).font(Typography.icon(12))
        if let round = facts.round, let time = TaskWords.short(round) { Text(time) }
      }
    case .running:
      TimelineView(.periodic(from: .now, by: 30)) { context in
        pill(.blue) {
          WaitDot(size: 5, color: Palette.primaryInk)
          if let round = facts.round, let time = TaskWords.short(round, now: host.clock.hostTime(context.date)) {
            Text(time)
          } else {
            Text("Working")
          }
        }
      }
    case .waiting:
      quiet(Text("Waiting"))
    case .needsYou:
      pill(.warn) { Text(needsYou) }
    case .error:
      pill(.bad) { Text("Stuck") }
    case .notReached, .unknown:
      quiet(Text("Not started"))
    }
  }

  private func pill<Content: View>(_ tone: Tone, @ViewBuilder content: () -> Content) -> some View {
    HStack(spacing: 3) { content() }
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(tone.ink)
      .lineLimit(1)
      .padding(.horizontal, 7)
      .frame(height: 20)
      .background(tone.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .fixedSize()
  }

  private func quiet(_ text: Text) -> some View {
    text.font(.system(size: 12.5)).foregroundStyle(Palette.faint).lineLimit(1).fixedSize()
  }

  private var needsYou: LocalizedStringKey {
    if facts.round?.state == .reviewing { return "Your review" }
    if facts.round?.state == .person { return "Your turn" }
    if facts.round?.asking == true { return "Needs your answer" }
    if facts.waiting?.blocked != nil { return "Can't start" }
    return "Needs you"
  }
}
