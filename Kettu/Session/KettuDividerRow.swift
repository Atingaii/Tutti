import KettuKit
import SwiftUI

/// Full-width Kettu resume/retry/file-access divider rendered for `UserEntry` items carrying a
/// divider `FromKettuEvent` (`g4-thread/from-kettu.html`):
/// - `"Tutti updated to <ver> · Continuing where it stopped"`
/// - `"Retrying · Continuing where it stopped"`
/// - Expandable `"Sent to the agent"` prompt detail box with `"Show all it was given"` when long.
struct KettuDividerRow: View {
  let entry: UserEntry
  let event: FromKettuEvent

  @Environment(\.openInPlace) private var openInPlace
  @State private var open = false
  @State private var expandedFull = false

  private var sentText: String {
    entry.content.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isLong: Bool {
    sentText.count > 180 || sentText.components(separatedBy: .newlines).count > 3
  }

  private var headline: String {
    switch event {
    case .resumed(let reason, let waiting, let version):
      let prefix: String =
        switch reason {
        case "update":
          if let version, !version.isEmpty {
            String(localized: "Tutti updated to \(version)")
          } else {
            String(localized: "Tutti updated")
          }
        case "crash":
          String(localized: "Tutti recovered")
        default:
          String(localized: "Tutti restarted")
        }
      let suffix: String =
        switch waiting {
        case "background": String(localized: "Checking background work")
        case "user": String(localized: "Resuming where it waited")
        default: String(localized: "Continuing where it stopped")
        }
      return "\(prefix) · \(suffix)"
    case .retried:
      return String(localized: "Retrying · Continuing where it stopped")
    case .fileAccessReopened:
      return String(localized: "Tutti reopened with Full Disk Access · continuing the task")
    case .fileAccessAllowed(let label):
      return label.isEmpty
        ? String(localized: "File access allowed")
        : String(localized: "Allowed reading \(label), continue the task")
    default:
      return String(localized: "Continuing where it stopped")
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        guard !sentText.isEmpty else { return }
        openInPlace { open.toggle() }
      } label: {
        HStack(spacing: 8) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
          HStack(spacing: 6) {
            Image(.appIconPreviewKettu)
              .resizable()
              .frame(width: 14, height: 14)
              .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
              .accessibilityHidden(true)
            Text(verbatim: headline)
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.threadMuted)
              .lineLimit(1)
              .truncationMode(.tail)
            if !sentText.isEmpty {
              Image(icon: open ? .chevronDown : .chevronRight)
                .font(Typography.icon(11))
                .foregroundStyle(Palette.threadFaint)
            }
          }
          .layoutPriority(1)
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(sentText.isEmpty)

      if open && !sentText.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 5) {
            Image(icon: .arrowRight)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.threadFaint)
            Text("Sent to the agent")
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.threadMuted)
          }

          Text(verbatim: sentText)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.threadText)
            .lineLimit(expandedFull ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)

          if isLong {
            Button {
              withAnimation(.snappy(duration: 0.2)) { expandedFull.toggle() }
            } label: {
              HStack(spacing: 4) {
                Image(icon: expandedFull ? .chevronUp : .chevronDown)
                  .font(Typography.icon(11))
                Text(expandedFull ? "Show less" : "Show all it was given")
              }
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.control)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .accessibilityElement(children: .contain)
  }
}
