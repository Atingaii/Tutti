import KettuKit
import PhotosUI
import SwiftUI
import UIKit

/// The draft's pictures and files above its text, a tile each, with why one was not added said
/// under them.
struct AttachmentTray: View {
  let attachments: DraftAttachments
  /// Puts a long paste back in the box as text, in place of its tile.
  var pasteAsText: ((String) -> Void)?
  @State private var previewing: DraftAttachment?

  /// The tiles: the files a mention added stay out, since the mention in the text stands for them,
  /// unless one failed.
  static func shows(_ attachments: DraftAttachments) -> Bool {
    attachments.items.contains { $0.mention == nil || $0.failure != nil } || !attachments.overflows.isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      // A row that fits does not scroll, so a tap beside its tiles reaches the box behind it.
      ViewThatFits(in: .horizontal) {
        tiles
        ScrollView(.horizontal) { tiles }.scrollIndicators(.hidden)
      }
      .drawer(item: $previewing) { attachment in
        if let pasted = attachment.pasted {
          VStack(spacing: 0) {
            DrawerHead(
              title: Text(verbatim: attachment.name), note: Text("^[\(attachment.lines ?? 0) line](inflect: true)"))
            DrawerScroll {
              MonoLog(text: pasted, size: 12.5).padding(.horizontal, 20).padding(.bottom, 20)
            }
          }
          .drawerHeight(.half(440, tall: 760), fill: Palette.card)
        } else {
          AttachmentPicture(attachment: attachment)
        }
      }
      if attachments.hasWaiting, let host = attachments.host, !host.state.isConnected {
        Text("Waiting for \(host.displayName) to connect")
          .font(.footnote)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      ForEach(failureNotes, id: \.id) { note in
        Text(note.text)
          .font(.footnote)
          .foregroundStyle(Palette.danger)
          .fixedSize(horizontal: false, vertical: true)
      }
      if attachments.overflows.count == 1, let name = attachments.overflows.first {
        Text(
          "“\(name)” wasn't added. \(String(localized: "You can attach up to \(AttachmentLimits.count) attachments per message."))"
        )
        .font(.footnote)
        .foregroundStyle(Palette.danger)
        .fixedSize(horizontal: false, vertical: true)
      } else if attachments.overflows.count > 1 {
        Text(
          "\(attachments.overflows.count) attachments weren't added. \(String(localized: "You can attach up to \(AttachmentLimits.count) attachments per message."))"
        )
        .font(.footnote)
        .foregroundStyle(Palette.danger)
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  /// Summarizes failed attachments that share the same reason into a single line.
  private var failureNotes: [(id: String, text: String)] {
    var groups: [(message: String, names: [String])] = []
    for item in attachments.items {
      guard let message = item.failure else { continue }
      if let index = groups.firstIndex(where: { $0.message == message }) {
        groups[index].names.append(item.name)
      } else {
        groups.append((message, [item.name]))
      }
    }
    return groups.map { group in
      let text: String
      if group.names.count == 1, let name = group.names.first {
        text = String(localized: "“\(name)” wasn't added. \(group.message)")
      } else {
        text = String(localized: "\(group.names.count) attachments weren't added. \(group.message)")
      }
      return (group.message, text)
    }
  }

  private var tiles: some View {
    HStack(spacing: 10) {
      ForEach(attachments.items.filter { $0.mention == nil }) { attachment in
        if attachment.pasted != nil {
          PopButton(items: { menu(attachment) }) {
            AttachmentTile(attachment: attachment) { attachments.remove(attachment.id) }
          }
          .buttonStyle(.plain)
        } else if attachment.thumb != nil {
          AttachmentTile(attachment: attachment, open: { previewing = attachment }) {
            attachments.remove(attachment.id)
          }
        } else {
          AttachmentTile(attachment: attachment) { attachments.remove(attachment.id) }
        }
      }
    }
    // Room for each tile's remove button.
    .padding(.top, 8)
    .padding(.trailing, 8)
  }

  /// What a long paste kept as a file can do.
  private func menu(_ attachment: DraftAttachment) -> [PopItem] {
    var out: [PopItem] = [.row(String(localized: "Preview"), icon: .eye) { previewing = attachment }]
    if let pasteAsText, let text = attachment.pasted {
      out.append(
        .row(String(localized: "Paste as text"), icon: .text) {
          attachments.remove(attachment.id)
          pasteAsText(text)
        })
    }
    return out + [
      .line,
      .row(String(localized: "Remove"), icon: .trash, danger: true) { attachments.remove(attachment.id) },
    ]
  }
}

/// A picture of the draft before it is sent, which a pinch zooms.
private struct AttachmentPicture: View {
  let attachment: DraftAttachment
  @State private var image: UIImage?

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(title: Text(verbatim: attachment.name))
      if let image = image ?? attachment.thumb {
        ZoomableImage(image: image, label: attachment.name).padding(.bottom, 12)
      }
    }
    .drawerHeight(.half(520, tall: 760), fill: Palette.card)
    .task {
      guard let data = attachment.picture else { return }
      image = await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
    }
  }
}

/// A tile's own tap, left to the button around it where there is one.
private struct TileTap: ViewModifier {
  let open: (() -> Void)?

  func body(content: Content) -> some View {
    if let open {
      content.contentShape(Rectangle()).onTapGesture(perform: open)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    } else {
      content
    }
  }
}

private struct AttachmentTile: View {
  let attachment: DraftAttachment
  /// Shows the picture larger.
  var open: (() -> Void)?
  let remove: () -> Void

  var body: some View {
    ZStack(alignment: .topTrailing) {
      content
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(attachment.failure == nil ? Palette.lineSubtle : Palette.danger, lineWidth: 1)
        }
        .overlay {
          switch attachment.status {
          case .waiting:
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.14))
              .overlay(alignment: .topLeading) {
                Image(icon: .clock).font(Typography.icon(11, .medium)).accessibilityHidden(true)
                  .foregroundStyle(Palette.ink).padding(3).background(Palette.card, in: Circle())
                  .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5)).padding(4)
              }
          case .adding:
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.25))
              .overlay { ProgressView().tint(.white) }
          case .failed:
            Image(icon: .alertCircle).font(Typography.icon(16)).accessibilityHidden(
              true
            ).foregroundStyle(Palette.danger)
              .padding(4)
              .background(Palette.card, in: Circle())
          case .ready:
            EmptyView()
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .modifier(TileTap(open: open))
      Button(action: remove) {
        Image(icon: .close).font(Typography.icon(13))
          .foregroundStyle(Palette.ink)
          .frame(width: 22, height: 22)
          .background(Palette.card, in: Circle())
          .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
          // Reaches outward, so a tap on the picture itself never removes it.
          .padding(EdgeInsets(top: 10, leading: 2, bottom: 2, trailing: 10))
          .contentShape(Rectangle())
          .padding(EdgeInsets(top: -10, leading: -2, bottom: -2, trailing: -10))
      }
      .buttonStyle(.plain)
      .offset(x: 8, y: -8)
      .accessibilityLabel(Text("Remove \(attachment.name)"))
    }
  }

  @ViewBuilder private var content: some View {
    if let thumb = attachment.thumb {
      ZStack {
        Image(uiImage: thumb).resizable().scaledToFill()
        if attachment.kind == .video {
          Image(icon: .play)
            .font(Typography.icon(11))
            .foregroundStyle(.white)
            .padding(.leading, 1)
            .frame(width: 24, height: 24)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
        }
      }
    } else if let lines = attachment.lines {
      VStack(alignment: .leading, spacing: 2) {
        Spacer(minLength: 0)
        Text(attachment.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
        Text("^[\(lines) line](inflect: true)").font(.system(size: 10)).foregroundStyle(.secondary)
      }
      .padding(6)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .background(Palette.subtle)
    } else {
      VStack(spacing: 4) {
        Image(icon: fallbackIcon).font(Typography.icon(16, .medium))
          .accessibilityHidden(true).foregroundStyle(Palette.iconInk)
        Text(attachment.name)
          .font(.caption2)
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
          .multilineTextAlignment(.center)
      }
      .padding(6)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Palette.subtle)
    }
  }

  private var fallbackIcon: ImageResource {
    switch attachment.kind {
    case .image: .image
    case .video: .video
    case .file, .folder, .text: .doc
    }
  }

  private var label: Text {
    switch attachment.status {
    case .waiting: Text("\(attachment.name), waiting for connection")
    case .adding: Text("\(attachment.name), adding")
    case .failed: Text("\(attachment.name), not added")
    case .ready: Text(attachment.name)
    }
  }
}

extension View {
  /// The photo library, the camera and Files that the + menu opens, each adding what is picked to
  /// `attachments`.
  func attachmentPickers(
    _ attachments: DraftAttachments?, photos: Binding<Bool>, camera: Binding<Bool>, files: Binding<Bool>
  ) -> some View {
    modifier(
      AttachmentPickers(attachments: attachments, choosingPhotos: photos, takingPhoto: camera, choosingFiles: files))
  }
}

private struct AttachmentPickers: ViewModifier {
  let attachments: DraftAttachments?
  @Binding var choosingPhotos: Bool
  @Binding var takingPhoto: Bool
  @Binding var choosingFiles: Bool
  @State private var photos: [PhotosPickerItem] = []

  func body(content: Content) -> some View {
    content
      .photosPicker(
        isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: max(1, attachments?.room ?? 1),
        matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible
      )
      .onChange(of: photos) { _, picked in
        guard !picked.isEmpty else { return }
        photos = []
        guard let attachments else { return }
        for item in picked.prefix(attachments.room) {
          switch PhotoLibraryAttachment.mediaKind(for: item.supportedContentTypes) {
          case .image:
            attachments.attachImage {
              guard let transferred = try await item.loadTransferable(type: PickedImageTransfer.self) else {
                throw AttachmentImage.Failure.unreadable
              }
              switch transferred.outcome {
              case .data(let data):
                return data
              case .tooLarge:
                throw AttachmentFile.ReadFailure.tooLarge
              case .unreadable:
                throw AttachmentImage.Failure.unreadable
              case .failed(let message):
                throw PickedImageError(errorDescription: message)
              }
            }
          case .video:
            let contentTypes = item.supportedContentTypes
            attachments.attachVideo(contentTypes: contentTypes) { fallbackBaseName in
              guard let transferred = try await item.loadTransferable(type: PickedVideoTransfer.self) else {
                return .unreadable
              }
              return PhotoLibraryAttachment.finalizeVideoTransfer(
                transferred.outcome,
                supportedContentTypes: contentTypes,
                fallbackBaseName: fallbackBaseName
              )
            }
          }
        }
      }
      .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) {
        result in
        guard case .success(let urls) = result, let attachments else { return }
        for url in urls.prefix(attachments.room) { attachments.attachFile(url) }
      }
      .fullScreenCover(isPresented: $takingPhoto) {
        CameraPicker { data in attachments?.attachImage { data } }.ignoresSafeArea()
      }
  }
}

private struct PickedImageError: LocalizedError {
  let errorDescription: String?
}

/// The system camera, for a photo to attach; it hands back the photo as JPEG.
struct CameraPicker: UIViewControllerRepresentable {
  let taken: (Data) -> Void
  @Environment(\.dismiss) private var dismiss

  static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let parent: CameraPicker

    init(_ parent: CameraPicker) {
      self.parent = parent
    }

    func imagePickerController(
      _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      if let photo = info[.originalImage] as? UIImage, let data = photo.jpegData(compressionQuality: 0.9) {
        parent.taken(data)
      }
      parent.dismiss()
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      parent.dismiss()
    }
  }
}
