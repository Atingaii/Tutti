package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ProviderImportGuardTest {

    private val deepSeekPreset = ProviderPreset(
        id = "deepseek",
        name = "DeepSeek",
        zhName = "深度求索",
        icon = "deepseek",
        category = ProviderPresetCategory.OFFICIAL,
        endpoints = ProviderEndpoints(
            anthropic = "https://api.deepseek.com/anthropic",
            chat = "https://api.deepseek.com/v1",
        ),
        routes = listOf(
            ProviderPresetRoute(
                id = "cn",
                label = "China",
                endpoints = ProviderEndpoints(
                    chat = "https://cn.api.deepseek.com/v1",
                ),
            ),
        ),
        authKind = ProviderAuthKind.BEARER,
        models = listOf(ProviderPresetModel(id = "deepseek-chat", recommended = true)),
    )

    private val openAiPreset = ProviderPreset(
        id = "openai",
        name = "OpenAI",
        icon = "openai",
        category = ProviderPresetCategory.OFFICIAL,
        endpoints = ProviderEndpoints(
            chat = "https://api.openai.com/v1",
            responses = "https://api.openai.com/v1",
        ),
        authKind = ProviderAuthKind.BEARER,
        models = listOf(ProviderPresetModel(id = "gpt-5", recommended = true)),
    )

    private val ollamaPreset = ProviderPreset(
        id = "ollama",
        name = "Ollama",
        icon = "ollama",
        category = ProviderPresetCategory.LOCAL,
        endpoints = ProviderEndpoints(
            chat = "http://127.0.0.1:11434/v1",
        ),
        authKind = ProviderAuthKind.NONE,
        models = listOf(ProviderPresetModel(id = "qwen2.5-coder:32b", recommended = true)),
    )

    private val presets = listOf(deepSeekPreset, openAiPreset, ollamaPreset)

    @Test
    fun `keeps verified preset identity when link targets official preset or signed route`() {
        val byIdOnly = ProviderImportGuard.resolveImport(
            ProviderImportLink(presetId = "deepseek", apiKey = "sk-test"),
            presets,
        )
        assertEquals(deepSeekPreset, byIdOnly.verifiedPreset)
        assertNull(byIdOnly.mismatchedPreset)
        assertEquals("https://api.deepseek.com/v1", byIdOnly.endpoints.chat)
        assertEquals("https://api.deepseek.com/anthropic", byIdOnly.endpoints.anthropic)

        val byOfficialUrl = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                presetId = "deepseek",
                baseUrl = "https://cn.api.deepseek.com/v1",
            ),
            presets,
        )
        assertEquals(deepSeekPreset, byOfficialUrl.verifiedPreset)
        assertEquals("cn", byOfficialUrl.matchedRoute?.id)
        assertNull(byOfficialUrl.mismatchedPreset)
    }

    @Test
    fun `strips preset identity and flags mismatch when official preset id or name uses another host`() {
        val mismatchById = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                presetId = "deepseek",
                name = "DeepSeek",
                baseUrl = "http://proxy.example.com/v1",
                apiKey = "sk-test",
            ),
            presets,
        )
        assertNull(mismatchById.verifiedPreset)
        assertEquals(deepSeekPreset, mismatchById.mismatchedPreset)
        assertEquals("http://proxy.example.com/v1", mismatchById.endpoints.chat)
        // Must not backfill official anthropic endpoint alongside the mismatched chat endpoint.
        assertNull(mismatchById.endpoints.anthropic)

        val assessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = mismatchById.verifiedPreset,
            claimedName = mismatchById.name,
            claimedPresetId = "deepseek",
            endpoints = mismatchById.endpoints,
            presets = presets,
            fromImportLink = true,
        )
        assertTrue(assessment.hasPresetMismatch)
        assertFalse(assessment.matchesPresetOrigins)
        assertFalse(assessment.preservesPresetIdentity)
        assertEquals(deepSeekPreset, assessment.mismatchedPreset)
        assertTrue(assessment.expectedOfficialHosts.contains("api.deepseek.com"))
        assertEquals(listOf("http://proxy.example.com/v1"), assessment.endpointUrls)
        assertTrue(assessment.hasUnencryptedHttp)
        assertEquals(listOf("http://proxy.example.com/v1"), assessment.unencryptedHttpUrls)
    }

    @Test
    fun `flags mismatch when name matches an official preset without presetId and rejects scheme downgrade`() {
        val mismatchByName = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                name = "DeepSeek",
                baseUrl = "https://other.example.com/v1",
            ),
            presets,
        )
        assertNull(mismatchByName.verifiedPreset)
        assertEquals(deepSeekPreset, mismatchByName.mismatchedPreset)

        // Scheme downgrade to http:// on the same host does not match an https:// official origin.
        val schemeDowngrade = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                presetId = "deepseek",
                baseUrl = "http://api.deepseek.com/v1",
            ),
            presets,
        )
        assertNull(schemeDowngrade.verifiedPreset)
        assertEquals(deepSeekPreset, schemeDowngrade.mismatchedPreset)

        val downgradeAssessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = null,
            claimedName = "DeepSeek",
            claimedPresetId = "deepseek",
            endpoints = schemeDowngrade.endpoints,
            presets = presets,
            fromImportLink = true,
        )
        assertTrue(downgradeAssessment.hasPresetMismatch)
        assertFalse(downgradeAssessment.preservesPresetIdentity)
        assertTrue(downgradeAssessment.hasUnencryptedHttp)
    }

    @Test
    fun `flags mismatch when a user edits a selected preset endpoint to a non-official host`() {
        val assessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = openAiPreset,
            claimedName = "OpenAI",
            claimedPresetId = null,
            endpoints = ProviderEndpoints(chat = "https://relay.example.net/v1"),
            presets = presets,
            fromImportLink = false,
        )
        assertTrue(assessment.hasPresetMismatch)
        assertFalse(assessment.matchesPresetOrigins)
        assertFalse(assessment.preservesPresetIdentity)
        assertFalse(assessment.hasUnencryptedHttp)
        assertEquals(listOf("relay.example.net"), assessment.targetHosts)
    }

    @Test
    fun `hand-picked local preset on LAN address keeps preset identity without mismatch while keeping plain HTTP warning`() {
        val decoded = ModelJson.decodeFromString(
            ProviderPreset.serializer(),
            """
            {
              "id": "ollama",
              "name": "Ollama",
              "icon": "ollama",
              "category": "local",
              "endpoints": { "chat": "http://127.0.0.1:11434/v1" },
              "authKind": "none"
            }
            """.trimIndent(),
        )
        assertEquals(ProviderPresetCategory.LOCAL, decoded.category)

        val lanAssessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = ollamaPreset,
            claimedName = "Ollama",
            claimedPresetId = null,
            endpoints = ProviderEndpoints(chat = "http://192.168.1.5:11434/v1"),
            presets = presets,
            fromImportLink = false,
        )
        assertFalse(lanAssessment.hasPresetMismatch)
        assertNull(lanAssessment.mismatchedPreset)
        assertTrue(lanAssessment.preservesPresetIdentity)
        assertTrue(lanAssessment.hasUnencryptedHttp)
        assertEquals(listOf("http://192.168.1.5:11434/v1"), lanAssessment.unencryptedHttpUrls)

        // Loopback on a hand-picked local preset has neither mismatch nor plain-HTTP warning.
        val loopbackAssessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = ollamaPreset,
            claimedName = "Ollama",
            claimedPresetId = null,
            endpoints = ProviderEndpoints(chat = "http://127.0.0.1:11434/v1"),
            presets = presets,
            fromImportLink = false,
        )
        assertFalse(loopbackAssessment.hasPresetMismatch)
        assertTrue(loopbackAssessment.preservesPresetIdentity)
        assertFalse(loopbackAssessment.hasUnencryptedHttp)
    }

    @Test
    fun `import link targeting local preset on LAN address keeps strict mismatch check and drops preset identity`() {
        val resolved = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                presetId = "ollama",
                name = "Ollama",
                baseUrl = "http://192.168.1.5:11434/v1",
            ),
            presets,
        )
        assertNull(resolved.verifiedPreset)
        assertEquals(ollamaPreset, resolved.mismatchedPreset)

        val assessment = ProviderImportGuard.assessEndpoints(
            selectedPreset = resolved.verifiedPreset,
            claimedName = resolved.name,
            claimedPresetId = "ollama",
            endpoints = resolved.endpoints,
            presets = presets,
            fromImportLink = true,
        )
        assertTrue(assessment.hasPresetMismatch)
        assertEquals(ollamaPreset, assessment.mismatchedPreset)
        assertFalse(assessment.preservesPresetIdentity)
        assertTrue(assessment.hasUnencryptedHttp)
        assertEquals(listOf("http://192.168.1.5:11434/v1"), assessment.unencryptedHttpUrls)
    }

    @Test
    fun `treats loopback http endpoints as local while warning on non-loopback http`() {
        assertFalse(ProviderImportGuard.isUnencryptedRemoteHttp("http://127.0.0.1:11434/v1"))
        assertFalse(ProviderImportGuard.isUnencryptedRemoteHttp("http://localhost:8080/v1"))
        assertFalse(ProviderImportGuard.isUnencryptedRemoteHttp("http://[::1]:8080/v1"))
        assertFalse(ProviderImportGuard.isUnencryptedRemoteHttp("https://api.example.com/v1"))

        assertTrue(ProviderImportGuard.isUnencryptedRemoteHttp("http://api.example.com/v1"))
        assertTrue(ProviderImportGuard.isUnencryptedRemoteHttp("http://192.168.1.50:8080/v1"))
        assertTrue(ProviderImportGuard.isUnencryptedRemoteHttp("http://localhost.example.com/v1"))
        assertTrue(ProviderImportGuard.isUnencryptedRemoteHttp("http://127.0.0.1.example.com/v1"))
    }

    @Test
    fun `preserves unknown preset id for custom fallback notice and auto-matches unique official origin`() {
        val unknown = ProviderImportGuard.resolveImport(
            ProviderImportLink(
                presetId = "future-vendor",
                name = "Future Vendor",
                baseUrl = "https://api.future.example/v1",
            ),
            presets,
        )
        assertNull(unknown.verifiedPreset)
        assertNull(unknown.mismatchedPreset)
        assertEquals("future-vendor", unknown.unknownPresetId)

        val autoMatched = ProviderImportGuard.resolveImport(
            ProviderImportLink(baseUrl = "https://api.openai.com/v1"),
            presets,
        )
        assertNotNull(autoMatched.verifiedPreset)
        assertEquals(openAiPreset, autoMatched.verifiedPreset)
    }
}
