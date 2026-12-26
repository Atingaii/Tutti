import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { toast } from '@renderer/components/ui/toast'

export function useCopyCardText() {
  const { t } = useTranslation('session')
  const [copied, setCopied] = useState(false)
  const copy = async (value: string) => {
    try {
      await navigator.clipboard.writeText(value)
      setCopied(true)
      setTimeout(() => setCopied(false), 1500)
    } catch {
      toast(t('genui.copyFailed'), undefined, { tone: 'warning' })
    }
  }
  return { copied, copy }
}
