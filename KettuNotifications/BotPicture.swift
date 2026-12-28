import KettuKit
import UIKit
import UserNotifications

/// A Bot's face on its own color, rendered for its notification avatar.
nonisolated enum BotPicture {
  private static let side: CGFloat = 240

  /// Draws the Bot's face as a square PNG suitable for a circular Communication Notification avatar
  /// or fallback notification attachment.
  static func pngData(_ face: BotFace, mood: BotMood, in container: URL) -> Data? {
    guard let file = face.file(mood, oneColor: false),
      let image = UIImage(contentsOfFile: BotFaces.folder(in: container).appending(path: file).path)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { context in
      let colors = (face.isNight == true ? face.color.nightGround : face.color.ground(dark: false)).map {
        UIColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1).cgColor
      }
      if let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)
      {
        context.cgContext.drawLinearGradient(
          gradient, start: .zero, end: CGPoint(x: 0, y: side),
          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
      }
      let target = face.shape == .figure ? bounds.insetBy(dx: side * 0.12, dy: side * 0.12) : bounds
      image.draw(in: target)
    }
  }

  /// Writes rendered avatar PNG data to a temporary file for a fallback `UNNotificationAttachment`.
  static func attachment(pngData data: Data) -> UNNotificationAttachment? {
    // The system moves the file into its own store.
    let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
    guard (try? data.write(to: place)) != nil else { return nil }
    return try? UNNotificationAttachment(identifier: "bot", url: place)
  }
}
