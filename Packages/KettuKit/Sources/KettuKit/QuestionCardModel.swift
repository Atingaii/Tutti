import Foundation

extension PendingPermission {
  /// 是否包含等待用户作答的提问列表。
  public var hasQuestions: Bool {
    questions?.isEmpty == false
  }

  /// 会话内的待答提问在消息流卡片内直接作答，不拆分到底部 dock，避免题干与选项分离或卡片重复。
  public var answeredInlineInSession: Bool {
    hasQuestions
  }
}

/// 一组提问的纯值草稿状态：管理当前题索引、单选/多选集合、自定义文本及最终提交载荷。
/// 抽离到 KettuKit 中，确保会话内卡片、首页卡片与单元测试共享同一套状态规则。
public struct QuestionDraftState: Equatable, Sendable {
  public let questions: [PendingQuestion]
  public var index: Int
  public var choices: [Int: Set<Int>]
  public var texts: [Int: String]

  public init(
    questions: [PendingQuestion],
    index: Int = 0,
    choices: [Int: Set<Int>] = [:],
    texts: [Int: String] = [:]
  ) {
    self.questions = questions
    self.index = Self.clampedIndex(index, count: questions.count)
    self.choices = choices
    self.texts = texts
  }

  /// 当前有效的题目下标（自动收敛在合法范围内）。
  public var current: Int {
    Self.clampedIndex(index, count: questions.count)
  }

  /// 当前处于最后一题（或题目为空）。
  public var isLast: Bool {
    questions.isEmpty || current >= questions.count - 1
  }

  /// 当前是否可以返回上一题。
  public var canGoBack: Bool {
    current > 0
  }

  /// 当前题目的完整模型。
  public var currentQuestion: PendingQuestion? {
    questions.indices.contains(current) ? questions[current] : nil
  }

  /// 指定题目是否已有作答（已选选项或填写了非空白自定义文本）。
  public func given(_ question: Int) -> Bool {
    guard questions.indices.contains(question) else { return false }
    let hasChoice = !choices[question, default: []].isEmpty
    let hasText = !(texts[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return hasChoice || hasText
  }

  /// 已作答的题目总数。
  public var givenCount: Int {
    questions.indices.count { given($0) }
  }

  /// 是否至少有一道题已有作答。
  public var anyGiven: Bool {
    questions.indices.contains { given($0) }
  }

  /// 切换到指定题目下标，自动约束在有效范围内。
  public mutating func go(to step: Int) {
    index = Self.clampedIndex(step, count: questions.count)
  }

  /// 切换某道题中某个选项的选中状态；单选模式下会互斥并清空该题的自定义文本。
  public mutating func toggle(_ offset: Int, at question: Int? = nil) {
    let target = question ?? current
    guard questions.indices.contains(target) else { return }
    let item = questions[target]
    guard item.options.indices.contains(offset) else { return }
    var set = choices[target, default: []]
    if item.multiSelect {
      if set.contains(offset) { set.remove(offset) } else { set.insert(offset) }
    } else {
      set = [offset]
      texts[target] = nil
    }
    choices[target] = set
  }

  /// 更新某道题的自定义回答文本；单选模式下输入非空白内容会清空已有选项。
  public mutating func setText(_ text: String, at question: Int? = nil) {
    let target = question ?? current
    guard questions.indices.contains(target) else { return }
    texts[target] = text
    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !questions[target].multiSelect {
      choices[target] = []
    }
  }

  /// 跳过某道题并清空该题所有已选选项与自定义文本。
  public mutating func skip(_ question: Int? = nil) {
    let target = question ?? current
    guard questions.indices.contains(target) else { return }
    choices[target] = nil
    texts[target] = nil
  }

  /// 格式化某道题当前的已答文本摘要；保密题统一返回 `answeredLabel`。
  public func answerText(_ question: Int, answeredLabel: String) -> String? {
    guard questions.indices.contains(question), given(question) else { return nil }
    let item = questions[question]
    if item.secret { return answeredLabel }
    var parts = choices[question, default: []].sorted().compactMap { offset in
      item.options.indices.contains(offset) ? Self.splitOptionLabel(item.options[offset].label).label : nil
    }
    if let text = texts[question]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
      parts.append(text)
    }
    return parts.joined(separator: ", ")
  }

  /// 按题目顺序生成提交给主机的答案列表；所有题目都未作答时返回空数组（全部跳过）。
  public var answers: [QuestionAnswer] {
    questions.indices.compactMap { question in
      guard given(question) else { return nil }
      let text = texts[question]?.trimmingCharacters(in: .whitespacesAndNewlines)
      return QuestionAnswer(
        question: question,
        choices: choices[question, default: []].sorted(),
        text: text?.isEmpty == false ? text : nil
      )
    }
  }

  /// 拆分形如 `"方案 A (Recommended)"` 的选项标签与推荐标记。
  public static func splitOptionLabel(_ label: String) -> (label: String, recommended: Bool) {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let marker = "(Recommended)"
    guard trimmed.hasSuffix(marker) else { return (label, false) }
    let clean = String(trimmed.dropLast(marker.count)).trimmingCharacters(in: .whitespaces)
    return (clean, true)
  }

  /// 提取多题切换条中的短标题，优先使用非空 `header`，否则回退到调用方提供的占位标题。
  public static func stepTitle(for question: PendingQuestion, fallback: String) -> String {
    let header = question.header.trimmingCharacters(in: .whitespacesAndNewlines)
    return header.isEmpty ? fallback : header
  }

  /// 当 `header` 非空且与完整题干不同时返回它，避免单题卡片中重复出现相同文案。
  public static func headerNote(for question: PendingQuestion) -> String? {
    let header = question.header.trimmingCharacters(in: .whitespacesAndNewlines)
    let stem = question.question.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !header.isEmpty, header != stem else { return nil }
    return header
  }

  private static func clampedIndex(_ index: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return max(0, min(index, count - 1))
  }
}

/// 已答卡片中每一道题的标准化展示行：上问下答，明确区分文本回答、保密回答与跳过。
public struct AnsweredQuestionRow: Equatable, Sendable {
  public enum DisplayAnswer: Equatable, Sendable {
    case text(String)
    case secret
    case skipped
  }

  public let question: String
  public let answer: DisplayAnswer

  public init(_ item: AnsweredQuestion) {
    self.question = item.question
    if let raw = item.answer, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      self.answer = .text(raw)
    } else if item.answered {
      self.answer = .secret
    } else {
      self.answer = .skipped
    }
  }
}

/// 已答提问整体的摘要与配对列表模型，与桌面端 `AnsweredAsk` 语义保持一致。
public struct AnsweredQuestionSummary: Equatable, Sendable {
  public let rows: [AnsweredQuestionRow]
  public let answeredCount: Int
  public let totalCount: Int

  public init(questions: [AnsweredQuestion]) {
    self.rows = questions.map(AnsweredQuestionRow.init)
    self.answeredCount = questions.count { $0.answered }
    self.totalCount = questions.count
  }

  /// 是否所有题目均被跳过。
  public var allSkipped: Bool {
    answeredCount == 0
  }

  /// 是否为单题提问。
  public var isSingle: Bool {
    totalCount == 1
  }
}

/// 双操作按钮栏（如 Skip + Next/Submit）在给定宽度下的排布决策：
/// 宽裕时水平并排（优先等宽，一短一长时按需分配避免截断），窄屏或大字号下自动折为竖排堆叠。
public enum AdaptiveButtonPairArrangement: Equatable, Sendable {
  case horizontal(secondaryWidth: Double, primaryWidth: Double)
  case stacked
}

public enum AdaptiveButtonPairMetrics {
  /// Computes the button-pair arrangement from available width, spacing, and ideal button widths.
  public static func arrange(
    availableWidth: Double,
    spacing: Double,
    secondaryIdealWidth: Double,
    primaryIdealWidth: Double
  ) -> AdaptiveButtonPairArrangement {
    let safeSpacing = GeometrySafety.nonNegativeFinite(spacing)
    let safeSecondary = GeometrySafety.nonNegativeFinite(secondaryIdealWidth)
    let safePrimary = GeometrySafety.nonNegativeFinite(primaryIdealWidth)
    guard availableWidth.isFinite else {
      return .horizontal(secondaryWidth: safeSecondary, primaryWidth: safePrimary)
    }
    let room = availableWidth - safeSpacing
    guard room > 0, safeSecondary + safePrimary <= room else {
      return .stacked
    }
    let half = room / 2
    if max(safeSecondary, safePrimary) <= half {
      return .horizontal(secondaryWidth: half, primaryWidth: half)
    }
    let extra = room - safeSecondary - safePrimary
    return .horizontal(
      secondaryWidth: safeSecondary + extra / 2,
      primaryWidth: safePrimary + extra / 2
    )
  }
}
