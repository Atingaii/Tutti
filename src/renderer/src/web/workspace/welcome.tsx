import { ComputerUpdateNotice } from './computer-update'
import { lazy, Suspense, useEffect, useRef, useState } from 'react'
import {
  Add01Icon,
  ComputerIcon,
  PencilEdit02Icon,
  Settings01Icon,
  SidebarLeftIcon,
  UserIcon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { matchesShortcutEvent } from '@shared/shortcuts'
import { AppShell, Icon } from '@renderer/components/affect/app-shell'
import { ChatComposer } from '@renderer/components/affect/chat-composer'
import { ProfileMenu } from '@renderer/components/affect/profile-menu'
import { Button } from '@renderer/components/ui/button'
import { Spinner } from '@renderer/components/ui/spinner'
import { StartStyles } from '@renderer/features/session/composer/affect-styles'
import {
  NEW_SESSION_DRAFT,
  readDraft,
  writeDraft,
} from '@renderer/features/session/composer/drafts'
import { useNarrowWindow } from '@renderer/features/shell/narrow'
import { SHEET } from '@renderer/features/shell/sheet'
import { TITLE_BUTTON } from '@renderer/features/shell/title-button'
import { PAGE_ICON } from '@renderer/features/sidebar/page-icons'
import { isMod } from '@renderer/lib/platform'
import { useSettingsStore } from '@renderer/stores/settings-store'
import {
  currentShortcut,
  isShortcutRecordingActive,
  useFormattedShortcut,
} from '@renderer/lib/shortcuts'
import { openSettings, useViewStore } from '@renderer/stores/view'
import { openWorkspaceSettings } from '@renderer/stores/workspace'

const SettingsPage = lazy(() => import('@renderer/features/settings/settings-page'))

/** The new session surface before there is a host to supply projects, agents or tools. */
export function WorkspaceWelcome({
  email,
  displayName,
  avatarUrl,
  empty,
  busy,
  message,
  enroll,
  retry,
}: {
  email: string
  displayName?: string
  avatarUrl?: string
  empty: boolean
  busy: boolean
  message: string
  enroll(): void
  retry?: () => void
}) {
  const { t } = useTranslation('web')
  const { t: sidebar } = useTranslation('sidebar')
  const { t: session } = useTranslation('session')
  const { t: common } = useTranslation('common')
  const { t: usage } = useTranslation('usage')
  const [collapsed, setCollapsed] = useState(false)
  const [drawer, setDrawer] = useState(false)
  const narrow = useNarrowWindow()
  const field = useRef<HTMLTextAreaElement>(null)
  const hideAccount = useSettingsStore((s) => s.settings.privacy.hideAccount)
  const avatar = hideAccount ? undefined : avatarUrl
  const sendKey = useSettingsStore((s) => s.settings.general.sendKey)
  const preferencesOpen = useViewStore((s) => s.settings.open)
  const shortcut = useFormattedShortcut('settings')
  const showSettings = () => {
    setDrawer(false)
    openSettings()
  }
  useEffect(() => {
    const keydown = (event: KeyboardEvent) => {
      if (
        event.defaultPrevented ||
        event.isComposing ||
        isShortcutRecordingActive() ||
        !matchesShortcutEvent(event, currentShortcut('settings'), window.tutti.platform)
      )
        return
      event.preventDefault()
      if (!document.querySelector('[role="dialog"],[role="alertdialog"]')) showSettings()
    }
    window.addEventListener('keydown', keydown)
    return () => window.removeEventListener('keydown', keydown)
  }, [])
  const action = retry ?? (empty ? enroll : openWorkspaceSettings)
  const label = retry
    ? common('actions.retry')
    : t(empty ? 'workspace.computers.add' : 'workspace.computers.title')
  const computers = t('workspace.computers.title')
  const account = t('workspace.account.title')
  const start = sidebar('nav.newSession')
  const prompt = session('newSession.describeTask')
  return (
    <div className="fixed inset-0 bg-sidebar">
      <AppShell
        className="tutti-frame"
        chrome="mac"
        lights={false}
        workspacePlacement="none"
        header={false}
        sideCards={false}
        footCards={<ComputerUpdateNotice />}
        nav={[
          { label: start, icon: PencilEdit02Icon },
          { label: sidebar('nav.overview'), icon: PAGE_ICON.overview },
          { label: sidebar('nav.artifacts'), icon: PAGE_ICON.artifacts },
          { label: sidebar('nav.routines'), icon: PAGE_ICON.routines },
          { label: usage('nav.usage'), icon: PAGE_ICON.usage },
        ]}
        active={start}
        onNavigate={(page) => (page === start ? field.current?.focus() : action())}
        onSearch={action}
        groups={[{ label: sidebar('nav.projects'), items: [], empty: sidebar('nav.empty') }]}
        sidebarActions={<></>}
        labels={{
          openSidebar: sidebar('nav.openSidebar'),
          resize: sidebar('nav.resize'),
          menu: sidebar('nav.label'),
          account,
        }}
        corner={
          <button
            type="button"
            className={TITLE_BUTTON}
            data-sidebar-toggle=""
            aria-label={sidebar('nav.label')}
            aria-expanded={narrow ? drawer : !collapsed}
            onClick={() => (narrow ? setDrawer(!drawer) : setCollapsed(!collapsed))}
          >
            <Icon icon={SidebarLeftIcon} size={16} />
          </button>
        }
        collapsed={collapsed}
        onCollapsedChange={setCollapsed}
        drawer={drawer}
        onDrawerChange={setDrawer}
        user={{
          name: hideAccount ? '•'.repeat(8) : displayName || email,
          avatar,
          mark: avatar ? undefined : (
            <span className="ui-as-user__initials">
              <Icon icon={UserIcon} size={12} />
            </span>
          ),
        }}
        userMenu={(close) => (
          <ProfileMenu
            name={hideAccount ? account : displayName || account}
            avatar={avatar ? <img src={avatar} alt="" draggable={false} /> : undefined}
            userLabel={account}
            onUser={() => {
              close()
              openWorkspaceSettings()
            }}
            email={hideAccount ? '•'.repeat(8) : email}
            labels={{ menu: sidebar('account.menuLabel') }}
            items={[
              {
                id: 'workspace',
                label: computers,
                icon: <Icon icon={ComputerIcon} size={16} />,
                onSelect: () => {
                  close()
                  openWorkspaceSettings()
                },
              },
              {
                id: 'settings',
                label: sidebar('account.settings'),
                icon: <Icon icon={Settings01Icon} size={16} />,
                shortcut,
                onSelect: () => {
                  close()
                  showSettings()
                },
              },
            ]}
          />
        )}
        userAction={{
          label: sidebar('account.settings'),
          icon: Settings01Icon,
          onClick: showSettings,
        }}
      >
        <main className={`${SHEET} flex h-full flex-col overflow-y-auto`}>
          <section className="ui-as-start tutti-start" data-phase="start">
            <StartStyles />
            <h1 className="ui-as-start__title">{session('newSession.greeting.first')}</h1>
            <div
              className="ui-as-start__composer tutti-composer [&_button[aria-haspopup=menu]:disabled]:hidden!"
              data-composer=""
              data-variant="new"
            >
              <ChatComposer
                models={[]}
                foot={null}
                folders={[]}
                apps={[]}
                voice={false}
                approvalModes={[]}
                addSections={[]}
                addDisabled={message}
                labels={{ add: message }}
                onFieldFocus={() => field.current?.focus()}
                field={
                  <textarea
                    ref={field}
                    className="ui-ccc__message"
                    rows={3}
                    aria-label={prompt}
                    placeholder={prompt}
                    dir="auto"
                    defaultValue={readDraft(NEW_SESSION_DRAFT)}
                    onChange={(event) => writeDraft(NEW_SESSION_DRAFT, event.target.value)}
                    onKeyDown={(event) => {
                      if (
                        event.key !== 'Enter' ||
                        event.shiftKey ||
                        (sendKey === 'mod-enter' && !isMod(event)) ||
                        event.nativeEvent.isComposing ||
                        event.keyCode === 229
                      )
                        return
                      event.preventDefault()
                      if (!busy) action()
                    }}
                  />
                }
                send={
                  <Button
                    className="bg-(image:--primary-gradient)! px-3! text-(--primary-foreground)! hover:bg-(image:--primary-gradient-hover)!"
                    size="sm"
                    disabled={busy}
                    onClick={action}
                  >
                    {busy ? (
                      <Spinner />
                    ) : (
                      <Icon icon={empty ? Add01Icon : ComputerIcon} size={15} />
                    )}
                    {busy ? t('workspace.computers.connecting') : label}
                  </Button>
                }
              />
              <p
                className={busy ? 'sr-only' : 'mt-3 text-center text-control text-secondary'}
                role="status"
              >
                {message}
              </p>
            </div>
          </section>
        </main>
      </AppShell>
      {preferencesOpen && (
        <Suspense
          fallback={
            <div
              className="fixed inset-0 grid place-items-center bg-background/80"
              role="status"
              aria-label={sidebar('account.settings')}
            >
              <Spinner />
            </div>
          }
        >
          <SettingsPage clientOnly />
        </Suspense>
      )}
    </div>
  )
}
