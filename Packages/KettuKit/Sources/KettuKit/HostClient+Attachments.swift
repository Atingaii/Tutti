import Foundation

extension HostClient {
  /// A draft's attachment from bytes this device has: an image a model takes or a text file, kept
  /// on the host until it is sent or removed. `thumb` is an image's thumbnail as a data URL.
  public func addAttachment(bytes: Data, mimeType: String, name: String, thumb: String?) async throws -> Attachment {
    try await call(
      "attachments.add",
      [
        "source": ["bytes": .bytes(bytes), "mimeType": .string(mimeType), "name": .string(name)],
        "thumb": thumb.map(JSONValue.string) ?? .null,
      ])
  }

  public func removeAttachment(_ id: String) async throws {
    try await send("attachments.remove", ["id": .string(id)])
  }

  /// Which of these the host still holds, for a draft that names them; each is kept from now.
  public func heldAttachments(_ ids: [String]) async throws -> [String] {
    try await call("attachments.held", ["ids": .array(ids.map(JSONValue.string))])
  }

  /// The bytes the thread keeps for a sent image or pasted text, by their hash.
  public func blob(_ sessionId: String, hash: String) async throws -> (mimeType: String, bytes: Data) {
    let result = try await channel.request("sessions.blob", ["sessionId": .string(sessionId), "hash": .string(hash)])
    guard let mimeType = result["mimeType"]?.stringValue, let bytes = result["bytes"]?.bytesValue else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
    }
    return (mimeType, bytes)
  }
}
