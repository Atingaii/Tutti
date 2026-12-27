import KettuKit
import SwiftUI

/// Says that some or all of the paired computers could not be read, over the lists they are
/// missing from. Records can be removed once asked; a whole file can be read again, or, once a copy of it is kept,
/// given up for a new one.
struct KnownHostsNotice: View {
  let issue: KnownHostStore.Issue
  @Environment(AppModel.self) private var app
  @State private var asking = false
  @State private var askingToStartOver = false
  /// Why the last action did not work, and the issue shown when it said so.
  @State private var failure: (issue: KnownHostStore.Issue?, text: Text)?

  var body: some View {
    NoticeFrame {
      Image(icon: .alert).font(Typography.icon(18)).foregroundStyle(Palette.att).accessibilityHidden(true)
    } content: {
      title.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      detail.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).padding(.top, 2)
      if let failure, failure.issue == issue {
        failure.text.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink).padding(.top, 6)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { buttons }
        VStack(alignment: .leading, spacing: 8) { buttons }
      }
      .buttonStyle(.secondary(.small)).padding(.top, 10)
    }
    .fixedSize(horizontal: false, vertical: true)
    .multilineTextAlignment(.leading)
    .alert(Text("Remove what can't be read?"), isPresented: $asking) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive, action: remove)
    } message: {
      Text(
        "Use this for a computer you no longer use. Only the unreadable records are removed, and this can't be undone."
      )
    }
    .alert(Text("Start over?"), isPresented: $askingToStartOver) {
      Button("Cancel", role: .cancel) {}
      Button("Start Over", role: .destructive, action: startOver)
    } message: {
      Text("All computers have to be paired again on this \(UIDevice.current.model). The copy of the file is kept.")
    }
  }

  private var title: Text {
    switch issue {
    case .records(let count): Text("Pair ^[\(count) computer](inflect: true) again")
    case .file: Text("Couldn't read your paired computers")
    }
  }

  private var detail: Text {
    let model = UIDevice.current.model
    return switch issue {
    case .records:
      Text("What couldn't be read stays on this \(model) until you pair again.")
    case .file(copyKept: true):
      Text("The file is unchanged and a copy was kept. New pairings can't be saved until it can be read.")
    case .file(copyKept: false):
      Text("The file is unchanged. New pairings can't be saved until it can be read.")
    }
  }

  @ViewBuilder private var buttons: some View {
    switch issue {
    case .records:
      Button("Remove…") { asking = true }
    case .file(let copyKept):
      Button("Retry") {
        app.readKnownHosts()
        if case .file = app.knownHostsIssue { fail(Text("It still can't be read.")) }
      }
      if copyKept {
        Button("Start Over…") { askingToStartOver = true }
      }
    }
  }

  private func remove() {
    do {
      try app.removeUnreadableHosts()
      failure = nil
    } catch {
      fail(Text("Couldn't remove it: \(error.localizedDescription)"))
    }
  }

  private func startOver() {
    do {
      try app.startOverKnownHosts()
      failure = nil
    } catch is KnownHostStore.NoCopy {
      fail(Text("Couldn't start over: a copy of the file couldn't be kept."))
    } catch {
      fail(Text("Couldn't start over: \(error.localizedDescription)"))
    }
  }

  private func fail(_ text: Text) {
    failure = (app.knownHostsIssue, text)
  }
}
