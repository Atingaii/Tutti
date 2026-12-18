import Foundation

extension HostClient {
  // MARK: Themes (`themes.*`)

  public func hostThemes() async throws -> HostThemes {
    try await call("themes.get")
  }

  public func themeCatalog(refresh: Bool = false) async throws -> ThemeCatalogState {
    try await call("themes.catalog", ["refresh": .bool(refresh)])
  }

  public func installCatalogTheme(id: String) async throws -> ThemeInstallResponse {
    try await call("themes.installCatalog", ["id": .string(id)])
  }

  /// Installs or updates a theme from the Kettu Marketplace on the host.
  public func installMarketplaceTheme(
    listingId: String,
    update: Bool = false,
    use: Bool = false
  ) async throws -> ThemeInstallResponse {
    var params: JSONObject = ["listingId": .string(listingId)]
    if update { params["update"] = .bool(true) }
    if use { params["use"] = .bool(true) }
    return try await call("themes.installMarketplace", .object(params))
  }

  /// Installs a format 1 JSON theme manifest file on the host (`themes.add`).
  public func addTheme(file: String, text: String) async throws -> ThemeInstallResponse {
    try await call("themes.add", ["file": .string(file), "text": .string(text)])
  }

  /// Installs a format 2 zipped theme package on the host (`themes.add` with `zipBase64`).
  public func addThemePackage(file: String, zipBase64: String) async throws -> ThemeInstallResponse {
    try await call("themes.add", ["file": .string(file), "zipBase64": .string(zipBase64)])
  }

  public func replaceTheme(token: String) async throws -> ThemeInstallResponse {
    try await call("themes.replace", ["token": .string(token)])
  }

  public func removeTheme(id: String) async throws {
    try await send("themes.remove", ["id": .string(id)])
  }

  /// Fetches a validated binary asset (`assets/...`) for an installed theme from the host.
  public func themeAsset(id: String, asset: String) async throws -> ThemeAssetResponse? {
    let raw = try await channel.request("themes.asset", ["id": .string(id), "asset": .string(asset)])
    if case .null = raw { return nil }
    return try raw.decode(as: ThemeAssetResponse.self)
  }
}
