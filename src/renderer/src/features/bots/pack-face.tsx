import { lazy, Suspense, useRef, type ReactNode } from 'react'
import type { AvatarPackState, InstalledAvatarPack } from '@shared/avatar-packs'
import type { AvatarRig } from '@shared/avatar-rig'
import { useInView } from '@renderer/features/artifacts/use-in-view'
import { usePrefersReducedMotion } from '@renderer/stores/settings'

type MotionSource =
  | { kind: 'saved'; botId: string; file: string; sprites?: readonly string[] }
  | { kind: 'installed'; hostId: string | null; pack: InstalledAvatarPack; rig: AvatarRig }
  | { kind: 'sample'; rig: AvatarRig; assets: Readonly<Record<string, string>> }

export interface FaceProps {
  source: MotionSource
  name: string
  state: AvatarPackState
  rests: boolean
  children: ReactNode
}

// Keep the image in place during a cold load, including a tab open across a Web update.
const MovingFace = lazy(() =>
  import('./moving-face').catch(() => ({ default: ({ children }: FaceProps) => <>{children}</> })),
)

function VisibleFace(props: FaceProps) {
  const ref = useRef<HTMLSpanElement>(null)
  const visible = useInView(ref)
  const enabled = !usePrefersReducedMotion()
  return (
    <span ref={ref} className="block size-full">
      {enabled && visible ? (
        <Suspense fallback={props.children}>
          <MovingFace {...props} />
        </Suspense>
      ) : (
        props.children
      )}
    </span>
  )
}

export function PackFace({
  source,
  ...props
}: Omit<FaceProps, 'source'> & { source?: MotionSource }) {
  return source ? <VisibleFace {...props} source={source} /> : props.children
}
