import KettuKit
import SwiftUI

/// Markdown conversation export preview sheet (`g3-session/export.html`) with file header,
/// excluded-content notice, and system Share sheet integration.
struct SessionExportSheet: View {
  let model: SessionModel

  @Environment(\.dismiss) private var dismiss
  @State private var exportURL: URL?

  private var title: String {
    sessionTitle(summary: model.summary, session: model.session) ?? String(localized: "Conversation")
  }

  private var filename: String {
    let cleaned =
      title
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let stem = cleaned.isEmpty ? "conversation" : String(cleaned.prefix(64))
    return "\(stem).md"
  }

  private var markdown: String {
    Self.buildMarkdown(model: model, title: title)
  }

  private var messageCount: Int {
    model.entries.reduce(0) { count, entry in
      switch entry {
      case .user(let u) where u.approval != true && u.kettu != true && u.kettuEvent?.isKettuDivider != true:
        count + 1
      case .agent(let a) where !a.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
        count + 1
      default:
        count
      }
    }
  }

  private var byteSizeText: String {
    let bytes = markdown.utf8.count
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header

      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 11) {
          Image(icon: .doc)
            .font(Typography.icon(19))
            .foregroundStyle(Palette.ink2)
            .frame(width: 36, height: 36)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))

          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: filename)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .truncationMode(.middle)
            Text("\(messageCount) messages · \(byteSizeText)")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 0)
        }
        .padding(12)

        Rectangle().fill(Palette.line).frame(height: 0.5)

        ScrollView {
          Text(verbatim: markdown)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 280)
      }
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 16)

      Text("Messages and replies as written, each tool call as one line. Tool output and thinking stay out.")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 12)

      Spacer(minLength: 14)

      HStack(spacing: 10) {
        Button("Cancel") { dismiss() }
          .buttonStyle(.secondary(.large, fill: true))

        if let exportURL {
          ShareLink(item: exportURL) {
            Label {
              Text("Share…")
            } icon: {
              Image(icon: .share)
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.large, fill: true))
        } else {
          ShareLink(item: markdown) {
            Label {
              Text("Share…")
            } icon: {
              Image(icon: .share)
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.large, fill: true))
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    .background(Palette.app)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .task {
      exportURL = writeTempMarkdownFile()
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Export conversation")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        Text("As a Markdown file")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }

  private func writeTempMarkdownFile() -> URL? {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kettu-export", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fileURL = dir.appendingPathComponent(filename)
    do {
      try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
      return fileURL
    } catch {
      return nil
    }
  }

  /// Builds a clean Markdown transcript excluding thinking blocks and raw tool outputs.
  @MainActor
  static func buildMarkdown(model: SessionModel, title: String) -> String {
    var lines: [String] = []
    lines.append("# \(title)")
    lines.append("")
    let agentName = model.agentName
    lines.append("- Agent: \(agentName)")
    if let modelName = model.config.first(where: { $0.category == .model })?.valueName, !modelName.isEmpty {
      lines.append("- Model: \(modelName)")
    }
    if let projectPath = model.projectPath, model.summary?.scratch != true {
      lines.append("- Project: \(model.host.projectName(projectPath))")
    }
    if let createdAt = model.session?.createdAt ?? model.summary?.createdAt {
      let started = Date(timeIntervalSince1970: createdAt / 1000).formatted(date: .abbreviated, time: .shortened)
      lines.append("- Started: \(started)")
    }
    let exported = Date.now.formatted(date: .abbreviated, time: .shortened)
    lines.append("- Exported: \(exported)")
    lines.append("")
    lines.append("---")

    for entry in model.entries {
      switch entry {
      case .user(let user):
        if user.approval == true || user.kettu == true || user.kettuEvent?.isKettuDivider == true { continue }
        let body = user.content.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { continue }
        lines.append("")
        lines.append("## You")
        lines.append("")
        lines.append(body)

      case .agent(let agent):
        let body = agent.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { continue }
        lines.append("")
        lines.append("## \(agentName)")
        lines.append("")
        lines.append(body)

      case .tool(let tool):
        let title = tool.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { continue }
        lines.append("")
        lines.append("> Tool: `\(title)`")

      case .decision(let decision):
        lines.append("")
        if let answer = decision.answer, answer.kind == .pick,
          let opt = decision.options.first(where: { $0.id == answer.optionId })
        {
          lines.append("> Decision: \(decision.title) — Picked \(opt.label)")
        } else {
          lines.append("> Decision: \(decision.title)")
        }

      default:
        // Thinking blocks, raw tool output, and internal records stay out.
        continue
      }
    }
    return lines.joined(separator: "\n")
  }
}
