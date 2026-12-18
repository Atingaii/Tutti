import KettuKit
import SwiftUI
import UIKit

/// Swarm palette tokens matching desktop `--swarm-member-*` and lanes/board light & dark tones.
enum SwarmPalette {
  private struct RGBA {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
    let a: CGFloat
  }

  private static func spec(for key: SwarmMemberColorKey) -> RGBA {
    switch key {
    case .blue: RGBA(r: 0 / 255, g: 96 / 255, b: 226 / 255, a: 0.78)
    case .purple: RGBA(r: 166 / 255, g: 81 / 255, b: 240 / 255, a: 0.85)
    case .green: RGBA(r: 46 / 255, g: 170 / 255, b: 108 / 255, a: 0.85)
    case .cyan: RGBA(r: 20 / 255, g: 179 / 255, b: 240 / 255, a: 0.85)
    case .pink: RGBA(r: 238 / 255, g: 62 / 255, b: 158 / 255, a: 0.78)
    }
  }

  /// Member mark tint fill: 15% of the member color in light mode, 24% in dark mode.
  static func markBackground(for key: SwarmMemberColorKey) -> Color {
    let c = spec(for: key)
    return Color(
      uiColor: UIColor { traits in
        let factor: CGFloat = traits.userInterfaceStyle == .dark ? 0.24 : 0.15
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a * factor)
      })
  }

  /// Member mark letter color: exact member color in light mode, brightened 45% toward white in dark mode.
  static func markForeground(for key: SwarmMemberColorKey) -> Color {
    let c = spec(for: key)
    return Color(
      uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
          // Matches CSS `color-mix(in srgb, var(--ksw-c) 55%, #ffffff)`.
          let w1 = 0.55 * c.a
          let w2: CGFloat = 0.45
          let total = w1 + w2
          let r = (c.r * w1 + 1.0 * w2) / total
          let g = (c.g * w1 + 1.0 * w2) / total
          let b = (c.b * w1 + 1.0 * w2) / total
          return UIColor(red: r, green: g, blue: b, alpha: min(1, total))
        }
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
      })
  }

  // MARK: Lane block & chrome tones

  static let lanesCard = Color(light: 0xFFFFFF, 1.0, dark: 0x1C1C1F, 1.0)
  static let laneDoneBg = Color(light: 0x000000, 0.05, dark: 0xFFFFFF, 0.06)
  static let laneRunBg = Color(light: 0x008FF5, 0.10, dark: 0x0077FF, 0.23)
  static let laneRunFg = Color(light: 0x006DCB, 0.95, dark: 0x4FB0FE, 1.0)
  static let laneRunEdge = Color(light: 0x0060E2, 0.50, dark: 0x4FB0FE, 0.60)
  static let laneWarnBg = Color(light: 0xFF9C00, 0.16, dark: 0xFB6A00, 0.15)
  static let laneWarnFg = Color(light: 0xB25E00, 1.0, dark: 0xFFB35C, 1.0)
  static let laneDangerBg = Color(light: 0xF52B00, 0.095, dark: 0xFF3523, 0.17)
  static let laneDangerFg = Color(light: 0xD72400, 0.85, dark: 0xFF8A7A, 1.0)
  static let laneDoneDot = Color(light: 0x2E9D5B, 1.0, dark: 0x3FBF86, 1.0)
  static let laneRail = Color(light: 0x000000, 0.15, dark: 0xFFFFFF, 0.20)
  static let laneLine = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.08)
  static let laneFill = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.08)
  static let boardWell = Color(light: 0x000000, 0.035, dark: 0xFFFFFF, 0.05)

  // Inverted tooltip colors (dark in light mode, bright in dark mode).
  static let tooltipBg = Color(light: 0x18181B, 0.94, dark: 0xFAFAFA, 0.95)
  static let tooltipTitle = Color(light: 0xFFFFFF, 1.0, dark: 0x000000, 1.0)
  static let tooltipBody = Color(light: 0xFFFFFF, 0.86, dark: 0x000000, 0.82)
  static let tooltipMuted = Color(light: 0xFFFFFF, 0.55, dark: 0x000000, 0.50)
  static let tooltipUnderline = Color(light: 0xFFFFFF, 0.35, dark: 0x000000, 0.30)
}

/// Shared Swarm member mark across lanes (24 pt), message board (16 pt), and session list rows (16 pt):
/// member initial on a 15% tint of its color (24% in dark mode).
struct SwarmMemberMark: View {
  let name: String
  let colorKey: SwarmMemberColorKey
  var size: CGFloat = 24

  private var radius: CGFloat { size >= 20 ? 6 : 4.5 }
  private var fontSize: CGFloat { size >= 20 ? 11 : 9 }

  var body: some View {
    Text(verbatim: swarmMemberInitial(name))
      .font(.system(size: fontSize, weight: .semibold))
      .foregroundStyle(SwarmPalette.markForeground(for: colorKey))
      .frame(width: size, height: size)
      .background(
        SwarmPalette.markBackground(for: colorKey),
        in: RoundedRectangle(cornerRadius: radius, style: .continuous)
      )
      .accessibilityHidden(true)
  }
}

/// Account avatar mark for `You` on the Swarm message board.
struct SwarmYouMark: View {
  var size: CGFloat = 16
  @Environment(AppModel.self) private var app

  var body: some View {
    let profile = app.account.account?.profile
    let initial = (profile?.name ?? profile?.email)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .first
      .map { String($0).uppercased() }

    Circle()
      .fill(Palette.control)
      .overlay {
        if let initial {
          Text(verbatim: initial)
            .font(.system(size: max(8, size * 0.56), weight: .semibold))
            .foregroundStyle(.white)
        } else {
          Image(icon: .user)
            .font(.system(size: max(8, size * 0.58), weight: .medium))
            .foregroundStyle(.white)
        }
      }
      .overlay {
        if let url = profile?.avatarURL {
          AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
          } placeholder: {
            Color.clear
          }
          .clipShape(Circle())
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// Compact circular spinner ring for working Swarm member rows in session lists.
struct SwarmRingSpinner: View {
  var size: CGFloat = 13
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var spinning = false

  var body: some View {
    ZStack {
      Circle()
        .stroke(Palette.line, lineWidth: 1.5)
      Circle()
        .trim(from: 0, to: 0.28)
        .stroke(Palette.control, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .rotationEffect(.degrees(spinning ? 360 : 0))
    }
    .frame(width: size, height: size)
    .onAppear {
      guard !reduceMotion else { return }
      withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
        spinning = true
      }
    }
    .accessibilityLabel("Working")
  }
}

/// Compact Swarm status entry in the session header: displays `N working · N needs you` (or `Done`),
/// matching the exact count definition of the lanes header.
struct SwarmHeaderChip: View {
  let counts: SwarmActivityCounts
  var isOpen = false
  var glass = true
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(icon: .share)
          .font(Typography.icon(13, .medium))
          .foregroundStyle(isOpen ? Palette.ink : Palette.ink2)
          .accessibilityHidden(true)

        if counts.workingCount > 0 && counts.needsYouCount > 0 {
          Text("\(counts.workingCount) working")
            .foregroundStyle(isOpen ? Palette.ink : Palette.ink2)
          Text(verbatim: "·")
            .foregroundStyle(Palette.disabled)
          Text(Self.needsYouLabel(counts.needsYouCount))
            .foregroundStyle(Palette.att)
        } else if counts.workingCount > 0 {
          Text("\(counts.workingCount) working")
            .foregroundStyle(isOpen ? Palette.ink : Palette.ink2)
        } else if counts.needsYouCount > 0 {
          Text(Self.needsYouLabel(counts.needsYouCount))
            .foregroundStyle(Palette.att)
        } else {
          Text("Done")
            .foregroundStyle(isOpen ? Palette.ink : Palette.ink2)
        }
      }
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption).monospacedDigit())
      .lineLimit(1)
      .padding(.horizontal, 11)
      .frame(height: 30)
      .background {
        if glass {
          Capsule().fill(isOpen ? Palette.subtle : Color.clear)
            .kettuGlass(in: Capsule(), interactive: true)
        } else {
          Capsule()
            .fill(isOpen ? Palette.subtle : Palette.card)
            .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
        }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(accessibilityText)
    .accessibilityHint("Opens the Swarm panel")
  }

  static func needsYouLabel(_ count: Int) -> String {
    count == 1
      ? String(localized: "\(count) needs you")
      : String(localized: "\(count) need you")
  }

  private var accessibilityText: String {
    if counts.workingCount > 0 && counts.needsYouCount > 0 {
      return String(localized: "Swarm: \(counts.workingCount) working, \(Self.needsYouLabel(counts.needsYouCount))")
    } else if counts.workingCount > 0 {
      return String(localized: "Swarm: \(counts.workingCount) working")
    } else if counts.needsYouCount > 0 {
      return String(localized: "Swarm: \(Self.needsYouLabel(counts.needsYouCount))")
    } else {
      return String(localized: "Swarm: Done")
    }
  }
}

/// Compact thread-end approval prompt shown when the Swarm panel is closed and at least one
/// member session is waiting for user approval.
struct SwarmThreadApprovalRows: View {
  let approvals: [SwarmPendingApproval]
  let onOpen: (SwarmPendingApproval) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(approvals, id: \.entryId) { approval in
        HStack(spacing: 8) {
          Image(icon: .alert)
            .font(Typography.icon(14, .medium))
            .foregroundStyle(Palette.att)
            .accessibilityHidden(true)

          HStack(spacing: 5) {
            Text("\(approval.memberName) needs your approval")
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.att)
              .lineLimit(1)
              .layoutPriority(1)

            if !approval.title.isEmpty {
              Text(verbatim: "·")
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.disabled)
                .accessibilityHidden(true)

              Text(verbatim: approval.title)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.tail)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          Button {
            onOpen(approval)
          } label: {
            Text("Open")
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.ink)
              .padding(.horizontal, 11)
              .frame(height: 28)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.75)
              )
              .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
          .buttonStyle(.plain)
          .fixedSize()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.top, 6)
  }
}

/// Indented Swarm member row under its Coordinator session in Home / Sidebar / Project session lists.
struct SwarmSessionMemberRow: View {
  let member: SwarmSidebarMember
  var leadingIndent: CGFloat = 74
  var trailingPadding: CGFloat = 20
  var selected = false
  var offline = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        SwarmMemberMark(name: member.name, colorKey: member.colorKey, size: 16)
        Text(verbatim: member.name)
          .font(Typography.scaled(14.5, selected ? .medium : .regular, relativeTo: .subheadline))
          .foregroundStyle(selected ? Palette.ink : Palette.ink.opacity(0.88))
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 6)
        if member.needsYou {
          Circle()
            .fill(Palette.att)
            .frame(width: 7, height: 7)
            .padding(.trailing, 3)
            .accessibilityLabel("Needs you")
        } else if member.working {
          SwarmRingSpinner(size: 13)
        }
      }
      .padding(.leading, leadingIndent)
      .padding(.trailing, trailingPadding)
      .frame(minHeight: 34)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Palette.selected)
            .padding(.horizontal, 10)
        }
      }
      .contentShape(Rectangle())
      .opacity(offline ? 0.5 : 1)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(
      member.needsYou ? Text("Needs you") : member.working ? Text("Working") : Text("")
    )
  }
}
