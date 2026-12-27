import KettuKit
import UIKit
import UserNotifications

/// A Bot's face on its own color, for the picture beside a notification about it.
nonisolated enum BotPicture {
  private static let side: CGFloat = 240

  static func attachment(_ face: BotFace, mood: BotMood, in container: URL) -> UNNotificationAttachment? {
    guard let file = face.file(mood, oneColor: false),
      let image = UIImage(contentsOfFile: BotFaces.folder(in: container).appending(path: file).path)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let data = UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { context in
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
      image.draw(in: face.shape == .picture ? bounds : bounds.insetBy(dx: side * 0.1, dy: side * 0.1))
    }
    // The system moves the file into its own store.
    let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
    guard (try? data.write(to: place)) != nil else { return nil }
    return try? UNNotificationAttachment(identifier: "bot", url: place)
  }
}
