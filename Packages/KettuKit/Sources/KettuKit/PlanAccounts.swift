import Foundation

/// What tells a subscription account from others: the vendor's own id for it when its computer
/// reports one, and its email with the plan. Only ever compared, never shown.
public struct AccountIdentity: Hashable, Sendable {
  /// By the vendor's id; nil from computers that report none.
  var byId: String?
  /// By the harness, the email, the plan and its tier; nil without an email.
  var byEmail: String?

  init(byId: String?, byEmail: String?) {
    self.byId = byId
    self.byEmail = byEmail
  }

  /// The account's key on its own; nil when it cannot be told.
  var key: String? { byId ?? byEmail }

  /// The harness and email, which several workspaces may share.
  fileprivate var mailbox: String? {
    byEmail.map { $0.split(separator: "\n", omittingEmptySubsequences: false).prefix(2).joined(separator: "\n") }
  }
}

extension AgentStatus {
  /// The account the agent is signed in to; empty when it signs in some other way.
  public var accountIdentity: AccountIdentity {
    guard let account, account.kind == "account" else { return AccountIdentity(byId: nil, byEmail: nil) }
    let harness = harnessId ?? String(id.prefix { $0 != "~" })
    let email = account.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    return AccountIdentity(
      byId: account.id.flatMap { $0.isEmpty ? nil : "\(harness)\n#\($0)" },
      byEmail: email.isEmpty ? nil : [harness, email, account.label, account.tier ?? ""].joined(separator: "\n"))
  }
}

/// The keys of the accounts on several computers. One known only by email, from an older Kettu,
/// goes with the one id its email and plan are reported with; with several ids it goes with none.
public struct AccountKeys: Sendable {
  private var idsByEmail: [String: Set<String>] = [:]
  private var emailOnly: Set<String> = []

  public init(_ identities: some Sequence<AccountIdentity>) {
    for identity in identities {
      guard let email = identity.byEmail else { continue }
      if let id = identity.byId { idsByEmail[email, default: []].insert(id) } else { emailOnly.insert(email) }
    }
  }

  /// The account's key among the ones given; nil when it cannot be told.
  public func key(of identity: AccountIdentity) -> String? {
    if let id = identity.byId { return id }
    guard let email = identity.byEmail else { return nil }
    if let ids = idsByEmail[email], ids.count == 1 { return ids.first }
    return email
  }

  /// A saved order of ids, an account's being `prefix` and its key, with the ones from when only an
  /// email told the account moved to the ids its accounts go by now.
  public func current(_ saved: [String], prefix: String) -> [String] {
    let kept = Set(saved)
    var seen: Set<String> = []
    return saved.flatMap { id -> [String] in
      let email = String(id.dropFirst(prefix.count))
      guard id.hasPrefix(prefix), let ids = idsByEmail[email], ids.count == 1 || !emailOnly.contains(email) else {
        return [id]
      }
      return ids.sorted().map { prefix + $0 }.filter { !kept.contains($0) }
    }
    .filter { seen.insert($0).inserted }
  }
}

/// An account in a list where several workspaces of one email may show.
public struct WorkspaceEntry {
  var key: String
  var identity: AccountIdentity
  var name: String
  var plan: String?

  /// `name` is what the list calls it and `plan` its plan there, such as "Business".
  public init(key: String, identity: AccountIdentity, name: String, plan: String?) {
    self.key = key
    self.identity = identity
    self.name = name
    self.plan = plan
  }

  /// What tells each account whose email has another workspace among `entries`, by key: the plan,
  /// and a number where the name and the plan are both alike.
  public static func marks(_ entries: [WorkspaceEntry]) -> [String: String] {
    var workspaces: [String: Set<String>] = [:]
    for entry in entries {
      if let mailbox = entry.identity.mailbox, let id = entry.identity.byId {
        workspaces[mailbox, default: []].insert(id)
      }
    }
    let shared = entries.filter { entry in
      entry.identity.byId != nil && entry.identity.mailbox.map { workspaces[$0, default: []].count > 1 } == true
    }
    var marks: [String: String] = [:]
    for (_, alike) in Dictionary(grouping: shared, by: { [$0.name, $0.plan ?? ""] }) {
      // By key, so each keeps its number whatever order the list is in.
      let keys = Set(alike.map(\.key)).sorted()
      for (index, key) in keys.enumerated() {
        let number = keys.count > 1 ? String(index + 1) : nil
        let mark = [alike[0].plan, number].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ")
        if !mark.isEmpty { marks[key] = mark }
      }
    }
    return marks
  }
}
