import type { ReactNode } from 'react'
import { AlertCircleIcon } from '@hugeicons/core-free-icons'
import { HugeiconsIcon } from '@hugeicons/react'
import { Alert, AlertDescription } from '@renderer/components/ui/alert'

export function WorkspaceWarning({ children }: { children: ReactNode }) {
  return (
    <Alert variant="warning">
      <HugeiconsIcon icon={AlertCircleIcon} strokeWidth={1.9} aria-hidden />
      <AlertDescription>{children}</AlertDescription>
    </Alert>
  )
}
