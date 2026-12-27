package cn.sparkon.tutti.app

/**
 * An answer typed under a question's notification that was not used, as the notification that keeps
 * it says it. The words are the same on iOS.
 */
data class TypedAnswer(
    val text: String,
    val why: Unused = Unused.NOT_RECEIVED,
    /** The computer it was for; null for one that is not known here. */
    val computerName: String? = null,
) {
    enum class Unused {
        /** The question was answered elsewhere, or ended. */
        GONE,
        NOT_RECEIVED,
        /** It went out and no answer came, so sending it again may repeat it. */
        MAY_HAVE_ARRIVED,
    }

    val title: String
        get() = when (why) {
            Unused.GONE -> KettuStrings.t("Your answer wasn't used")
            Unused.NOT_RECEIVED -> KettuStrings.t("Your answer wasn't sent")
            Unused.MAY_HAVE_ARRIVED -> KettuStrings.t("Your answer may have arrived")
        }

    val body: String
        get() {
            val computer = computerName ?: KettuStrings.t("your computer").replaceFirstChar { it.uppercase() }
            return when (why) {
                Unused.GONE -> KettuStrings.tf("This question is no longer waiting. You wrote: %@", text)
                Unused.NOT_RECEIVED -> KettuStrings.tf("%@ didn't get it. You wrote: %@", computer, text)
                Unused.MAY_HAVE_ARRIVED ->
                    KettuStrings.tf("%@ didn't answer. Look in the chat before you send it again. You wrote: %@", computer, text)
            }
        }
}
