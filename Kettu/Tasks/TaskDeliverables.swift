import KettuKit
import SwiftUI

/// What a task delivered, a row each: its pull requests with their state, its documents, files and
/// links, then its branch. On the ended task's page in a hairline card; in the delivery block of
/// the conversation it started from, `block` rows 40 high on the block's tint with its edge above
/// each.
struct TaskDeliverableRows: View {
  let deliverables: [TaskDeliveryEntry.Deliverable]
  var branch: String?
  let host: HostModel
  var block = false
  let openDocument: (_ artifactId: String, _ version: Int) -> Void
  @Environment(\.openURL) private var openURL
  /// The file whose sheet is open.
  @State private var openedFile: DeliveredPath?

  private struct DeliveredPath: Identifiable {
    let id: String
  }

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(deliverables.enumerated()), id: \.offset) { index, item in
        row(item, first: index == 0)
      }
      if let branch {
        TaskDeliveredRow(
          icon: .branch, color: Palette.iconInk, line: line(first: deliverables.isEmpty), block: block,
          titleTruncation: .middle
        ) {
          Text(verbatim: branch).font(Typography.mono(block ? 14 : 15, relativeTo: .callout))
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .sheet(item: $openedFile) { DeliveredFileSheet(host: host, path: $0.id) }
    .task(id: deliverables) {
      for case .pullRequest(let url) in deliverables {
        if let reference = URL(string: url).flatMap(GitHubReference.init(link:)) { host.references.read(reference) }
      }
    }
  }

  private func line(first: Bool) -> Color? {
    block ? Palette.successEdge : first ? nil : Palette.line
  }

  @ViewBuilder private func row(_ item: TaskDeliveryEntry.Deliverable, first: Bool) -> some View {
    switch item {
    case .pullRequest(let url):
      let reference = URL(string: url).flatMap(GitHubReference.init(link:))
      let found: PullRequest? =
        if let reference, case .pull(let pr) = host.references.found[reference.url] { pr } else { nil }
      Button {
        if let link = URL(string: url) { openURL(link) }
      } label: {
        TaskDeliveredRow(
          icon: PullRequestLook.icon(found?.state.rawValue ?? "open"),
          color: found.map { PullRequestLook.color($0.state.rawValue) } ?? Palette.iconInk, line: line(first: first),
          block: block
        ) {
          let label = reference.map { "#\($0.number)" } ?? url
          if let prTitle = found?.title, !prTitle.isEmpty {
            Text("\(Text(verbatim: label).fontWeight(.medium)) \(prTitle)")
          } else {
            Text(verbatim: label).fontWeight(.medium)
          }
        } end: {
          if let found { Text(Self.prState(found.state.rawValue)) }
        }
      }
      .buttonStyle(.plain)
    case .document(let artifactId, let version, let title):
      Button {
        openDocument(artifactId, version)
      } label: {
        TaskDeliveredRow(icon: .doc, color: Palette.iconInk, line: line(first: first), block: block) {
          Text(title).fontWeight(.medium)
        } end: {
          Text("Document · Version \(version)")
        }
      }
      .buttonStyle(.plain)
    case .file(let title, let detail, let path):
      let display = TaskDeliverableDisplay.file(title: title, detail: detail, path: path)
      Button {
        openedFile = DeliveredPath(id: path)
      } label: {
        TaskDeliveredRow(
          icon: .file, color: Palette.iconInk, line: line(first: first), block: block, subtitle: display.subtitle
        ) {
          Text(verbatim: display.title).fontWeight(.medium)
        }
      }
      .buttonStyle(.plain)
    case .link(let title, let detail, let url):
      let display = TaskDeliverableDisplay.link(title: title, detail: detail, url: url)
      Button {
        if let link = URL(string: url) { openURL(link) }
      } label: {
        TaskDeliveredRow(
          icon: .link, color: Palette.iconInk, line: line(first: first), block: block, subtitle: display.subtitle
        ) {
          Text(verbatim: display.title).fontWeight(.medium)
        }
      }
      .buttonStyle(.plain)
    }
  }

  static func prState(_ state: String) -> LocalizedStringKey {
    switch state {
    case "merged": "Merged"
    case "closed": "Closed"
    case "draft": "Draft"
    default: "Open (state)"
    }
  }
}

/// 单条任务交付物行，支持上方细分割线、右侧短状态标签以及标题下方的可折行副标题。
private struct TaskDeliveredRow<Title: View, End: View>: View {
  let icon: ImageResource
  let color: Color
  let line: Color?
  let block: Bool
  /// 置于主标题下方的说明副标题，最多两行自然折行并尾部截断。
  var subtitle: String? = nil
  var titleTruncation: Text.TruncationMode = .tail
  @ViewBuilder var title: Title
  @ViewBuilder var end: End

  private var hasSubtitle: Bool { subtitle != nil }

  var body: some View {
    let iconWidth = Typography.iconSpace(18)
    let spacing: CGFloat = block ? 9 : 10
    HStack(alignment: hasSubtitle ? .top : .center, spacing: spacing) {
      Image(icon: icon)
        .font(Typography.icon(block ? 17 : 18))
        .foregroundStyle(color)
        .frame(width: iconWidth, height: hasSubtitle ? Typography.iconSpace(block ? 20 : 21) : nil)
      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          title
            .font(.system(size: block ? 14.5 : 15))
            .foregroundStyle(block ? Palette.threadInk : Palette.ink)
            .lineLimit(1)
            .truncationMode(titleTruncation)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
          if End.self != EmptyView.self {
            // 不再使用 .fixedSize()，确保右侧短标签也严格受限在可用宽度内，不会横向撑出屏幕。
            end
              .font(.system(size: block ? 12.5 : 13))
              .foregroundStyle(block ? Palette.threadMuted : Palette.ink3)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
        if let subtitle {
          // 长说明或路径作为副标题自然折行（最多 2 行）并尾部省略，严格贴合父容器宽度。
          Text(verbatim: subtitle)
            .font(.system(size: block ? 12.5 : 13))
            .foregroundStyle(block ? Palette.threadMuted : Palette.ink3)
            .lineSpacing(2)
            .lineLimit(2)
            .truncationMode(.tail)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, block ? 9 : 11)
    .frame(maxWidth: .infinity, minHeight: block ? 40 : 46, alignment: .leading)
    // The block's 40 point rows still take a 44 point touch.
    .contentShape(Rectangle().inset(by: block ? -2 : 0))
    .overlay(alignment: .top) {
      if let line {
        Rectangle().fill(line).frame(height: 0.5).padding(.leading, block ? 0 : iconWidth + spacing)
      }
    }
  }
}

extension TaskDeliveredRow where End == EmptyView {
  init(
    icon: ImageResource, color: Color, line: Color?, block: Bool, subtitle: String? = nil,
    titleTruncation: Text.TruncationMode = .tail, @ViewBuilder title: () -> Title
  ) {
    self.init(
      icon: icon, color: color, line: line, block: block, subtitle: subtitle, titleTruncation: titleTruncation,
      title: title
    ) {
      EmptyView()
    }
  }
}
