package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import sh.kettu.kit.client.builtinSkills
import sh.kettu.kit.client.marketSkills
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.mcpRetry
import sh.kettu.kit.client.mcpStatus
import sh.kettu.kit.client.setBuiltInSkillsOff
import sh.kettu.kit.model.BuiltInSkill
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.McpStatus

// ============================================================================
// MarketBuiltinScreen: "Built into Kettu" management page (built-in MCP status
// & retry + built-in kettu-* skills toggles)
// ============================================================================

@Composable
fun MarketBuiltinScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var settings by remember(host.id) { mutableStateOf(MarketSettings()) }
    var mcpStatus by remember(host.id) { mutableStateOf<McpStatus?>(null) }
    var skills by remember(host.id) { mutableStateOf<List<BuiltInSkill>>(emptyList()) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            settings = runCatching { host.client.marketplace() }.getOrDefault(settings)
            mcpStatus = runCatching { host.client.mcpStatus() }.getOrNull()
            val direct = runCatching { host.client.builtinSkills().skills }.getOrNull()
            skills = if (!direct.isNullOrEmpty()) {
                direct.map { info ->
                    BuiltInSkill(
                        name = info.name,
                        description = info.description,
                        enabled = info.enabled,
                        group = info.group,
                        disabledByGroup = info.disabledByGroup,
                    )
                }
            } else {
                runCatching { host.client.marketSkills().builtIn.orEmpty() }.getOrDefault(emptyList())
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load built-in capabilities") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    val builtinServer = mcpStatus?.servers?.firstOrNull { it.builtIn }
    val offSet = settings.builtInSkillsOff.orEmpty().toSet()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = KettuStrings.t("Built into Kettu"),
            subtitle = hostUi.name,
            onBack = onBack,
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "builtin_error") { MarketBanner(text = error!!, tone = "danger") }
            }

            if (loading && builtinServer == null && skills.isEmpty()) {
                item(key = "builtin_loading") { MarketLoadingCard(KettuStrings.t("Loading…")) }
                return@LazyColumn
            }

            // Built-in Kettu MCP summary card
            item(key = "builtin_hero") {
                MarketGroupedCard {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MarketKettuTile(size = 48.dp)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(
                                text = builtinServer?.title?.ifBlank { "Tutti" } ?: "Tutti",
                                style = KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            val sub = when {
                                builtinServer?.error != null -> builtinServer.error!!
                                builtinServer != null -> KettuStrings.tf(
                                    "%lld tools · always on for every agent",
                                    builtinServer.tools.size,
                                )
                                else -> KettuStrings.t("Always on for every agent")
                            }
                            if (builtinServer?.error != null) {
                                MarketWarningInline(text = sub)
                            } else {
                                Text(
                                    text = sub,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                        if (builtinServer != null && (builtinServer.error != null || !builtinServer.running)) {
                            MarketTonalSmallButton(
                                text = KettuStrings.t("Retry"),
                                loading = busy,
                                enabled = !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        runCatching {
                                            host.client.mcpRetry()
                                            reload()
                                            app.showToast(KettuStrings.t("Retried built-in server"))
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                }
            }

            // Built-in kettu-* skills toggles
            if (skills.isNotEmpty()) {
                item(key = "builtin_skills_list") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MarketSectionHeader(
                            title = KettuStrings.t("Built-in skills"),
                            count = skills.size,
                        )
                        MarketGroupedCard {
                            skills.forEachIndexed { idx, sk ->
                                if (idx > 0) MarketCardDivider()
                                val isOn = sk.name !in offSet && sk.isEnabled
                                val onToggleSkill: (Boolean) -> Unit = { on ->
                                    scope.launch {
                                        busy = true
                                        error = null
                                        runCatching {
                                            val nextOff = if (on) offSet - sk.name else offSet + sk.name
                                            settings = host.client.setBuiltInSkillsOff(nextOff.toList().sorted())
                                            host.marketplaceState.markInstalledDirty()
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .kettuSwitchRow(
                                            checked = isOn,
                                            enabled = !busy && sk.disabledByGroup != true,
                                            onCheckedChange = onToggleSkill,
                                        )
                                        .padding(horizontal = 14.dp, vertical = 13.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        Text(
                                            text = sk.name,
                                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (sk.description.isNotBlank()) {
                                            Text(
                                                text = sk.description,
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                                maxLines = 2,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                        if (sk.disabledByGroup == true) {
                                            Text(
                                                text = KettuStrings.t("Disabled by built-in MCP tool group"),
                                                style = KettuType.tag,
                                                color = colors.warning,
                                            )
                                        }
                                    }
                                    KettuSwitch(
                                        checked = isOn,
                                        enabled = !busy && sk.disabledByGroup != true,
                                        onCheckedChange = onToggleSkill,
                                        decorative = true,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
