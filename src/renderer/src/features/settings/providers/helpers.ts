// 设置 › 模型服务商页面的纯静态展示与表单辅助函数（无本地网关辅助）。

import {
  PROVIDER_PROTOCOLS,
  inferProviderEndpoints,
  providerProtocols,
  type ProviderEndpoints,
  type ProviderModel,
} from '@shared/providers'
import { money } from '@renderer/lib/format'
import { currentLocale } from '@renderer/lib/i18n'

export const CONTEXT_WINDOW_PRESETS: readonly number[] = [
  32_000, 64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000,
]

export const QUICK_PRESET_IDS: readonly string[] = [
  'deepseek',
  'kimi',
  'zhipu',
  'minimax',
  'bailian',
  'openrouter',
]

export function formatNameList(names: readonly string[]): string {
  if (names.length === 0) return ''
  try {
    return new Intl.ListFormat(currentLocale(), { type: 'conjunction', style: 'narrow' }).format(
      names,
    )
  } catch {
    return names.join(', ')
  }
}

export function formatContextWindow(tokens: number): string {
  if (tokens >= 1_000_000 && tokens % 1_000_000 === 0) return `${tokens / 1_000_000}M`
  if (tokens >= 1_000_000) return `${(tokens / 1_000_000).toFixed(1).replace(/\.0$/, '')}M`
  if (tokens >= 1_000) return `${Math.round(tokens / 1_000)}K`
  return String(tokens)
}

export function formatCurrencyAmount(amount: number, currency: string): string {
  return money(amount, currency)
}

export function currencySymbolPrefix(currency: string | null | undefined): string {
  const upper = (currency ?? '').trim().toUpperCase()
  if (upper === 'CNY' || upper === 'RMB') return '¥'
  if (upper === 'USD' || !upper) return '$'
  if (upper === 'EUR') return '€'
  if (upper === 'GBP') return '£'
  return upper
}

export function currencyUnitCode(currency: string | null | undefined): string {
  const upper = (currency ?? '').trim().toUpperCase()
  return upper || 'USD'
}

export function formatModelPriceAmount(amount: number, currency: string): string {
  const prefix = currencySymbolPrefix(currency)
  const text = Number.isInteger(amount) ? String(amount) : amount.toFixed(2).replace(/\.?0+$/, '')
  return `${prefix}${text}`
}

export function enabledModelsCount(models: readonly ProviderModel[]): number {
  return models.filter((m) => m.enabled).length
}

export function hostOfEndpoints(endpoints: ProviderEndpoints): string {
  for (const proto of PROVIDER_PROTOCOLS) {
    const value = endpoints[proto]?.trim()
    if (!value) continue
    try {
      const parsed = new URL(value.includes('://') ? value : `https://${value}`)
      return parsed.host
    } catch {
      return value
    }
  }
  return ''
}

export function keyUrlHost(keyUrl: string | undefined): string | null {
  if (!keyUrl) return null
  try {
    return new URL(keyUrl).host
  } catch {
    return keyUrl
  }
}

export function headersToRecord(
  rows: readonly { name: string; value: string }[],
): Record<string, string> {
  const out: Record<string, string> = {}
  for (const row of rows) {
    const k = row.name.trim()
    if (k) out[k] = row.value.trim()
  }
  return out
}

export function recordToHeaders(
  headers: Readonly<Record<string, string>>,
): { name: string; value: string }[] {
  return Object.entries(headers).map(([name, value]) => ({ name, value }))
}

export function endpointsProtocols(endpoints: ProviderEndpoints) {
  return providerProtocols({ endpoints })
}

const LOCALIZED_PRESET_IDS = new Set([
  'zhipu',
  'bailian',
  'ark',
  'kimi',
  'zhipu-coding',
  'siliconflow',
])

export function presetDisplayName(
  preset: { id: string; name: string },
  translate: (key: string) => string,
): string {
  if (LOCALIZED_PRESET_IDS.has(preset.id)) {
    return translate(`providers.presetNames.${preset.id}`)
  }
  return preset.name
}

export function endpointUrls(endpoints: ProviderEndpoints): string[] {
  const urls = PROVIDER_PROTOCOLS.flatMap((protocol) => {
    const url = endpoints[protocol]
    if (!url) return []
    const base = url.replace(/\/+$/, '')
    if (protocol === 'gemini') return [base]
    if (protocol === 'anthropic')
      return [base + (base.endsWith('/v1') ? '/messages' : '/v1/messages')]
    return [base + (protocol === 'chat' ? '/chat/completions' : '/responses')]
  })
  return urls.length ? urls : ['']
}

export function endpointsForUrls(
  urls: string[],
  original?: ProviderEndpoints,
): ProviderEndpoints | null {
  const result: ProviderEndpoints = {}
  const previous = original ? endpointUrls(original) : []
  for (const url of urls) {
    if (!url.trim()) continue
    const index = previous.indexOf(url)
    const prior =
      index >= 0 ? PROVIDER_PROTOCOLS.filter((protocol) => original?.[protocol])[index] : undefined
    const inferred = prior ? { [prior]: original?.[prior] } : inferProviderEndpoints(url)
    if (!Object.keys(inferred).length) return null
    for (const protocol of PROVIDER_PROTOCOLS) {
      const endpoint = inferred[protocol]
      if (!endpoint) continue
      if (result[protocol] && result[protocol] !== endpoint) return null
      result[protocol] = endpoint
    }
  }
  return result
}
