package sh.kettu.kit.client

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.model.HostThemes
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.ThemeAssetPayload
import sh.kettu.kit.model.ThemeInstallResponse

// Host theme package RPCs (`themes.*`) matching desktop v0.1.67 `src/shared/remote/host-admin.ts`.

suspend fun HostClient.hostThemes(): HostThemes =
    call("themes.get")

suspend fun HostClient.installMarketplaceTheme(
    listingId: String,
    update: Boolean = false,
    use: Boolean = false,
): ThemeInstallResponse =
    call(
        "themes.installMarketplace",
        buildJsonObject {
            put("listingId", listingId)
            if (update) put("update", true)
            if (use) put("use", true)
        },
    )

suspend fun HostClient.addTheme(file: String, text: String): ThemeInstallResponse =
    call(
        "themes.add",
        buildJsonObject {
            put("file", file)
            put("text", text)
        },
    )

suspend fun HostClient.addThemeZip(file: String, zipBase64: String): ThemeInstallResponse =
    call(
        "themes.add",
        buildJsonObject {
            put("file", file)
            put("zipBase64", zipBase64)
        },
    )

suspend fun HostClient.replaceTheme(token: String): ThemeInstallResponse =
    call("themes.replace", buildJsonObject { put("token", token) })

suspend fun HostClient.removeTheme(id: String) {
    send("themes.remove", buildJsonObject { put("id", id) })
}

suspend fun HostClient.themeAsset(id: String, asset: String): ThemeAssetPayload? {
    val raw = channel.request(
        "themes.asset",
        buildJsonObject {
            put("id", id)
            put("asset", asset)
        },
    )
    if (raw == null || raw is JsonNull) return null
    return ModelJson.decodeFromJsonElement<ThemeAssetPayload>(raw)
}

suspend fun HostClient.themeCss(id: String): String? {
    val raw = channel.request("themes.css", buildJsonObject { put("id", id) })
    if (raw == null || raw is JsonNull) return null
    return runCatching { ModelJson.decodeFromJsonElement<String>(raw) }.getOrNull()
}
