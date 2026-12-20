// Shared building blocks for pre-install item pages: hero, facts strip, "Before you install"
// box, Publisher box, horizontal workflow steps flow, and capability checklists.

import './marketplace-item.css'
import { productName } from '@renderer/lib/product'
import { useState, type ReactNode } from 'react'
import {
  ArrowLeft01Icon,
  ArrowRight01Icon,
  Flag02Icon,
  CheckmarkCircle02Icon,
  Copy01Icon,
  Message01Icon,
  GithubIcon,
  Globe02Icon,
  SparklesIcon,
  Tick02Icon,
  UserIcon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { stepName, type Workflow } from '@shared/workflow'
import { Icon } from '@renderer/components/affect/app-shell'
import { AgentMark } from '@renderer/components/agents/agent-mark'
import { currentLocale } from '@renderer/lib/i18n'
import { useChoosableAgents } from './hooks'
import { toast } from '@renderer/components/ui/toast'
import { cleanItemCopy, firstCompleteSentence, type NeedItem } from './item-page-model'
import { VerifiedBadge } from './market-card'
import { flowGroups, waitsForYou } from './workflow-model'
import { FlowChart } from './workflow-flow'

export interface FactItem {
  label: string
  value: ReactNode
}

/** Back button matching the Marketplace navigation bar. */
export function ItemBackButton({ label, onClick }: { label: string; onClick: () => void }) {
  return (
    <button type="button" className="mx-back" onClick={onClick}>
      <Icon icon={ArrowLeft01Icon} size={14} />
      <span>{label}</span>
    </button>
  )
}

/** Overlapping agent marks + "All your agents" (or chosen agents label) for Facts strip. */
export function WorksWithValue({ label }: { label?: string }) {
  const { t } = useTranslation('marketplace')
  const agents = useChoosableAgents()
  return (
    <>
      <span className="mx-who" aria-hidden="true">
        {agents.slice(0, 4).map((agent) => (
          <span key={agent.id} className="mx-who__mark">
            <AgentMark agent={agent.id} size={14} dot={null} />
          </span>
        ))}
      </span>
      <span className="mx-who__text">{label ?? t('redesign.item.allYourAgents')}</span>
    </>
  )
}

/** Unified pre-install item hero: 64px tile, title, publisher · kind (+ installs), description, actions. */
export function ItemHero({
  tile,
  name,
  publisher,
  verified,
  kindLabel,
  installs,
  description,
  actions,
}: {
  tile: ReactNode
  name: string
  publisher: string | null
  verified: boolean
  kindLabel: string
  installs?: string | null
  description: string | null
  actions: ReactNode
}) {
  const cleanDesc = cleanItemCopy(description)
  return (
    <header className="mx-hero">
      {tile}
      <div className="mx-hero__text">
        <h1 className="ui-as-page-title">{name}</h1>
        <div className="mx-hero__by">
          {publisher && (
            <span className="mx-hero__pub">
              {publisher}
              {verified && <VerifiedBadge />}
            </span>
          )}
          <span>{kindLabel}</span>
          {installs && <span>{installs}</span>}
        </div>
        {cleanDesc && <p className="mx-hero__desc">{cleanDesc}</p>}
      </div>
      <div className="mx-hero__act">{actions}</div>
    </header>
  )
}

/** Horizontal facts strip separated by hairlines. */
export function ItemFactsStrip({ facts }: { facts: FactItem[] }) {
  if (facts.length === 0) return null
  return (
    <div className="mx-facts">
      {facts.map((fact) => (
        <div key={fact.label} className="mx-fact">
          <small>{fact.label}</small>
          <b>{fact.value}</b>
        </div>
      ))}
    </div>
  )
}

/** Right-column "Before you install" / "What it needs" box. */
export function BeforeYouInstallBox({ title, items }: { title?: string; items: NeedItem[] }) {
  const { t } = useTranslation('marketplace')
  if (items.length === 0) return null
  return (
    <div className="mx-box">
      <h3>{title ?? t('redesign.item.beforeYouInstall')}</h3>
      {items.map((item) => (
        <div key={item.title} className="mx-need" data-tone={item.tone}>
          <Icon icon={item.icon} size={15} />
          <div>
            <b>{item.title}</b>
            <small>{item.detail}</small>
          </div>
        </div>
      ))}
    </div>
  )
}

/** Right-column Publisher card with optional website, source code, and report links. */
export function PublisherBox({
  name,
  verified,
  subtitle,
  avatar,
  website,
  repository,
  onOpenPublisher,
  onReport,
  reportDisabled,
}: {
  name: string
  verified: boolean
  subtitle?: string | null
  avatar?: ReactNode
  website?: string | null
  repository?: string | null
  onOpenPublisher?: () => void
  onReport?: () => void
  reportDisabled?: boolean
}) {
  const { t } = useTranslation('marketplace')
  const initial = name.replace(/^@/, '').charAt(0).toUpperCase() || '?'
  const hasLinks = Boolean(website || repository || onReport)

  const stripScheme = (url: string) => url.replace(/^https?:\/\//, '').replace(/\/$/, '')

  return (
    <div className="mx-box">
      <h3>{t('listing.side.publisher')}</h3>
      {onOpenPublisher ? (
        <button type="button" className="mx-pub mx-pub--btn" onClick={onOpenPublisher}>
          {avatar ?? (
            <span
              className="mx-av"
              data-tone={verified && name === productName ? 'kettu' : 'plain'}
              aria-hidden="true"
            >
              {initial}
            </span>
          )}
          <div>
            <b>
              <span>{name}</span>
              {verified && <VerifiedBadge />}
            </b>
            {subtitle && <small>{subtitle}</small>}
          </div>
        </button>
      ) : (
        <div className="mx-pub">
          {avatar ?? (
            <span
              className="mx-av"
              data-tone={verified && name === productName ? 'kettu' : 'plain'}
              aria-hidden="true"
            >
              {initial}
            </span>
          )}
          <div>
            <b>
              <span>{name}</span>
              {verified && <VerifiedBadge />}
            </b>
            {subtitle && <small>{subtitle}</small>}
          </div>
        </div>
      )}
      {hasLinks && (
        <div className="mx-links">
          {website && (
            <a href={website} target="_blank" rel="noreferrer">
              <Icon icon={Globe02Icon} size={14} />
              <span>{stripScheme(website)}</span>
            </a>
          )}
          {repository && (
            <a href={repository} target="_blank" rel="noreferrer">
              <Icon icon={GithubIcon} size={14} />
              <span>{t('redesign.item.sourceCode')}</span>
            </a>
          )}
          {onReport && (
            <button type="button" disabled={reportDisabled} onClick={onReport}>
              <Icon icon={Flag02Icon} size={14} />
              <span>{t('redesign.item.reportProblem')}</span>
            </button>
          )}
        </div>
      )}
    </div>
  )
}

/** Horizontal left-to-right step strip for workflow item pages (with optional full graph toggle). */
export function WorkflowStepsStrip({ workflow }: { workflow: Workflow }) {
  const { t } = useTranslation('marketplace')
  const locale = currentLocale()
  const [showGraph, setShowGraph] = useState(false)
  const groups = flowGroups(workflow)

  return (
    <section>
      <h2>{t('redesign.workflow.howItRuns')}</h2>
      {showGraph ? (
        <FlowChart workflow={workflow} />
      ) : (
        <div className="mx-flow">
          {groups.map((group, idx) => {
            const waits = group.some(waitsForYou)
            const title = group.map((step) => stepName(workflow, step.id, locale)).join(' + ')
            const summary = group
              .map((step) => firstCompleteSentence(step.prompt) ?? '')
              .filter(Boolean)
              .join(' · ')
            return (
              <div key={group.map((s) => s.id).join('+')} style={{ display: 'contents' }}>
                {idx > 0 && (
                  <span className="mx-arrow" aria-hidden="true">
                    <Icon icon={ArrowRight01Icon} size={14} />
                  </span>
                )}
                <div className="mx-step" data-you={waits ? '' : undefined}>
                  <span className="mx-step__who">
                    <Icon icon={waits ? UserIcon : SparklesIcon} size={13} />
                    <span>
                      {waits
                        ? t('redesign.workflow.stepYou')
                        : idx === 0
                          ? t('redesign.workflow.stepYourAgent')
                          : t('redesign.workflow.stepAgent')}
                    </span>
                  </span>
                  <b>{title}</b>
                  {summary && <small>{summary}</small>}
                </div>
              </div>
            )
          })}
        </div>
      )}
      <div className="mx-legend">
        <div className="mx-legend__items">
          <span>
            <i />
            {t('redesign.workflow.legendAgent')}
          </span>
          <span>
            <i data-you="" />
            {t('redesign.workflow.legendYou')}
          </span>
        </div>
        <button type="button" className="mx-inline-link" onClick={() => setShowGraph((v) => !v)}>
          {showGraph ? t('redesign.workflow.viewSteps') : t('redesign.workflow.viewDiagram')}
        </button>
      </div>
    </section>
  )
}

/** Check-list block for "What it adds" or capabilities. */
export function CheckCapabilityList({
  heading,
  items,
}: {
  heading: string
  items: { title: string; detail?: string }[]
}) {
  if (items.length === 0) return null
  return (
    <section>
      <h2>{heading}</h2>
      <ul className="mx-can">
        {items.map((item) => (
          <li key={`${item.title}:${item.detail ?? ''}`}>
            <Icon icon={Tick02Icon} size={15} />
            <span>
              <b>{item.title}</b>
              {item.detail ? ` — ${item.detail}` : ''}
            </span>
          </li>
        ))}
      </ul>
    </section>
  )
}

/** Copyable prompt row used in "Try asking" and in the Ready install sheet. */
export function PromptRow({ prompt }: { prompt: string }) {
  const { t } = useTranslation('marketplace')
  const [copied, setCopied] = useState(false)
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(prompt)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 1500)
    } catch {
      toast(t('itemPage.copyFailed'), undefined, { tone: 'warning' })
    }
  }
  return (
    <div className="mx-prompt">
      <Icon icon={Message01Icon} size={15} />
      <span className="mx-prompt__text">{prompt}</span>
      <button
        type="button"
        className="mx-prompt__copy"
        aria-label={copied ? t('connect.copied') : t('itemPage.copyPrompt')}
        title={copied ? t('connect.copied') : t('itemPage.copyPrompt')}
        onClick={copy}
      >
        <Icon icon={copied ? CheckmarkCircle02Icon : Copy01Icon} size={14} />
      </button>
    </div>
  )
}

/** "Try asking" section with optional right-aligned whisper ("Works once it's installed"). */
export function TryAskingSection({
  prompts,
  installed = false,
}: {
  prompts: readonly string[]
  installed?: boolean
}) {
  const { t } = useTranslation('marketplace')
  if (prompts.length === 0) return null
  return (
    <section>
      <div className="mx-sec-head">
        <h2>{t('itemPage.tryAsking')}</h2>
        {!installed && <span className="mx-sec-head__end">{t('itemPage.worksOnceInstalled')}</span>}
      </div>
      <div className="mx-try">
        {prompts.map((prompt) => (
          <PromptRow key={prompt} prompt={prompt} />
        ))}
      </div>
    </section>
  )
}
