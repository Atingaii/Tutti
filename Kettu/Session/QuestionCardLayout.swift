import KettuKit
import SwiftUI

/// 自适应双端头行：常规宽度下单行左右排布；窄屏或大号动态字体下自动折为两行，
/// 绝不将右侧操作按钮或标题横向挤出父容器。
struct AdaptiveHeaderRow<Leading: View, Trailing: View>: View {
  let spacing: CGFloat
  let stackedSpacing: CGFloat
  let trailingIndent: CGFloat
  private let leading: () -> Leading
  private let trailing: () -> Trailing

  init(
    spacing: CGFloat = 8,
    stackedSpacing: CGFloat = 4,
    trailingIndent: CGFloat = 0,
    @ViewBuilder leading: @escaping () -> Leading,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.spacing = spacing
    self.stackedSpacing = stackedSpacing
    self.trailingIndent = trailingIndent
    self.leading = leading
    self.trailing = trailing
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: spacing) {
        leading()
          .fixedSize(horizontal: true, vertical: false)
        Spacer(minLength: spacing)
        trailing()
          .fixedSize(horizontal: true, vertical: false)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

      VStack(alignment: .leading, spacing: stackedSpacing) {
        leading()
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        trailing()
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          .padding(.leading, trailingIndent)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }
}

/// 自适应键值对行：短内容保持紧凑左右单行排布；长文本、无空格长中文或超大字号下
/// 自动切换为上标签、下内容的垂直折行排布，彻底避免 `fixedSize()` 引起的横向溢出。
struct AdaptiveKeyValueRow<Label: View, Value: View>: View {
  let spacing: CGFloat
  let stackedSpacing: CGFloat
  private let label: () -> Label
  private let value: () -> Value

  init(
    spacing: CGFloat = 10,
    stackedSpacing: CGFloat = 3,
    @ViewBuilder label: @escaping () -> Label,
    @ViewBuilder value: @escaping () -> Value
  ) {
    self.spacing = spacing
    self.stackedSpacing = stackedSpacing
    self.label = label
    self.value = value
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: spacing) {
        label()
          .fixedSize(horizontal: true, vertical: false)
        Spacer(minLength: spacing)
        value()
          .fixedSize(horizontal: true, vertical: false)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

      VStack(alignment: .leading, spacing: stackedSpacing) {
        label()
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        value()
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .multilineTextAlignment(.leading)
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }
}

/// 选项标题与可选“推荐”徽章的自适应排版：短文案时同行并排，长中文或大字号时自动换行，
/// 既不把标题压成极窄竖条，也不把徽章推出卡片右边界。
struct AdaptiveOptionTitle<Badge: View>: View {
  let title: String
  let showBadge: Bool
  let font: Font
  let color: Color
  private let badge: () -> Badge

  init(
    title: String,
    showBadge: Bool,
    font: Font,
    color: Color,
    @ViewBuilder badge: @escaping () -> Badge
  ) {
    self.title = title
    self.showBadge = showBadge
    self.font = font
    self.color = color
    self.badge = badge
  }

  var body: some View {
    Group {
      if showBadge {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: title)
              .font(font)
              .foregroundStyle(color)
              .fixedSize(horizontal: true, vertical: false)
            badge()
              .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
              .font(font)
              .foregroundStyle(color)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            badge()
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
      } else {
        Text(verbatim: title)
          .font(font)
          .foregroundStyle(color)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }
}

/// 底部双操作按钮栏的自适应布局：调用 `KettuKit.AdaptiveButtonPairMetrics` 计算排布方案，
/// 宽裕时水平并排，窄屏或大字号下自动折为竖排（主按钮在上，次按钮在下）。
struct AdaptiveButtonPairLayout: Layout {
  let spacing: CGFloat

  init(spacing: CGFloat = 8) {
    self.spacing = spacing
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard !subviews.isEmpty else { return .zero }
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let maxWidth = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    guard subviews.count == 2 else {
      let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil))
      let width = proposedWidth ?? GeometrySafety.nonNegativeFinite(size.width)
      return CGSize(width: width, height: GeometrySafety.nonNegativeFinite(size.height))
    }
    let w0 = Double(GeometrySafety.nonNegativeFinite(subviews[0].sizeThatFits(.unspecified).width))
    let w1 = Double(GeometrySafety.nonNegativeFinite(subviews[1].sizeThatFits(.unspecified).width))
    switch AdaptiveButtonPairMetrics.arrange(
      availableWidth: Double(maxWidth),
      spacing: Double(gap),
      secondaryIdealWidth: w0,
      primaryIdealWidth: w1
    ) {
    case .horizontal(let secondaryWidth, let primaryWidth):
      let h0 = GeometrySafety.nonNegativeFinite(
        subviews[0].sizeThatFits(ProposedViewSize(width: CGFloat(secondaryWidth), height: nil)).height
      )
      let h1 = GeometrySafety.nonNegativeFinite(
        subviews[1].sizeThatFits(ProposedViewSize(width: CGFloat(primaryWidth), height: nil)).height
      )
      let width = proposedWidth ?? (CGFloat(secondaryWidth + primaryWidth) + gap)
      return CGSize(width: width, height: max(h0, h1))
    case .stacked:
      let hPrimary = GeometrySafety.nonNegativeFinite(
        subviews[1].sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil)).height
      )
      let hSecondary = GeometrySafety.nonNegativeFinite(
        subviews[0].sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil)).height
      )
      let width = proposedWidth ?? CGFloat(max(w0, w1))
      return CGSize(width: width, height: hPrimary + gap + hSecondary)
    }
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard !subviews.isEmpty else { return }
    let safeWidth = GeometrySafety.nonNegativeFinite(bounds.width)
    let safeHeight = GeometrySafety.nonNegativeFinite(bounds.height)
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    guard subviews.count == 2 else {
      subviews[0].place(
        at: CGPoint(x: bounds.minX, y: bounds.minY),
        proposal: ProposedViewSize(width: safeWidth, height: safeHeight))
      return
    }
    let w0 = Double(GeometrySafety.nonNegativeFinite(subviews[0].sizeThatFits(.unspecified).width))
    let w1 = Double(GeometrySafety.nonNegativeFinite(subviews[1].sizeThatFits(.unspecified).width))
    switch AdaptiveButtonPairMetrics.arrange(
      availableWidth: Double(safeWidth),
      spacing: Double(gap),
      secondaryIdealWidth: w0,
      primaryIdealWidth: w1
    ) {
    case .horizontal(let secondaryWidth, let primaryWidth):
      let sw = CGFloat(secondaryWidth)
      let pw = CGFloat(primaryWidth)
      subviews[0].place(
        at: CGPoint(x: bounds.minX, y: bounds.minY),
        proposal: ProposedViewSize(width: sw, height: safeHeight))
      subviews[1].place(
        at: CGPoint(x: bounds.minX + sw + gap, y: bounds.minY),
        proposal: ProposedViewSize(width: pw, height: safeHeight))
    case .stacked:
      let primaryHeight = GeometrySafety.nonNegativeFinite(
        subviews[1].sizeThatFits(ProposedViewSize(width: safeWidth, height: nil)).height
      )
      let secondaryHeight = GeometrySafety.nonNegativeFinite(
        subviews[0].sizeThatFits(ProposedViewSize(width: safeWidth, height: nil)).height
      )
      subviews[1].place(
        at: CGPoint(x: bounds.minX, y: bounds.minY),
        proposal: ProposedViewSize(width: safeWidth, height: primaryHeight))
      subviews[0].place(
        at: CGPoint(x: bounds.minX, y: bounds.minY + primaryHeight + gap),
        proposal: ProposedViewSize(width: safeWidth, height: secondaryHeight))
    }
  }
}

/// 底部双操作按钮栏容器。
struct AdaptiveActionRow<Secondary: View, Primary: View>: View {
  let spacing: CGFloat
  private let secondary: () -> Secondary
  private let primary: () -> Primary

  init(
    spacing: CGFloat = 8,
    @ViewBuilder secondary: @escaping () -> Secondary,
    @ViewBuilder primary: @escaping () -> Primary
  ) {
    self.spacing = spacing
    self.secondary = secondary
    self.primary = primary
  }

  var body: some View {
    AdaptiveButtonPairLayout(spacing: spacing) {
      secondary()
      primary()
    }
    .frame(minWidth: 0, maxWidth: .infinity)
  }
}

/// 展开已答提问时的“上问下答”配对列表，与桌面端 `AnsweredAsk` 保持一致的清晰层次：
/// 题干与长中文回答均完整自然换行，且严格限制在父容器宽度内绝不横向溢出。
struct PairedQuestionAnswerList<SecretView: View, SkippedView: View>: View {
  let rows: [AnsweredQuestionRow]
  let questionFont: Font
  let answerFont: Font
  let questionColor: Color
  let answerColor: Color
  let dividerColor: Color
  private let secretView: () -> SecretView
  private let skippedView: () -> SkippedView

  init(
    rows: [AnsweredQuestionRow],
    questionFont: Font,
    answerFont: Font,
    questionColor: Color,
    answerColor: Color,
    dividerColor: Color,
    @ViewBuilder secretView: @escaping () -> SecretView,
    @ViewBuilder skippedView: @escaping () -> SkippedView
  ) {
    self.rows = rows
    self.questionFont = questionFont
    self.answerFont = answerFont
    self.questionColor = questionColor
    self.answerColor = answerColor
    self.dividerColor = dividerColor
    self.secretView = secretView
    self.skippedView = skippedView
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
        if offset > 0 {
          Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
            .padding(.vertical, 8)
        }
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: row.question)
            .font(questionFont)
            .foregroundStyle(questionColor)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          answerContent(row.answer)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func answerContent(_ answer: AnsweredQuestionRow.DisplayAnswer) -> some View {
    switch answer {
    case .text(let text):
      Text(verbatim: text)
        .font(answerFont)
        .foregroundStyle(answerColor)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    case .secret:
      secretView()
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    case .skipped:
      skippedView()
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
  }
}
