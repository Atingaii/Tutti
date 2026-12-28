import Foundation

/// A role as its editor shows it: its file's text with what it suggests and needs.
public struct EditableRole: Codable, Hashable, Sendable, Identifiable {
  public struct Needs: Codable, Hashable, Sendable {
    public var skills: [String]
    public var mcp: [String]

    public init(skills: [String] = [], mcp: [String] = []) {
      self.skills = skills
      self.mcp = mcp
    }
  }

  public var ref: String
  /// Its file's name, which a save goes to.
  public var slug: String
  public var title: String
  public var description: String
  public var suggests: RoleSuggests
  public var needs: Needs
  /// The instructions a session started as it gets.
  public var body: String
  public var origin: CommandOrigin

  public var id: String { ref }

  private enum Keys: String, CodingKey { case ref, slug, title, description, suggests, needs, body, origin }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    slug = try container.decode(String.self, forKey: .slug)
    ref = try container.decodeIfPresent(String.self, forKey: .ref) ?? slug
    title = try container.decodeIfPresent(String.self, forKey: .title) ?? slug
    description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
    suggests = try container.decodeIfPresent(RoleSuggests.self, forKey: .suggests) ?? RoleSuggests()
    needs = (try? container.decodeIfPresent(Needs.self, forKey: .needs)) ?? Needs()
    body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
    origin = try container.decode(CommandOrigin.self, forKey: .origin)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: Keys.self)
    try container.encode(ref, forKey: .ref)
    try container.encode(slug, forKey: .slug)
    try container.encode(title, forKey: .title)
    try container.encode(description, forKey: .description)
    try container.encode(suggests, forKey: .suggests)
    try container.encode(needs, forKey: .needs)
    try container.encode(body, forKey: .body)
    try container.encode(origin, forKey: .origin)
  }
}

/// The owner's roles and the plugins', with the file names already taken.
public struct EditableRoles: Codable, Hashable, Sendable {
  public var roles: [EditableRole]
  public var occupiedSlugs: [String]?
}

/// What a role's editor saves.
public struct RoleDraft: Hashable, Sendable, Decodable {
  /// Pin edits and deletions to the exact contents the editor opened.
  public var version: String?
  public var slug: String
  /// The file being edited, even if its name stays the same. Omit for new roles and copies.
  public var previousSlug: String?
  public var title: String
  public var description: String
  public var suggests: RoleSuggests
  public var needs: EditableRole.Needs
  public var body: String

  /// The host checks Bot instructions in UTF-16 units and templates in bytes.
  public static let botInstructionLimit = 20_000
  public static let maxBodyBytes = 32 * 1024

  public init(
    slug: String, previousSlug: String? = nil, title: String, description: String = "",
    suggests: RoleSuggests = RoleSuggests(), needs: EditableRole.Needs = .init(), body: String
  ) {
    self.slug = slug
    self.previousSlug = previousSlug
    self.title = title
    self.description = description
    self.suggests = suggests
    self.needs = needs
    self.body = body
  }

  public var json: JSONValue {
    var suggested: JSONObject = [:]
    if let agent = suggests.agent { suggested["agent"] = .string(agent) }
    if let model = suggests.model { suggested["model"] = .string(model) }
    if let effort = suggests.effort { suggested["effort"] = .string(effort) }
    var object: JSONObject = [
      "slug": .string(slug), "title": .string(title), "description": .string(description),
      "suggests": .object(suggested),
      "needs": [
        "skills": .array(needs.skills.map(JSONValue.string)), "mcp": .array(needs.mcp.map(JSONValue.string)),
      ],
      "body": .string(body),
    ]
    if let version {
      object["version"] = .string(version)
    } else if let previousSlug {
      object["previousSlug"] = .string(previousSlug)
    }
    return .object(object)
  }

  /// A file name from a title: its letters and digits joined by hyphens, numbered when taken.
  public static func slug(for title: String, taken: Set<String>) -> String {
    let words = title.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
    let base = String(words.joined(separator: "-").prefix(48))
    let start = base.isEmpty ? "role" : base
    if !taken.contains(start) { return start }
    return (2...).lazy.map { "\(start)-\($0)" }.first { !taken.contains($0) } ?? start
  }
}

public enum RoleTemplateError: Error, Equatable, Sendable {
  case changed
}

extension HostClient {
  /// Read instructions only after selection. A plugin template can only seed a copy.
  public func roleDraft(for role: KettuRole) async throws -> RoleDraft {
    do {
      let draft: RoleDraft = try await call("roles.read", ["name": .string(role.ref)])
      guard (draft.version != nil) == (role.origin == .user),
        role.version == nil || role.version == draft.version,
        role.ref == draft.slug || role.ref == role.origin.qualifier + ":" + draft.slug,
        draft.title == role.title
      else { throw RoleTemplateError.changed }
      return draft
    } catch let error as HostRequestError where error.isUnsupportedMethod && role.version == nil {
      // Older upstream hosts only know the bulk editor request.
      let original = try await editableRoles()
      guard let selected = original.roles.first(where: { $0.ref == role.ref && $0.origin == role.origin })
      else { throw RoleTemplateError.changed }
      return RoleDraft(
        slug: selected.slug, previousSlug: selected.origin == .user ? selected.slug : nil, title: selected.title,
        description: selected.description, suggests: selected.suggests, needs: selected.needs, body: selected.body)
    }
  }

  public func editableRoles() async throws -> EditableRoles { try await call("roles.listEditable") }

  public func saveRole(_ draft: RoleDraft) async throws { try await send("roles.save", draft.json) }

  public func deleteRole(_ slug: String, version: String?) async throws {
    var params: JSONObject = ["slug": .string(slug)]
    if let version { params["version"] = .string(version) }
    try await send("roles.delete", .object(params))
  }
}
