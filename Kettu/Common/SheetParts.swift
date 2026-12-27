import SwiftUI

// The kit's bottom sheets (`.sheet`, `.sheet-h`, `.xbtn`) and the answer dock (`.dock`): a sheet's
// header with its round close button, a footer that holds the sheet's actions at the thumb, and
// the glass dock the composer turns into while a request waits.

/// A sheet's own header: its title in the bar's weight, a quiet line under it, and what goes at
/// its end, usually `SheetCloseButton`.
struct SheetHeader<Trail: View>: View {
  let title: Text
  var note: Text?
  /// How many lines the note may take; one unless a sheet's note says more.
  var noteLines = 1
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        title.font(Typography.navTitle).foregroundStyle(Palette.ink)
        if let note {
          note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(noteLines)
            .fixedSize(horizontal: false, vertical: noteLines > 1)
        }
      }
      Spacer(minLength: 0)
      trail
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 10)
    .frame(minHeight: 52)
  }
}

extension SheetHeader where Trail == SheetCloseButton {
  init(title: Text, note: Text? = nil, noteLines: Int = 1) {
    self.init(title: title, note: note, noteLines: noteLines) { SheetCloseButton() }
  }
}

/// A sheet's round close button (`.xbtn`): a cross on the sunk gray, 32 points.
struct SheetCloseButton: View {
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Button {
      dismiss()
    } label: {
      RoundIcon(icon: .close, size: 32).frame(width: 44, height: 44).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .padding(-6)
    .accessibilityLabel("Close")
  }
}

/// An icon on a small gray disc.
struct RoundIcon: View {
  let icon: ImageResource
  var size: CGFloat = 32

  var body: some View {
    Image(icon: icon)
      .font(.system(size: size * 0.52))
      .foregroundStyle(Palette.ink2)
      .frame(width: size, height: size)
      .background(Palette.subtle, in: Circle())
  }
}

/// A sheet's footer: its actions in a row at the bottom, the primary one last and widest, over a
/// hairline when the content scrolls under it.
struct SheetFooter<Content: View>: View {
  var line = false
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 8) { content }
      .padding(.horizontal, 16)
      .padding(.top, 10)
      .padding(.bottom, 8)
      .frame(maxWidth: .infinity)
      .overlay(alignment: .top) {
        if line { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
  }
}

extension View {
  /// The kit's sheet look: its own ground, the white card or the gray desk for a grouped one,
  /// with the system's grabber.
  func kettuSheet(desk: Bool = false) -> some View {
    popHost()
      .presentationBackground(desk ? Palette.desk : Palette.card)
      .presentationDragIndicator(.visible)
      // iOS 26 适配大圆角浮动卡片风格，iOS 18 贴边面板采用更协调的 24pt 圆角。
      .presentationCornerRadius(kettuSheetCornerRadius)
  }
}

private var kettuSheetCornerRadius: CGFloat {
  if #available(iOS 26.0, *) { 40 } else { 24 }
}

/// What the composer turns into while a request waits (`.dock`): one glass surface at the thumb
/// with what is asked at its head, the content enough to decide, and the answers. The primary
/// answer is a full-width bar on top and the others share the row under it; `steps` keeps step
/// controls such as Skip and Next side by side.
struct AnswerDock<Head: View, Content: View, Actions: View>: View {
  /// Ringed in the fox orange while it waits for the user; calm once it is only a choice.
  var waiting = true
  @ViewBuilder var head: Head
  @ViewBuilder var content: Content
  @ViewBuilder var actions: Actions

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      head
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.bottom, 12)
      content
        .padding(.horizontal, 2)
        .padding(.bottom, 10)
      actions
    }
    .padding(.horizontal, 12)
    .padding(.top, 14)
    .padding(.bottom, 12)
    .kettuGlass(in: shape, fallback: .tray)
    .overlay {
      if waiting { shape.strokeBorder(Palette.attRing, lineWidth: 1) }
    }
    .padding(.horizontal, 8)
  }
}

/// The dock's answers: the primary one full width on top, the others in a row under it. In
/// `steps` they all share one row.
struct DockActions<Primary: View, Others: View>: View {
  var steps = false
  @ViewBuilder var primary: Primary
  @ViewBuilder var others: Others

  var body: some View {
    if steps {
      HStack(spacing: 8) {
        others
        primary
      }
    } else {
      VStack(spacing: 8) {
        primary
        HStack(spacing: 8) { others }
      }
    }
  }
}

extension ButtonStyle where Self == KettuButtonStyle {
  /// A dock's answer: 50 points high, radius 17, stretched.
  static func dock(_ kind: KettuButtonStyle.Kind) -> KettuButtonStyle {
    KettuButtonStyle(kind: kind, size: .large, fill: true, dock: true)
  }

  /// An answer on a request card: 42 points high, radius 13, stretched.
  static func card(_ kind: KettuButtonStyle.Kind) -> KettuButtonStyle {
    KettuButtonStyle(kind: kind, size: .regular, fill: true, card: true)
  }
}
