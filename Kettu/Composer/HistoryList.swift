import KettuKit
import SwiftUI

/// The messages sent in the session, newest first, filling the composer's box from the + menu,
/// since a phone has no up arrow: a tap puts one in the box. Messages Kettu or other sessions sent
/// are left out.
struct HistoryList: View {
  let project: String
  let messages: [(id: String, text: String, at: Double?)]
  /// The host has messages before the first one read.
  let hasOlder: Bool
  let loadOlder: () -> Void
  let pick: (String) -> Void
  let close: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Image(icon: .history).font(Typography.icon(14))
        Text("History").fontWeight(.medium).foregroundStyle(Palette.ink2)
        Text(verbatim: project).foregroundStyle(Palette.ink3).lineLimit(1)
        Spacer(minLength: 4)
        Button("Done", action: close).fontWeight(.medium).foregroundStyle(Palette.ink2).buttonStyle(.plain)
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 6)
      ScrollView {
        VStack(spacing: 2) {
          ForEach(Array(messages.reversed().enumerated()), id: \.element.id) { index, message in
            Button {
              pick(message.text)
            } label: {
              HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: message.text).font(.system(size: 15)).foregroundStyle(Palette.ink)
                  .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if let at = message.at {
                  Text(UsageFormat.clock(at)).font(.system(size: 12.5)).foregroundStyle(Palette.ink3)
                }
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 9)
              // The latest is the one Up would bring back first.
              .background(
                index == 0 ? Palette.subtle : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(MenuCardRowStyle())
          }
          if hasOlder {
            Button("Earlier messages", action: loadOlder)
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(Palette.control)
              .buttonStyle(.plain)
              .frame(minHeight: 36)
          }
        }
        .padding(.horizontal, 4)
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: 320)
      .fixedSize(horizontal: false, vertical: true)
      Text("Tap one to put it in the box. Messages Tutti or other sessions sent are not listed.")
        .font(.system(size: 12.5))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
    .accessibilityElement(children: .contain)
  }
}
