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
    attachments.items.contains { $0.mention == nil || $0.failure != nil }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ScrollView(.horizontal) {
        HStack(spacing: 10) {
          ForEach(attachments.items.filter { $0.mention == nil }) { attachment in
            if attachment.pasted != nil {
              Menu {
                Section {
                  Button("Preview", image: .eye) { previewing = attachment }
                } header: {
                  Text("\(attachment.name) · ^[\(attachment.lines ?? 0) line](inflect: true)")
                }
                if let pasteAsText, let text = attachment.pasted {
                  Section {
                    Button {
                      attachments.remove(attachment.id)
                      pasteAsText(text)
                    } label: {
                      Label("Paste as text", image: .text)
                      Text("Puts the ^[\(attachment.lines ?? 0) line](inflect: true) back in the box")
                    }
                  }
                }
                Section {
                  Button("Remove", image: .trash, role: .destructive) { attachments.remove(attachment.id) }
                    .destructiveMenuIcon()
                }
              } label: {
                AttachmentTile(attachment: attachment) { attachments.remove(attachment.id) }
              }
              .menuOrder(.fixed)
              .buttonStyle(.plain)
            } else {
              AttachmentTile(attachment: attachment) { attachments.remove(attachment.id) }
            }
          }
        }
        // Room for each tile's remove button.
        .padding(.top, 8)
        .padding(.trailing, 8)
      }
      .scrollIndicators(.hidden)
      .sheet(item: $previewing) { attachment in
        NavigationStack {
          ScrollView {
            MonoLog(text: attachment.pasted ?? "", size: 12.5).padding(16)
          }
          .navigationTitle(attachment.name)
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Done", image: .check) { previewing = nil }
            }
          }
        }
      }
      ForEach(attachments.items.filter { $0.failure != nil }) { attachment in
        Text("“\(attachment.name)” wasn't added. \(attachment.failure ?? "")")
          .font(.footnote)
          .foregroundStyle(Palette.danger)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

private struct AttachmentTile: View {
  let attachment: DraftAttachment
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
      Button(action: remove) {
        Image(icon: .close).font(Typography.icon(13))
          .foregroundStyle(Palette.ink)
          .frame(width: 22, height: 22)
          .background(Palette.card, in: Circle())
          .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
          .contentShape(Rectangle().inset(by: -10))
      }
      .buttonStyle(.plain)
      .offset(x: 8, y: -8)
      .accessibilityLabel(Text("Remove \(attachment.name)"))
    }
  }

  @ViewBuilder private var content: some View {
    if let thumb = attachment.thumb {
      Image(uiImage: thumb).resizable().scaledToFill()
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
        Image(icon: attachment.kind == .image ? .image : .doc).font(Typography.icon(16, .medium))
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

  private var label: Text {
    switch attachment.status {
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
        matching: .images, preferredItemEncoding: .compatible
      )
      .onChange(of: photos) { _, picked in
        guard !picked.isEmpty else { return }
        photos = []
        for item in picked {
          attachments?.attachImage {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw MediaFailure.unreadable }
            return data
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
