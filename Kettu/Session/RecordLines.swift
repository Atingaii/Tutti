import KettuKit
import SwiftUI

/// Kettu's record of an agent's change to its settings, once answered or made without asking: one
/// muted line with Undo while the change can still be undone. A change of several rows opens on
/// each row's old and new value.
struct SettingsChangeLine: View {
  let entry: SettingsChangeEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @State private var open = false
  @State private var undoing = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Image(icon: mark.icon).font(Typography.icon(14)).foregroundStyle(mark.color)
          .frame(width: Typography.iconSpace(14))
          .accessibilityHidden(true)
        if entry.items.count > 1 {
          Button {
            openInPlace { open.toggle() }
          } label: {
            HStack(spacing: 7) {
              words.lineLimit(1)
              Image(icon: open ? .chevronUp : .chevronDown).font(Typography.icon(12))
                .foregroundStyle(Palette.threadFaint)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        } else {
          words.lineLimit(1).truncationMode(.tail)
        }
        Spacer(minLength: 8)
        if let device = model.otherDevice(entry.device) {
          Text(verbatim: device).threadFont(13, relativeTo: .footnote).lineLimit(1).fixedSize()
        }
        if canUndo {
          Button {
            undo()
          } label: {
            if undoing { ProgressView().controlSize(.mini) } else { Text("Undo").fontWeight(.medium) }
          }
          .buttonStyle(.plain)
          .foregroundStyle(Palette.control)
          .disabled(undoing || !model.host.state.isConnected)
          .fixedSize()
        }
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .frame(minHeight: 24)
      if open {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(entry.items, id: \.id) { item in
            DoneLineRow(
              label: Text(
                "\(Text(verbatim: item.place + " ›").foregroundStyle(Palette.threadFaint)) \(Text(verbatim: item.name))"
              )
            ) {
              HStack(spacing: 5) {
                Text(verbatim: shownFrom(item)).strikethrough().foregroundStyle(Palette.threadFaint)
                Image(icon: .arrowRight).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint)
                  .accessibilityLabel(Text("to"))
                Text(verbatim: shownTo(item)).foregroundStyle(Palette.threadInk)
              }
            }
          }
        }
        .threadFont(13.5, relativeTo: .footnote)
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.leading, 21)
        .padding(.top, 2)
        .transition(.opacity)
      }
    }
  }

  private var canUndo: Bool {
    if case .changed(undone: false, stale: false) = entry.outcome { return true }
    return false
  }

  private func undo() {
    undoing = true
    Task {
      do {
        try await model.host.client.undoSettingsChange(model.id, entryId: entry.id)
      } catch {
        model.fail(error)
      }
      undoing = false
    }
  }

  /// The values the line shows: an undone change reads back the other way.
  private var undone: Bool {
    if case .changed(undone: true, _) = entry.outcome { return true }
    return false
  }

  private func shownFrom(_ item: SettingsChangeEntry.Item) -> String { undone ? item.to.text : item.from.text }
  private func shownTo(_ item: SettingsChangeEntry.Item) -> String { undone ? item.from.text : item.to.text }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .changed(undone: false, _): (.checkCircle, Palette.ok)
    case .changed(undone: true, _): (.undo, Palette.threadMuted)
    case .failed: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  /// What the change did, the row or the count in medium ink.
  private var words: Text {
    let one = entry.items.count == 1 ? entry.items.first : nil
    let what =
      one.map { Text(verbatim: "\($0.place) › \($0.name)") } ?? Text("\(entry.items.count) settings")
    let target = what.fontWeight(.medium).foregroundStyle(Palette.threadText)
    let values = one.map { Text(verbatim: ": \(shownFrom($0)) → \(shownTo($0))") } ?? Text(verbatim: "")
    switch entry.outcome {
    case .changed(undone: true, _): return Text("Undid \(target)\(values)")
    case .changed: return Text("Changed \(target)\(values)")
    case .declined: return Text("Didn't change \(target)")
    case .expired: return Text("Didn't change \(target) · no answer in time")
    case .ended: return Text("Didn't change \(target) · the turn ended first")
    case .failed(let message):
      return message.isEmpty
        ? Text("Couldn't change \(target)") : Text("Couldn't change \(target) · \(Text(verbatim: message))")
    case nil: return target
    }
  }
}

/// An answered request to use a terminal or tab the user opened, as one done line. While the turn
/// still runs, Revoke takes a terminal's allow back, so the agent's next use asks again.
struct SurfaceAccessLine: View {
  let entry: SurfaceAccessEntry
  let model: SessionModel
  @State private var revoking = false

  var body: some View {
    DoneLine(mark: mark, answer: title, device: model.otherDevice(entry.device), subjectText: subject) {
      if canRevoke {
        LineButton(title: Text("Revoke"), busy: revoking) {
          revoking = true
          Task {
            do {
              try await model.host.client.revokeTerminalAccess(model.id, terminalId: entry.targetId)
            } catch {
              model.fail(error)
            }
            revoking = false
          }
        }
        .disabled(!model.host.state.isConnected)
      }
    }
  }

  private var canRevoke: Bool {
    entry.surface == .terminal && entry.decision == .allow && entry.revoked != true
      && model.status?.isRunning == true
  }

  private var mark: AnsweredMark {
    if entry.revoked == true { return .quiet(.minusCircle) }
    return switch entry.decision {
    case .allow: .ok
    case .timeout: .quiet(.clock)
    default: .no
    }
  }

  private var title: String {
    if entry.revoked == true { return String(localized: "Allowed for this session, then taken back") }
    if entry.browserUpload != nil {
      return switch entry.decision {
      case .allow: String(localized: "Upload allowed")
      case .timeout: String(localized: "Not answered in time")
      default: String(localized: "Upload denied")
      }
    }
    if entry.surface == .terminal && entry.rename != nil {
      return switch entry.decision {
      case .allow: String(localized: "Renamed")
      case .timeout: String(localized: "Not answered in time")
      default: String(localized: "Kept the name")
      }
    }
    return switch entry.decision {
    case .allow: String(localized: "Allowed for this session")
    case .timeout: String(localized: "Not answered in time")
    default: String(localized: "Denied")
    }
  }

  private var subject: Text {
    if let upload = entry.browserUpload {
      let host = URL(string: upload.url)?.host() ?? upload.url
      let target = Text(verbatim: host).font(Typography.mono(12.5, relativeTo: .footnote))
      return Text("to \(target)")
    }
    if entry.browserTarget == true {
      let name = Text(verbatim: entry.targetName).font(Typography.mono(12.5, relativeTo: .footnote))
      return Text("your browser \(name)")
    }
    let name = Text(verbatim: entry.targetName).font(Typography.mono(12.5, relativeTo: .footnote))
    if entry.surface == .terminal, let rename = entry.rename {
      let next = Text(verbatim: rename).font(Typography.mono(12.5, relativeTo: .footnote))
      return Text("your terminal \(name) to \(next)")
    }
    return switch entry.surface {
    case .terminal: Text("your terminal \(name)")
    case .browser: Text("your tab \(name)")
    }
  }
}
