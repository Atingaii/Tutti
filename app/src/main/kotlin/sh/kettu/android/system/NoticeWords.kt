package cn.sparkon.tutti.system

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.push.AttentionParts
import sh.kettu.kit.push.HostAttention

/**
 * A notice's title and body with Kettu's own words in the app's language. The commands, files,
 * replies and titles in them stay as the computer sent them, and so does all of the text when the
 * computer did not say what it is made of.
 */
internal data class NoticeWords(val title: String, val body: String) {
    companion object {
        fun of(attention: HostAttention): NoticeWords {
            val title: String
            val body: String?
            when (val parts = attention.parts) {
                null -> {
                    title = attention.title
                    body = null
                }
                is AttentionParts.Request -> {
                    title = attention.title
                    body = request(parts)
                }
                is AttentionParts.TurnEnded -> {
                    title = if (parts.done) KettuStrings.tf("%@ · done", parts.session) else parts.session
                    body = turn(parts)
                }
            }
            // Words that would be cut may lose what the request is about, or the counts at the end.
            return NoticeWords(title, body?.takeIf { it.length <= HostAttention.MAX_BODY } ?: attention.body)
        }

        private fun request(parts: AttentionParts.Request): String? = when (parts) {
            is AttentionParts.Run -> {
                val command = parts.command
                val said = parts.agentWords
                when {
                    command != null -> KettuStrings.tf("Wants to run %@", lines(command, parts.moreLines))
                    said != null -> KettuStrings.tf("Wants to run a command. The agent says: %@", said)
                    else -> KettuStrings.t("Wants to run a command")
                }
            }
            is AttentionParts.Files -> (parts.file?.let { files(it, parts.moreFiles) } ?: parts.agentWords)?.let {
                when (parts.change) {
                    AttentionParts.Change.EDIT -> KettuStrings.tf("Wants to edit %@", it)
                    AttentionParts.Change.DELETE -> KettuStrings.tf("Wants to delete %@", it)
                    AttentionParts.Change.MOVE -> KettuStrings.tf("Wants to move %@", it)
                }
            }
            is AttentionParts.Use -> KettuStrings.tf("Wants to use %@", parts.tool)
            is AttentionParts.Ask -> KettuStrings.tf("Asks: %@", parts.question)
            AttentionParts.Permission -> KettuStrings.t("Asks for permission")
        }

        private fun lines(first: String, more: Int): String =
            if (more == 0) first else KettuStrings.tf("%@ … and %lld more lines", first, more)

        private fun files(first: String, more: Int): String =
            if (more == 0) first else KettuStrings.tf("%@ and %lld more files", first, more)

        /** The background tasks are left to [BackgroundWords]; null when only the text has the reply. */
        private fun turn(parts: AttentionParts.TurnEnded): String? {
            val text = parts.reply ?: when (parts.reason ?: return null) {
                AttentionParts.Reason.END_TURN -> KettuStrings.t("Finished")
                AttentionParts.Reason.CANCELLED -> KettuStrings.t("Cancelled")
                AttentionParts.Reason.MAX_TOKENS -> KettuStrings.t("Stopped at the token limit")
                AttentionParts.Reason.MAX_TURN_REQUESTS -> KettuStrings.t("Stopped at the request limit")
                AttentionParts.Reason.REFUSAL -> KettuStrings.t("The agent refused")
            }
            return if (parts.changedFiles == 0) text else KettuStrings.tf("%@ %lld files changed.", text, parts.changedFiles)
        }
    }
}
