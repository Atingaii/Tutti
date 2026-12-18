#if os(iOS)
  import ActivityKit

  /// The Live Activity a host starts by push while requests wait for the user. The push names it by
  /// this type's name; its attributes and its state are each an envelope the host sealed, opened
  /// as a notification's is.
  public struct WaitingRequestsAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
      public var sealed: String

      public init(sealed: String) {
        self.sealed = sealed
      }
    }

    public var sealed: String

    public init(sealed: String) {
      self.sealed = sealed
    }
  }
#endif
