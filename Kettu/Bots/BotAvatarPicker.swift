import KettuKit
import PhotosUI
import SwiftUI
import UIKit

/// A Bot's picture: a folded animal in one of the colours, one or two letters, or a photo.
struct BotAvatarPicker: View {
  enum Mode: String, CaseIterable {
    case animal
    case monogram
    case photo

    var title: LocalizedStringKey {
      switch self {
      case .animal: "Origami"
      case .monogram: "Letters"
      case .photo: "Photo"
      }
    }
  }

  let initialAvatar: BotAvatar
  let botName: String
  /// Given for a Bot that exists already, which can also take a photo.
  var host: HostModel? = nil
  var botId: String? = nil
  let onPicked: (BotAvatar) -> Void

  @Environment(\.putAway) private var putAway
  @State private var mode: Mode
  @State private var preset: BotAvatarPreset
  @State private var palette: BotAvatarPalette
  @State private var monogramText: String
  @State private var selectedPhotoItem: PhotosPickerItem?
  @State private var photoPickerPresented = false
  @State private var uploadedAvatar: BotAvatar?
  @State private var keepingInitialPack: Bool
  @State private var uploading = false
  @State private var failure: String?

  init(
    initialAvatar: BotAvatar,
    botName: String,
    host: HostModel? = nil,
    botId: String? = nil,
    onPicked: @escaping (BotAvatar) -> Void
  ) {
    self.initialAvatar = initialAvatar
    self.botName = botName
    self.host = host
    self.botId = botId
    self.onPicked = onPicked
    switch initialAvatar {
    case .preset(let p, let pal):
      _mode = State(initialValue: .animal)
      _preset = State(initialValue: p.resolvedAnimal)
      _palette = State(initialValue: pal)
      _monogramText = State(initialValue: String(botName.prefix(2)).uppercased())
      _keepingInitialPack = State(initialValue: false)
    case .monogram(let text, let pal):
      _mode = State(initialValue: .monogram)
      _preset = State(initialValue: .fox)
      _palette = State(initialValue: pal)
      _monogramText = State(initialValue: text)
      _keepingInitialPack = State(initialValue: false)
    case .image:
      _mode = State(initialValue: host != nil && botId != nil ? .photo : .animal)
      _preset = State(initialValue: .fox)
      _palette = State(initialValue: .fox)
      _monogramText = State(initialValue: String(botName.prefix(2)).uppercased())
      _keepingInitialPack = State(initialValue: false)
    case .pack(let pack):
      _mode = State(initialValue: host != nil && botId != nil ? .photo : .animal)
      _preset = State(initialValue: .fox)
      _palette = State(initialValue: pack.palette ?? .fox)
      _monogramText = State(initialValue: String(botName.prefix(2)).uppercased())
      _keepingInitialPack = State(initialValue: true)
    }
  }

  private var previewAvatar: BotAvatar {
    if keepingInitialPack {
      return initialAvatar
    }
    switch mode {
    case .animal:
      return .preset(preset: preset, palette: palette)
    case .monogram:
      return .monogram(
        text: monogramText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "B" : monogramText,
        palette: palette)
    case .photo:
      return uploadedAvatar ?? initialAvatar
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Picture")) {
        Button("Done") {
          onPicked(previewAvatar)
          putAway()
        }
        .fontWeight(.semibold)
        .disabled(uploading)
      }
      ScrollView {
        VStack(spacing: 18) {
          BotAvatarView(
            avatar: previewAvatar, size: 84, host: host, botId: botId, fallbackName: botName, ground: Palette.app
          )
          .padding(.top, 4)

          Segmented(
            selection: $mode,
            options: host != nil && botId != nil ? [.animal, .monogram, .photo] : [.animal, .monogram]
          ) { Text($0.title) }
          .padding(.horizontal, 16)

          switch mode {
          case .animal:
            palettePicker
            animalGrid
          case .monogram:
            palettePicker
            monogramEditor
          case .photo:
            photoUploader
          }
        }
        .padding(.bottom, 24)
      }
    }
    .drawerHeight(.half(560, tall: 700), fill: Palette.app)
    .onChange(of: mode) { _, newMode in
      if newMode == .monogram { keepingInitialPack = false }
    }
    .onChange(of: selectedPhotoItem) { _, item in
      if let item { uploadPhoto(item) }
    }
    .failureAlert($failure)
  }

  private var palettePicker: some View {
    HStack(spacing: 0) {
      ForEach(BotAvatarPalette.allCases, id: \.self) { pal in
        Button {
          keepingInitialPack = false
          palette = pal
        } label: {
          Circle()
            .fill(pal.swatchColor)
            .frame(width: 28, height: 28)
            .overlay {
              if pal == palette {
                Circle().strokeBorder(.white, lineWidth: 2).padding(2)
              }
            }
            .overlay {
              if pal == palette {
                Circle().strokeBorder(pal.swatchColor, lineWidth: 1.5).padding(-2)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: pal.rawValue.capitalized))
        .accessibilityAddTraits(pal == palette ? .isSelected : [])
      }
    }
    .padding(.horizontal, 16)
  }

  private var animalGrid: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
    return LazyVGrid(columns: columns, spacing: 14) {
      ForEach(BotAvatarPreset.allPresets, id: \.rawValue) { item in
        let selected = !keepingInitialPack && item == preset
        Button {
          keepingInitialPack = false
          preset = item
        } label: {
          VStack(spacing: 5) {
            BotAvatarView(
              avatar: .preset(preset: item, palette: palette),
              size: 56,
              ground: Palette.app,
              quiet: true
            )
            .overlay {
              if selected {
                RoundedRectangle(cornerRadius: 56 * 0.265, style: .continuous)
                  .strokeBorder(Palette.control, lineWidth: 2.2)
              }
            }
            Text(verbatim: item.displayLabel)
              .font(Typography.scaled(11.5, selected ? .semibold : .regular, relativeTo: .caption2))
              .foregroundStyle(selected ? Palette.primaryInk : Palette.ink2)
              .lineLimit(1)
          }
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 16)
  }

  private var monogramEditor: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("1 or 2 letters")
        .font(Typography.scaled(13, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
      TextField("DV", text: $monogramText)
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .font(Typography.scaled(20, .bold, relativeTo: .title3))
        .padding(12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        }
        .onChange(of: monogramText) { _, val in
          let trimmed = String(val.prefix(2))
          if trimmed != val { monogramText = trimmed }
        }
    }
    .padding(.horizontal, 20)
  }

  private var photoUploader: some View {
    VStack(spacing: 12) {
      Button {
        photoPickerPresented = true
      } label: {
        HStack(spacing: 8) {
          if uploading {
            DotMatrix(phase: .chase, size: 15, tint: Palette.primaryInk)
          } else {
            Image(icon: .image).font(Typography.icon(17))
          }
          Text(uploading ? "Uploading photo…" : "Choose photo from library")
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        }
      }
      .buttonStyle(.plain)
      .disabled(uploading)
      .padding(.horizontal, 20)
      .photosPicker(isPresented: $photoPickerPresented, selection: $selectedPhotoItem, matching: .images)

      Text("Photos are cropped to a square and stored on \(host?.displayName ?? "the Bot's computer").")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }
  }

  private func uploadPhoto(_ item: PhotosPickerItem) {
    guard let host, let botId else { return }
    uploading = true
    Task {
      defer { uploading = false }
      do {
        guard let transferred = try await item.loadTransferable(type: PickedImageTransfer.self) else {
          failure = String(localized: "This picture can't be read.")
          return
        }
        let raw: Data
        switch transferred.outcome {
        case .data(let data):
          raw = data
        case .tooLarge:
          failure = RemoteChannel.tooLarge
          return
        case .unreadable:
          failure = String(localized: "This picture can't be read.")
          return
        case .failed(let message):
          failure = message
          return
        }
        guard let image = UIImage(data: raw) else {
          failure = String(localized: "This picture can't be read.")
          return
        }
        let jpeg = image.jpegData(compressionQuality: 0.85) ?? raw
        let updated = try await host.uploadBotAvatar(
          botId, mimeType: "image/jpeg", dataBase64: jpeg.base64EncodedString())
        keepingInitialPack = false
        uploadedAvatar = updated.avatar
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
