import KettuKit
import SwiftUI

/// Confirmation sheet for Edit from here showing the turns that leave the conversation, any
/// running work that will stop, whether disk file changes stay untouched or revert (for drivers
/// advertising `rewindFiles`), and live prompt cache retention or expiry impact.
struct EditFromHereSheet: View {
  let model: SessionModel
  let facts: EditFromFacts
  @Environment(\.dismiss) private var dismiss
  @State private var height: CGFloat = 0

  private var cacheExpiry: CacheExpiry? {
    PromptCacheSnapshot.resolve(
      session: model.session,
      summary: model.summary,
      account: model.currentAgent?.account
    ).expiry
  }

  var body: some View {
    PromptCacheClock(expiry: cacheExpiry) { nowMs in
      VStack(alignment: .leading, spacing: 14) {
        Text("Edit from here?")
          .font(.title3.weight(.semibold))
          .foregroundStyle(Palette.ink)
          .padding(.top, 26)
        bodyText
          .font(.system(size: 15))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
        if hasFactRows(nowMs: nowMs) {
          VStack(alignment: .leading, spacing: 10) {
            factRows(nowMs: nowMs)
          }
          .padding(.top, 2)
        }
        VStack(spacing: 10) {
          Button {
            dismiss()
            model.editFromMessage(facts.entryId)
          } label: {
            Text(LocalizedStringResource("Edit from here: confirm", defaultValue: "Edit"))
          }
          .buttonStyle(.primary(.large, fill: true))
          Button {
            dismiss()
          } label: {
            Text("Cancel")
          }
          .buttonStyle(.secondary(.large, fill: true))
        }
        .padding(.top, 4)
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 8)
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: { measured in
        guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
        height = measured
      }
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, minimum: 260, fallback: 260))])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
  }

  private var bodyText: Text {
    if facts.turns == 1 {
      Text(
        "This message and everything after it leave the conversation, 1 turn in all. The message goes back to the composer."
      )
    } else {
      Text(
        "This message and everything after it leave the conversation, \(facts.turns) turns in all. The message goes back to the composer."
      )
    }
  }

  private func hasFactRows(nowMs: Double) -> Bool {
    facts.running || facts.tasks > 0 || facts.files > 0 || facts.commands
      || cacheExpiry?.phase(now: nowMs) != nil
  }

  @ViewBuilder private func factRows(nowMs: Double) -> some View {
    if facts.running {
      fact(.stopCircle, warn: false, Text("Stops the running turn"))
    }
    if facts.tasks > 0 {
      fact(
        .terminal,
        warn: false,
        facts.tasks == 1
          ? Text("Stops 1 background task")
          : Text("Stops \(facts.tasks) background tasks")
      )
    }
    if facts.filesBack {
      if facts.files > 0 || facts.commands {
        fact(
          .file,
          warn: false,
          Text("Files changed since go back as they were; Put back restores them")
        )
      }
    } else if facts.files > 0 {
      fact(
        .file,
        warn: false,
        facts.files == 1
          ? Text("1 file changed since stays as it is")
          : Text("\(facts.files) files changed since stay as they are")
      )
    } else if facts.commands {
      fact(.file, warn: false, Text("File changes since stay as they are"))
    }
    if let cacheExpiry, let phase = cacheExpiry.phase(now: nowMs) {
      switch phase {
      case .warm, .ending:
        let remaining = cacheExpiry.remainingMs(now: nowMs)
        let left = Self.cacheTimeLeft(remaining)
        fact(.timer, warn: false, Text("Prompt cache kept · \(left) left"))
      case .expired:
        if let kept = facts.keptTokens, kept > 0 {
          fact(
            .timer,
            warn: true,
            Text("Prompt cache expired · \(UsageFormat.count(kept)) tokens sent again")
          )
        } else {
          fact(.timer, warn: true, Text("Prompt cache expired"))
        }
      }
    }
  }

  private func fact(_ icon: ImageResource, warn: Bool, _ text: Text) -> some View {
    let iconColor = warn ? Palette.att : Palette.ink3
    let textColor = warn ? Palette.att : Palette.ink2
    return HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: icon)
        .font(Typography.icon(16))
        .foregroundStyle(iconColor)
        .frame(width: Typography.iconSpace(18))
        .accessibilityHidden(true)
      text
        .font(.system(size: 14.5))
        .foregroundStyle(textColor)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }

  private static func cacheTimeLeft(_ remainingMs: Double) -> String {
    if let wholeMinutes = PromptCacheFormatting.infoWholeMinutes(remainingMs) {
      return String(localized: "\(wholeMinutes) min")
    }
    return PromptCacheFormatting.countdown(remainingMs)
  }
}
