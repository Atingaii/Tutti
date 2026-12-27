import KettuHighlight
import KettuKit
import SwiftUI

/// The measures a run's rows share: the chevron's column, which the track runs under, then the
/// column of the tools' tiles.
enum WorkMetrics {
  static let chevron: CGFloat = 12
  static let gap: CGFloat = 8
  static let tile: CGFloat = 22
  static let row: CGFloat = 34
  /// The track and its dots (`--thread-rail`).
  static let dot = Palette.threadRail
  static let track = Palette.threadRail.opacity(0.55)
}

/// A run of work folded into one row: the chevron, the steps' tiles stacked, what was done and
/// how long it took, and the pictures it made at the end. While it runs, or is the last thing of a
/// turn still running, the row ends with its latest thought's heading. Opened, each step is a row
/// on one track under the chevron; a step lifts into its Tool Call Card. A lone step is its own
/// line.
struct WorkLine: View {
  var id: String?
  let steps: [WorkStep]
  let model: SessionModel
  /// The last thing in the thread of a turn that still runs.
  var latest = false
  @Environment(\.openInPlace) private var openInPlace

  /// 工作组标识，用于将展开状态按组持久化到 `SessionModel`，避免增量补丁重绘丢失展开态。
  private var workId: String { id ?? ("work:" + (steps.first?.id ?? "")) }

  /// 运行中默认折叠，点击后展开状态保存在 `SessionModel` 中。
  private var open: Bool { model.isWorkExpanded(workId) }

  /// 当前正在运行中的最后一个工具调用（用于折叠摘要显示实时耗时与最新 1–2 行输出尾行预览）。
  private var activeTool: ToolEntry? { steps.last(where: \.isActive)?.tool }

  /// 运行中活跃工具的最新 1–2 行纯文本尾行预览。
  private var liveTailPreview: [String] {
    guard running, let live = activeTool else { return [] }
    return toolOutputTailPreview(from: live.content, maxLines: 2)
  }

  var body: some View {
    if steps.count == 1, let step = steps.first {
      HStack(alignment: .top, spacing: 8) {
        StepRow(step: step, model: model, lone: true)
        WorkThumbs(tools: tools, model: model).frame(height: WorkMetrics.row)
      }
    } else {
      group
    }
  }

  private var group: some View {
    let preview = open ? [] : liveTailPreview
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 8) {
        Button(action: toggle) {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: WorkMetrics.gap) {
              Image(icon: .chevronRight)
                .font(Typography.icon(14))
                .foregroundStyle(open ? Palette.threadMuted : Palette.threadFaint)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: WorkMetrics.chevron)
              ToolStack(kinds: kinds)
              summary.lineLimit(1).threadFont(15, relativeTo: .callout).shimmering(running)
              Spacer(minLength: 0)
              if running, let live = activeTool, let started = model.toolTimes.start(of: live.id) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                  Text(verbatim: StepTime.text(context.date.timeIntervalSince(started).rounded(.down)))
                    .threadFont(12.5, relativeTo: .caption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.control)
                    .fixedSize()
                    .padding(.leading, 8)
                }
              } else if let total {
                Text(verbatim: total)
                  .threadFont(13, relativeTo: .footnote)
                  .monospacedDigit()
                  .foregroundStyle(Palette.threadFaint)
                  .fixedSize()
                  .padding(.leading, 8)
              }
            }
            .frame(minHeight: 30)
            // 运行中长工具调用默认折叠为精炼摘要，在命令名与耗时下方展示最新 1–2 行纯文本尾行预览
            if !preview.isEmpty {
              ToolOutputTailPreview(lines: preview)
                .padding(.leading, WorkMetrics.chevron + WorkMetrics.gap)
                .padding(.bottom, 4)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(PressedGroundStyle())
        .accessibilityHint(open ? "Hides the steps" : "Shows the steps")
        WorkThumbs(tools: tools, model: model)
      }
      if open {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
            StepRow(step: step, model: model, first: index == 0, last: index == steps.count - 1)
          }
        }
      }
    }
  }

  private var tools: [ToolEntry] { steps.compactMap(\.tool) }
  private var memories: [MemoryWriteEntry] { steps.compactMap(\.memory) }

  private var running: Bool { steps.contains(where: \.isActive) }

  private func toggle() {
    openInPlace { model.toggleWorkExpanded(workId) }
  }

  /// "Edited 2 files, running 1 command" in gray, the failures in red, then the latest thought's
  /// heading while the run is going on. Thoughts are named only in a run of nothing else.
  private var summary: Text {
    if running, let live = steps.last(where: \.isActive)?.tool {
      let words = live.words(done: false, projectPath: model.folder, session: model.host.sessionTitle)
      let line = [words.verb, words.target].compactMap(\.self).joined(separator: " ")
      return Text(verbatim: line + "\u{2026}").foregroundStyle(Palette.threadText)
    }
    var summary = counts
    if latest, let title = steps.lazy.reversed().compactMap(Self.thoughtTitle).first {
      summary = Text("\(summary)\(Text(verbatim: " · " + title).foregroundStyle(Palette.threadText))")
    }
    return summary
  }

  private static func thoughtTitle(_ step: WorkStep) -> String? {
    if case .thought(let thought) = step { thought.title } else { nil }
  }

  private var counts: Text {
    let tools = tools
    let memories = memories
    guard !tools.isEmpty || !memories.isEmpty else {
      let ms = steps.reduce(0.0) { sum, step in
        if case .thought(let thought) = step { sum + (thought.durationMs ?? 0) } else { sum }
      }
      let text = ms >= 1000 ? Text("Thought for \(Int((ms / 1000).rounded())) s") : Text("Thought")
      return text.foregroundStyle(Palette.threadText)
    }
    let parts = WorkSummary.parts(tools, memory: memories)
    var pieces: [Text] = []
    var first = true
    func add(_ text: String, _ color: Color) {
      let words = first ? WorkSummary.capitalized(text) : text
      pieces.append(Text(verbatim: first ? words : ", " + words).foregroundStyle(color))
      first = false
    }
    if !parts.done.isEmpty { add(parts.done, Palette.threadText) }
    if let running = parts.running { add(running, Palette.threadText) }
    if parts.failed > 0 { add(WorkSummary.failedText(parts.failed), Palette.dangerStrong) }
    return BalancedReduce.reduce(pieces) { Text("\($0)\($1)") } ?? Text(verbatim: "")
  }

  /// How long the run took, once it is done and this device saw every step start and end.
  private var total: String? {
    guard !running else { return nil }
    var sum: TimeInterval = 0
    for step in steps {
      // A memory write takes no time of its own.
      if case .memory = step { continue }
      guard let duration = model.duration(of: step) else { return nil }
      sum += duration
    }
    return StepTime.text(sum)
  }

  /// Up to three of the run's kinds of step, in the order they first ran.
  private var kinds: [ImageResource] {
    var seen: [ImageResource] = []
    for step in steps where !seen.contains(step.kindIcon) { seen.append(step.kindIcon) }
    return Array(seen.prefix(3))
  }
}

/// "385ms", "4.2s", "48s", "4m 43s".
enum StepTime {
  static func text(_ seconds: TimeInterval) -> String {
    if seconds < 1 { return "\(Int((seconds * 1000).rounded()))ms" }
    if seconds < 10 { return "\((seconds * 10).rounded() / 10)s" }
    return Elapsed.text(seconds)
  }
}

/// A step's kind on a small white tile with the card's ring (`.stack`, `.stile`), as the run's row
/// and each step draw it.
struct ToolTile: View {
  let icon: ImageResource
  var failed = false
  /// On the opened card's head: a gray tile without the ring.
  var flat = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    Image(icon: icon).font(Typography.icon(13))
      .foregroundStyle(failed ? Palette.dangerStrong : Palette.iconInk)
      .frame(width: WorkMetrics.tile, height: WorkMetrics.tile)
      .background {
        if flat { shape.fill(Palette.subtle) } else { Color.clear.raised(.card, in: shape) }
      }
      .accessibilityHidden(true)
  }
}

/// The run's tools as small tiles laid over one another.
private struct ToolStack: View {
  let kinds: [ImageResource]

  var body: some View {
    HStack(spacing: -6) {
      ForEach(Array(kinds.enumerated()), id: \.offset) { _, icon in ToolTile(icon: icon) }
    }
    .accessibilityHidden(true)
  }
}

/// The pictures a run made or read, at the end of its folded row: at most three, then +N. The
/// row's words give way; the thumbnails never shrink. A tap opens the viewer.
private struct WorkThumbs: View {
  let tools: [ToolEntry]
  let model: SessionModel

  var body: some View {
    if let projectPath = model.folder {
      let items = tools.flatMap { $0.pictures(projectPath: projectPath, sessionId: model.id) }
      if !items.isEmpty {
        HStack(spacing: 4) {
          ForEach(items.prefix(3)) { item in
            Thumb(item: item, model: model)
          }
          if items.count > 3 {
            Text(verbatim: "+\(items.count - 3)").font(.caption).foregroundStyle(Palette.ink3)
          }
        }
        .fixedSize()
      }
    }
  }
}

/// A 38 by 26 point thumbnail, loaded once it comes near the screen. A picture holds no place
/// until it has loaded, so one that cannot be read leaves no empty box.
private struct Thumb: View {
  let item: MediaItem
  let model: SessionModel
  @State private var image: UIImage?
  @State private var loadedSource: MediaItem.Source?
  @State private var loadedScale: CGFloat?
  @State private var loadedRevision: UInt64?
  @State private var refreshGeneration: UInt64 = 0
  @Environment(\.displayScale) private var scale
  private static let size = CGSize(width: 38, height: 26)

  private struct LoadKey: Equatable {
    let id: MediaItem.Source
    let scale: CGFloat
    let refreshGeneration: UInt64
  }

  private var fileMediaGeneration: UInt64 {
    item.isMutableFile ? model.mediaGeneration : 0
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    // One decoded before, as for a row drawn again, shows at once.
    let currentImage = (loadedSource == item.source && loadedScale == scale) ? image : nil
    let shown = currentImage ?? MediaLoading.keptThumbnail(item, host: model.host, filling: Self.size, scale: scale)
    Group {
      if shown != nil || item.kind == .video {
        Button {
          model.view(item)
        } label: {
          Group {
            if let shown {
              Image(uiImage: shown).resizable().scaledToFill()
            } else {
              Palette.codeBlock.overlay {
                Image(icon: .play).font(Typography.icon(13)).accessibilityHidden(true)
                  .foregroundStyle(Palette.ink3)
              }
            }
          }
          .frame(width: Self.size.width, height: Self.size.height)
          .clipShape(shape)
          .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
          .mediaZoomSource(item)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.name))
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
      } else {
        Color.clear.frame(width: 0, height: 0)
      }
    }
    .task(id: LoadKey(id: item.id, scale: scale, refreshGeneration: refreshGeneration)) {
      guard item.kind != .video else { return }
      let sameTarget = loadedSource == item.source && loadedScale == scale
      if !sameTarget {
        image = nil
        loadedSource = nil
        loadedScale = nil
        loadedRevision = nil
      }
      if let kept = MediaLoading.keptThumbnailPayload(item, host: model.host, filling: Self.size, scale: scale) {
        if image == nil || loadedRevision != kept.revision {
          image = kept.thumbnail
          loadedSource = item.source
          loadedScale = scale
          loadedRevision = kept.revision
        }
        if !MediaLoading.needsRevalidation(item, host: model.host) {
          return
        }
      } else if image != nil && !item.isMutableFile {
        return
      }
      do {
        let loaded = try await MediaLoading.thumbnailPayload(item, host: model.host, filling: Self.size, scale: scale)
        guard !Task.isCancelled else { return }
        if image == nil {
          withAnimation(.easeOut(duration: 0.2)) { image = loaded.thumbnail }
        } else if loadedRevision != loaded.revision {
          image = loaded.thumbnail
        }
        loadedSource = item.source
        loadedScale = scale
        loadedRevision = loaded.revision
      } catch is CancellationError {
      } catch let failure as MediaFailure {
        switch failure {
        case .notFound, .forbidden, .notMedia:
          guard !Task.isCancelled else { return }
          image = nil
          loadedSource = nil
          loadedScale = nil
          loadedRevision = nil
        case .tooLarge, .unreadable, .unsupported:
          break
        }
      } catch {
      }
    }
    .onChange(of: fileMediaGeneration) { _, _ in
      guard item.isMutableFile else { return }
      refreshGeneration &+= 1
    }
    .onReceive(NotificationCenter.default.publisher(for: MediaLoading.didChangeFileNotification)) { notification in
      guard item.isMutableFile,
        let changedKey = MediaLoading.changedCacheKey(from: notification),
        changedKey == item.cacheKey(hostId: model.host.id)
      else { return }
      refreshGeneration &+= 1
    }
  }
}

/// A step's place on the track: the track above and below it, broken around its dot. A failed
/// step's dot is red; the running step's is larger, with a ring spreading from it.
private struct TrackNode: View {
  let step: WorkStep
  let first: Bool
  let last: Bool

  var body: some View {
    let gap: CGFloat = 7
    // The dot sits in the middle of the step's line, opened into its card or not.
    let center = WorkMetrics.row / 2
    VStack(spacing: 0) {
      Rectangle().fill(WorkMetrics.track).frame(width: 1.5, height: center - gap).opacity(first ? 0 : 1)
      Color.clear.frame(width: 1.5, height: gap * 2)
      Rectangle().fill(WorkMetrics.track).frame(width: 1.5).frame(maxHeight: .infinity).opacity(last ? 0 : 1)
    }
    .overlay(alignment: .top) {
      dot.frame(height: center * 2)
    }
    .frame(width: WorkMetrics.chevron)
    .accessibilityHidden(true)
  }

  /// 8.5 points in a ring of the page's ground; the running step's in blue with a tinted halo.
  @ViewBuilder private var dot: some View {
    let color = step.isActive ? Palette.control : step.failed ? Palette.dangerStrong : WorkMetrics.dot
    Circle().fill(color).frame(width: 8.5, height: 8.5)
      .padding(3)
      .background(Circle().fill(Palette.app))
      .background {
        if step.isActive { Circle().fill(Palette.controlTint).padding(-3) }
      }
  }
}

/// One step: its row on the run's track, the dot under the chevron and its tile in the stacked
/// tiles' column, then the verb, what it acted on, the lines it changed and its time. Tapped, the
/// row lifts into its Tool Call Card around it; a failed step opens by itself. A lone step has the
/// chevron in place of the track. A thought's row is its heading, and its card holds its words.
struct StepRow: View {
  let step: WorkStep
  let model: SessionModel
  var first = false
  var last = false
  var lone = false
  @Environment(\.openInPlace) private var openInPlace

  init(step: WorkStep, model: SessionModel, first: Bool = false, last: Bool = false, lone: Bool = false) {
    self.step = step
    self.model = model
    self.first = first
    self.last = last
    self.lone = lone
  }

  /// 仅失败且有详情的工具默认展开；运行中的长工具调用始终默认折叠为精炼摘要。
  private var defaultOpen: Bool {
    step.tool.map { $0.status == .failed && ToolCallCard.hasDetails($0) } ?? false
  }

  /// 展开状态绑定到 `SessionModel` 按 `entryId` 记忆，防止后续增量补丁冲掉用户的展开/收起选择。
  private var open: Bool {
    model.isToolExpanded(step.id, defaultOpen: defaultOpen)
  }

  /// 运行中折叠态下的最新 1–2 行纯文本尾行预览。
  private var runningPreview: [String] {
    guard !open, case .tool(let tool) = step, tool.isActive else { return [] }
    return toolOutputTailPreview(from: tool.content, maxLines: 2)
  }

  private var canOpen: Bool {
    switch step {
    case .tool(let tool): ToolCallCard.hasDetails(tool)
    case .thought(let thought): !thought.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .memory: false
    }
  }

  var body: some View {
    if case .memory(let memory) = step {
      memoryRow(memory)
    } else {
      stepRow
    }
  }

  /// A memory write opens nothing; its row holds its own Undo, so it is no button itself.
  private func memoryRow(_ memory: MemoryWriteEntry) -> some View {
    HStack(spacing: WorkMetrics.gap) {
      if lone {
        Color.clear.frame(width: WorkMetrics.chevron)
      }
      MemoryStepLine(entry: memory, model: model)
    }
    .frame(maxWidth: .infinity, minHeight: WorkMetrics.row, alignment: .leading)
    .padding(.leading, lone ? 0 : WorkMetrics.chevron + WorkMetrics.gap)
    .background(alignment: .topLeading) {
      if !lone { TrackNode(step: step, first: first, last: last) }
    }
    .accessibilityElement(children: .contain)
  }

  private var stepRow: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let preview = runningPreview
    return VStack(alignment: .leading, spacing: 0) {
      Button(action: toggle) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: WorkMetrics.gap) {
            if lone {
              Image(icon: .chevronRight)
                .font(Typography.icon(13))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: WorkMetrics.chevron)
                .opacity(canOpen ? 1 : 0)
            }
            switch step {
            case .tool(let tool):
              StepLine(
                tool: tool, time: model.duration(of: step), inline: lone, open: open, projectPath: model.folder,
                started: model.toolTimes.start(of: tool.id), session: model.host.sessionTitle)
            case .thought(let thought):
              ThoughtStepLine(thought: thought, time: model.duration(of: step), inline: lone)
            case .memory:
              EmptyView()
            }
          }
          .frame(maxWidth: .infinity, minHeight: open ? 38 : WorkMetrics.row, alignment: .leading)
          // 运行中折叠态下紧凑展示最新 1–2 行输出尾行预览，点击即可展开完整实时尾窗
          if !preview.isEmpty {
            ToolOutputTailPreview(lines: preview)
              .padding(
                .leading,
                (lone ? WorkMetrics.chevron + WorkMetrics.gap : 0) + WorkMetrics.tile + WorkMetrics.gap
              )
              .padding(.bottom, 4)
          }
        }
        .padding(.leading, open ? 8 : 0)
        .padding(.trailing, open ? 10 : 0)
        .contentShape(Rectangle())
      }
      .buttonStyle(PressedGroundStyle())
      .disabled(!canOpen)
      .accessibilityHint(open ? "Hides the details" : "Shows the details")
      if open {
        switch step {
        case .tool(let tool): ToolCallDetails(tool: tool, model: model)
        case .thought(let thought): ThoughtDetails(thought: thought)
        case .memory: EmptyView()
        }
      }
    }
    .background {
      if open {
        Color.clear.raised(.card, in: shape)
      }
    }
    .clipShape(shape)
    .padding(.leading, lone ? 0 : WorkMetrics.chevron + WorkMetrics.gap)
    .background(alignment: .topLeading) {
      if !lone { TrackNode(step: step, first: first, last: last) }
    }
    .accessibilityElement(children: .contain)
  }

  private func toggle() {
    openInPlace { model.toggleToolExpanded(step.id, defaultOpen: defaultOpen) }
  }
}

/// 运行中长工具调用折叠摘要下的精炼输出预览：最多展示最新 1–2 行纯文本尾行，避免原始日志刷屏。
struct ToolOutputTailPreview: View {
  let lines: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(verbatim: line)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(Palette.threadFaint)
          .lineLimit(1)
          .truncationMode(.tail)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A step's words on one line: its tile, the verb, what it acted on, +N −N, then its time or a
/// Failed or Stopped tag; opened, a chevron at the end. The running step's verb is in the present
/// and its time counts up in blue. A lone step's time follows its words; on the timeline it is at
/// the row's end.
struct StepLine: View {
  let tool: ToolEntry
  var time: TimeInterval?
  /// The time right after the words, as "· 385ms".
  var inline = false
  var open = false
  var projectPath: String?
  /// When the running step started, as this device saw it.
  var started: Date?
  var session: (String) -> String? = { _ in nil }

  var body: some View {
    let words = tool.words(done: !tool.isActive, projectPath: projectPath, session: session)
    HStack(spacing: WorkMetrics.gap) {
      ToolTile(icon: tool.kindIcon, failed: tool.status == .failed, flat: open)
      Text(verbatim: words.verb)
        .threadFont(14.5, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadInk)
        .lineLimit(1)
        .layoutPriority(1)
      if let target = words.target {
        Group {
          if words.mono {
            Text(verbatim: target).font(Typography.mono(13, relativeTo: .footnote)).tracking(-0.26)
          } else {
            Text(verbatim: target).threadFont(14, relativeTo: .subheadline)
          }
        }
        .foregroundStyle(Palette.threadText)
        .lineLimit(1)
        .truncationMode(.tail)
      }
      if tool.changesFiles, tool.isEdit {
        let counts = tool.diffCounts
        HStack(spacing: 4) {
          if counts.added > 0 { Text(verbatim: "+\(counts.added)").foregroundStyle(Palette.added) }
          if counts.removed > 0 { Text(verbatim: "\u{2212}\(counts.removed)").foregroundStyle(Palette.removed) }
        }
        .font(Typography.mono(12.5, relativeTo: .footnote))
        .fixedSize()
      }
      if inline, let stamp { stampText("· \(stamp)") }
      Spacer(minLength: 4)
      if tool.status == .failed || tool.status == .cancelled {
        ToolStatusMark(tool: tool)
      } else if tool.isActive, let started {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          stampText(StepTime.text(context.date.timeIntervalSince(started).rounded(.down)), live: true)
        }
      } else if !inline, let stamp {
        stampText(stamp)
      }
      if open {
        Image(icon: .chevronUp).font(Typography.icon(14)).foregroundStyle(Palette.threadFaint)
          .accessibilityHidden(true)
      }
    }
  }

  private var stamp: String? {
    guard !tool.isActive, tool.status == .completed, let time else { return nil }
    return StepTime.text(time)
  }

  private func stampText(_ text: String, live: Bool = false) -> some View {
    Text(verbatim: text)
      .threadFont(12.5, relativeTo: .caption)
      .monospacedDigit()
      .foregroundStyle(live ? Palette.control : Palette.threadFaint)
      .fixedSize()
  }
}

extension View {
  /// A light that runs through gray text still being written or run, every 1.8 s.
  func shimmering(_ active: Bool = true) -> some View { modifier(Shimmer(active: active)) }
}

private struct Shimmer: ViewModifier {
  let active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if active && !reduceMotion {
      content.overlay {
        content.foregroundStyle(Palette.ink)
          .mask { LoopLight(color: .white, period: 1.8, width: 0.45, from: -0.45, to: 1.25) }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    } else {
      content
    }
  }
}

/// A thought's words on one line: its tile, Thought, its heading, then its time; while it is being
/// written, Thinking with a light running through it.
private struct ThoughtStepLine: View {
  let thought: ThoughtEntry
  var time: TimeInterval?
  var inline = false

  var body: some View {
    HStack(spacing: WorkMetrics.gap) {
      ToolTile(icon: .brain)
      if thought.streaming {
        Text("Thinking").threadFont(14, .medium, relativeTo: .subheadline).shimmering().foregroundStyle(.secondary)
      } else {
        Text("Thought")
          .threadFont(14.5, .medium, relativeTo: .subheadline)
          .foregroundStyle(Palette.threadInk)
          .layoutPriority(1)
      }
      if let title = thought.title {
        Text(verbatim: title)
          .threadFont(14, relativeTo: .subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      if inline, let stamp { stampText("· \(stamp)") }
      Spacer(minLength: 4)
      if !inline, let stamp { stampText(stamp) }
    }
  }

  private var stamp: String? {
    guard !thought.streaming, let time else { return nil }
    return StepTime.text(time)
  }

  private func stampText(_ text: String) -> some View {
    Text(verbatim: text)
      .threadFont(12, relativeTo: .caption)
      .monospacedDigit()
      .foregroundStyle(.tertiary)
      .fixedSize()
  }
}

/// An opened thought: its words in a lighter ink on the card, with no label.
private struct ThoughtDetails: View {
  let thought: ThoughtEntry

  var body: some View {
    MarkdownText(markdown: thought.markdown, font: .subheadline, streaming: thought.streaming)
      .foregroundStyle(Palette.ink2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.top, 8)
      .padding(.bottom, 10)
      .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
  }
}

extension SessionModel {
  /// How long a step took, when this device saw it start and end; a thought says so itself.
  func duration(of step: WorkStep) -> TimeInterval? {
    switch step {
    case .tool(let tool): toolTimes.duration(of: tool.id)
    case .thought(let thought): thought.durationMs.map { $0 / 1000 }
    case .memory: nil
    }
  }
}

struct ToolStatusMark: View {
  let tool: ToolEntry

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    switch tool.status {
    case .pending, .inProgress, .completed: EmptyView()
    case .failed:
      Text("Failed")
        .threadFont(11, .medium, relativeTo: .caption2)
        .foregroundStyle(Palette.dangerStrong)
        .padding(.horizontal, 5)
        .frame(height: 18)
        .background(Palette.dangerTint, in: shape)
        .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
    case .cancelled:
      Text("Stopped")
        .threadFont(11, .medium, relativeTo: .caption2)
        .foregroundStyle(Palette.threadMuted)
        .padding(.horizontal, 5)
        .frame(height: 18)
        .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
    }
  }
}

/// A step opened: a white card with its row as the head and a section for each thing it holds:
/// the command when the row cuts it, what it printed or read or gave back, and the lines it
/// changed. No gray grounds; long lines scroll sideways inside the card.
struct ToolCallCard: View {
  let tool: ToolEntry
  let model: SessionModel
  let close: () -> Void

  static func hasDetails(_ tool: ToolEntry) -> Bool {
    !tool.content.isEmpty || command(tool) != nil || tool.rawInputDigest != nil
      || !MediaReferences.inTool(tool).isEmpty
  }

  /// The command as typed.
  private static func command(_ tool: ToolEntry) -> String? {
    guard tool.toolKind == .execute, McpCall.of(tool.title) == nil, let raw = tool.rawInput,
      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return raw
  }

  enum Section: Identifiable {
    case command(String)
    /// 以内容块位置作为稳定 ID，确保流式 `entry.appendOutput` 持续增量追加时原地刷新尾窗、不重建闪烁。
    case text(index: Int, label: LocalizedStringKey, text: String)
    case diff(index: Int, diff: ToolDiff)
    /// Pictures, sounds and links the tool gave back, by their place in its content; with no label
    /// they go on under the text before them.
    case refs(label: LocalizedStringKey?, refs: [IndexedRef])

    var id: String {
      switch self {
      case .command: "command"
      case .text(let index, _, _): "text:\(index)"
      case .diff(let index, let diff): "diff:\(index):\(diff.path)"
      case .refs(_, let refs): "refs:\(refs.first?.index ?? 0)"
      }
    }
  }

  struct IndexedRef {
    let index: Int
    let ref: ContentRef
  }

  static func sections(_ tool: ToolEntry) -> [Section] {
    var sections: [Section] = []
    if let command = command(tool) { sections.append(.command(command)) }
    for (index, content) in tool.content.enumerated() {
      switch content {
      case .markdown(let text, _):
        let label: LocalizedStringKey =
          switch tool.toolKind {
          case .execute: "Output"
          case .read: "Content"
          default: "Result"
          }
        let plain = ToolCallDetails.unfenced(text)
        if !plain.isEmpty { sections.append(.text(index: index, label: label, text: plain)) }
      case .diff(let diff):
        sections.append(.diff(index: index, diff: diff))
      case .ref(let ref):
        let item = IndexedRef(index: index, ref: ref)
        switch sections.last {
        case .refs(let label, let refs): sections[sections.count - 1] = .refs(label: label, refs: refs + [item])
        case .text: sections.append(.refs(label: nil, refs: [item]))
        default: sections.append(.refs(label: "Result", refs: [item]))
        }
      case .digest: break
      }
    }
    return sections
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      Button(action: close) {
        StepLine(
          tool: tool, time: model.toolTimes.duration(of: tool.id), inline: true, open: true, projectPath: model.folder,
          started: model.toolTimes.start(of: tool.id), session: model.host.sessionTitle
        )
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Hides the details")
      ToolCallDetails(tool: tool, model: model)
    }
    .clipShape(shape)
    .raised(.card, in: shape)
  }
}

/// What an opened step holds, under its row: a section for each of the command when the row cuts
/// it, what it printed or read or gave back, and the lines it changed; then its pictures.
struct ToolCallDetails: View {
  let tool: ToolEntry
  let model: SessionModel

  private var sections: [ToolCallCard.Section] { ToolCallCard.sections(tool) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      let sections = sections
      ForEach(sections) { section in
        sectionView(section)
      }
      if tool.isDigested { whole }
      let media = MediaReferences.inTool(tool)
      if !media.isEmpty {
        NamedMedia(paths: media, model: model)
          .padding(10)
          .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
      }
    }
    .task(id: tool.isDigested) {
      if tool.isDigested { await model.readWhole(tool.id) }
    }
  }

  /// The step's long parts while the host's whole entry is read, or the read failed.
  @ViewBuilder private var whole: some View {
    Group {
      if model.wholeFailed.contains(tool.id) {
        Button {
          Task { await model.readWhole(tool.id) }
        } label: {
          Label("Couldn't read", image: .refresh)
            .threadFont(13, relativeTo: .footnote)
            .foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 38)
    .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
  }

  @ViewBuilder private func sectionView(_ section: ToolCallCard.Section) -> some View {
    switch section {
    case .command(let command):
      CardSection(label: "Command", copy: command) { ClampedCommand(command: command) }
    case .text(_, let label, let text):
      OutputSection(label: label, text: text)
    case .diff(_, let diff):
      CardSection(label: "Changes", detail: Text((diff.path as NSString).lastPathComponent), copy: nil) {
        CompactDiff(diff: diff, inset: 0)
          .padding(.horizontal, -10)
      }
    case .refs(let label, let refs):
      if let label {
        CardSection(label: label, copy: nil) { carried(refs) }
      } else {
        carried(refs).padding(.horizontal, 10).padding(.bottom, 9)
      }
    }
  }

  /// What the tool gave back besides text: a picture as a thumbnail that opens larger, a sound with
  /// the player, a link as a chip.
  private func carried(_ refs: [ToolCallCard.IndexedRef]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(refs, id: \.index) { item in
        if case .image = item.ref,
          let picture = MediaItem(ref: item.ref, sessionId: model.id, entryId: tool.id, index: item.index)
        {
          ToolPicture(item: picture, model: model)
        } else {
          CarriedRef(ref: item.ref, entryId: tool.id, index: item.index, model: model)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// 剥离工具输出的外层围栏代码块，优先按协议精确解包（支持 3 个以上反引号围栏）。
  static func unfenced(_ text: String) -> String {
    let exact = unwrapFencedOutput(text)
    if exact != text { return exact }
    var lines = TextLines.split(text.trimmingCharacters(in: .whitespacesAndNewlines))
    if lines.first?.hasPrefix("```") == true, lines.count >= 2, lines.last?.hasPrefix("```") == true {
      lines = Array(lines.dropFirst().dropLast())
    }
    return lines.joined(separator: "\n")
  }

  /// Releases cached command syntax highlighting and prepared output chunks under memory pressure.
  static func trimMemory() {
    ClampedCommand.trimMemory()
    OutputSection.trimMemory()
  }
}

/// A section of the Tool Call Card: a small uppercase label, what it adds, Copy on the right, then
/// the content.
private struct CardSection<Content: View>: View {
  let label: LocalizedStringKey
  var detail: Text?
  var detailColor: Color = Palette.ink3
  let copy: String?
  @ViewBuilder let content: () -> Content
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(label)
          .textCase(.uppercase)
          .tracking(0.23)
          .threadFont(11.5, .medium, relativeTo: .caption2)
          .foregroundStyle(Palette.threadFaint)
        if let detail {
          detail.threadFont(12, .medium, relativeTo: .caption).foregroundStyle(detailColor).lineLimit(1)
        }
        Spacer(minLength: 6)
        if let copy {
          Button {
            UIPasteboard.general.string = copy
            copied = true
          } label: {
            Image(icon: copied ? .check : .copy).font(Typography.icon(14))
              .foregroundStyle(Palette.threadFaint)
              .frame(width: 24, height: 20)
              .contentShape(Rectangle().inset(by: -10))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(copied ? "Copied" : "Copy")
          .sensoryFeedback(.selection, trigger: copied)
        }
      }
      content()
    }
    .padding(.horizontal, 12)
    .padding(.top, 9)
    .padding(.bottom, 10)
    .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
  }
}

/// A command as typed, colored as shell; a long one folds to about ten lines under a fade, with
/// Show all.
private struct ClampedCommand: View {
  let command: String
  @Environment(\.openInPlace) private var openInPlace
  @State private var whole = false
  @State private var isLong = false

  private static let folded: CGFloat = 186
  /// Avoid running Tree-sitter bash highlighting synchronously on oversized heredoc scripts.
  private static let maxHighlightUnits = 16 * 1024

  private final class HighlightedBox {
    let text: AttributedString
    init(_ text: AttributedString) { self.text = text }
  }

  private static let cache: NSCache<NSString, HighlightedBox> = {
    let cache = NSCache<NSString, HighlightedBox>()
    cache.countLimit = 128
    cache.totalCostLimit = 512 * 1024
    return cache
  }()

  static func trimMemory() {
    cache.removeAllObjects()
  }

  private static func colored(_ command: String) -> AttributedString {
    let cost = command.utf16.count
    if cost > maxHighlightUnits {
      return AttributedString(command)
    }
    let key = command as NSString
    if let cached = cache.object(forKey: key) {
      return cached.text
    }
    let text = CodeLines(command, language: .bash).lines.enumerated().reduce(into: AttributedString()) {
      result, line in
      if line.offset > 0 { result += AttributedString("\n") }
      result += line.element
    }
    cache.setObject(HighlightedBox(text), forKey: key, cost: cost)
    return text
  }

  var body: some View {
    let long = isLong
    VStack(alignment: .leading, spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        Text(Self.colored(command))
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .tracking(-0.25)
          .foregroundStyle(Palette.threadInk)
          .lineSpacing(3)
          .fixedSize()
          .onGeometryChange(for: Bool.self) {
            $0.size.height > Self.folded + 1
          } action: { measuredLong in
            if isLong != measuredLong { isLong = measuredLong }
          }
      }
      .frame(maxHeight: whole || !long ? nil : Self.folded, alignment: .top)
      .clipped()
      .overlay(alignment: .bottom) {
        if long && !whole {
          LinearGradient(colors: [Palette.card.opacity(0), Palette.card], startPoint: .top, endPoint: .bottom)
            .frame(height: 52)
            .allowsHitTesting(false)
        }
      }
      if long {
        Button {
          openInPlace { whole.toggle() }
        } label: {
          HStack(spacing: 4) {
            Image(icon: whole ? .chevronUp : .chevronDown).font(Typography.icon(13))
            Text(whole ? "Show less" : "Show all")
          }
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.threadText)
          .frame(minHeight: 30)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .padding(.bottom, -6)
      }
    }
  }
}

/// Output, content or a result: its last 12 lines, "N earlier lines" opening the rest; lines that
/// pass or fail in green and red.
private struct OutputSection: View {
  let label: LocalizedStringKey
  let text: String
  @Environment(\.openInPlace) private var openInPlace
  @State private var whole = false

  private struct Prepared {
    let chunks: [AttributedString]
    let hidden: Int
    let exitCode: String?
  }

  private final class PreparedBox {
    let value: Prepared
    init(_ value: Prepared) { self.value = value }
  }

  private static let cache: NSCache<NSString, PreparedBox> = {
    let cache = NSCache<NSString, PreparedBox>()
    cache.countLimit = 64
    cache.totalCostLimit = 2 * 1024 * 1024
    return cache
  }()

  private static let maxCachedUnits = 256 * 1024

  static func trimMemory() {
    cache.removeAllObjects()
  }

  private static func prepared(for text: String, whole: Bool) -> Prepared {
    let cost = text.utf16.count
    let key: NSString? = cost <= maxCachedUnits ? ("\(whole ? "1" : "0"):\(text)" as NSString) : nil
    if let key, let cached = cache.object(forKey: key) {
      return cached.value
    }
    let lines = TextLines.split(text)
    let hidden = whole ? 0 : max(0, lines.count - 12)
    let chunks = chunkedOutput(lines.dropFirst(hidden))
    let value = Prepared(chunks: chunks, hidden: hidden, exitCode: parseExitCode(in: text))
    if let key {
      cache.setObject(PreparedBox(value), forKey: key, cost: cost)
    }
    return value
  }

  var body: some View {
    let prepared = Self.prepared(for: text, whole: whole)
    CardSection(label: label, copy: text) {
      VStack(alignment: .leading, spacing: 4) {
        if prepared.hidden > 0 {
          Button {
            openInPlace { whole = true }
          } label: {
            HStack(spacing: 5) {
              Image(icon: .chevronRight).font(Typography.icon(11))
              Text("^[\(prepared.hidden) earlier line](inflect: true)")
            }
            .threadFont(12, relativeTo: .caption)
            .foregroundStyle(Palette.threadFaint)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.bottom, 1)
        }
        ScrollView(.horizontal, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(prepared.chunks.enumerated()), id: \.offset) { _, chunk in
              Text(chunk)
                .lineSpacing(3)
                .fixedSize(horizontal: true, vertical: false)
            }
          }
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .tracking(-0.25)
        }
        if let exitCode = prepared.exitCode {
          Text("Exit code \(exitCode)")
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(exitCode == "0" ? Palette.threadMuted : Palette.dangerStrong)
            .padding(.top, 4)
        }
      }
    }
  }

  /// Groups visible lines into bounded attributed chunks so a regular `VStack` measures the true
  /// widest line (avoiding `LazyVStack.fixedSize()` collapsing to line 1's width) without building
  /// one oversized `Text` layer for long outputs.
  private static func chunkedOutput(_ lines: ArraySlice<String>, chunkSize: Int = 40) -> [AttributedString] {
    var chunks: [AttributedString] = []
    var index = lines.startIndex
    while index < lines.endIndex {
      let end = lines.index(index, offsetBy: chunkSize, limitedBy: lines.endIndex) ?? lines.endIndex
      var block = AttributedString()
      for pos in index..<end {
        if pos > index { block += AttributedString("\n") }
        let line = lines[pos]
        var piece = AttributedString(line.isEmpty ? " " : line)
        piece.foregroundColor = color(line)
        block += piece
      }
      chunks.append(block)
      index = end
    }
    return chunks
  }

  private static let exitCodeRegex = try? NSRegularExpression(pattern: #"[Ee]xit code:? (\d+)"#)

  /// "Exit code 1", when the output says so.
  private static func parseExitCode(in text: String) -> String? {
    guard let regex = Self.exitCodeRegex,
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let range = Range(match.range(at: 1), in: text)
    else { return nil }
    return String(text[range])
  }

  private static func color(_ line: String) -> Color {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("✓") || trimmed.hasPrefix("✔") { return Palette.ok }
    if trimmed.hasPrefix("✗") || trimmed.hasPrefix("✘") || trimmed.hasPrefix("✕") { return Palette.dangerStrong }
    return Palette.threadInk
  }
}
