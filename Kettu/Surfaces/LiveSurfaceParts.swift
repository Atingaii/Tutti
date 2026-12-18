import KettuKit
import SwiftUI

// Shared live-surface visuals matching `g6-live`: diagonal tray stage, inner/outer agent glow,
// tap-guard bubble (tapping while agent operates never silently takes over), and unified bottom
// operator cards for Agent / Asks / You states.

/// Diagonal hatched tray background behind scaled Browser pages and Computer windows (`bstage`/`cstage`).
struct SurfaceDiagonalTray: View {
  var body: some View {
    Canvas { context, size in
      let step: CGFloat = 12
      var path = Path()
      var x = -size.height
      while x < size.width + size.height {
        path.move(to: CGPoint(x: x, y: size.height))
        path.addLine(to: CGPoint(x: x + size.height, y: 0))
        x += step
      }
      context.stroke(path, with: .color(Palette.lineSubtle), lineWidth: 1)
    }
    .background(Palette.desk)
    .accessibilityHidden(true)
  }
}

/// Inner orange glow along a Browser page's interior edges while an agent operates it (`glow-in`).
struct SurfaceInnerGlow: View {
  var radius: CGFloat = 14

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    ZStack {
      shape.strokeBorder(Palette.paneAgent.opacity(0.85), lineWidth: 2)
      shape
        .stroke(Palette.paneAgent.opacity(0.32), lineWidth: 12)
        .blur(radius: 6)
        .clipShape(shape)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// Outer fox-orange halo around a Device frame or Computer window while an agent operates it (`glow-out`).
struct SurfaceOuterHalo: ViewModifier {
  let active: Bool
  var radius: CGFloat = 18

  func body(content: Content) -> some View {
    content
      .overlay {
        if active {
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Palette.paneAgent.opacity(0.85), lineWidth: 2)
            .allowsHitTesting(false)
        }
      }
      .shadow(color: active ? Palette.paneAgent.opacity(0.36) : .clear, radius: 14)
      .shadow(color: active ? Palette.paneAgent.opacity(0.18) : .clear, radius: 28)
  }
}

extension View {
  func surfaceOuterHalo(active: Bool, radius: CGFloat = 18) -> some View {
    modifier(SurfaceOuterHalo(active: active, radius: radius))
  }
}

/// Anchored popover bubble shown when the user taps a live surface while an agent operates it.
/// Matches `g6-live/browser-tap.html`: never takes over on first tap.
struct SurfaceTapGuardBubble: View {
  let title: Text
  let detail: Text
  var busy = false
  let onTakeOver: () -> Void
  let onDismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          title
            .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
          detail
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(action: onDismiss) {
          Image(icon: .close).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
      }
      Button(action: onTakeOver) {
        HStack(spacing: 5) {
          if busy {
            ProgressView().controlSize(.mini)
          } else {
            Image(icon: .hand).font(Typography.icon(14))
          }
          Text("Take over")
        }
        .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
      }
      .buttonStyle(KettuButtonStyle(kind: .primary, size: .small, pill: true))
      .disabled(busy)
      .padding(.top, 2)
    }
    .padding(12)
    .frame(maxWidth: 260, alignment: .leading)
    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
  }
}

/// Unified bottom operator card shared across Devices, Browser, and Computer live surfaces (`opbar`).
struct SurfaceOperatorCard: View {
  enum Mode {
    case agent(
      title: Text,
      subtitle: Text,
      stopLabel: Text = Text("Stop"),
      busy: Bool = false,
      onStop: () -> Void,
      onTakeOver: () -> Void
    )
    case asks(
      title: Text,
      subtitle: Text,
      busy: Bool = false,
      onSkip: () -> Void,
      onDone: () -> Void
    )
    case you(
      title: Text,
      subtitle: Text,
      busy: Bool = false,
      onHandBack: () -> Void
    )
  }

  let mode: Mode

  var body: some View {
    Group {
      switch mode {
      case .agent(let title, let subtitle, let stopLabel, let busy, let onStop, let onTakeOver):
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 11) {
            Circle()
              .fill(Palette.attTint)
              .frame(width: 32, height: 32)
              .overlay { DotMatrix(phase: .chase, size: 13, tint: Palette.paneAgent) }
            VStack(alignment: .leading, spacing: 1) {
              title
                .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              subtitle
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          HStack(spacing: 8) {
            Button(action: onStop) {
              HStack(spacing: 6) {
                Image(icon: .stop).font(Typography.icon(15))
                stopLabel.lineLimit(1)
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(KettuButtonStyle(kind: .danger, size: .large, fill: true, pill: true))
            .disabled(busy)

            Button(action: onTakeOver) {
              HStack(spacing: 6) {
                if busy {
                  ProgressView().controlSize(.small)
                } else {
                  Image(icon: .hand).font(Typography.icon(16))
                }
                Text("Take over").lineLimit(1)
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, fill: true, pill: true))
            .disabled(busy)
          }
        }
        .padding(14)
        .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: .surface)
        .overlay(
          RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.08), radius: 14, y: 4)

      case .asks(let title, let subtitle, let busy, let onSkip, let onDone):
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 11) {
            Circle()
              .fill(Palette.violetTint)
              .frame(width: 32, height: 32)
              .overlay {
                Image(icon: .key).font(Typography.icon(15)).foregroundStyle(Palette.paneAsksInk)
              }
            VStack(alignment: .leading, spacing: 1) {
              title
                .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              subtitle
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          HStack(spacing: 8) {
            Button(action: onSkip) {
              HStack(spacing: 5) {
                Image(icon: .close).font(Typography.icon(14))
                Text("Skip")
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(KettuButtonStyle(kind: .secondary, size: .large, fill: true, pill: true))
            .disabled(busy)

            Button(action: onDone) {
              HStack(spacing: 5) {
                if busy {
                  ProgressView().controlSize(.small)
                } else {
                  Image(icon: .check).font(Typography.icon(16))
                }
                Text("Done")
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, fill: true, pill: true))
            .disabled(busy)
          }
        }
        .padding(14)
        .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: .surface)
        .overlay(
          RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
            Palette.paneAsks.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 14, y: 4)

      case .you(let title, let subtitle, let busy, let onHandBack):
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 1) {
            title
              .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            subtitle
              .font(Typography.scaled(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 8)
          Button(action: onHandBack) {
            HStack(spacing: 5) {
              if busy {
                ProgressView().controlSize(.mini)
              } else {
                Image(icon: .reply).font(Typography.icon(15))
              }
              Text("Hand back")
            }
          }
          .buttonStyle(KettuButtonStyle(kind: .secondary, size: .regular, pill: true))
          .disabled(busy)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .kettuGlass(in: Capsule(), fallback: .surface)
        .overlay(Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 3)
      }
    }
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
    .transition(.opacity)
  }
}

/// Live indicator pill (`Live`) used on Computer and Swarm headers.
struct LiveStatusPill: View {
  var blue = false
  var label: LocalizedStringKey = "Live"

  var body: some View {
    let color = blue ? Palette.control : Palette.paneAgent
    let tint = blue ? Palette.primaryBg : Palette.attTint
    let ink = blue ? Palette.primaryInk : Palette.paneAgentInk
    HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(label)
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
    }
    .foregroundStyle(ink)
    .padding(.horizontal, 9)
    .frame(height: 24)
    .background(tint, in: Capsule())
    .fixedSize()
  }
}

/// Agent pointer badge overlay (`Claude Code`) shown on live Browser/Computer previews.
struct AgentPointerBadge: View {
  let agentName: String

  var body: some View {
    HStack(alignment: .top, spacing: 2) {
      Image(icon: .cursor)
        .font(Typography.icon(18))
        .foregroundStyle(Palette.paneAgent)
        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
      Text(verbatim: agentName)
        .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Palette.paneAgent, in: Capsule())
        .shadow(color: Palette.paneAgent.opacity(0.32), radius: 4, y: 1)
        .offset(y: 12)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
