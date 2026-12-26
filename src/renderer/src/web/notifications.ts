// The web client's notifications: what the host would notify its own window about, shown by the
// browser while this page is open and not in front, by this browser's own choices. Browsers give
// them only on https and localhost. A page in the background that the host reaches by Web Push
// leaves them to the push (push.ts), which also reaches it closed.

import type { PushClick } from './push-store'
import { ATTENTION_SETTING, attentionTarget, attentionText } from '@shared/attention'
import { resolveTestNotificationSound } from '@shared/notification-sounds'
import type { AppCommand } from '@shared/ipc'
import type { HostAttention } from '@shared/remote/host-admin'
import type { SettingsFile } from '@shared/settings'
import { playWebNotificationSound } from '@renderer/lib/notification-sound'

/** The browser's notifications, as far as they are used here. */
export type BrowserNotifications = Pick<typeof Notification, 'permission' | 'requestPermission'> &
  (new (title: string, options?: NotificationOptions) => Pick<Notification, 'onclick' | 'close'>)

export interface WebNotifyDeps {
  /** Null where the browser gives none, as on plain http. */
  notifications: BrowserNotifications | null
  settings(): SettingsFile
  /** Whether this page is in front: shown and focused. */
  inFront(): boolean
  clickHost?: string | null
  /** Brings the page forward and runs what a click opens. */
  open(command: AppCommand): void
  /** Whether the host pushes this one to this browser instead. */
  pushed?(attention: HostAttention): boolean
}

/** This browser's notifications here: none outside https and localhost. */
export function browserNotifications(): BrowserNotifications | null {
  return window.isSecureContext && 'Notification' in window ? Notification : null
}

/** Why the browser shows no notifications here, if it shows none. */
export function notificationsProblem(
  notifications: BrowserNotifications | null,
): 'insecure' | 'denied' | null {
  if (!notifications) return 'insecure'
  return notifications.permission === 'denied' ? 'denied' : null
}

/** Shows what needs the user when this browser allows it, its switch is on and the page is away. */
export async function notifyAttention(
  attention: HostAttention,
  deps: WebNotifyDeps,
): Promise<boolean> {
  const target = attentionTarget(attention)
  const { notifications } = deps
  if (!target || !notifications || notifications.permission !== 'granted') return false
  const settings = deps.settings()
  if (!settings.notifications[ATTENTION_SETTING[attention.kind]]) return false
  if (deps.inFront() || deps.pushed?.(attention)) return false
  const { title, body } = attentionText(attention)
  const host = deps.clickHost
  const options = { body, tag: host ? host + '/' + target.key : target.key, silent: true }
  if (host) {
    const click: PushClick = { type: 'kettu-notification-click', host, command: target.command }
    if (await showThroughWorker(title, { ...options, data: click })) return true
  }
  try {
    const shown = new notifications(title, options)
    shown.onclick = () => {
      shown.close()
      deps.open(target.command)
    }
    return true
  } catch {
    return false
  }
}

// Safari on iPhone and iPad only supports notifications delivered by the worker.
async function showThroughWorker(title: string, options: NotificationOptions): Promise<boolean> {
  try {
    const registration = await navigator.serviceWorker?.getRegistration()
    if (!registration) return false
    await registration.showNotification(title, options)
    return true
  } catch {
    return false
  }
}

/** Settings > Notifications' sample: asks the browser the first time, then shows it. */
export async function notifyTest(
  deps: Pick<WebNotifyDeps, 'notifications' | 'settings'>,
  text: { title: string; body: string },
): Promise<boolean> {
  const { notifications } = deps
  if (!notifications) return false
  const permission =
    notifications.permission === 'default'
      ? await notifications.requestPermission()
      : notifications.permission
  if (permission !== 'granted') return false
  const preset = resolveTestNotificationSound(deps.settings().notifications)
  if (preset) void playWebNotificationSound(preset)
  const options = { body: text.body, silent: true }
  if (await showThroughWorker(text.title, options)) return true
  try {
    new notifications(text.title, options)
    return true
  } catch {
    return false
  }
}
