import type { IUnicodeVersionProvider } from '@xterm/xterm'
import { terminalCellWidth, terminalCharProperties } from '@shared/terminal-unicode'

export const MODERN_UNICODE_VERSION = '15'

export const MODERN_UNICODE_PROVIDER: IUnicodeVersionProvider = {
  version: MODERN_UNICODE_VERSION,
  wcwidth: terminalCellWidth,
  charProperties: terminalCharProperties,
}
