import SwiftUI

/// How far icons and marks grow with the text: as far as body text does at the largest standard
/// size, so they keep within their rows, discs and tiles at the accessibility sizes, where only
/// the words grow on.
enum IconGrowth {
  static let largest: CGFloat = 23.0 / 17.0
}

extension Image {
  /// A kit icon, hidden from VoiceOver since the control or the words beside it say what it
  /// means; give `label` to the rare icon that carries meaning on its own.
  init(icon: ImageResource, label: Text? = nil) {
    guard let name = ImageResource.iconNames[icon] else {
      self.init(icon)
      return
    }
    if let label {
      self.init(name, bundle: nil, label: label)
    } else {
      self.init(decorative: name, bundle: nil)
    }
  }

  /// A kit icon in one color, for a system menu that would otherwise tint it with the accent.
  init(icon: ImageResource, tint: UIColor) {
    let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
    guard let name = ImageResource.iconNames[icon],
      let image = UIImage(named: name, in: nil, with: config)?.withTintColor(tint, renderingMode: .alwaysOriginal)
    else {
      self.init(icon: icon)
      return
    }
    self.init(uiImage: image)
  }
}
