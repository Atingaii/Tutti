import KettuKit
import SwiftUI
import UIKit
import WebKit

// Shared hi-fi Inbox components matching `g15-inbox` (`_canvas.css`).

// MARK: - Copy, Tones & Formatting

enum InboxCopy {
  /// Localized tag label for a non-blocking `AgentInboxKind`.
  static func messageTagLabel(_ kind: AgentInboxKind) -> LocalizedStringResource {
    switch kind {
    case .handOff: LocalizedStringResource("Inbox message kind: Your turn", defaultValue: "Your turn")
    case .defaultChosen: LocalizedStringResource("Inbox message kind: Picked a default", defaultValue: "Picked a default")
    case .report: LocalizedStringResource("Inbox message kind: Done", defaultValue: "Done")
    case .failed: LocalizedStringResource("Inbox message kind: Failed", defaultValue: "Failed")
    }
  }

  static func messageTagString(_ kind: AgentInboxKind) -> String {
    String(localized: messageTagLabel(kind))
  }

  /// Localized tag label and tone for a blocking `NeedItem`.
  @MainActor
  static func blockingTag(for item: NeedItem, asks: PendingAsks) -> (label: String, tone: AgentInboxTone) {
    if case .task = item.kind {
      return (String(localized: "Task"), .wait)
    }
    if item.suggestion(asks) != nil {
      return (String(localized: "Workflow"), .wait)
    }
    guard let ask = item.ask(asks) else {
      return (String(localized: "Request"), .wait)
    }
    switch ask {
    case .permission(let tool):
      if tool.effectivePermissionRisk == .destructive {
        let perm = String(localized: "Permission")
        let dest = String(localized: "Destructive")
        return ("\(perm) · \(dest)", .danger)
      }
      return (String(localized: "Permission"), .wait)
    case .decision:
      return (String(localized: "Decision"), .wait)
    case .questions:
      return (String(localized: LocalizedStringResource("Inbox request kind: Question", defaultValue: "Question")), .wait)
    case .plan:
      return (String(localized: "Plan"), .wait)
    case .settings:
      return (String(localized: "Settings"), .wait)
    case .surface(let e):
      return (e.surface == .terminal ? String(localized: "Terminal") : String(localized: "Browser"), .wait)
    case .device:
      return (String(localized: "Device"), .wait)
    case .projectMcp, .mcpChange, .mcpAsk:
      return ("MCP", .wait)
    case .botChange, .botTargetAccess, .botSshAccess:
      return (String(localized: "Bot"), .wait)
    case .sshAccess, .sshExec, .sshRollout:
      return ("SSH", .wait)
    case .routineChange:
      return (String(localized: "Routine"), .wait)
    case .projectHooks:
      return (String(localized: "Hooks"), .wait)
    case .memory:
      return (String(localized: "Memory"), .wait)
    case .control:
      return (String(localized: "Control"), .wait)
    case .hostRequest(let e):
      switch e.subject {
      case .site: return (String(localized: "Browser"), .wait)
      case .app: return (String(localized: "App"), .wait)
      case .computerSetup: return (String(localized: "Computer use"), .wait)
      }
    case .fileAccess:
      return (String(localized: "File access"), .wait)
    case .publish:
      return (String(localized: "Marketplace"), .wait)
    case .report:
      return (String(localized: "Report"), .wait)
    case .suggestion:
      return (String(localized: "Workflow"), .wait)
    case .genui:
      return (String(localized: "Request"), .wait)
    }
  }

  /// Display title for a blocking `NeedItem` row & detail page.
  @MainActor
  static func blockingTitle(for item: NeedItem, asks: PendingAsks, view: TaskView?) -> String {
    if case .task(let task) = item.kind {
      return task.title
    }
    if let suggestion = item.suggestion(asks) {
      return suggestion.title ?? suggestion.task
    }
    guard let ask = item.ask(asks) else {
      return item.title
    }
    switch ask {
    case .permission(let tool):
      if tool.toolKind == .execute {
        return InboxRequestFormatter.commandTitle(tool.rawInput ?? tool.title)
      }
      if !tool.title.isEmpty { return tool.title }
      return PermissionSubject.of(tool, folder: item.folder)
    case .decision(let entry):
      return entry.title.isEmpty ? String(localized: "Decision") : entry.title
    case .questions(let tool):
      return tool.permission?.questions?.first?.question ?? tool.question ?? tool.title
    case .plan(let tool):
      return InboxRequestFormatter.planTitle(markdown: tool.permission?.plan?.markdown)
        ?? String(localized: "Plan ready")
    case .mcpAsk(let tool):
      return tool.title.isEmpty ? item.title : tool.title
    case .publish(let e):
      switch e.action {
      case .unlist: return String(localized: "Unlist \(e.item.name)")
      case .delete: return String(localized: "Delete \(e.item.name)")
      case .publish, .other: return String(localized: "Publish \(e.item.name)")
      }
    case .fileAccess(let e):
      return e.shortSummary
    case .report(let e):
      return e.title
    case .genui(let e):
      return e.title
    case .botChange(let e):
      return e.bot.name
    case .botTargetAccess(let e):
      return e.requestedProjectName ?? e.hostName
    case .botSshAccess(let e):
      return e.alias.isEmpty ? e.endpoint : e.alias
    case .sshExec(let e):
      return InboxRequestFormatter.commandTitle(e.command)
    case .routineChange(let e):
      return e.routine.name
    default:
      return item.title
    }
  }

  /// Outcome label & tone for a completed `AgentInboxItem` on the Done tab.
  static func doneOutcome(for item: AgentInboxItem) -> (label: String, tone: InboxDoneOutcomeTone) {
    let explicit = item.done?.label?.trimmingCharacters(in: .whitespacesAndNewlines)
    let answer = item.done?.answer
    let tone: InboxDoneOutcomeTone = {
      switch answer {
      case .approve?: return .ok
      case .decline?: return .danger
      case .archive?: return .mute
      case .reply(let option, let text)?:
        if item.kind == .defaultChosen,
          (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
          (item.recommendedOption == nil || option == item.recommendedOption?.id)
        {
          return .mute
        }
        if item.kind == .handOff { return .info }
        if item.kind == .failed { return .mute }
        return .ok
      case nil:
        return .mute
      }
    }()
    if let explicit, !explicit.isEmpty {
      return (explicit, tone)
    }
    switch answer {
    case .approve?: return (String(localized: "Approved"), .ok)
    case .decline?: return (String(localized: "Declined"), .danger)
    case .archive?: return (String(localized: "Archived"), .mute)
    case .reply(let option, let text)?:
      if item.kind == .defaultChosen {
        if let rec = item.recommendedOption, option == rec.id,
          (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        {
          return (String(localized: "Kept the default"), .mute)
        }
        if let option, let picked = item.options?.first(where: { $0.id == option }) {
          return (String(localized: "Picked \(picked.title)"), .ok)
        }
      }
      if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
        return (text, tone)
      }
      if let option, let picked = item.options?.first(where: { $0.id == option }) {
        return (picked.title, tone)
      }
      return (String(localized: "Answered"), .mute)
    case nil:
      return (String(localized: "Done"), .mute)
    }
  }

  /// Day section title for Done tab (`Today`, `Yesterday`, or formatted date).
  static func dayBucketTitle(_ bucket: InboxDoneDayBucket) -> String {
    switch bucket {
    case .today: String(localized: "Today")
    case .yesterday: String(localized: "Yesterday")
    case .day(let date): date.formatted(.dateTime.month(.abbreviated).day())
    }
  }

  /// Clock time formatted for Done tab rows (`8:42`, `6:20 PM`).
  static func doneClock(_ ms: Double) -> String {
    Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
  }

  static func textColor(for tone: AgentInboxTone) -> Color {
    switch tone {
    case .wait: Palette.att
    case .danger: Palette.danger
    case .info: Palette.control
    case .ok: Palette.success
    }
  }

  static func pillColors(for tone: AgentInboxTone) -> (ink: Color, bg: Color) {
    switch tone {
    case .wait: (Palette.att, Palette.attTint)
    case .danger: (Palette.danger, Palette.dangerTint)
    case .info: (Palette.primaryInk, Palette.primaryBg)
    case .ok: (Palette.success, Palette.successTint)
    }
  }

  static func outcomeColor(for tone: InboxDoneOutcomeTone) -> Color {
    switch tone {
    case .ok: Palette.success
    case .danger: Palette.danger
    case .info: Palette.control
    case .mute: Palette.ink2
    }
  }
}

// MARK: - Visual Marks & Pills

/// Colored status pill matching `.ix-pill` (`22pt` height, `7pt` radius).
struct InboxTagPill: View {
  let text: String
  let tone: AgentInboxTone

  var body: some View {
    let colors = InboxCopy.pillColors(for: tone)
    Text(verbatim: text)
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
      .foregroundStyle(colors.ink)
      .lineLimit(1)
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(colors.bg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .fixedSize()
  }
}

/// Subtle bordered outcome tag on Done tab rows (`g15-inbox-done.png`).
struct InboxDoneOutcomeTag: View {
  let text: String
  let tone: InboxDoneOutcomeTone

  var body: some View {
    let color = InboxCopy.outcomeColor(for: tone)
    Text(verbatim: text)
      .font(Typography.scaled(12, .medium, relativeTo: .caption))
      .foregroundStyle(color)
      .lineLimit(1)
      .padding(.horizontal, 6.5)
      .frame(height: 20)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.75)
      )
      .fixedSize()
  }
}

/// 30pt (list) or 26pt (detail) Agent circle or squircle Bot avatar matching `.ix-row .mk` / `.mkb`.
struct InboxAgentMark: View {
  let agentId: String?
  let bot: BotView?
  let botFallbackName: String?
  let host: HostModel?
  var size: CGFloat = 30
  var dimmed = false

  var body: some View {
    Group {
      if let bot, let host {
        BotAvatarView(
          avatar: bot.avatar,
          size: size,
          host: host,
          botId: bot.id,
          fallbackName: botFallbackName ?? bot.name
        )
        .clipShape(RoundedRectangle(cornerRadius: size >= 28 ? 9 : 8, style: .continuous))
      } else {
        Bubble(size: size) {
          AgentMark(agentId ?? "", size: size * 0.54)
        }
      }
    }
    .opacity(dimmed ? 0.85 : 1)
  }
}

/// Hairline inset row separator matching `.ix-row + .ix-row::before` (`left: 64px`).
struct InboxRowDivider: View {
  var leading: CGFloat = 64

  var body: some View {
    Rectangle()
      .fill(Palette.line)
      .frame(height: 0.5)
      .padding(.leading, leading)
  }
}

/// Floating Liquid Glass **Running now** pill centered at the bottom of the Inbox page (`.ix-rn`).
struct InboxRunningNowPill: View {
  let runningCount: Int
  let needsYouCount: Int
  let live: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        DotMatrix(size: 15, tint: Palette.fox, live: live)
        if runningCount > 0 {
          Text("\(runningCount) running")
            .foregroundStyle(Palette.ink)
            .monospacedDigit()
            .fixedSize(horizontal: true, vertical: false)
        }
        if runningCount > 0 && needsYouCount > 0 {
          Text(verbatim: "·")
            .foregroundStyle(Palette.faint)
            .fixedSize()
        }
        if needsYouCount > 0 {
          HStack(spacing: 6) {
            Circle()
              .fill(Palette.attDot)
              .frame(width: 7, height: 7)
            Text("\(needsYouCount) need you")
              .foregroundStyle(Palette.att)
              .monospacedDigit()
              .fixedSize(horizontal: true, vertical: false)
          }
          .fixedSize(horizontal: true, vertical: false)
        }
        Image(icon: .chevronUp)
          .font(Typography.icon(15, .medium))
          .foregroundStyle(Palette.faint)
          .padding(.leading, 2)
      }
      .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
      .lineLimit(1)
      .padding(.leading, 14)
      .padding(.trailing, 16)
      .frame(height: 50)
      .contentShape(Capsule())
      .kettuGlass(in: Capsule(), interactive: true)
    }
    .buttonStyle(PressScale(scale: 0.97))
    .accessibilityLabel(Text("Running now"))
  }
}

// MARK: - Detail Cards (Facts, Task Summary, Link, Preview, Flow Chips)

/// One fact row inside `InboxFactsCard`.
struct InboxFactRowData: Identifiable, Hashable {
  let id: String
  let label: String
  let value: String
  var mono: Bool = false
  var danger: Bool = false
}

/// Grouped rounded facts card matching `.ix-facts` (`g15-inbox-perm.png`).
struct InboxFactsCard: View {
  let rows: [InboxFactRowData]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        if index > 0 {
          Rectangle()
            .fill(Palette.line)
            .frame(height: 0.5)
            .padding(.leading, 14)
        }
        HStack(alignment: .top, spacing: 12) {
          Text(verbatim: row.label)
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .frame(width: 84, alignment: .leading)
          Text(verbatim: row.value)
            .font(
              row.mono
                ? Typography.mono(13.5, relativeTo: .footnote)
                : Typography.scaled(15, relativeTo: .subheadline)
            )
            .foregroundStyle(row.danger ? Palette.danger : (row.mono ? Palette.threadInk : Palette.ink))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 46, alignment: .leading)
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Palette.line, lineWidth: 0.5)
    )
  }
}

/// Status display for the compact Task card at the bottom of the reading page.
enum InboxTaskCardStatus {
  case waitingOnYou
  case running
  case finished
  case paused
  case failed

  var label: LocalizedStringResource {
    switch self {
    case .waitingOnYou: LocalizedStringResource("Waiting on you", defaultValue: "Waiting on you")
    case .running: LocalizedStringResource("Running", defaultValue: "Running")
    case .finished: LocalizedStringResource("Finished", defaultValue: "Finished")
    case .paused: LocalizedStringResource("Paused", defaultValue: "Paused")
    case .failed: LocalizedStringResource("Failed", defaultValue: "Failed")
    }
  }

  var color: Color {
    switch self {
    case .waitingOnYou: Palette.ink3
    case .running: Palette.ink3
    case .finished: Palette.success
    case .paused: Palette.warning
    case .failed: Palette.danger
    }
  }
}

/// Compact single-row tappable **Task** card matching `.ix-task` (`g15-inbox-perm.png`, `m-pick.html`, `m-handoff.html`).
struct InboxTaskSummaryCard: View {
  let title: String
  let subtitle: String
  let status: InboxTaskCardStatus
  let ringStates: [StepState]
  let ended: Bool
  let action: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Task")
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        Spacer(minLength: 0)
        Text(status.label)
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(status.color)
      }
      .padding(.horizontal, 4)

      Button(action: action) {
        HStack(spacing: 12) {
          TaskRing(states: ringStates.isEmpty ? [.done] : ringStates, ended: ended, size: 22, line: 2.5)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
              .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(verbatim: subtitle)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Image(icon: .chevronRight)
            .font(Typography.icon(15))
            .foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 58)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
      .buttonStyle(RowPressStyle())
    }
  }
}

/// Shared image cache for `AgentInboxOptionPreview` session blobs.
private final class InboxPreviewImageCache: @unchecked Sendable {
  static let shared = InboxPreviewImageCache()
  private let cache: NSCache<NSString, UIImage> = {
    let c = NSCache<NSString, UIImage>()
    c.countLimit = 48
    return c
  }()

  func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
  func store(_ image: UIImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
}

/// Renders one `AgentInboxOptionPreview` (session blob image, artifact thumbnail, or sandboxed HTML),
/// using `sessions.blob({ sessionId, hash })` identically to `DecisionPreviewView`.
struct InboxOptionPreviewView: View {
  let option: AgentInboxOption
  let sessionId: String
  let host: HostModel?

  @State private var image: UIImage?
  @State private var artifact: ArtifactSummary?
  @State private var loadedHTML: String?
  @State private var loading = false

  private var blobHash: String? { option.preview?.preferredImageBlob }
  private var artifactId: String? {
    option.preview?.kind == .artifact ? option.preview?.artifactId : nil
  }
  private var htmlBlobHash: String? {
    option.preview?.kind == .html ? option.preview?.htmlBlob : nil
  }
  private var directHTML: String? {
    option.preview?.kind == .html ? option.preview?.html : nil
  }

  var body: some View {
    ZStack {
      Palette.subtle
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let artifact, let host {
        ArtifactThumbnail(host: host, artifact: artifact)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let html = directHTML ?? loadedHTML {
        InboxHTMLSnippetView(html: html)
          .allowsHitTesting(false)
      } else if loading {
        ProgressView().controlSize(.small)
      } else {
        Text(verbatim: option.title)
          .font(Typography.scaled(16, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.primaryInk)
          .lineLimit(2)
          .multilineTextAlignment(.center)
          .padding(8)
      }
    }
    .clipped()
    .task(id: "\(host?.id ?? ""):\(sessionId):\(blobHash ?? ""):\(artifactId ?? ""):\(htmlBlobHash ?? "")") {
      await loadPreview()
    }
  }

  private func loadPreview() async {
    guard let host, host.state.isConnected else { return }
    if let blobHash {
      let cacheKey = "\(host.id):\(sessionId):\(blobHash)"
      if let cached = InboxPreviewImageCache.shared.image(for: cacheKey) {
        image = cached
        return
      }
      loading = true
      defer { loading = false }
      if let loaded = try? await host.client.blob(sessionId, hash: blobHash),
        let decoded = UIImage(data: loaded.bytes)
      {
        InboxPreviewImageCache.shared.store(decoded, for: cacheKey)
        image = decoded
      }
      return
    }
    if let artifactId {
      loading = true
      defer { loading = false }
      if let list = try? await host.client.artifacts() {
        artifact = list.first { $0.id == artifactId }
      }
      return
    }
    if let htmlBlobHash, directHTML == nil {
      loading = true
      defer { loading = false }
      if let loaded = try? await host.client.blob(sessionId, hash: htmlBlobHash),
        let text = String(data: loaded.bytes, encoding: .utf8)
      {
        loadedHTML = text
      }
    }
  }
}

/// Non-interactive sandboxed HTML preview for `html` option previews.
private struct InboxHTMLSnippetView: UIViewRepresentable {
  let html: String

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: .zero, configuration: config)
    view.isOpaque = false
    view.backgroundColor = .clear
    view.scrollView.isScrollEnabled = false
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ view: WKWebView, context: Context) {
    let wrapped = """
      <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
      <style>html,body{margin:0;padding:6px;background:transparent;font-family:-apple-system,sans-serif;overflow:hidden;display:flex;align-items:center;justify-content:center;min-height:100vh;box-sizing:border-box;}</style>
      </head><body>\(html)</body></html>
      """
    view.loadHTMLString(wrapped, baseURL: nil)
  }
}

/// Wrapping horizontal flow layout for quick-reply suggestion chips (`.ix-sugs`).
struct InboxFlowChips: Layout {
  var spacing: CGFloat = 8
  var lineSpacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxWidth = GeometrySafety.proposalWidth(proposal.width) ?? 340
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    for view in subviews {
      let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
      let w = GeometrySafety.nonNegativeFinite(size.width)
      let h = GeometrySafety.nonNegativeFinite(size.height)
      if x > 0 && x + w > maxWidth {
        x = 0
        y += rowHeight + lineSpacing
        rowHeight = 0
      }
      x += w + spacing
      rowHeight = max(rowHeight, h)
    }
    return CGSize(width: maxWidth, height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let maxWidth = GeometrySafety.nonNegativeFinite(bounds.width)
    var x = bounds.minX
    var y = bounds.minY
    var rowHeight: CGFloat = 0
    for view in subviews {
      let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
      let w = min(maxWidth, GeometrySafety.nonNegativeFinite(size.width))
      let h = GeometrySafety.nonNegativeFinite(size.height)
      if x > bounds.minX && (x - bounds.minX) + w > maxWidth {
        x = bounds.minX
        y += rowHeight + lineSpacing
        rowHeight = 0
      }
      view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: h))
      x += w + spacing
      rowHeight = max(rowHeight, h)
    }
  }
}
