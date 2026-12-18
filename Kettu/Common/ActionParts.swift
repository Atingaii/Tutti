import KettuKit
import SwiftUI

// Parts a session page's actions share: the red Stop on the danger tint, which every Stop that
// ends what an agent or a command runs takes; a quiet capsule button; the edge light a surface
// takes while an agent operates it; and the glass bar that says who operates it.

/// A Stop that ends what an agent or a command runs: red on the danger tint, a capsule.
struct DangerStop: View {
  var title: Text = Text("Stop")
  var height: CGFloat = 30
  var wide = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label {
        title
      } icon: {
        Image(icon: .stop)
      }
      .frame(maxWidth: wide ? .infinity : nil)
    }
    .buttonStyle(KettuButtonStyle(kind: .danger, size: height > 40 ? .large : .small, fill: wide, pill: true))
  }
}

/// A capsule button with an icon: on the sunk gray, or the blue tint when it is the thing to do.
struct ActionPill: View {
  let title: Text
  var icon: ImageResource?
  /// The primary action of its place.
  var ink = false
  var height: CGFloat = 30
  var wide = false
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if busy {
          ProgressView().controlSize(.mini)
        } else if let icon {
          Image(icon: icon).imageScale(.small)
        }
        title.fixedSize()
      }
      .frame(maxWidth: wide ? .infinity : nil)
    }
    .buttonStyle(
      KettuButtonStyle(
        kind: ink ? .primary : .quiet, size: height > 40 ? .large : height > 32 ? .regular : .small, fill: wide,
        pill: true))
  }
}

/// The fox-orange light around a surface's edges while an agent operates it.
struct EdgeLight: View {
  var radius: CGFloat = 0

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let glow = Palette.paneAgent.opacity(0.28)
    let clear = Palette.paneAgent.opacity(0)
    // 用四边线性渐变替代全屏 .blur(radius: 8)，避免在 60fps 投屏或高频终端上强制每帧全屏离屏模糊合成。
    ZStack {
      VStack(spacing: 0) {
        LinearGradient(colors: [glow, clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
        Spacer(minLength: 0)
        LinearGradient(colors: [clear, glow], startPoint: .top, endPoint: .bottom).frame(height: 14)
      }
      HStack(spacing: 0) {
        LinearGradient(colors: [glow, clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
        Spacer(minLength: 0)
        LinearGradient(colors: [clear, glow], startPoint: .leading, endPoint: .trailing).frame(width: 14)
      }
      shape.strokeBorder(Palette.paneAgent.opacity(0.7), lineWidth: 2)
    }
    .clipShape(shape)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// Who operates a surface, on glass at its foot: the agent with Take over, or the user with Hand
/// back.
struct ControlBar<Actions: View>: View {
  let agentId: String
  let title: Text
  var note: Text?
  @ViewBuilder var actions: Actions

  var body: some View {
    HStack(spacing: 10) {
      AgentMark(agentId, size: 18)
      VStack(alignment: .leading, spacing: 1) {
        title.font(.system(size: 14.5)).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.85)
        if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1) }
      }
      Spacer(minLength: 0)
      actions
    }
    .padding(.leading, 16)
    .padding(.trailing, 9)
    .frame(height: 52)
    .kettuGlass(in: Capsule(), fallback: .tray)
    .padding(.horizontal, 12)
    .padding(.bottom, 2)
  }
}

/// Lines of mono text, such as a command's output or a setup log, selectable.
struct MonoLog: View {
  let text: String
  var size: CGFloat = 12

  var body: some View {
    Text(verbatim: text.isEmpty ? " " : text)
      .font(.system(size: size, design: .monospaced))
      .foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .textSelection(.enabled)
  }
}

extension String {
  /// The last `count` lines, without trailing blank ones.
  func lastLines(_ count: Int) -> String {
    let lines = replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
    var end = lines.endIndex
    while end > lines.startIndex, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
    return lines[max(lines.startIndex, end - count)..<end].joined(separator: "\n")
  }
}
