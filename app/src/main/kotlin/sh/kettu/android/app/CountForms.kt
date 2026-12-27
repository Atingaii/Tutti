package cn.sparkon.tutti.app

import java.util.Locale

/**
 * English for a count of one. [KettuStrings.tf] looks every text up here, so a caller passes the
 * count and nothing else. `tools/l10n/check-counts.mjs` refuses a text that needs a form and has
 * none, and a count put into a text by hand.
 *
 * `{file|files}` is what a text says for one and for any other number. It goes by the count before
 * it, or by the first one after it when none is before it.
 */
internal object CountForms {
    /** The English template of [key] for the counts among [args]; null when it has no form of its own. */
    fun template(key: String, args: Array<out Any?>): String? = COUNT_FORMS[key]?.let { choose(it, args) }

    /** The English text of [form], for the texts that keep both languages where they are used. */
    fun english(form: String, vararg args: Any?): String =
        KettuStrings.formatAppleTemplate(choose(form, args), Locale.US, *args)

    private val PART = Regex("""\{([^{}|]*)\|([^{}|]*)\}|%(?:(\d+)\$)?(lld|ld|d|@|s)""")

    private fun choose(form: String, args: Array<out Any?>): String {
        val parts = PART.findAll(form).toList()
        var place = 0
        // The argument each placeholder takes; null for a pair of words.
        val taken = parts.map { part ->
            if (part.groupValues[4].isEmpty()) null else part.groupValues[3].toIntOrNull()?.minus(1) ?: place++
        }
        fun isCount(index: Int) = parts[index].groupValues[4] in COUNTS
        return buildString {
            var end = 0
            parts.forEachIndexed { index, part ->
                append(form, end, part.range.first)
                end = part.range.last + 1
                if (taken[index] != null) {
                    append(part.value)
                } else {
                    val near = (index - 1 downTo 0).firstOrNull(::isCount) ?: parts.indices.firstOrNull(::isCount)
                    val count = near?.let { args.getOrNull(taken[it]!!) as? Number }
                    append(part.groupValues[if (count?.toLong() == 1L) 1 else 2])
                }
            }
            append(form, end, form.length)
        }
    }

    private val COUNTS = setOf("lld", "ld", "d")
}

/** By the key of the text, in the order of the alphabet. */
internal val COUNT_FORMS: Map<String, String> = mapOf(
    "%@ %lld files changed." to "%@ %lld {file|files} changed.",
    "%@ and %lld more files" to "%@ and %lld more {file|files}",
    "%@ can be restored for %lld days" to "%@ can be restored for %lld {day|days}",
    "%@ stopped on %lld conflicting files" to "%@ stopped on %lld conflicting {file|files}",
    "%@ took over · with %lld earlier turns" to "%@ took over · with %lld earlier {turn|turns}",
    "%@ · %lld records" to "%@ · %lld {record|records}",
    "%@ … and %lld more lines" to "%@ … and %lld more {line|lines}",
    "%d Bots idle for 30+ days" to "%d {Bot|Bots} idle for 30+ days",
    "%d matches" to "%d {match|matches}",
    "%d need you" to "%d {needs|need} you",
    "%d need you (swarm)" to "%d {needs|need} you",
    "%d running sessions stop." to "%d running {session stops|sessions stop}.",
    "%d sessions" to "%d {session|sessions}",
    "%d sub-agents" to "%d {sub-agent|sub-agents}",
    "%d tasks" to "%d {task|tasks}",
    "%lld active jobs" to "%lld active {job|jobs}",
    "%lld agents" to "%lld {agent|agents}",
    "%lld agents need you to sign in again" to "%lld {agent needs|agents need} you to sign in again",
    "%lld agents on %@" to "%lld {agent|agents} on %@",
    "%lld artifacts" to "%lld {artifact|artifacts}",
    "%lld blocks · %@ chars · %lld tools" to "%lld {block|blocks} · %@ chars · %lld {tool|tools}",
    "%lld Bot" to "%lld {Bot|Bots}",
    "%lld Bot working" to "%lld {Bot|Bots} working",
    "%lld bot channels" to "%lld bot {channel|channels}",
    "%lld bots" to "%lld {bot|bots}",
    "%lld bots · %lld active" to "%lld {bot|bots} · %lld active",
    "%lld branches" to "%lld {branch|branches}",
    "%lld charts" to "%lld {chart|charts}",
    "%lld checks failed" to "%lld {check|checks} failed",
    "%lld checks passed" to "%lld {check|checks} passed",
    "%lld commands" to "%lld {command|commands}",
    "%lld comments go back to %@ with a send back" to "%lld {comment goes|comments go} back to %@ with a send back",
    "%lld commits" to "%lld {commit|commits}",
    "%lld commits are only on this computer." to "%lld {commit is|commits are} only on this computer.",
    "%lld commits not pushed or merged" to "%lld {commit|commits} not pushed or merged",
    "%lld computers have to be paired again" to "%lld {computer has|computers have} to be paired again",
    "%lld computers" to "%lld {computer|computers}",
    "%lld computers under other accounts" to "%lld {computer|computers} under other accounts",
    "%lld days" to "%lld {day|days}",
    "%lld days ago" to "%lld {day|days} ago",
    "%lld days left" to "%lld {day|days} left",
    "%lld decisions recorded" to "%lld {decision|decisions} recorded",
    "%lld devices" to "%lld {device|devices}",
    "%lld displays available · H.264 stream" to "%lld {display|displays} available · H.264 stream",
    "%lld displays ready" to "%lld {display|displays} ready",
    "%lld domains" to "%lld {domain|domains}",
    "%lld earlier turns were left out; it can read them with the history tool." to "%lld earlier {turn was|turns were} left out; it can read them with the history tool.",
    "%lld entries changed outside Kettu" to "%lld {entry|entries} changed outside Kettu",
    "%lld executable items awaiting approval" to "%lld executable {item|items} awaiting approval",
    "%lld files" to "%lld {file|files}",
    "%lld files (overview)" to "%lld {file|files}",
    "%lld files changed since stay as they are" to "%lld {file changed since stays as it is|files changed since stay as they are}",
    "%lld files conflict. Resolve them in the task's worktree, then retry." to "%lld {file conflicts|files conflict}. Resolve {it|them} in the task's worktree, then retry.",
    "%lld files couldn't be added: %@" to "%lld {file|files} couldn't be added: %@",
    "%lld files have conflicts" to "%lld {file has|files have} conflicts",
    "%lld files · %@" to "%lld {file|files} · %@",
    "%lld files · %@ · %lld temporary" to "%lld {file|files} · %@ · %lld temporary",
    "%lld hours" to "%lld {hour|hours}",
    "%lld hours left" to "%lld {hour|hours} left",
    "%lld incoming calls held while paused" to "%lld incoming {call|calls} held while paused",
    "%lld installs" to "%lld {install|installs}",
    "%lld items" to "%lld {item|items}",
    "%lld jobs keep running in the background" to "%lld {job keeps|jobs keep} running in the background",
    "%lld jobs running" to "%lld {job|jobs} running",
    "%lld lines unchanged" to "%lld {line|lines} unchanged",
    "%lld lines · %@" to "%lld {line|lines} · %@",
    "%lld matches" to "%lld {match|matches}",
    "%lld matches in %lld files" to "%lld {match|matches} in %lld {file|files}",
    "%lld MCP server switches" to "%lld MCP server {switch|switches}",
    "%lld MCP servers" to "%lld MCP {server|servers}",
    "%lld memories" to "%lld {memory|memories}",
    "%lld memories found in other tools" to "%lld {memory|memories} found in other tools",
    "%lld messages" to "%lld {message|messages}",
    "%lld minutes" to "%lld {minute|minutes}",
    "%lld models" to "%lld {model|models}",
    "%lld more local commits" to "%lld more local {commit|commits}",
    "%lld more pushed commits" to "%lld more pushed {commit|commits}",
    "%lld need you" to "%lld {needs|need} you",
    "%lld need you · %lld running" to "%lld {needs|need} you · %lld running",
    "%lld new Bot replies" to "%lld new Bot {reply|replies}",
    "%lld new commits on %@" to "%lld new {commit|commits} on %@",
    "%lld notification channels" to "%lld notification {channel|channels}",
    "%lld objects" to "%lld {object|objects}",
    "%lld of %lld devices used on your Kettu account" to "%lld of %lld {device|devices} used on your Kettu account",
    "%lld of %lld files" to "%lld of %lld {file|files}",
    "%lld options" to "%lld {option|options}",
    "%lld other sessions still work in it." to "%lld other {session still works|sessions still work} in it.",
    "%lld own servers" to "%lld own {server|servers}",
    "%lld pages" to "%lld {page|pages}",
    "%lld paired computers are offline with work waiting" to "%lld paired {computer is|computers are} offline with work waiting",
    "%lld paired devices are currently offline (%@). Turning off either relay on %@ before they reconnect may prevent them from reaching this computer remotely." to "%lld paired {device is|devices are} currently offline (%@). Turning off either relay on %@ before {it reconnects|they reconnect} may prevent {it|them} from reaching this computer remotely.",
    "%lld pending approvals: " to "%lld pending {approval|approvals}: ",
    "%lld project hooks" to "%lld project {hook|hooks}",
    "%lld project MCP servers" to "%lld project MCP {server|servers}",
    "%lld projects" to "%lld {project|projects}",
    "%lld records" to "%lld {record|records}",
    "%lld requests" to "%lld {request|requests}",
    "%lld roles" to "%lld {role|roles}",
    "%lld routine" to "%lld {routine|routines}",
    "%lld screenshots couldn't be attached." to "%lld {screenshot|screenshots} couldn't be attached.",
    "%lld screenshots were already attached." to "%lld {screenshot was|screenshots were} already attached.",
    "%lld self-hosted relays" to "%lld self-hosted {relay|relays}",
    "%lld servers" to "%lld {server|servers}",
    "%lld servers added" to "%lld {server|servers} added",
    "%lld session" to "%lld {session|sessions}",
    "%lld sessions" to "%lld {session|sessions}",
    "%lld sessions running" to "%lld {session|sessions} running",
    "%lld sessions saved on this device" to "%lld {session|sessions} saved on this device",
    "%lld skills" to "%lld {skill|skills}",
    "%lld slides" to "%lld {slide|slides}",
    "%lld steps" to "%lld {step|steps}",
    "%lld steps · %@" to "%lld {step|steps} · %@",
    "%lld sync conflicts" to "%lld sync {conflict|conflicts}",
    "%lld tabs" to "%lld {tab|tabs}",
    "%lld tasks did not finish" to "%lld {task|tasks} did not finish",
    "%lld times" to "%lld {time|times}",
    "%lld tool calls" to "%lld tool {call|calls}",
    "%lld tools" to "%lld {tool|tools}",
    "%lld tools changed" to "%lld {tool|tools} changed",
    "%lld tools changed, held back" to "%lld {tool|tools} changed, held back",
    "%lld tools · always on for every agent" to "%lld {tool|tools} · always on for every agent",
    "%lld turns" to "%lld {turn|turns}",
    "%lld turns are running" to "%lld {turn is|turns are} running",
    "%lld uncommitted changes in the local folder won't be copied to the worktree." to "%lld uncommitted {change|changes} in the local folder won't be copied to the worktree.",
    "%lld uncommitted files" to "%lld uncommitted {file|files}",
    "%lld updates" to "%lld {update|updates}",
    "%lld versions · newest first" to "%lld {version|versions} · newest first",
    "%lld workflow" to "%lld {workflow|workflows}",
    "%lld workflows" to "%lld {workflow|workflows}",
    "%lld worktrees were kept" to "%lld {worktree was|worktrees were} kept",
    "%lld+ matches in %lld files" to "%lld+ {match|matches} in %lld {file|files}",
    "+%lld earlier attempts" to "+%lld earlier {attempt|attempts}",
    "^[%lld running](inflect: true)" to "%lld running",
    "Add %@ to %lld computers" to "Add %@ to %lld {computer|computers}",
    "Add %lld minutes and continue" to "Add %lld {minute|minutes} and continue",
    "Add %lld rounds and continue" to "Add %lld {round|rounds} and continue",
    "Allowed %lld permissions" to "Allowed %lld {permission|permissions}",
    "Archived %lld notices" to "Archived %lld {notice|notices}",
    "Change %lld settings" to "Change %lld {setting|settings}",
    "Changed %lld MCP server switches" to "Changed %lld MCP server {switch|switches}",
    "Cleaned %lld files" to "Cleaned %lld {file|files}",
    "Commit %lld changed files" to "Commit %lld changed {file|files}",
    "Committed %lld changes" to "Committed %lld {change|changes}",
    "Completed %lld/%lld steps" to "Completed %lld/%lld {step|steps}",
    "Connected, %lld tools" to "Connected, %lld {tool|tools}",
    "Connecting to %d computers…" to "Connecting to %d {computer|computers}…",
    "Contrast checks flagged %lld low-contrast color pairs in Dark mode. Some text may be harder to read." to "Contrast checks flagged %lld low-contrast color {pair|pairs} in Dark mode. Some text may be harder to read.",
    "Contrast checks flagged %lld low-contrast color pairs in Light mode and %lld in Dark mode. Some text may be harder to read." to "Contrast checks flagged %lld low-contrast color {pair|pairs} in Light mode and %lld in Dark mode. Some text may be harder to read.",
    "Contrast checks flagged %lld low-contrast color pairs in Light mode. Some text may be harder to read." to "Contrast checks flagged %lld low-contrast color {pair|pairs} in Light mode. Some text may be harder to read.",
    "Delete %d archived sessions?" to "Delete %d archived {session|sessions}?",
    "Delete %d selected Bots" to "Delete %d selected {Bot|Bots}",
    "Delete %lld artifacts?" to "Delete %lld {artifact|artifacts}?",
    "Deleted · %lld days left" to "Deleted · %lld {day|days} left",
    "Denied %lld permissions" to "Denied %lld {permission|permissions}",
    "Didn’t change %lld MCP server switches" to "Didn’t change %lld MCP server {switch|switches}",
    "Discard the changes to %lld files?" to "Discard the changes to %lld {file|files}?",
    "Dismissed %lld tasks" to "Dismissed %lld {task|tasks}",
    "Found %lld upstream models." to "Found %lld upstream {model|models}.",
    "Import %d sessions" to "Import %d {session|sessions}",
    "Import %lld from your agents" to "Import %lld from your agents",
    "Imported %d sessions" to "Imported %d {session|sessions}",
    "Imported %lld items" to "Imported %lld {item|items}",
    "Imported %lld memories" to "Imported %lld {memory|memories}",
    "Input omitted (%lld lines · %@)" to "Input omitted (%lld {line|lines} · %@)",
    "It has %lld sub-sessions:" to "It has %lld {sub-session|sub-sessions}:",
    "It takes one of the %lld slots for runs that work at once." to "It takes one of the %lld {slot|slots} for runs that work at once.",
    "Its %d sessions leave Kettu." to "Its %d {session leaves|sessions leave} Kettu.",
    "Its %lld run sessions are deleted with it." to "Its %lld run {session is|sessions are} deleted with it.",
    "Lasts %lld hours" to "Lasts %lld {hour|hours}",
    "Lasts about %lld hours" to "Lasts about %lld {hour|hours}",
    "Merge conflicts in %lld files" to "Merge conflicts in %lld {file|files}",
    "Needs %lld configuration values" to "Needs %lld configuration {value|values}",
    "Only the first %lld attachments were added (limit %lld)." to "Only the first %lld {attachment was|attachments were} added (limit %lld).",
    "Only the first %lld screenshots were added (limit %lld)." to "Only the first %lld {screenshot was|screenshots were} added (limit %lld).",
    "Open SKILL.md and %lld other files" to "Open SKILL.md and %lld other {file|files}",
    "Package checked · %lld files (%@)" to "Package checked · %lld {file|files} (%@)",
    "Pasted text (%lld chars)" to "Pasted text (%lld {char|chars})",
    "Paused · %lld calls held" to "Paused · %lld {call|calls} held",
    "Pull %lld new commits" to "Pull %lld new {commit|commits}",
    "Push %lld commits" to "Push %lld {commit|commits}",
    "Push %lld commits to %@" to "Push %lld {commit|commits} to %@",
    "Ready · %lld tools" to "Ready · %lld {tool|tools}",
    "Removes %lld Kettu bridge entries and restores %lld original entries." to "Removes %lld Kettu bridge {entry|entries} and restores %lld original {entry|entries}.",
    "Replied, %lld background tasks still running" to "Replied, %lld background {task|tasks} still running",
    "Replied, %lld background tasks were running when last connected" to "Replied, %lld background {task was|tasks were} running when last connected",
    "Restored %d sessions" to "Restored %d {session|sessions}",
    "Review %lld tool changes" to "Review %lld tool {change|changes}",
    "Rewound %lld turns" to "Rewound %lld {turn|turns}",
    "Run on all %lld servers" to "Run on all %lld {server|servers}",
    "Search %d sessions" to "Search %d {session|sessions}",
    "Search %lld chats" to "Search %lld {chat|chats}",
    "Send %lld open comments to" to "Send %lld open {comment|comments} to",
    "Show %lld unchanged lines" to "Show %lld unchanged {line|lines}",
    "Show all (%lld lines)" to "Show all (%lld {line|lines})",
    "Skipped %lld times · Paused near plan limit" to "Skipped %lld {time|times} · Paused near plan limit",
    "Skipped %lld times · The last run was still working" to "Skipped %lld {time|times} · The last run was still working",
    "SSH access (%lld servers)" to "SSH access (%lld {server|servers})",
    "Stops %lld background tasks" to "Stops %lld background {task|tasks}",
    "Submit %d answers" to "Submit %d {answer|answers}",
    "The computer didn’t send the command itself, only its size: %lld lines, %@." to "The computer didn’t send the command itself, only its size: %lld {line|lines}, %@.",
    "The computer didn’t send what this request would do, only its size: %lld lines, %@." to "The computer didn’t send what this request would do, only its size: %lld {line|lines}, %@.",
    "They stay in the repository under %@ for %lld days, so you can get them back." to "They stay in the repository under %@ for %lld {day|days}, so you can get them back.",
    "This message and everything after it leave the conversation, %lld turns in all. The message goes back to the composer." to "This message and everything after it leave the conversation, %lld {turn|turns} in all. The message goes back to the composer.",
    "Undid %lld MCP server switches" to "Undid %lld MCP server {switch|switches}",
    "Up to %lld attachments per message." to "Up to %lld {attachment|attachments} per message.",
    "Up to %lld screenshots" to "Up to %lld {screenshot|screenshots}",
    "Up to %lld screenshots per report." to "Up to %lld {screenshot|screenshots} per report.",
    "Updated %lld items" to "Updated %lld {item|items}",
    "Uploads %lld local files from this computer to %@" to "Uploads %lld local {file|files} from this computer to %@",
    "Your %lld comments on the document go back with a send back" to "Your %lld {comment on the document goes|comments on the document go} back with a send back",
)
