import KettuKit
import SwiftUI

/// What this iPhone keeps of what its computers hold, by use: each measured on disk and cleared on
/// its own. The paired computers, the account, settings and crash reports are not among them.
enum StoredPart: CaseIterable, Identifiable {
  case sessions, lists, icons

  var id: Self { self }

  var title: LocalizedStringKey {
    switch self {
    case .sessions: "Session cache"
    case .lists: "Artifacts and files"
    case .icons: "Link icons"
    }
  }

  var note: LocalizedStringKey {
    switch self {
    case .sessions: "Lists and recent threads"
    case .lists: "Lists and file trees"
    case .icons: "Beside links in replies"
    }
  }

  var color: Color {
    switch self {
    case .sessions: Palette.series[0]
    case .lists: Palette.series[2]
    case .icons: Palette.series[3]
    }
  }

  /// The bytes it takes now.
  func size(_ app: AppModel) async -> Int64 {
    switch self {
    case .sessions:
      let cache = app.deviceCache
      return await Task.detached { cache.size() }.value
    case .lists, .icons:
      let copies = copies
      return await Task.detached { copies.size() }.value
    }
  }

  /// Deletes it; the app saves it again as it reads from the computers.
  func clear(_ app: AppModel) async throws {
    switch self {
    case .sessions:
      let cache = app.deviceCache
      await Task.detached { cache.removeAll() }.value
    case .lists:
      let caches = app.allHosts.map(\.client.artifactCache)
      let copies = copies
      try await Task.detached {
        for cache in caches { cache.clearAllAndWait() }
        try copies.clear()
      }.value
    case .icons:
      await SiteIcons.shared.clear()
      let copies = copies
      try await Task.detached { try copies.clear() }.value
    }
  }

  private var copies: KeptCopies {
    switch self {
    case .sessions: KeptCopies()
    case .lists:
      KeptCopies(
        folders: [FilesModel.storeFolder, ArtifactCache.defaultDiskRoot],
        files: [.init(in: .cachesDirectory, prefix: ArtifactListCopy.filePrefix)])
    case .icons: KeptCopies(folders: [SiteIcons.folder])
    }
  }

  /// Everything it keeps, for You's Storage row.
  static func total(_ app: AppModel) async -> Int64 {
    var total: Int64 = 0
    for part in allCases { total += await part.size(app) }
    return total
  }

  /// "61.2 MB".
  static func bytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .file, spellsOutZero: false))
  }
}

/// Storage: what this iPhone keeps as one figure and a bar by use, then a row per use with its size
/// and Clear.
struct StorageView: View {
  @Environment(AppModel.self) private var app
  @State private var sizes: [StoredPart: Int64] = [:]
  @State private var clearing: StoredPart?
  @State private var failure: String?

  private var total: Int64 { sizes.values.reduce(0, +) }

  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: StoredPart.bytes(total))
              .font(Typography.scaled(22, .semibold, relativeTo: .title2))
              .tracking(-0.4)
              .monospacedDigit()
              .foregroundStyle(Palette.ink)
            Text("kept on this \(UIDevice.current.model)")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
          }
          bar.padding(.top, 10)
          HStack(spacing: 14) {
            ForEach(StoredPart.allCases) { part in
              HStack(spacing: 5) {
                Square(color: part.color)
                Text(part.title).lineLimit(1)
              }
            }
          }
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 10)
        }
        .redacted(reason: sizes.isEmpty ? .placeholder : [])
        .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        .accessibilityElement(children: .combine)
      }

      Section {
        ForEach(StoredPart.allCases) { row($0) }
      } footer: {
        FormFootnoteMark {
          Text("Clearing removes only this \(UIDevice.current.model)'s copy. Everything stays on your computers.")
        }
      }
    }
    .formPage(Text("Storage"))
    .task { await measure() }
    .alert(
      "Couldn't clear it", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  /// The parts side by side by size (`.st-bar`), each at least a sliver while it holds anything.
  private var bar: some View {
    GeometryReader { geo in
      let parts = StoredPart.allCases.filter { (sizes[$0] ?? 0) > 0 }
      let gaps = CGFloat(max(parts.count - 1, 0)) * 2
      let width = max(geo.size.width - gaps, 0)
      HStack(spacing: 2) {
        ForEach(parts) { part in
          part.color.frame(width: max(5, width * CGFloat(sizes[part] ?? 0) / CGFloat(max(total, 1))))
        }
        Spacer(minLength: 0)
      }
    }
    .frame(height: 10)
    .background(Palette.ringTrack)
    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
  }

  private func row(_ part: StoredPart) -> some View {
    HStack(spacing: 12) {
      Square(color: part.color).frame(width: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(part.title).foregroundStyle(Palette.ink)
        Text(part.note).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      Spacer(minLength: 8)
      Group {
        if let size = sizes[part] { Text(verbatim: StoredPart.bytes(size)) } else { ProgressView().controlSize(.small) }
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .monospacedDigit()
      .foregroundStyle(Palette.ink2)
      Button {
        Task { await clear(part) }
      } label: {
        if clearing == part { ProgressView().controlSize(.mini) } else { Text("Clear") }
      }
      .buttonStyle(.secondary(.small))
      .disabled(clearing != nil || (sizes[part] ?? 0) == 0)
    }
    .accessibilityElement(children: .contain)
  }

  private func measure() async {
    var measured: [StoredPart: Int64] = [:]
    for part in StoredPart.allCases { measured[part] = await part.size(app) }
    sizes = measured
  }

  private func clear(_ part: StoredPart) async {
    clearing = part
    defer { clearing = nil }
    do {
      try await part.clear(app)
    } catch {
      failure = error.localizedDescription
    }
    sizes[part] = await part.size(app)
  }
}

/// A part's color as a small square (`.sq`).
private struct Square: View {
  let color: Color

  var body: some View {
    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(color).frame(width: 8, height: 8)
  }
}
