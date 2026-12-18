import Foundation

/// 工作流交付物行的规范化展示文案，将主标题与可折行副标题分离，避免长说明横向撑宽布局。
public struct TaskDeliverableDisplay: Equatable, Sendable {
  /// 交付物主标题（单行展示）。
  public let title: String
  /// 交付物副标题（置于主标题下方，最多两行自然折行并尾部截断）；为空时仅展示单行主标题。
  public let subtitle: String?

  public init(title: String, subtitle: String?) {
    self.title = title
    self.subtitle = subtitle
  }

  /// 为文件类交付物生成主标题与副标题：优先展示说明文本，缺省时回退到不重复的文件名。
  public static func file(title: String, detail: String?, path: String) -> Self {
    let trimmedPath = nonEmpty(path)
    let fileName = trimmedPath.flatMap { nonEmpty(($0 as NSString).lastPathComponent) }
    let primary = nonEmpty(title) ?? fileName ?? trimmedPath ?? ""
    let detailText = nonEmpty(detail)
    let fallback = fileName == primary ? nil : fileName
    return Self(title: primary, subtitle: detailText ?? fallback)
  }

  /// 为链接类交付物生成主标题与副标题：优先展示说明文本，缺省时回退到不重复的域名。
  public static func link(title: String, detail: String?, url: String) -> Self {
    let trimmedURL = nonEmpty(url)
    let host = trimmedURL.flatMap(URL.init(string:))?.host().flatMap(nonEmpty)
    let primary = nonEmpty(title) ?? host ?? trimmedURL ?? ""
    let detailText = nonEmpty(detail)
    let fallback = host == primary ? nil : host
    return Self(title: primary, subtitle: detailText ?? fallback)
  }

  private static func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    return trimmed
  }
}
