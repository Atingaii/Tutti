// Pure helpers for Marketplace item pages: back link labels, "Before you install" items
// derived from real MCP specs and plugin permissions, and plain-language run summaries.

import {
  ComputerIcon,
  Globe02Icon,
  Key01Icon,
  Login02Icon,
  Shield01Icon,
  Tick02Icon,
} from '@hugeicons/core-free-icons'
import type { IconSvgElement } from '@hugeicons/react'
import type { TFunction } from 'i18next'
import { stripTrailingEllipsis } from '@shared/marketplace-discover'
import type { McpSpec } from '@shared/marketplace'
import type { MarketplaceTab } from '@renderer/stores/view'
import { asksFirst, oauthFlow } from './model'

export interface NeedItem {
  icon: IconSvgElement
  title: string
  detail: string
  tone?: 'ok' | 'warn'
}

/** Back link label reflecting the space the user came from. */
export function backLabelForTab(tab: MarketplaceTab, t: TFunction<'marketplace'>): string {
  if (tab === 'installed') return t('v2.spaces.installed')
  if (tab === 'published') return t('redesign.account.you')
  return t('v2.spaces.discover')
}

function extractHostname(url: string, fallback: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '')
  } catch {
    return fallback
  }
}

/** Derives truthful "Before you install" items directly from an MCP server's real spec. */
export function mcpNeedsFromSpec(
  spec: McpSpec,
  title: string,
  t: TFunction<'marketplace'>,
): NeedItem[] {
  const items: NeedItem[] = []
  const oauth = oauthFlow(spec)
  const hasInputs = asksFirst(spec)

  if (oauth === 'browser') {
    const host = spec.type === 'http' ? extractHostname(spec.url, title) : title
    items.push({
      icon: Login02Icon,
      title: t('redesign.needs.signInTo', { name: title }),
      detail: t('redesign.needs.signInBrowserDetail', { host }),
    })
  } else if (oauth === 'device') {
    items.push({
      icon: Login02Icon,
      title: t('redesign.needs.signInTo', { name: title }),
      detail: t('redesign.needs.signInDeviceDetail', { name: title }),
    })
  } else if (hasInputs) {
    items.push({
      icon: Key01Icon,
      title: t('redesign.needs.asksForKeys'),
      detail: t('redesign.needs.asksForKeysDetail'),
    })
  } else {
    items.push({
      icon: Tick02Icon,
      title: t('redesign.needs.nothingToSetUp'),
      detail: t('redesign.needs.noSignInDetail'),
      tone: 'ok',
    })
  }

  if (spec.type === 'http') {
    const host = extractHostname(spec.url, spec.url)
    items.push({
      icon: Globe02Icon,
      title: t('redesign.needs.nothingRunsHere'),
      detail: t('redesign.needs.remoteDetail', { host }),
    })
  } else {
    items.push({
      icon: ComputerIcon,
      title: t('redesign.needs.runsOnComputer'),
      detail: [spec.command, ...spec.args].join(' '),
    })
  }

  return items
}

/** Plain-language summary of where an MCP server runs, for the Facts strip. */
export function mcpRunsSummary(spec: McpSpec, t: TFunction<'marketplace'>): string {
  if (spec.type === 'stdio') return t('listing.runsHere')
  const host = extractHostname(spec.url, '')
  if (!host) return t('redesign.item.remoteServer')
  if (host === '127.0.0.1' || host === 'localhost') return t('listing.runsHere')
  return host
}

/** Permission/sandbox notice helper used in "Before you install" for plugins. */
export function pluginSandboxNeeds(
  script: boolean,
  permissions: readonly string[],
  t: TFunction<'marketplace'>,
): NeedItem[] {
  if (!script) {
    return [
      {
        icon: Tick02Icon,
        title: t('redesign.needs.nothingToSetUp'),
        detail: t('plugin.script.noneNote'),
        tone: 'ok',
      },
    ]
  }
  const domains = permissions
    .filter((p) => p.startsWith('network:'))
    .map((p) => p.slice('network:'.length))
  return [
    {
      icon: Shield01Icon,
      title: t('redesign.needs.runsInSandbox'),
      detail:
        domains.length > 0
          ? t('redesign.needs.sandboxDomains', { domains: domains.join(', ') })
          : t('plugin.script.runsNote'),
    },
  ]
}

/**
 * Cleans multi-paragraph item copy (hero descriptions, About prose) so upstream trailing ellipses
 * are removed without discarding paragraph breaks or multi-sentence copy.
 */
export function cleanItemCopy(text: string | null | undefined): string | null {
  const raw = (text ?? '').trim()
  if (!raw) return null
  const paragraphs = raw
    .split(/\n{2,}/)
    .map((paragraph) => stripTrailingEllipsis(paragraph.replace(/[ \t]+/g, ' ').trim()))
    .filter(Boolean)
  return paragraphs.length > 0 ? paragraphs.join('\n\n') : null
}

const FIRST_SENTENCE_END_RE = /(?:[.!?](?=\s|$)|[。！？])/g

/**
 * Extracts the first complete sentence from a multi-line prompt or summary (such as a workflow
 * step prompt), normalizing line breaks first so wrapped YAML lines never cut mid-phrase.
 */
export function firstCompleteSentence(text: string | null | undefined): string | null {
  const normalized = (text ?? '').replace(/\s+/g, ' ').trim()
  if (!normalized) return null
  const cleaned = stripTrailingEllipsis(normalized)
  if (!cleaned) return null
  for (const match of cleaned.matchAll(FIRST_SENTENCE_END_RE)) {
    const end = (match.index ?? 0) + match[0].length
    if (end >= 12) return cleaned.slice(0, end).trim()
  }
  return cleaned
}

/** Curated MCP server id -> prompt bundle key inside `marketplace.json` (`itemPage.prompts.<key>`). */
const CURATED_MCP_PROMPT_KEYS: Readonly<Record<string, string>> = {
  'io.github.github/github-mcp-server': 'github',
  'app.linear/linear': 'linear',
  'io.github.getsentry/sentry-mcp': 'sentry',
  'com.stripe/mcp': 'stripe',
  'io.github.upstash/context7': 'context7',
  'com.supabase/mcp': 'supabase',
  'com.notion/mcp': 'notion',
  'com.figma.mcp/mcp': 'figma',
  'io.github.microsoft/playwright-mcp': 'playwright',
  'io.github.ChromeDevTools/chrome-devtools-mcp': 'chromeDevtools',
  'com.vercel/vercel-mcp': 'vercel',
  'com.gitlab/mcp': 'gitlab',
  'com.neon/mcp': 'neon',
  'io.prisma/mcp': 'prisma',
  'com.cloudflare.mcp/mcp': 'cloudflare',
  'com.atlassian/atlassian-mcp-server': 'jira',
}

/** Returns the localized prompt bundle key for a curated MCP server, or `null` for generic fallback. */
export function curatedMcpPromptKey(serverId: string): string | null {
  return Object.hasOwn(CURATED_MCP_PROMPT_KEYS, serverId)
    ? CURATED_MCP_PROMPT_KEYS[serverId]!
    : null
}
export function mcpExamplePrompts(
  serverId: string,
  serviceTitle: string,
  t: TFunction<'marketplace'>,
): string[] {
  const key = curatedMcpPromptKey(serverId)
  if (key) {
    const prompts = t(`itemPage.prompts.${key}` as 'itemPage.prompts.github', {
      returnObjects: true,
    })
    if (Array.isArray(prompts) && prompts.length > 0) {
      return prompts.filter((p): p is string => typeof p === 'string' && p.length > 0)
    }
  }
  return [
    t('itemPage.prompts.genericInspect', { name: serviceTitle }),
    t('itemPage.prompts.genericSummarize', { name: serviceTitle }),
  ]
}

/** Example "Try asking" prompt for a Skill item page. */
export function skillExamplePrompts(skillTitle: string, t: TFunction<'marketplace'>): string[] {
  return [t('itemPage.prompts.genericSkill', { name: skillTitle })]
}
