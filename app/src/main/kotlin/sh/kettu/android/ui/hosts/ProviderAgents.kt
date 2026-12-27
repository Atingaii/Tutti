package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSwitch
import sh.kettu.kit.client.setProviderForAgents
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.ProviderRoute

/** The agents a model provider can be on for. */
internal val HostUiState.agentsTakingProviders: List<AgentStatus>
    get() = agents.filter {
        it.isListed && it.canStart && it.uninstalled != true && AgentProviderRouting.supportsModelProviders(it.id)
    }

/** Whether the agent can reach the provider once it is on. */
internal fun HostModelProvider.reaches(agent: AgentStatus): Boolean =
    AgentProviderRouting.resolveRoute(agent.id, this) !is ProviderRoute.Unavailable

/** What the agents use after a change, and a line that names the ones it did not work for. */
internal data class ProviderSwitchResult(val configs: Map<String, AgentProvidersConfig>, val failure: String?)

/** Turns a provider on or off for agents; throws when nothing could be written. */
internal suspend fun HostModel.switchProvider(
    provider: HostModelProvider,
    on: Boolean,
    agentIds: List<String>,
): ProviderSwitchResult {
    val change = providerSaves.inTurn { client.setProviderForAgents(provider.id, on, agentIds) }
    val converts = change.configs.any { (agentId, config) ->
        val binding = config.bindings.firstOrNull { it.providerId == provider.id }
        binding != null && AgentProviderRouting.resolveRoute(agentId, provider, binding) is ProviderRoute.Convert
    }
    if (converts) prepareProtocolConverter()
    refreshAgentProviders()
    val failed = agentIds.filter { it in change.failures }
    val names = failed.joinToString(KettuStrings.t(", ")) { state.value.agentName(it) }
    return ProviderSwitchResult(
        configs = change.configs,
        failure = failed.firstOrNull()?.let {
            KettuStrings.tf(
                if (on) "Couldn't turn it on for %@: %@" else "Couldn't turn it off for %@: %@",
                names,
                change.failures.getValue(it),
            )
        },
    )
}

/** The agents on a provider's own page, a switch each and one for all of them. */
@Composable
internal fun ProviderAgentsSection(
    host: HostModel,
    provider: HostModelProvider,
    agents: List<AgentStatus>,
    /** What each agent uses; null until it was read. */
    configs: Map<String, AgentProvidersConfig>?,
    onConfigs: (Map<String, AgentProvidersConfig>) -> Unit,
    onRead: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var changing by remember(provider.id) { mutableStateOf(emptySet<String>()) }
    var failure by remember(provider.id) { mutableStateOf<String?>(null) }

    fun bound(agent: AgentStatus) = configs?.get(agent.id)?.bindings.orEmpty().any { it.providerId == provider.id }

    // One the agent has but can no longer reach stays on, so that it can be turned off.
    fun isOn(agent: AgentStatus) =
        AgentProviderRouting.isOn(provider, agent.id, configs?.get(agent.id)) || (!provider.reaches(agent) && bound(agent))

    fun use(chosen: List<AgentStatus>, on: Boolean) {
        val before = configs ?: return
        val ids = chosen.map { it.id }
        failure = null
        changing = changing + ids
        onConfigs(
            before + ids.associateWith { id ->
                val config = before[id] ?: AgentProvidersConfig()
                val others = config.bindings.filterNot { it.providerId == provider.id }
                config.copy(bindings = if (on) others + AgentProviderBinding(provider.id) else others)
            },
        )
        scope.launch {
            val undo = ids.associateWith { before[it] ?: AgentProvidersConfig() }
            try {
                val result = host.switchProvider(provider, on, ids)
                failure = result.failure
                onConfigs(undo + result.configs)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e.message
                onConfigs(undo)
            } finally {
                changing = changing - ids.toSet()
            }
        }
    }

    val able = agents.filter { provider.reaches(it) }
    val off = able.filterNot { isOn(it) }
    Column {
        KettuSectionHeader(
            title = KettuStrings.t("Used in"),
            count = if (configs == null) null else agents.count { isOn(it) },
            trailing = {
                if (changing.size > 1) {
                    DotMatrix(size = 14.dp, color = colors.control)
                } else if (configs != null && able.size > 1) {
                    KettuButton(
                        text = KettuStrings.t(if (off.isEmpty()) "Turn off for all" else "Turn on for all"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = changing.isEmpty(),
                        onClick = { if (off.isEmpty()) use(able, false) else use(off, true) },
                    )
                }
            },
        )
        Spacer(Modifier.height(4.dp))
        failure?.let {
            HostBanner(text = it, tone = "danger", onDismiss = { failure = null })
            Spacer(Modifier.height(8.dp))
        }
        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
            if (configs == null) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Couldn't read which agents use it."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.weight(1f),
                    )
                    KettuButton(
                        text = KettuStrings.t("Try again"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = onRead,
                    )
                }
            } else {
                agents.forEachIndexed { index, agent ->
                    if (index > 0) HostCardDivider()
                    val on = isOn(agent)
                    val reached = provider.reaches(agent)
                    val enabled = (reached || on) && agent.id !in changing
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .toggleable(value = on, enabled = enabled, role = Role.Switch) { use(listOf(agent), it) }
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        AgentMark(agentId = agent.id, size = 20.dp, color = agent.color)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = agent.name, style = KettuType.rowTitle, color = colors.ink)
                            if (!reached) {
                                val wanted = AgentProviderRouting.supportedProtocols(agent.id).first()
                                Text(
                                    text = KettuStrings.tf("Needs a %@ address", addressName(wanted)),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                        KettuSwitch(checked = on, enabled = enabled, onCheckedChange = { use(listOf(agent), it) }, decorative = true)
                    }
                }
            }
        }
    }
}

/**
 * The agents a provider will be on for, picked while it is added: small enough to leave the
 * provider's models in sight however many agents there are.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProviderAgentPicks(agents: List<AgentStatus>, picked: Set<String>, onPicked: (Set<String>) -> Unit) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    val all = agents.all { it.id in picked }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        KettuSectionHeader(
            title = KettuStrings.t("Used in"),
            count = agents.count { it.id in picked },
            trailing = {
                if (agents.size > 1) {
                    KettuButton(
                        text = KettuStrings.t(if (all) "Select none" else "Select all"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = { onPicked(if (all) emptySet() else agents.mapTo(mutableSetOf()) { it.id }) },
                    )
                }
            },
        )
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            agents.forEach { agent ->
                val on = agent.id in picked
                Row(
                    modifier = Modifier
                        .clip(shape)
                        .background(colors.card)
                        .background(if (on) colors.controlTint else colors.card)
                        .border(1.dp, if (on) colors.control.copy(alpha = 0.45f) else colors.line, shape)
                        .toggleable(value = on, role = Role.Checkbox) {
                            onPicked(if (it) picked + agent.id else picked - agent.id)
                        }
                        .heightIn(min = 40.dp)
                        .padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    AgentMark(agentId = agent.id, size = 17.dp, color = agent.color)
                    Text(
                        text = agent.name,
                        style = KettuType.facts,
                        color = if (on) colors.primaryInk else colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        Text(
            text = KettuStrings.t("Optional. You can change it any time on the provider's page."),
            style = KettuType.facts,
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 4.dp),
        )
    }
}

private fun addressName(protocol: ProviderProtocol): String = when (protocol) {
    ProviderProtocol.ANTHROPIC -> "Anthropic"
    ProviderProtocol.CHAT -> "OpenAI Chat"
    ProviderProtocol.RESPONSES -> "OpenAI Responses"
    ProviderProtocol.GEMINI -> "Gemini"
}
