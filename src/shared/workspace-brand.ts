// Only for first-party copy, before interpolation. Paths, URLs, headers and tool ids are literal.
export function tuttiText(text: string): string {
  return text.replace(/(?<![\w./-])Kettu(?![\w/-])/g, 'Tutti')
}

export function tuttiCatalog<T>(messages: T): T {
  if (typeof messages === 'string') return tuttiText(messages) as T
  if (!messages || typeof messages !== 'object') return messages
  if (Array.isArray(messages)) return messages.map(tuttiCatalog) as T
  return Object.fromEntries(
    Object.entries(messages).map(([key, value]) => [key, tuttiCatalog(value)]),
  ) as T
}
