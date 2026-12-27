package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong

// Per-device offline theme cache: persists this device's chosen theme ID, cached host themes,
// active theme snapshot, and local copies of mapped package assets so the chosen theme applies
// cleanly offline and on cold launch before any computer connects.

@Serializable
data class KettuThemeSelectionRecord(
    val selectedId: String = KettuThemeConstants.BUILTIN_ID,
    val sourceHostId: String? = null,
    val sourceHostName: String? = null,
    val updatedAt: Long = 0L,
)

@Serializable
private data class KettuThemeAssetState(
    val revision: String? = null,
    val slot: String? = null,
)

data class KettuCachedThemesState(
    val selection: KettuThemeSelectionRecord = KettuThemeSelectionRecord(),
    val hostThemes: HostThemes = HostThemes.EMPTY,
    /**
     * Independent cached snapshot of the chosen theme so it survives offline launches even if
     * the host list has not refreshed yet or temporarily switched to another computer.
     */
    val activeSnapshot: InstalledTheme? = null,
    /** Non-null when the chosen theme's cached file was corrupted on disk. */
    val cacheError: String? = null,
) {
    /** Resolves the active installed theme for the current selection, or null for built-in Kettu. */
    val resolvedActiveTheme: InstalledTheme?
        get() {
            if (selection.selectedId == KettuThemeConstants.BUILTIN_ID) return null
            hostThemes.installed.firstOrNull { it.id == selection.selectedId }?.let { return it }
            val snap = activeSnapshot
            if (snap != null && snap.id == selection.selectedId) return snap
            return null
        }
}

/** Disk-backed offline cache for theme packages and per-device selection. */
class KettuThemeCache(
    val rootDirectory: File,
) {
    private val selectionFile: File get() = File(rootDirectory, "selection.json")
    private val hostThemesFile: File get() = File(rootDirectory, "host-themes.json")
    private val packagesDirectory: File get() = File(rootDirectory, "packages")

    /** Loads selection, cached host themes, and the chosen theme snapshot from disk. */
    fun load(): KettuCachedThemesState {
        val selection = readJson<KettuThemeSelectionRecord>(selectionFile) ?: KettuThemeSelectionRecord()
        val hostThemes = readJson<HostThemes>(hostThemesFile) ?: HostThemes.EMPTY

        var activeSnapshot: InstalledTheme? = null
        var cacheError: String? = null
        if (selection.selectedId != KettuThemeConstants.BUILTIN_ID) {
            val dir = packageDirectory(selection.selectedId)
            val snapshotFile = dir?.let { File(it, SNAPSHOT_FILE_NAME) }
            if (snapshotFile != null && snapshotFile.exists()) {
                val decoded = readJson<InstalledTheme>(snapshotFile)
                if (decoded != null) {
                    activeSnapshot = decoded
                } else {
                    cacheError = "Cached theme snapshot could not be read."
                }
            }
        }
        return KettuCachedThemesState(
            selection = selection,
            hostThemes = hostThemes,
            activeSnapshot = activeSnapshot,
            cacheError = cacheError,
        )
    }

    /** Reads the cached snapshot for [themeId], or null when absent or unreadable. */
    fun loadThemeSnapshot(themeId: String): InstalledTheme? {
        val dir = packageDirectory(themeId) ?: return null
        return readJson<InstalledTheme>(File(dir, SNAPSHOT_FILE_NAME))
    }

    fun saveSelection(selection: KettuThemeSelectionRecord) {
        writeAtomic(selectionFile, CacheJson.encodeToString(selection).toByteArray(Charsets.UTF_8))
    }

    fun saveHostThemes(themes: HostThemes) {
        writeAtomic(hostThemesFile, CacheJson.encodeToString(themes).toByteArray(Charsets.UTF_8))
    }

    /** Saves a full snapshot of an installed theme into its per-theme package folder on disk. */
    fun saveThemeSnapshot(theme: InstalledTheme) {
        val dir = packageDirectory(theme.id)
            ?: throw IllegalArgumentException("Unsafe theme id: ${theme.id}")
        val target = File(dir, SNAPSHOT_FILE_NAME)
        writeAtomic(target, CacheJson.encodeToString(theme).toByteArray(Charsets.UTF_8))
    }

    /** Returns the recorded theme revision digest for [themeId]'s cached assets, if any. */
    fun assetRevision(themeId: String): String? =
        readAssetState(themeId)?.revision?.takeIf { it.isNotBlank() }

    /** Returns whether [themeId] currently has any cached asset files on disk. */
    fun hasCachedAssets(themeId: String): Boolean {
        val base = activeAssetsBaseDirectory(themeId) ?: return false
        val assetsDir = File(base, ASSETS_DIR_NAME)
        return assetsDir.isDirectory && assetsDir.walkTopDown().any { it.isFile }
    }

    /**
     * Writes one validated package asset (`assets/...`) into the theme's offline cache directory.
     *
     * Assets are stored under a slot-scoped directory (`revisions/<slot>/assets/...`) so replacing
     * an asset in place always yields a distinct file path for downstream memory/image caches.
     * Existing legacy `assets/...` caches remain readable until cleared or invalidated.
     */
    fun saveAsset(
        data: ByteArray,
        themeId: String,
        relativePath: String,
        revision: String? = null,
    ): File {
        val pkgDir = packageDirectory(themeId)
            ?: throw IllegalArgumentException("Unsafe theme id: $themeId")
        val normalized = KettuThemePath.normalizeAssetPath(relativePath)
            ?: throw IllegalArgumentException("Unsafe theme asset path: $relativePath")

        val currentState = readAssetState(themeId)
        val validCurrentSlot = currentState?.slot?.takeIf(::isValidSlot)
        val revisionChanged = !revision.isNullOrBlank() &&
            !currentState?.revision.isNullOrBlank() &&
            currentState?.revision != revision

        if (revisionChanged) {
            clearAssets(themeId)
        }

        val effectiveState = if (revisionChanged) null else currentState
        val effectiveSlot = if (revisionChanged) null else validCurrentSlot
        val useLegacyRoot = effectiveSlot == null && File(pkgDir, ASSETS_DIR_NAME).exists()

        val nextSlot = when {
            effectiveSlot != null -> effectiveSlot
            useLegacyRoot -> null
            else -> allocateSlot()
        }
        val nextRevision = revision?.takeIf { it.isNotBlank() } ?: effectiveState?.revision
        val baseDir = if (nextSlot != null) {
            File(File(pkgDir, REVISIONS_DIR_NAME), nextSlot)
        } else {
            pkgDir
        }
        val target = resolvedAssetFile(themeId, normalized, baseDir)
            ?: throw IllegalArgumentException("Unsafe theme asset path: $relativePath")

        writeAtomic(target, data)

        val updatedState = KettuThemeAssetState(revision = nextRevision, slot = nextSlot)
        if (updatedState != effectiveState && (updatedState.revision != null || updatedState.slot != null)) {
            saveAssetState(themeId, updatedState)
        }
        return target
    }

    /** Returns the cached local file for [relativePath] (`assets/...`) if it exists on disk. */
    fun assetFile(themeId: String, relativePath: String): File? {
        val file = resolvedAssetFile(themeId, relativePath) ?: return null
        return if (file.isFile) file else null
    }

    /** Returns all existing cached local files for a list of package-relative asset paths. */
    fun cachedAssets(themeId: String, paths: Collection<String>): Map<String, File> {
        val result = LinkedHashMap<String, File>()
        for (path in paths) {
            val normalized = KettuThemePath.normalizeAssetPath(path) ?: continue
            val file = assetFile(themeId, normalized) ?: continue
            result[normalized] = file
        }
        return result
    }

    /**
     * Removes all cached package assets and asset revision metadata for [themeId] while keeping
     * its theme snapshot intact. Returns true when any cached asset state existed and was removed.
     */
    fun clearAssets(themeId: String): Boolean {
        val dir = packageDirectory(themeId) ?: return false
        var removed = false
        val legacyAssetsDir = File(dir, ASSETS_DIR_NAME)
        if (legacyAssetsDir.exists()) {
            legacyAssetsDir.deleteRecursively()
            removed = true
        }
        val revisionsDir = File(dir, REVISIONS_DIR_NAME)
        if (revisionsDir.exists()) {
            revisionsDir.deleteRecursively()
            removed = true
        }
        val stateFile = File(dir, ASSET_STATE_FILE_NAME)
        if (stateFile.exists()) {
            stateFile.delete()
            removed = true
        }
        return removed
    }

    /**
     * Invalidates cached assets for [theme] when its content revision differs from the cached
     * asset revision or from [previous] (or the persisted theme snapshot).
     *
     * When assets already exist on disk for an unchanged theme without a recorded revision
     * (e.g. a cache upgraded from an older build or pre-seeded from a zip import), backfills the
     * revision marker without evicting the valid cache.
     *
     * Returns true if [theme]'s cached assets were invalidated due to a revision change.
     */
    fun invalidateAssetsIfChanged(
        theme: InstalledTheme,
        previous: InstalledTheme? = null,
    ): Boolean {
        val nextRevision = revisionFor(theme)
        val storedState = readAssetState(theme.id)
        val storedRevision = storedState?.revision?.takeIf { it.isNotBlank() }
        val priorSnapshot = previous ?: loadThemeSnapshot(theme.id)

        val revisionMismatch = storedRevision != null && storedRevision != nextRevision
        val snapshotChanged = priorSnapshot != null && revisionFor(priorSnapshot) != nextRevision

        if (revisionMismatch || snapshotChanged) {
            clearAssets(theme.id)
            return true
        }

        if (storedRevision == null && hasCachedAssets(theme.id)) {
            runCatching {
                saveAssetState(
                    theme.id,
                    KettuThemeAssetState(
                        revision = nextRevision,
                        slot = storedState?.slot?.takeIf(::isValidSlot),
                    ),
                )
            }
        }
        return false
    }

    /** Removes cached package directories whose theme IDs are not in [keeping]. */
    fun prunePackages(keeping: Set<String>) {
        val entries = packagesDirectory.listFiles() ?: return
        for (entry in entries) {
            if (entry.name !in keeping) {
                entry.deleteRecursively()
            }
        }
    }

    /** Removes a single theme's cached package folder and assets. */
    fun removePackage(themeId: String) {
        packageDirectory(themeId)?.deleteRecursively()
    }

    private fun packageDirectory(themeId: String): File? {
        if (!KettuThemePath.isValidThemeId(themeId) || themeId == KettuThemeConstants.BUILTIN_ID) {
            return null
        }
        return File(packagesDirectory, themeId)
    }

    private fun readAssetState(themeId: String): KettuThemeAssetState? {
        val dir = packageDirectory(themeId) ?: return null
        return readJson<KettuThemeAssetState>(File(dir, ASSET_STATE_FILE_NAME))
    }

    private fun saveAssetState(themeId: String, state: KettuThemeAssetState) {
        val dir = packageDirectory(themeId)
            ?: throw IllegalArgumentException("Unsafe theme id: $themeId")
        val target = File(dir, ASSET_STATE_FILE_NAME)
        writeAtomic(target, CacheJson.encodeToString(state).toByteArray(Charsets.UTF_8))
    }

    private fun activeAssetsBaseDirectory(themeId: String): File? {
        val dir = packageDirectory(themeId) ?: return null
        val slot = readAssetState(themeId)?.slot?.takeIf(::isValidSlot)
        return if (slot != null) {
            File(File(dir, REVISIONS_DIR_NAME), slot)
        } else {
            dir
        }
    }

    private fun resolvedAssetFile(
        themeId: String,
        relativePath: String,
        baseDir: File? = activeAssetsBaseDirectory(themeId),
    ): File? {
        val dir = baseDir ?: return null
        val normalized = KettuThemePath.normalizeAssetPath(relativePath) ?: return null
        val baseCanonical = dir.canonicalFile
        var candidate = baseCanonical
        for (segment in normalized.split('/')) {
            candidate = File(candidate, segment)
        }
        val resolvedCanonical = candidate.canonicalFile
        val basePrefix = baseCanonical.path.let { if (it.endsWith(File.separator)) it else it + File.separator }
        if (!resolvedCanonical.path.startsWith(basePrefix)) return null
        return resolvedCanonical
    }

    private inline fun <reified T> readJson(file: File): T? {
        if (!file.isFile) return null
        return runCatching {
            CacheJson.decodeFromString<T>(file.readText(Charsets.UTF_8))
        }.getOrNull()
    }

    private fun writeAtomic(target: File, bytes: ByteArray) {
        val parent = target.parentFile
        if (parent != null && !parent.exists()) {
            parent.mkdirs()
        }
        val tmp = File(parent ?: rootDirectory, "${target.name}.tmp")
        tmp.writeBytes(bytes)
        if (!tmp.renameTo(target)) {
            target.writeBytes(bytes)
            tmp.delete()
        }
    }

    companion object {
        private const val SNAPSHOT_FILE_NAME = "installed-theme.json"
        private const val ASSET_STATE_FILE_NAME = "asset-state.json"
        private const val ASSETS_DIR_NAME = "assets"
        private const val REVISIONS_DIR_NAME = "revisions"
        private val SLOT_REGEX = Regex("""^[a-z0-9][a-z0-9-]{0,63}$""")
        private val slotSequence = AtomicLong(0L)

        private val CacheJson = Json {
            ignoreUnknownKeys = true
            encodeDefaults = false
        }

        private fun isValidSlot(slot: String): Boolean = SLOT_REGEX.matches(slot)

        private fun allocateSlot(): String {
            val seq = slotSequence.incrementAndGet()
            val rand = UUID.randomUUID().toString().replace("-", "").take(8)
            return "r-${System.currentTimeMillis()}-$seq-$rand"
        }

        /**
         * Computes a deterministic content revision digest for [theme] covering its manifest
         * version, Marketplace/catalog/plugin origin, full theme definition, CSS flag, and
         * normalized asset/ignored sets (independent of JSON key or asset list order).
         */
        fun revisionFor(theme: InstalledTheme): String {
            val normalized = theme.copy(
                ignored = theme.ignored.distinct().sorted(),
                hasCss = if (theme.hasCss == true) true else null,
                assets = theme.assets
                    ?.map { KettuThemePath.normalizeAssetPath(it) ?: it }
                    ?.distinct()
                    ?.sorted()
                    ?.takeIf { it.isNotEmpty() },
            )
            val element = canonicalizeJson(CacheJson.encodeToJsonElement(normalized))
            val canonical = CacheJson.encodeToString(JsonElement.serializer(), element)
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(canonical.toByteArray(Charsets.UTF_8))
            return digest.joinToString(separator = "") { byte -> "%02x".format(byte) }
        }

        private fun canonicalizeJson(element: JsonElement): JsonElement = when (element) {
            is JsonObject -> JsonObject(
                element.entries
                    .sortedBy { it.key }
                    .associate { (k, v) -> k to canonicalizeJson(v) },
            )
            is JsonArray -> JsonArray(element.map(::canonicalizeJson))
            else -> element
        }
    }
}
