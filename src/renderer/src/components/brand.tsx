import type { LockupLayout } from '@shared/brand'
import type { AppIcon } from '@shared/settings'
import { appIconUrl } from '@renderer/lib/app-icons'
import { productName, productIcon } from '@renderer/lib/product'
import { cn } from '@renderer/lib/utils'
import { useSettingsStore } from '@renderer/stores/settings-store'

function isWebRuntime(): boolean {
  return typeof window !== 'undefined' && window.tutti?.client === 'web'
}

export function BrandMark({ className }: { className?: string }) {
  return (
    <img
      alt=""
      src={productIcon}
      draggable={false}
      className={cn('inline-block shrink-0', className)}
    />
  )
}

/**
 * The app's icon, `size` px square. Decorative. Follows the user's selected desktop app icon
 * unless `icon` pins a specific variant (such as the official publisher mark).
 */
export function BrandIcon({
  size,
  icon,
  className,
}: {
  size: number
  icon?: AppIcon
  className?: string
}) {
  const chosen = useSettingsStore((s) => s.settings.appearance.appIcon)
  const effective = icon ?? (isWebRuntime() ? 'kettu' : chosen)
  return (
    <img
      alt=""
      src={appIconUrl(effective)}
      width={size}
      height={size}
      draggable={false}
      className={cn('shrink-0', className)}
    />
  )
}

/** The icon and the wordmark in their fixed proportions, sized by the wordmark's font size. */
export function BrandLockup({
  fontSize,
  layout = 'horizontal',
  className,
}: {
  fontSize: number
  layout?: LockupLayout
  className?: string
}) {
  return (
    <span
      className={cn(
        'inline-flex items-center gap-2 font-semibold text-primary',
        layout === 'vertical' && 'flex-col',
        className,
      )}
      style={{ fontSize }}
    >
      <img src={productIcon} width={fontSize} height={fontSize} alt="" />
      {productName}
    </span>
  )
}
