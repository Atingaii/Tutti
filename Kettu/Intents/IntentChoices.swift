import AppIntents
import KettuKit
import UIKit

// The Bots and the projects an action or a widget's settings offer, read from what the app last
// wrote to the App Group.

nonisolated enum Glance {
  static func sessions() -> SessionsSnapshot? {
    AppGroup.container.flatMap { AppGroupFile.sessions(in: $0).read() }
  }

  static func usage() -> UsageSnapshot? {
    AppGroup.container.flatMap { AppGroupFile.usage(in: $0).read() }
  }

  /// Whether the app has written its sessions: on a locked phone they are there but cannot be read.
  static var isLocked: Bool {
    AppGroup.container.map { FileManager.default.fileExists(atPath: AppGroupFile.sessions(in: $0).url.path) } ?? false
  }

  /// A Bot's face as a menu shows it.
  static func faceImage(_ key: String) -> DisplayRepresentation.Image? {
    guard let container = AppGroup.container, let face = AppGroupFile.faces(in: container).read()?.faces[key],
      let file = face.file(.idle, oneColor: false),
      let image = UIImage(contentsOfFile: BotFaces.folder(in: container).appending(path: file).path),
      let small = image.preparingThumbnail(of: CGSize(width: 90, height: 90))?.pngData()
    else { return nil }
    return DisplayRepresentation.Image(data: small)
  }
}

struct BotChoice: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bot"
  static let defaultQuery = BotChoiceQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", subtitle: nil, image: Glance.faceImage(id))
  }
}

struct BotChoiceQuery: EntityQuery {
  func entities(for identifiers: [BotChoice.ID]) async throws -> [BotChoice] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [BotChoice] {
    (Glance.sessions()?.bots ?? []).map { BotChoice(id: $0.id, name: $0.name) }
  }
}

struct ProjectChoice: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
  static let defaultQuery = ProjectChoiceQuery()

  let id: String
  let name: String
  let computer: String?

  var displayRepresentation: DisplayRepresentation {
    computer.map { DisplayRepresentation(title: "\(name)", subtitle: "\($0)") }
      ?? DisplayRepresentation(title: "\(name)")
  }
}

struct ProjectChoiceQuery: EntityQuery {
  func entities(for identifiers: [ProjectChoice.ID]) async throws -> [ProjectChoice] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [ProjectChoice] {
    guard let snapshot = Glance.sessions() else { return [] }
    let several = (snapshot.hostNames?.count ?? 0) > 1
    return (snapshot.projects ?? []).map {
      ProjectChoice(id: $0.id, name: $0.name, computer: several ? $0.hostName : nil)
    }
  }
}
