import Foundation

// What the host says of its harnesses and their agents for Settings › Harnesses and an agent's
// page (`src/shared/agent-host.ts`).

extension AgentStatus {
  /// What `agents.setApiKey` handed the harness, never the key itself.
  public struct ApiKey: Codable, Hashable, Sendable {
    public var set: Bool
    /// The harness takes a base URL and a model with the key, as Claude Code does.
    public var providers: Bool
  }

  /// The dots an added agent's mark can carry, in the order the desktop offers them.
  public static let colors = ["teal", "violet", "amber", "rose", "green", "slate"]
}

extension AgentProvider {
  /// A way the provider signs in: `key`, `oauth`, `command`, `external` or `env`.
  public struct Method: Codable, Hashable, Sendable {
    public var type: String
    public var label: String
  }

  /// A credential OpenCode keeps for the provider.
  public struct Account: Codable, Hashable, Sendable {
    /// Nil for one read from the environment, which can be neither picked nor removed.
    public var id: String?
    public var label: String
    /// `key`, `oauth`, `external` or `env`.
    public var method: String
    public var needsAuth: Bool
    /// The one the provider uses, when the host marks one.
    public var active: Bool?
  }

  /// The credential in use, when the host marks one.
  public var activeAccount: Account? { accounts?.first { $0.active == true } }

  /// It takes an API key, which can be added from a device.
  public var takesKey: Bool { methods?.contains { $0.type == "key" } == true }
}

/// Where the agents' environment came from: the login shell, read when and how long it took.
public struct EnvironmentInfo: Codable, Hashable, Sendable {
  /// `pending`, `login-shell`, `inherited` or `fallback`.
  public var source: String
  public var shell: String?
  /// In ms.
  public var resolvedAt: Double?
  public var durationMs: Double?
  /// Why it fell back, or a note such as Windows' restart hint.
  public var warning: String?
  public var nodeVersion: String?
}

/// What uninstalling a harness ran to remove the user's own program, and why that failed.
public struct HarnessUninstall: Codable, Hashable, Sendable {
  public var command: String?
  public var error: String?
}
