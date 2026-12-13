package sh.kettu.kit.client

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.model.HostThemes
import sh.kettu.kit.model.ThemeCatalogState
import sh.kettu.kit.model.ThemeInstallResponse

// Dynamic theme library RPCs (`themes.*`).

suspend fun HostClient.hostThemes(): HostThemes =
    call("themes.get")

suspend fun HostClient.themeCatalog(refresh: Boolean = false): ThemeCatalogState =
    call("themes.catalog", buildJsonObject { put("refresh", refresh) })

suspend fun HostClient.installCatalogTheme(id: String): ThemeInstallResponse =
    call("themes.installCatalog", buildJsonObject { put("id", id) })

suspend fun HostClient.addTheme(file: String, text: String): ThemeInstallResponse =
    call(
        "themes.add",
        buildJsonObject {
            put("file", file)
            put("text", text)
        },
    )

suspend fun HostClient.replaceTheme(token: String): ThemeInstallResponse =
    call("themes.replace", buildJsonObject { put("token", token) })

suspend fun HostClient.removeTheme(id: String) {
    send("themes.remove", buildJsonObject { put("id", id) })
}
