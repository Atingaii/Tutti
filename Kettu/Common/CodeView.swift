import KettuKit
import SwiftUI

/// Where a file differs from its last commit, for the code's gutter: the lines added or changed,
/// and the lines before which lines were removed, by their 1-based numbers in the file.
nonisolated struct CodeChanges: Hashable, Sendable {
  var changed: Set<Int> = []
  var removedBefore: Set<Int> = []

  init(_ diff: LineDiff, lineCount: Int) {
    var next = 1
    var removed = false
    for line in diff.lines {
      switch line.kind {
      case .removed:
        removed = true
      case .added, .context:
        guard let number = line.newNumber else { continue }
        if line.kind == .added { changed.insert(number) }
        if removed { removedBefore.insert(number) }
        removed = false
        next = number + 1
      }
    }
    // Lines removed at the end mark the last line's foot, drawn at its top as the rest are.
    if removed { removedBefore.insert(min(next, max(lineCount, 1))) }
  }
}

/// Colored code with line numbers, its long lines wrapped, as the desktop's editor colors it;
/// lines changed since the last commit get a green bar at the edge and a red notch marks where
/// lines were removed. Only the lines on screen are drawn, so a long file scrolls as a short one.
/// A marked line is tinted blue for a moment as the page opens on it.
struct CodeView: View {
  let code: CodeLines
  /// A line to mark and bring to the middle, 1-based.
  var marked: Int?
  var changes: CodeChanges?
  /// What the line under the code says about the file.
  var facts: [Text] = []

  @State private var flashing = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface

  private var codeTraits: UITraitCollection? { TextSizeChoice.effectiveTraits(codeTextSize) }
  private var numFontUI: UIFont { Typography.codeMonoUI(11, like: .caption2, traits: codeTraits) }
  private var codeFont: Font { Typography.codeMono(12.5, relativeTo: .footnote, traits: codeTraits) }

  /// A digit of the numbers' mono face is 0.6 of its size wide.
  private var numbers: CGFloat {
    let _ = dynamicTypeSize
    return max(36, CGFloat(String(code.lines.count).count) * numFontUI.pointSize * 0.6 + 14)
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(code.lines.indices, id: \.self) { index in
            row(index).id(index + 1)
          }
          if !facts.isEmpty { factLine }
        }
        .padding(.top, 6)
      }
      .task {
        guard let marked else { return }
        proxy.scrollTo(marked, anchor: .center)
        try? await Task.sleep(for: .seconds(1.6))
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { flashing = false }
      }
    }
  }

  private var factLine: some View {
    facts.dropFirst().reduce(facts[0]) { line, fact in
      Text("\(line)\(Text(verbatim: "  ·  ").foregroundStyle(.tertiary))\(fact)")
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .padding(.leading, numbers + 12)
    .padding(.trailing, 14)
    .padding(.top, 16)
    .padding(.bottom, 24)
  }

  private func row(_ index: Int) -> some View {
    let _ = dynamicTypeSize
    let number = index + 1
    let isMarked = marked == number && flashing
    return HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(verbatim: "\(number)")
        .font(Font(numFontUI))
        .foregroundStyle(isMarked ? AnyShapeStyle(Palette.control) : AnyShapeStyle(.tertiary))
        .fontWeight(isMarked ? .semibold : .regular)
        .frame(width: numbers, alignment: .trailing)
        .accessibilityHidden(true)
      Text(code.lines[index].characters.isEmpty ? AttributedString(" ") : code.lines[index])
        .font(codeFont)
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 2)
    .padding(.trailing, 14)
    .overlay(alignment: .leading) {
      if changes?.changed.contains(number) == true {
        Rectangle().fill(Palette.ghOpen).frame(width: 3).padding(.leading, 5)
      }
    }
    .overlay(alignment: .topLeading) {
      // A changed line already has its bar; the notch marks lines that only went away.
      if changes?.removedBefore.contains(number) == true, changes?.changed.contains(number) != true {
        RemovedNotch().fill(Palette.ghClosed).frame(width: 7, height: 8).padding(.leading, 5).offset(y: -4)
          .accessibilityHidden(true)
      }
    }
    .background {
      if isMarked { Palette.control.opacity(0.09) }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text("Line \(number)"))
    .accessibilityValue(Text(code.lines[index]))
  }
}

/// The small triangle pointing into the code where lines were removed.
private nonisolated struct RemovedNotch: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
      path.closeSubpath()
    }
  }
}
