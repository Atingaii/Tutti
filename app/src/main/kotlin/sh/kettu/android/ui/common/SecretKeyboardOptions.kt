package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType

/**
 * Returns keyboard options for a text input that may hold a secret.
 *
 * When [secret] is true, disables autocorrection and capitalization and requests a password
 * keyboard type so the IME does not learn or autocorrect secret characters.
 */
internal fun secretFieldKeyboardOptions(
    secret: Boolean,
    fallbackType: KeyboardType = KeyboardType.Text,
): KeyboardOptions = if (secret) {
    KeyboardOptions(
        capitalization = KeyboardCapitalization.None,
        autoCorrectEnabled = false,
        keyboardType = KeyboardType.Password,
    )
} else {
    KeyboardOptions(keyboardType = fallbackType)
}
