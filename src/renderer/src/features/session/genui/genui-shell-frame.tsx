import { useLayoutEffect, useRef, useState, type RefObject } from 'react'
import { useTranslation } from 'react-i18next'
import { SANDBOX_FRAME_PATHS } from '@shared/artifact-policy'
import { hasNestedFrame } from '@shared/genui'
import { randomId } from '@shared/random-id'

interface Props {
  title: string
  className?: string
  card: string
  height: number
  frameRef: RefObject<HTMLIFrameElement | null>
  onLoad(): void
  onStop?(): void
}

// A srcdoc inherits the site's script policy. Reuse the viewer shell so a card
// can run offline without changing that policy or receiving a filesystem port.
export function GenUiShellFrame({
  title,
  className,
  card,
  height,
  frameRef,
  onLoad,
  onStop,
}: Props) {
  const { t } = useTranslation('session')
  const [failed, setFailed] = useState<string | null>(null)
  const callbacks = useRef({ onLoad, onStop })
  useLayoutEffect(() => {
    callbacks.current = { onLoad, onStop }
  })
  const unavailable = card === failed
  useLayoutEffect(() => {
    const frame = frameRef.current
    if (!frame || unavailable) return
    const nonce = randomId()
    let delivered = false
    let stopped = false
    function stop(): void {
      if (stopped) return
      stopped = true
      setFailed(card)
      callbacks.current.onStop?.()
    }
    if (hasNestedFrame(card)) {
      stop()
      return
    }
    const deadline = window.setTimeout(stop, 10_000)
    const receive = (event: MessageEvent) => {
      const target = frame.contentWindow
      if (stopped || delivered || !target || event.source !== target || event.origin !== 'null')
        return
      if (event.data?.kettuSandbox !== 'ready' || event.data.nonce !== nonce) return
      delivered = true
      window.clearTimeout(deadline)
      target.postMessage({ kettuSandbox: 'render', nonce, html: card }, '*')
    }
    const loaded = () => {
      if (delivered && !stopped) callbacks.current.onLoad()
    }
    window.addEventListener('message', receive)
    frame.addEventListener('load', loaded)
    frame.addEventListener('error', stop)
    frame.src = `${SANDBOX_FRAME_PATHS.viewer}#${nonce}`
    return () => {
      stopped = true
      window.clearTimeout(deadline)
      window.removeEventListener('message', receive)
      frame.removeEventListener('load', loaded)
      frame.removeEventListener('error', stop)
    }
  }, [card, frameRef, unavailable])
  if (unavailable) return <p role="alert">{t('cards.app.failed')}</p>
  return (
    <iframe
      ref={frameRef}
      title={title}
      className={className}
      sandbox="allow-scripts"
      allow=""
      referrerPolicy="no-referrer"
      style={{ height: `${height}px` }}
    />
  )
}
