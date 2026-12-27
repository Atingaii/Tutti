import KettuKit
import SwiftUI

/// Renders a macOS `file_access` thread entry (blocking tool ask, settled tool line, or active
/// turn-end fallback hint card).
struct FileAccessEntryView: View {
  let entry: FileAccessEntry
  let model: SessionModel

  var body: some View {
    if entry.isSettledTool {
      FileAccessSettledLine(entry: entry, model: model)
    } else if entry.isActiveFallback {
      FileAccessFallbackCard(entry: entry, model: model)
    } else if entry.isWaitingTool {
      FileAccessWaitingCard(entry: entry, model: model)
    }
  }
}

/// Blocking `request_file_access` card rendered while the host waits for macOS file privacy access.
/// Because macOS TCC dialogs only appear on the Mac itself, iOS explains where to finish it, shows
/// the requested protected paths and options preview, and lets the user tap Not now to decline.
struct FileAccessWaitingCard: View {
  let entry: FileAccessEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var declined = 0

  private var inferredHome: String {
    FileAccessPathClassifier.inferHomeDir(from: entry.paths)
  }

  private var describedPaths: [ProtectedPathInfo] {
    entry.paths.prefix(3).map {
      FileAccessPathClassifier.describeFileAccessPath(
        $0, homeDir: inferredHome, isDirectoryHint: entry.hasDirectory && entry.paths.count == 1 ? true : nil)
    }
  }

  private var extraCount: Int { max(0, entry.paths.count - 3) }

  private var modeName: String? {
    guard let mode = model.session?.config.first(where: { $0.category == .mode }) else { return nil }
    let name = mode.valueName.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
  }

  private var hostName: String {
    let name = model.host.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? String(localized: "this Mac") : name
  }

  private var headingText: Text {
    let agent = model.agentName
    let key: String =
      switch (entry.access, entry.hasDirectory, entry.paths.count == 1) {
      case (.write, true, _):
        String(localized: "\(agent) needs to edit a folder macOS protects")
      case (.write, false, true):
        String(localized: "\(agent) needs to edit a file macOS protects")
      case (.write, false, false):
        String(localized: "\(agent) needs to edit files macOS protects")
      case (.read, true, _):
        String(localized: "\(agent) needs to read a folder macOS protects")
      case (.read, false, true):
        String(localized: "\(agent) needs to read a file macOS protects")
      case (.read, false, false):
        String(localized: "\(agent) needs to read files macOS protects")
      }
    return Text(verbatim: key).fontWeight(.semibold)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        RequestHeading(agentId: model.agentId ?? "", text: headingText)

        if !describedPaths.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(describedPaths.enumerated()), id: \.offset) { _, info in
              FileAccessPathRow(info: info)
            }
            if extraCount > 0 {
              Text("and \(extraCount) more")
                .threadFont(12.5, relativeTo: .caption)
                .foregroundStyle(Palette.ink3)
                .padding(.leading, 4)
            }
          }
        }

        whyText
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)

        RequestNote(icon: .laptop, text: Text("Finish this on \(hostName): macOS asks there."))

        optionsPreview
      }
      .padding(12)

      if !answersInDock {
        CardRule()
        HStack {
          Button {
            declined += 1
            model.declineFileAccess(entry.id)
          } label: {
            AnswerLabel(title: Text("Not now"), icon: .close, color: .secondary)
          }
          .buttonStyle(RequestButtonStyle(fill: true))
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: declined)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("File access request"))
  }

  @ViewBuilder
  private var whyText: some View {
    if let modeName {
      Text(
        "This is macOS privacy, not \(model.agentName)’s permission mode: \(Text(verbatim: modeName).fontWeight(.semibold).foregroundStyle(Palette.ink)) is what Tutti lets \(model.agentName) do; macOS decides which files Tutti can open."
      )
    } else {
      Text(
        "This is macOS privacy, not \(model.agentName)’s permission mode: macOS decides which files Tutti can open."
      )
    }
  }

  private var optionsPreview: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text("Turn on Full Disk Access")
            .threadFont(13.5, .semibold, relativeTo: .footnote)
            .foregroundStyle(Palette.ink)
          Pill(Text("Recommended"), tone: .blue)
        }
        Text("Once, in System Settings. Every agent and terminal in Tutti can then open files like this.")
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }

      if entry.allowsSingleFile {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        VStack(alignment: .leading, spacing: 3) {
          Text("Allow only this file")
            .threadFont(13.5, .semibold, relativeTo: .footnote)
            .foregroundStyle(Palette.ink)
          Text(
            "Pick it in Finder. Tutti copies it into this session for \(model.agentName) to read; edits don’t go back to the original."
          )
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Text("Writing files or reading folders requires Full Disk Access.")
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
    )
  }
}

/// One protected file or folder row inside a `file_access` card.
struct FileAccessPathRow: View {
  let info: ProtectedPathInfo

  private var locationSubtitle: String {
    let base: String
    if let appName = info.appName, !appName.isEmpty {
      base = String(localized: "\(appName)’s data")
    } else {
      base = info.category.localizedTitle
    }
    if info.crumbs.isEmpty { return base }
    return ([base] + info.crumbs).joined(separator: " › ")
  }

  var body: some View {
    HStack(spacing: 9) {
      Image(icon: info.isDirectory ? .folder : .file)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.ink2)
        .frame(width: 20)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: info.name)
          .font(Typography.mono(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)
        Text(verbatim: locationSubtitle)
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 3) {
        Image(icon: .lock)
          .font(Typography.icon(10))
        Text(verbatim: info.category.localizedTitle)
          .font(Typography.scaled(11, .medium, relativeTo: .caption2))
          .lineLimit(1)
      }
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(Palette.card, in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
      .fixedSize()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
    )
  }
}

/// Non-blocking turn-end hint card shown when an agent hit macOS EPERM on a protected path.
struct FileAccessFallbackCard: View {
  let entry: FileAccessEntry
  let model: SessionModel

  private var hostName: String {
    let name = model.host.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? String(localized: "this Mac") : name
  }

  private var fileLabel: String {
    let inferredHome = FileAccessPathClassifier.inferHomeDir(from: entry.paths)
    let first =
      entry.paths.first.map { FileAccessPathClassifier.describeFileAccessPath($0, homeDir: inferredHome).name }
      ?? String(localized: "file")
    if entry.paths.count > 1 {
      return String(localized: "\(first) and \(entry.paths.count - 1) more")
    }
    return first
  }

  private var headline: String {
    let agent = model.agentName
    return entry.access == .write
      ? String(localized: "macOS blocked \(agent) from editing \(fileLabel)")
      : String(localized: "macOS blocked \(agent) from reading \(fileLabel)")
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
    HStack(alignment: .top, spacing: 10) {
      Image(icon: .lock)
        .font(Typography.icon(16))
        .foregroundStyle(Palette.ink2)
        .padding(.top, 2)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: headline)
          .threadFont(14, .medium, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        Text("Finish this on \(hostName): macOS asks there.")
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        model.dismissFileAccessFallback(entry.id)
      } label: {
        Image(icon: .close)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.ink3)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!model.host.state.isConnected)
      .accessibilityLabel(Text("Dismiss"))
    }
    .padding(12)
    .background(Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

/// Compact settled line rendered once a blocking `request_file_access` call has finished.
struct FileAccessSettledLine: View {
  let entry: FileAccessEntry
  let model: SessionModel

  private var mark: AnsweredMark {
    switch entry.outcome {
    case .granted, .copied: .ok
    case .declined: .quiet(.minusCircle)
    case .notApplicable, .other, nil: .quiet(.checkCircle)
    }
  }

  private var statusLabel: String {
    switch entry.outcome {
    case .granted:
      return entry.reopened == true
        ? String(localized: "Full Disk Access on · Tutti reopened")
        : String(localized: "Full Disk Access on")
    case .copied:
      let name = entry.copied?.first?.name ?? String(localized: "file")
      return String(localized: "Copied \(name) · read-only copy")
    case .declined:
      return String(localized: "Not allowed")
    case .notApplicable:
      return String(localized: "Not needed here")
    case .other, nil:
      return String(localized: "Done")
    }
  }

  var body: some View {
    AnsweredRequestLine(
      mark,
      String(localized: "Request file access"),
      subject: statusLabel,
      device: model.otherDevice(entry.device))
  }
}

extension FileAccessCategory {
  var localizedTitle: String {
    switch self {
    case .otherApp: String(localized: "Other apps’ data")
    case .desktop: String(localized: "Desktop")
    case .documents: String(localized: "Documents")
    case .downloads: String(localized: "Downloads")
    case .icloud: String(localized: "iCloud Drive")
    case .volumes: String(localized: "External & network volumes")
    case .mail: String(localized: "Mail")
    case .messages: String(localized: "Messages")
    case .safari: String(localized: "Safari")
    case .protected: String(localized: "macOS protected location")
    }
  }
}

extension FileAccessEntry {
  /// Short single-line summary for dock headers and Inbox/Home request rows.
  var shortSummary: String {
    let inferredHome = FileAccessPathClassifier.inferHomeDir(from: paths)
    guard let first = paths.first else {
      return String(localized: "Request file access")
    }
    let name = FileAccessPathClassifier.describeFileAccessPath(first, homeDir: inferredHome).name
    if paths.count > 1 {
      return String(localized: "\(name) and \(paths.count - 1) more")
    }
    return name
  }
}
