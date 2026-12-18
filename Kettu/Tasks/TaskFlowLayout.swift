import CoreGraphics
import KettuKit

/// Where the flowchart draws a workflow on a phone: the steps top to bottom in a column at the
/// left, steps that run side by side in one row, arrows back on lanes at the right with their words
/// beside them, and an outcome that ends the task early as a short stub out of its step's side.
/// Laid out from the workflow's own order.
struct TaskFlowLayout {
  /// A step alone in its row, and one of several side by side.
  static let wide: CGFloat = 232
  static let narrow: CGFloat = 180
  static let endSize: CGFloat = 28
  private static let colGap: CGFloat = 16
  /// Between rows one arrow joins, and rows where arrows branch or meet.
  private static let rowGap: CGFloat = 22
  private static let busGap: CGFloat = 44
  /// From the rows to the first lane, and between lanes.
  private static let laneStart: CGFloat = 18
  private static let laneGap: CGFloat = 14
  /// Beside the outermost lane: its two short lines of words.
  private static let labelRoom: CGFloat = 100
  /// How far from a step's top and bottom an arrow back meets it.
  private static let backInset: CGFloat = 32
  /// Between arrows back that leave or enter one side of a step.
  private static let slot: CGFloat = 14
  private static let pad: CGFloat = 12
  /// The column's left edge and its top, as the canvas sets it.
  private static let left: CGFloat = 28
  private static let top: CGFloat = 10
  /// An early end's stub out of a step's side, before its circle.
  static let stub: CGFloat = 30

  struct Node {
    let id: String
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let row: Int
  }

  /// An outcome that ends the task from a step above the last row: a dashed stub out of the step's
  /// right side to a small end circle, its outcome's name over the stub.
  struct Out: Identifiable {
    let from: String
    let outcomes: [String]
    let end: TaskEnd
    /// Where the stub leaves the step, and the circle's center.
    let start: CGPoint
    let center: CGPoint
    var id: String { "\(from)/out/\(end.rawValue)" }
  }

  /// Where the task ends, by its center.
  struct End {
    let end: TaskEnd
    let x: CGFloat
    let y: CGFloat
  }

  struct Edge: Identifiable {
    let id: String
    let from: String
    /// The outcomes it stands for; empty for a review the person sends back.
    let outcomes: [String]
    /// A step's id, or `end:done` / `end:dropped`.
    let to: String
    let back: Bool
    let points: [CGPoint]
    /// Where its label sits: under the step or by where it arrives; for an arrow back, the middle
    /// of its lane, the words starting just past it.
    let label: CGPoint
    /// An arrow back's lane is at the right of the rows, so its words follow it to the right.
    let rightLane: Bool
    /// Several arrows end at this step, which a dot marks where they meet.
    var join: Bool
  }

  var width: CGFloat
  var height: CGFloat
  var nodes: [Node]
  var ends: [End]
  var edges: [Edge]
  var outs: [Out]

  static func endKey(_ end: TaskEnd) -> String { "end:\(end.rawValue)" }

  /// The row of each step: one below the lowest step an arrow forward comes from.
  private static func rows(_ workflow: Workflow) -> [String: Int] {
    var rows: [String: Int] = [:]
    for (index, step) in workflow.steps.enumerated() {
      let from = workflow.steps.prefix(index).filter { other in
        other.outcomes.contains { !workflow.isBack(from: other.id, $0) && $0.to.contains(step.id) }
      }
      let previous = index == 0 ? -1 : rows[workflow.steps[index - 1].id] ?? 0
      rows[step.id] = from.isEmpty ? previous + 1 : (from.compactMap { rows[$0.id] }.max() ?? 0) + 1
    }
    return rows
  }

  // A port of the desktop's layout, kept in its shape so the two read alike.
  // swift-format-ignore: FunctionBodyLength
  static func of(_ workflow: Workflow, height: (String) -> CGFloat) -> TaskFlowLayout {
    let rows = rows(workflow)
    let rowCount = (rows.values.max() ?? 0) + 1
    var byRow = Array(repeating: [String](), count: rowCount)
    for step in workflow.steps { byRow[rows[step.id] ?? 0].append(step.id) }
    // An end reached from above the last row is a stub at its step's side; the circles at the
    // bottom are for the rest.
    func early(_ stepId: String, _ outcome: WorkflowOutcome) -> Bool {
      outcome.end != nil && (rows[stepId] ?? 0) < rowCount - 1
    }
    let ends: [TaskEnd] = [.done, .dropped].filter { end in
      workflow.steps.contains { step in step.outcomes.contains { $0.end == end && !early(step.id, $0) } }
    }
    func ways(_ step: WorkflowStep) -> Int {
      Set(
        step.outcomes.filter { !workflow.isBack(from: step.id, $0) && !early(step.id, $0) }.map {
          $0.end.map { [endKey($0)] } ?? $0.to
        }
      ).count
    }
    func nodeWidth(_ count: Int) -> CGFloat { count > 1 ? narrow : wide }
    func rowWidth(_ count: Int, _ width: CGFloat) -> CGFloat {
      CGFloat(count) * width + CGFloat(max(0, count - 1)) * colGap
    }
    let rowsWidth = max(
      byRow.map { rowWidth($0.count, nodeWidth($0.count)) }.max() ?? wide, rowWidth(ends.count, wide))
    let rowHeights = byRow.map { ids in ids.map(height).max() ?? 64 }
    /// Under a row: a short gap where one arrow goes straight down, room for a bus where they
    /// branch or meet.
    func gap(_ row: Int) -> CGFloat {
      let here = byRow[row]
      let next = row + 1 < rowCount ? byRow[row + 1].count : max(1, ends.count)
      let straight =
        here.count == 1 && next == 1
        && workflow.steps.first { $0.id == here[0] }.map { ways($0) <= 1 } ?? true
      return straight ? rowGap : busGap
    }

    // Arrows back, the shortest nearest the rows, each on its own lane at its side.
    struct Back {
      let from: String
      let outcome: String
      let to: String
    }
    var backs = workflow.steps.flatMap { step in
      step.outcomes.filter { workflow.isBack(from: step.id, $0) }.flatMap { outcome in
        outcome.to.map { Back(from: step.id, outcome: outcome.name, to: $0) }
      }
    }
    func row(of id: String) -> [String] { byRow[rows[id] ?? 0] }
    func leftmost(_ id: String) -> Bool { row(of: id).count > 1 && row(of: id).first == id }
    func rightmost(_ id: String) -> Bool { row(of: id).last == id }
    func span(_ back: Back) -> Int { (rows[back.from] ?? 0) - (rows[back.to] ?? 0) }
    var left: [Back] = []
    var right: [Back] = []
    for back in backs.sorted(by: { span($0) < span($1) }) {
      if leftmost(back.to) { left.append(back) } else { right.append(back) }
    }
    func room(_ count: Int) -> CGFloat {
      count > 0 ? laneStart + CGFloat(count - 1) * laneGap + labelRoom : 0
    }
    let originX = max(Self.left, pad + room(left.count))
    var rowTops: [CGFloat] = [top]
    for row in 0..<rowCount { rowTops.append(rowTops[row] + rowHeights[row] + gap(row)) }
    func rowY(_ row: Int) -> CGFloat { rowTops[row] }
    func centred(_ count: Int, _ index: Int, _ width: CGFloat) -> CGFloat {
      originX + (rowsWidth - rowWidth(count, width)) / 2 + CGFloat(index) * (width + colGap)
    }
    let nodes = byRow.enumerated().flatMap { row, ids in
      ids.enumerated().map { index, id in
        let width = nodeWidth(ids.count)
        return Node(
          id: id, x: centred(ids.count, index, width), y: rowY(row), width: width, height: rowHeights[row], row: row)
      }
    }
    let endTop = rowY(rowCount)
    let endBoxes = ends.enumerated().map { index, end in
      End(end: end, x: centred(ends.count, index, wide) + wide / 2, y: endTop + endSize / 2)
    }
    let box = Dictionary(nodes.map { ($0.id, $0) }) { first, _ in first }
    let rightEdge = originX + rowsWidth
    func laneX(_ onRight: Bool, _ index: Int) -> CGFloat {
      onRight ? rightEdge + laneStart + CGFloat(index) * laneGap : originX - laneStart - CGFloat(index) * laneGap
    }

    var edges: [Edge] = []
    var outs: [Out] = []
    var incoming: [String: Int] = [:]
    // Forward arrows: the outcomes of a step that lead to the same steps share one arrow, and each
    // arrow leaves the step's bottom at its own point.
    for step in workflow.steps {
      guard let from = box[step.id] else { continue }
      struct Way {
        let key: String
        var names: [String]
        let targets: [String]
        let end: TaskEnd?
      }
      var ways: [Way] = []
      var stubs: [TaskEnd: [String]] = [:]
      for outcome in step.outcomes where !workflow.isBack(from: step.id, outcome) {
        if let end = outcome.end, (rows[step.id] ?? 0) < rowCount - 1 {
          stubs[end, default: []].append(outcome.name)
          continue
        }
        let targets = outcome.end.map { [endKey($0)] } ?? outcome.to
        let key = targets.joined(separator: "|")
        if let index = ways.firstIndex(where: { $0.key == key }) {
          ways[index].names.append(outcome.name)
        } else {
          ways.append(Way(key: key, names: [outcome.name], targets: targets, end: outcome.end))
        }
      }
      for (index, end) in [TaskEnd.done, .dropped].filter({ stubs[$0] != nil }).enumerated() {
        let y = from.y + from.height / 2 + CGFloat(index) * (endSize + 24)
        let start = CGPoint(x: from.x + from.width, y: y)
        outs.append(
          Out(
            from: step.id, outcomes: stubs[end] ?? [], end: end, start: start,
            center: CGPoint(x: start.x + stub + endSize / 2, y: y)))
      }
      let bottom = from.y + from.height
      let below = gap(from.row)
      for (j, way) in ways.enumerated() {
        let exitX = from.x + from.width * CGFloat(j + 1) / CGFloat(ways.count + 1)
        let bus = bottom + below / 2 + (CGFloat(j) - CGFloat(ways.count - 1) / 2) * 6
        for to in way.targets {
          let endBox = way.end.flatMap { end in endBoxes.first { $0.end == end } }
          let target = box[to]
          guard endBox != nil || target != nil else { continue }
          let tx = endBox?.x ?? (target.map { $0.x + $0.width / 2 } ?? 0)
          let ty = endBox.map { $0.y - endSize / 2 } ?? target?.y ?? 0
          let targetRow = endBox != nil ? rowCount : target?.row ?? 0
          let points: [CGPoint]
          if targetRow > from.row + 1 {
            // Down the side, clear of the rows it passes.
            let lane = originX - 12 - CGFloat(j) * 5
            let before = ty - gap(targetRow - 1) / 2
            points = [
              CGPoint(x: exitX, y: bottom), CGPoint(x: exitX, y: bus), CGPoint(x: lane, y: bus),
              CGPoint(x: lane, y: before), CGPoint(x: tx, y: before), CGPoint(x: tx, y: ty),
            ]
          } else if abs(exitX - tx) < 0.5 {
            points = [CGPoint(x: exitX, y: bottom), CGPoint(x: tx, y: ty)]
          } else {
            points = [
              CGPoint(x: exitX, y: bottom), CGPoint(x: exitX, y: bus), CGPoint(x: tx, y: bus), CGPoint(x: tx, y: ty),
            ]
          }
          incoming[to, default: 0] += 1
          edges.append(
            Edge(
              id: "\(step.id)/\(way.key)/\(to)", from: step.id, outcomes: way.names, to: to, back: false,
              points: points,
              label: ways.count > 1 ? CGPoint(x: tx, y: ty - 12) : CGPoint(x: exitX, y: bottom + 12),
              rightLane: false, join: false))
        }
      }
    }
    for index in edges.indices { edges[index].join = (incoming[edges[index].to] ?? 0) > 1 }

    // Arrows back: out of the step's side, along its lane, into the target's side, each leaving and
    // entering at a height of its own; the words stand beside the lane between the two.
    for (onRight, lane) in [(false, left), (true, right)] {
      var exits: [String: Int] = [:]
      var entries: [String: Int] = [:]
      for (index, back) in lane.enumerated() {
        guard let from = box[back.from], let to = box[back.to] else { continue }
        let x = laneX(onRight, index)
        let dir: CGFloat = onRight ? 1 : -1
        func open(_ id: String) -> Bool { onRight ? rightmost(id) : leftmost(id) || row(of: id).count == 1 }
        func sideX(_ node: Node) -> CGFloat { onRight ? node.x + node.width : node.x }
        let exit = CGFloat(exits[back.from, default: 0])
        let entry = CGFloat(entries[back.to, default: 0])
        exits[back.from, default: 0] += 1
        entries[back.to, default: 0] += 1
        let outY = from.y + from.height - backInset - exit * slot
        let inY = to.y + backInset + entry * slot
        let out: [CGPoint] =
          open(back.from)
          ? [CGPoint(x: sideX(from), y: outY), CGPoint(x: x, y: outY)]
          : [
            CGPoint(x: sideX(from) - dir * (24 + exit * 12), y: from.y + from.height),
            CGPoint(x: sideX(from) - dir * (24 + exit * 12), y: from.y + from.height + 12 + exit * 6),
            CGPoint(x: x, y: from.y + from.height + 12 + exit * 6),
          ]
        let into: [CGPoint] =
          open(back.to)
          ? [CGPoint(x: x, y: inY), CGPoint(x: sideX(to), y: inY)]
          : [
            CGPoint(x: x, y: to.y - 12 - entry * 6),
            CGPoint(x: sideX(to) - dir * (24 + entry * 12), y: to.y - 12 - entry * 6),
            CGPoint(x: sideX(to) - dir * (24 + entry * 12), y: to.y),
          ]
        let low = out.last?.y ?? outY
        let high = into.first?.y ?? inY
        edges.append(
          Edge(
            id: "\(back.from)/\(back.outcome)/\(back.to)/back", from: back.from,
            outcomes: back.outcome.isEmpty ? [] : [back.outcome], to: back.to, back: true, points: out + into,
            label: CGPoint(x: x, y: (low + high) / 2), rightLane: onRight, join: false))
      }
    }

    let height = ends.isEmpty ? rowY(rowCount) - gap(rowCount - 1) : endTop + endSize + 20
    let outRoom = outs.isEmpty ? 0 : stub + endSize + 90
    return TaskFlowLayout(
      width: rightEdge + max(room(right.count), outRoom) + pad, height: height + pad, nodes: nodes, ends: endBoxes,
      edges: edges, outs: outs)
  }
}
