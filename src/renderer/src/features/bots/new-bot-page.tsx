// New Bot: a page in the main area, as New session is. Identity, role and resources; entries
// and webhooks are added in its settings once the Bot exists.

import { useState, type ReactNode } from 'react'
import {
  ArrowDown01Icon,
  ComputerIcon,
  Edit02Icon,
  FolderOpenIcon,
  LaptopIcon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import {
  BOT_EXAMPLES,
  BOT_HANDLE_RE,
  BOT_NAME_CHARS,
  BOT_ROLE_CHARS,
  DEFAULT_BOT_LIMITS,
  isBotPlaceGrant,
  slugifyBotHandle,
  type BotAvatar as BotAvatarSpec,
  type BotExampleId,
  type BotGrant,
  type BotGrantLevel,
} from '@shared/bots'
import { Dropdown, Icon, Popover } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { toast } from '@renderer/components/ui/toast'
import { GroupNote } from '@renderer/features/settings/rows'
import { TopBar } from '@renderer/features/shell/top-bar'
import { resolveHostDefaultAgent } from '@renderer/features/session/new-session/default-agent'
import { back } from '@renderer/app/history'
import { DEFAULT_BOT_AVATAR, resolveExampleIdentity } from '@renderer/lib/bot-ui-state'
import { errorMessage, hostAt } from '@renderer/lib/host'
import { useAgentsStore } from '@renderer/stores/agents'
import { useBotsStore } from '@renderer/stores/bots'
import { useHostDefaultAgent } from '@renderer/stores/host-scope'
import { isAway, otherHosts, useHostsStore, useResolvedHostLabel } from '@renderer/stores/hosts'
import {
  openBot,
  openNewSession,
  useViewStore,
  type BotPrefillDraft,
  type BotRoleTemplate,
} from '@renderer/stores/view'
import { AgentModelPicker, type AgentChoice } from './agent-model-picker'
import {
  AvatarPicker,
  type PendingAvatarUpload,
  type PendingPackAvatarSelection,
} from './avatar-picker'
import { BotAvatar } from './bot-avatar'
import { BotTemplatePicker, BotTemplateNotice } from './bot-template-picker'
import { useBotTemplate } from './use-bot-template'
import { BotSettingsStyles } from './bot-settings-styles'
import {
  mergeGrants,
  summaryOf,
  useBotAgentChoices,
  useBotTargets,
  useSshServers,
} from './bot-page-model'
import { AddGrantRow, GrantRow, GrantsCard } from './grant-rows'
import './bot-pages.css'

const DEFAULT_AVATAR: BotAvatarSpec = DEFAULT_BOT_AVATAR

/** The level an example suggests for the resources added after it. */
function exampleLevel(id: BotExampleId | null | undefined): BotGrantLevel {
  const level = BOT_EXAMPLES.find((e) => e.id === id)?.scope.level
  return level === 'read' ? 'read' : level === 'edit' ? 'write' : 'commands'
}

export default function NewBotPage({
  example,
  template,
  prefill = null,
  hostId: initialHome = null,
  invitation,
}: {
  invitation?: {
    asChair: boolean
    onSaving: (saving: boolean) => void
    cancel: () => void
    created: (botId: string, home: string | null) => void
  }
  example?: BotExampleId | null
  template?: BotRoleTemplate
  /** Draft fields filled in when opened from "Edit first" on a create_bot proposal card. */
  prefill?: BotPrefillDraft | null
  /** The host a new Bot is made on, null being this computer. */
  hostId?: string | null
}) {
  const { t } = useTranslation('bots')
  const createBot = useBotsStore((s) => s.create)
  const uploadAvatar = useBotsStore((s) => s.uploadAvatar)
  const applyPackAvatar = useBotsStore((s) => s.applyPackAvatar)
  const [home, setHome] = useState(initialHome)
  const targets = useBotTargets(home)
  const servers = useSshServers(home)
  const agents = useBotAgentChoices(home)
  const selfName = useHostsStore((s) => s.status?.self.name?.trim() || null)
  const others = useHostsStore(
    useShallow((s) => otherHosts(s).filter((h) => !isAway(h.connection))),
  )

  const start = example ? BOT_EXAMPLES.find((e) => e.id === example) : undefined
  const [name, setName] = useState(
    prefill ? prefill.name : start ? t(`examples.${start.id}.name`) : '',
  )
  const [nameTouched, setNameTouched] = useState(Boolean(prefill))
  const [handle, setHandle] = useState(prefill ? prefill.handle : (start?.defaultHandle ?? ''))
  const [handleTouched, setHandleTouched] = useState(Boolean(prefill))
  const [avatar, setAvatar] = useState<BotAvatarSpec>(
    prefill?.avatar ?? start?.avatar ?? DEFAULT_AVATAR,
  )
  const [avatarTouched, setAvatarTouched] = useState(Boolean(prefill?.avatar))
  const [upload, setUpload] = useState<PendingAvatarUpload | null>(null)
  const [pendingPack, setPendingPack] = useState<PendingPackAvatarSelection | null>(null)
  const [role, setRole] = useState(
    prefill ? prefill.roleMarkdown : start ? t(`examples.${start.id}.role`) : '',
  )
  const [roleEdited, markRoleEdited] = useState(Boolean(prefill?.roleMarkdown))
  const picker = useBotTemplate({
    home,
    initial: template,
    hasDraft: roleEdited && Boolean(role.trim()),
    onTemplate(source) {
      if (!nameTouched) {
        setName(source.title.length <= BOT_NAME_CHARS ? source.title : '')
        if (!handleTouched) setHandle(slugifyBotHandle(source.slug))
      }
      if (!avatarTouched && !upload) setAvatar(DEFAULT_AVATAR)
      setNewLevel(exampleLevel(null))
      setRole(source.body)
      markRoleEdited(false)
    },
    onExample(id) {
      applyExample(id)
      markRoleEdited(false)
    },
  })
  const limits = prefill?.limits ?? start?.limits ?? DEFAULT_BOT_LIMITS
  const [grants, setGrants] = useState<BotGrant[]>(prefill?.grants ?? [])
  const [newLevel, setNewLevel] = useState<BotGrantLevel>(() => exampleLevel(start?.id))
  const [avatarOpen, setAvatarOpen] = useState(false)
  const [saving, setSaving] = useState(false)
  // New session's default agent on the home host, on its own model, until the user picks another.
  const hostDefault = useHostDefaultAgent(home)
  const defaultAgent = useAgentsStore((s) => resolveHostDefaultAgent(home, s, hostDefault))
  const [picked, setPicked] = useState<AgentChoice | null>(
    prefill ? { agentId: prefill.agentId, model: prefill.model, effort: prefill.effort } : null,
  )
  const startAgent = agents.find((a) => a.id === defaultAgent) ?? agents[0]
  const choice: AgentChoice | null =
    picked ?? (startAgent ? { agentId: startAgent.id, model: null, effort: null } : null)

  const shownHandle = (handle.trim() || slugifyBotHandle(name)).toLowerCase()
  const handleOk = BOT_HANDLE_RE.test(shownHandle)
  const homeName = useResolvedHostLabel(
    null,
    targets.find((h) => h.hostId === null)?.name ??
      (home === null
        ? (selfName ?? t('thisComputer'))
        : (others.find((h) => h.id === home)?.name ?? '')),
    home,
  )
  const displayName = name.trim() || t('create.namePlaceholder')
  const places = grants.flatMap((grant, index) =>
    isBotPlaceGrant(grant) ? [{ grant, index }] : [],
  )
  const sshGrants = grants.flatMap((grant, index) =>
    grant.kind === 'ssh' ? [{ grant, index }] : [],
  )
  function changeHome(next: string | null) {
    if (next === home || saving || picker.loading) return
    // Keep the in-memory identity and instructions. Resource ids and model choices are host-specific.
    if (grants.length || picked || pendingPack || upload) toast(t('create.homeReset'))
    setPicked(null)
    setGrants([])
    setAvatarOpen(false)
    if (avatar.kind === 'image' || avatar.kind === 'pack') {
      setAvatar(DEFAULT_AVATAR)
      setAvatarTouched(false)
    }
    setUpload(null)
    setPendingPack(null)
    picker.reset()
    setHome(next)
  }

  const problem = picker.loading
    ? t('create.readingTemplate')
    : !name.trim()
      ? t('create.missingName')
      : !handleOk
        ? t('create.badHandle')
        : !choice
          ? t('create.noAgent')
          : null

  // An example suggests access only for future additions. Keep existing limits and grants.
  function applyExample(id: BotExampleId | null) {
    const spec = id ? BOT_EXAMPLES.find((e) => e.id === id) : undefined
    const nextIdentity = resolveExampleIdentity(
      {
        name,
        handle,
        avatar,
        nameTouched,
        handleTouched,
        avatarTouched,
        hasUpload: Boolean(upload),
      },
      spec
        ? {
            name: t(`examples.${spec.id}.name`),
            defaultHandle: spec.defaultHandle,
            avatar: spec.avatar,
          }
        : null,
    )
    setName(nextIdentity.name)
    setHandle(nextIdentity.handle)
    setAvatar(nextIdentity.avatar)
    setRole(spec ? t(`examples.${spec.id}.role`) : '')
    setNewLevel(exampleLevel(spec?.id))
  }

  const grantRow = ({ grant, index }: { grant: BotGrant; index: number }) => (
    <GrantRow
      key={index}
      home={home}
      grant={grant}
      targets={targets}
      servers={servers}
      onChange={(next) => setGrants((all) => all.map((g, j) => (j === index ? next : g)))}
      onRemove={() => setGrants((all) => all.filter((_, j) => j !== index))}
    />
  )

  const leave = () => {
    if (invitation) return invitation.cancel()
    const previous = useViewStore.getState().history.back.at(-1)
    if (
      previous &&
      (prefill?.proposal || previous.settings?.open || previous.place.kind === 'rooms')
    ) {
      back()
      return
    }
    openNewSession(null, null)
  }

  const create = async () => {
    if (problem || saving || !choice) return
    setSaving(true)
    invitation?.onSaving(true)
    try {
      const bot = await createBot(
        {
          name: name.trim(),
          handle: shownHandle,
          description: summaryOf(role),
          // An uploaded image is sent once the Bot exists; it starts on the default preset.
          avatar: avatar.kind === 'image' || avatar.kind === 'pack' ? DEFAULT_AVATAR : avatar,
          agentId: choice.agentId,
          model: choice.model,
          effort: choice.effort,
          grants,
          limits,
          roleMarkdown: role,
          ...(home === initialHome && prefill?.createdBy ? { createdBy: prefill.createdBy } : {}),
        },
        home,
      )
      if (pendingPack && avatar.kind === 'pack') {
        await applyPackAvatar(
          bot.id,
          pendingPack.packId,
          pendingPack.avatarId,
          pendingPack.palette,
        ).catch((error: unknown) => toast(errorMessage(error), undefined, { tone: 'warning' }))
      } else if (upload) {
        // The Bot already exists. A failed avatar upload must not turn a retry into a second Bot.
        await uploadAvatar(bot.id, upload.mimeType, upload.dataBase64).catch((error: unknown) =>
          toast(errorMessage(error), undefined, { tone: 'warning' }),
        )
      }
      if (prefill?.proposal && prefill.proposal.hostId === home) {
        await hostAt(prefill.proposal.hostId, 'bots.answerChange', {
          sessionId: prefill.proposal.sessionId,
          entryId: prefill.proposal.entryId,
          decision: 'confirm',
          createdBotId: bot.id,
        }).catch(() => undefined)
      }
      if (invitation) invitation.created(bot.id, home)
      else openBot(bot.id)
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    } finally {
      setSaving(false)
      invitation?.onSaving(false)
    }
  }

  const homes: { id: string | null; name: string; platform?: string }[] = [
    { id: null, name: home === null ? homeName : (selfName ?? t('thisComputer')) },
    ...others.map((h) => ({ id: h.id, name: h.name, platform: h.platform })),
  ]

  return (
    <div className={invitation ? 'kbn-page ui-as' : 'kbn-page'}>
      <BotSettingsStyles />
      {!invitation && <TopBar>{null}</TopBar>}
      <div className="kbn-scroll">
        <form
          className="kbn tutti-sd"
          onSubmit={(e) => {
            e.preventDefault()
            void create()
          }}
        >
          <div className="kbn__eyebrow" aria-hidden={invitation ? true : undefined}>
            {t(
              invitation?.asChair
                ? 'rooms.createChair'
                : invitation
                  ? 'rooms.inviteNewBot'
                  : 'create.eyebrow',
            )}
          </div>

          <div className="kbn-ident">
            <span className="ui-as-anchor">
              <button
                type="button"
                className="kbn-ident__avatar"
                aria-label={t('create.changeAvatar')}
                aria-haspopup="dialog"
                aria-expanded={avatarOpen}
                onClick={() => setAvatarOpen((o) => !o)}
              >
                <BotAvatar
                  avatar={avatar}
                  name={displayName}
                  imageDataUrl={upload?.previewUrl ?? pendingPack?.previewUrl ?? null}
                  size={56}
                />
                <span className="kbn-ident__edit" aria-hidden>
                  <Icon icon={Edit02Icon} size={11} />
                </span>
              </button>
              <Popover
                open={avatarOpen}
                onClose={() => setAvatarOpen(false)}
                className="ui-as-menu kbn-avatar-pop"
              >
                <div className="kbn-avatar-pop__body">
                  <AvatarPicker
                    key={home}
                    value={avatar}
                    name={name}
                    hostId={home}
                    pendingUpload={upload}
                    onChange={(next) => {
                      if (next.kind !== 'pack') setPendingPack(null)
                      setAvatar(next)
                      setAvatarTouched(true)
                    }}
                    onPackSelect={(sel) => {
                      setPendingPack(sel)
                      setAvatarTouched(true)
                    }}
                    onUploadReady={(next) => {
                      setUpload(next)
                      if (next) {
                        setPendingPack(null)
                        setAvatarTouched(true)
                      }
                    }}
                  />
                </div>
              </Popover>
            </span>
            <div className="kbn-ident__names">
              <input
                className="kbn-ident__name"
                value={name}
                maxLength={BOT_NAME_CHARS}
                spellCheck={false}
                autoComplete="off"
                placeholder={t('create.namePlaceholder')}
                aria-label={t('create.nameLabel')}
                onChange={(e) => {
                  const next = e.target.value
                  setName(next)
                  setNameTouched(next.trim().length > 0)
                  if (!handleTouched) setHandle(slugifyBotHandle(next))
                }}
              />
              <div className="kbn-ident__meta">
                <label className="kbn-ident__handle" data-bad={!handleOk || undefined}>
                  @
                  <input
                    value={handleTouched ? handle : handle || shownHandle}
                    maxLength={32}
                    spellCheck={false}
                    autoComplete="off"
                    aria-label={t('create.handleLabel')}
                    onChange={(e) => {
                      setHandle(e.target.value.toLowerCase())
                      setHandleTouched(true)
                    }}
                  />
                </label>
                <span className="kbn-ident__dot" aria-hidden>
                  ·
                </span>
                <Dropdown
                  items={homes.map((h) => ({
                    label: h.name,
                    icon: h.id === null ? LaptopIcon : ComputerIcon,
                    checked: h.id === home,
                    onSelect: () => changeHome(h.id),
                  }))}
                  title={t('create.chooseHome')}
                  trigger={({ open, toggle }) => (
                    <button
                      type="button"
                      className="kbn-ident__home"
                      disabled={saving || picker.loading}
                      aria-haspopup="menu"
                      aria-expanded={open}
                      onClick={toggle}
                    >
                      <Icon icon={home === null ? LaptopIcon : ComputerIcon} size={14} />
                      <span className="truncate" title={homeName}>
                        {t('create.livesOn', { host: homeName })}
                      </span>
                      <Icon icon={ArrowDown01Icon} size={12} />
                    </button>
                  )}
                />
                {choice && (
                  <>
                    <span className="kbn-ident__dot" aria-hidden>
                      ·
                    </span>
                    <AgentModelPicker
                      key={home}
                      hostId={home}
                      owner={name.trim() || t('create.namePlaceholder')}
                      value={choice}
                      onChange={setPicked}
                      side="bottom"
                      align="start"
                      className="kbn-ident__agent"
                    />
                  </>
                )}
              </div>
            </div>
          </div>

          <section className="k-group kbn-group">
            <header className="ui-sg-head ui-ss-head">
              <span>
                <h2>{t('create.role')}</h2>
              </span>
              <span className="k-head-actions">
                <BotTemplatePicker
                  home={home}
                  disabled={saving}
                  picker={picker}
                  current={{ name, handle: shownHandle, body: role }}
                />
              </span>
            </header>
            <BotTemplateNotice picker={picker} />
            <RoleEditor
              value={role}
              readOnly={saving || picker.loading}
              onChange={(text) => {
                setRole(text)
                markRoleEdited(true)
                picker.reset()
              }}
              foot={[t('create.roleSummary'), t('create.roleEvery')]}
            />
          </section>

          <header className="ui-sg-head kbn-res-head">
            <h2>{t('create.resources')}</h2>
            <p>{t('create.resourcesNote')}</p>
          </header>
          <div key={home} className="k-groups">
            <ResourceGroup label={t('create.space')}>
              <div className="k-row">
                <div className="ui-sg-row kbg-row">
                  <span className="kbg-row__lead" aria-hidden>
                    <Icon icon={FolderOpenIcon} size={16} />
                  </span>
                  <span className="ui-sg-label">
                    <b>
                      {name.trim()
                        ? t('create.spaceNamed', { name: name.trim() })
                        : t('create.spaceOwn')}
                    </b>
                    <small>{t('create.spaceAuto', { host: homeName })}</small>
                  </span>
                  <span className="ui-sg-control">
                    <span className="k-fact">{t('create.auto')}</span>
                  </span>
                </div>
              </div>
            </ResourceGroup>
            <ResourceGroup label={t('create.places')} count={places.length}>
              {places.map(grantRow)}
              <AddGrantRow
                home={home}
                grants={grants}
                targets={targets}
                servers={servers}
                tabs={['projects']}
                level={newLevel}
                label={t('grants.addProjects')}
                onAdd={(added) => setGrants((all) => mergeGrants(all, added))}
              />
            </ResourceGroup>
            <ResourceGroup
              label={t('create.ssh')}
              count={sshGrants.length}
              note={sshGrants.length === 0 ? t('create.sshNote') : undefined}
            >
              {sshGrants.map(grantRow)}
              <AddGrantRow
                home={home}
                grants={grants}
                targets={targets}
                servers={servers}
                tabs={['ssh']}
                label={t('grants.addSsh')}
                onAdd={(added) => setGrants((all) => mergeGrants(all, added))}
              />
            </ResourceGroup>
          </div>

          <footer className="kbn__foot">
            <span className="kbn__note">
              {problem ??
                t(
                  invitation?.asChair
                    ? 'rooms.chairNote'
                    : invitation
                      ? 'rooms.inviteNote'
                      : 'create.footNote',
                )}
            </span>
            <Button type="button" variant="secondary" disabled={saving} onClick={leave}>
              {t('create.cancel')}
            </Button>
            <Button
              type="submit"
              disabled={problem !== null}
              loading={saving}
              title={problem ?? undefined}
            >
              {t(
                invitation?.asChair
                  ? 'rooms.createAndContinue'
                  : invitation
                    ? 'rooms.createAndSelect'
                    : 'create.create',
              )}
            </Button>
          </footer>
        </form>
      </div>
    </div>
  )
}

/** One group of the resources: its head with a count, its card and a note under it. */
function ResourceGroup({
  label,
  count = 0,
  note,
  children,
}: {
  label: string
  count?: number
  note?: string
  children: ReactNode
}) {
  return (
    <section aria-label={label} className="k-group">
      <header className="ui-sg-head">
        <h2>
          {label}
          {count > 0 && <span className="k-num">· {count}</span>}
        </h2>
      </header>
      <GrantsCard>{children}</GrantsCard>
      {note && <GroupNote>{note}</GroupNote>}
    </section>
  )
}

/** A role's text on a card, with what it is for along its foot. */
export function RoleEditor({
  value,
  readOnly,
  onChange,
  onBlur,
  foot,
}: {
  value: string
  readOnly?: boolean
  onChange: (value: string) => void
  onBlur?: React.FocusEventHandler<HTMLTextAreaElement>
  foot: [string, string]
}) {
  const { t } = useTranslation('bots')
  return (
    <div className="ui-sg-card kbn-role">
      <textarea
        className="kbn-role__text"
        value={value}
        readOnly={readOnly}
        rows={6}
        maxLength={BOT_ROLE_CHARS}
        spellCheck={false}
        placeholder={t('create.rolePlaceholder')}
        aria-label={t('create.role')}
        onChange={(e) => onChange(e.target.value)}
        onBlur={onBlur}
      />
      <div className="kbn-role__foot">
        <span>{foot[0]}</span>
        <span>{foot[1]}</span>
      </div>
    </div>
  )
}
