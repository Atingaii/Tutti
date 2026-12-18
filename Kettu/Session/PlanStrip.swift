import KettuKit
import SwiftUI

extension PlanEntry {
  /// The step the plan is on: the one in progress, else the first still to do.
  var currentIndex: Int? {
    items.firstIndex { $0.status == .inProgress } ?? items.firstIndex { $0.status == .pending }
  }

  /// The step's number for "3/5": the current one, or the last once all are done.
  var stepNumber: Int { (currentIndex ?? items.count - 1) + 1 }
}

/// Opacity from 1 to 0.38 and back over 1.6 s.
struct Breathing: ViewModifier {
  let active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if active && !reduceMotion {
      // 限制呼吸动画帧率上限为 30fps，并在 Reduce Motion 开启时静态渲染
      TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
        let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
        content.opacity(0.69 + 0.31 * cos(t * 2 * .pi))
      }
    } else {
      content
    }
  }
}

/// 导航栏下方居中贴合内容的原生液态玻璃计划胶囊（P1）：按步骤文字自然撑宽避免通栏大空白，
/// 轻点在胶囊正下方以系统原生 Popover 展开完整步骤清单，保持胶囊原位可见。
struct PlanStrip: View {
  let plan: PlanEntry
  let phase: PlanPhase
  var popoverWidth: CGFloat = 326
  @Binding var open: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let current = plan.currentIndex.map { plan.items[$0] } ?? plan.items.last
    Button {
      open.toggle()
    } label: {
      HStack(spacing: 7) {
        PlanProgressRing(items: plan.items, phase: phase, size: 15)
        Text(verbatim: "\(plan.stepNumber)/\(plan.items.count)")
          .monospacedDigit()
          .foregroundStyle(Palette.ink3)
          .fixedSize()
        if let current {
          Text(verbatim: "·")
            .foregroundStyle(Palette.faint)
            .fixedSize()
          Text(current.content)
            .fontWeight(.medium)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .contentTransition(.opacity)
        }
        Image(icon: .chevronDown)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.ink3)
          .rotationEffect(.degrees(open ? 180 : 0))
          .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.2), value: open)
          .fixedSize()
      }
      .font(.system(size: 13.5))
      .padding(.leading, 10)
      .padding(.trailing, 11)
      .frame(height: 34)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .kettuGlass(in: Capsule(), interactive: true)
    // 直接锚定在液态玻璃胶囊本体，确保系统气泡尖角精准指向胶囊底边中央。
    .popover(isPresented: $open, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
      PlanListPopover(plan: plan, phase: phase, width: popoverWidth)
        .presentationCompactAdaptation(.popover)
    }
    .padding(.horizontal, 16)
    .animation(.easeOut(duration: 0.2), value: plan.currentIndex)
    .accessibilityLabel(
      Text("Plan, step \(plan.stepNumber) of \(plan.items.count), \(current?.content ?? "")")
    )
    .accessibilityHint(open ? Text("Hides the plan") : Text("Shows the whole plan"))
  }
}

/// 锚定在计划胶囊正下方的系统原生 Popover 步骤清单：
/// 胶囊原位已展示进度与当前步骤，气泡内不再重复头部；短计划自然贴合内容高度，
/// 长计划封顶内滚并自动定位到当前步骤。
struct PlanListPopover: View {
  let plan: PlanEntry
  let phase: PlanPhase
  var width: CGFloat = 326
  var maxHeight: CGFloat = 332

  var body: some View {
    MenuMaxHeightCapLayout(maxHeight: maxHeight) {
      VStack(alignment: .leading, spacing: 0) {
        MenuAdaptiveScroll(scrollToID: plan.currentIndex) {
          ForEach(Array(plan.items.enumerated()), id: \.offset) { index, item in
            let current = index == plan.currentIndex
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              StepMark(status: item.status, current: current, phase: phase)
                .frame(width: 18)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
              Text(item.content)
                .font(.system(size: 15, weight: current ? .medium : .regular))
                .foregroundStyle(
                  item.status == .completed ? Palette.ink3 : current ? Palette.ink : Palette.ink2
                )
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(minHeight: 38)
            .background(
              current ? Palette.hover : Color.clear,
              in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .id(index)
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(stepState(item.status, current: current)))
          }
        }
      }
      .padding(6)
    }
    .frame(width: width)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Plan")
  }

  private func stepState(_ status: PlanItem.Status, current: Bool) -> String {
    if status == .completed { return String(localized: "Done") }
    return current ? String(localized: "Current step") : String(localized: "To do")
  }
}

private struct StepMark: View {
  let status: PlanItem.Status
  let current: Bool
  let phase: PlanPhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if status == .completed {
      Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.ok)
    } else if current {
      let color = phase == .ended ? Palette.ink3 : Palette.control
      ZStack {
        Circle().stroke(color.opacity(0.22), lineWidth: 2.5)
        Circle().trim(from: 0, to: 0.6).stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
      .frame(width: 15, height: 15)
      .modifier(Breathing(active: phase == .running && !reduceMotion))
    } else {
      Circle().strokeBorder(Palette.faint, lineWidth: 1.4).frame(width: 16, height: 16)
    }
  }
}
