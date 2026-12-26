import { useState } from 'react'
import { Dialog } from '@base-ui/react/dialog'
import { useTranslation } from 'react-i18next'
import {
  CHART_HEIGHT,
  CHART_TYPES,
  CHART_WIDTH,
  SHEET_LIMITS,
  type SheetChart,
} from '@shared/artifact-sheet'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { editChart } from './chart-edit'

const SELECT =
  'h-(--button-height) rounded-lg border border-input bg-card px-2 text-control focus-ring'

export function ChartEditor({
  chart,
  onClose,
  onApply,
}: {
  chart: SheetChart
  onClose: () => void
  onApply: (next: SheetChart) => void
}) {
  const { t } = useTranslation('viewers')
  const [invalid, setInvalid] = useState(false)
  return (
    <Dialog.Root
      open
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
    >
      <Dialog.Portal>
        <Dialog.Backdrop className="fixed inset-0 z-50 bg-(--shell-scrim)" />
        <Dialog.Popup className="fixed top-1/2 left-1/2 z-50 max-h-[95%] w-sm max-w-[95%] -translate-1/2 overflow-auto rounded-xl border bg-card p-4 text-ui shadow-card">
          <Dialog.Title className="mb-3 font-semibold">{t('sheet.chart.edit')}</Dialog.Title>
          <form
            className="grid grid-cols-2 gap-3 [&>label]:grid [&>label]:min-w-0 [&>label]:gap-1"
            onChange={(event) => {
              if (invalid && editChart(chart, new FormData(event.currentTarget))) setInvalid(false)
            }}
            onSubmit={(event) => {
              event.preventDefault()
              const next = editChart(chart, new FormData(event.currentTarget))
              if (next) onApply(next)
              else setInvalid(true)
            }}
            onKeyDown={(event) => {
              if (
                event.key === 'Enter' &&
                (event.nativeEvent.isComposing || event.keyCode === 229)
              ) {
                event.preventDefault()
              }
              if (event.key !== 'Escape') event.stopPropagation()
            }}
          >
            <label className="col-span-full">
              {t('sheet.chart.title')}
              <Input name="title" defaultValue={chart.title} maxLength={SHEET_LIMITS.chartTitle} />
            </label>
            <label>
              {t('sheet.chart.type')}
              <select className={SELECT} name="type" defaultValue={chart.type}>
                {CHART_TYPES.map((type) => (
                  <option key={type} value={type}>
                    {t(`sheet.chart.${type}`)}
                  </option>
                ))}
              </select>
            </label>
            <label>
              {t('sheet.chart.by')}
              <select className={SELECT} name="by" defaultValue={chart.by ?? 'columns'}>
                <option value="columns">{t('sheet.chart.columns')}</option>
                <option value="rows">{t('sheet.chart.rows')}</option>
              </select>
            </label>
            <label>
              {t('sheet.chart.data')}
              <Input required name="data" defaultValue={chart.data} />
            </label>
            <label>
              {t('sheet.chart.at')}
              <Input required name="at" defaultValue={chart.at} />
            </label>
            {(['width', 'height'] as const).map((field) => (
              <label key={field}>
                {t(`sheet.chart.${field}`)}
                <Input
                  type="number"
                  name={field}
                  step="any"
                  min={SHEET_LIMITS.chartMinSize}
                  max={SHEET_LIMITS.chartSize}
                  defaultValue={chart[field] ?? (field === 'width' ? CHART_WIDTH : CHART_HEIGHT)}
                />
              </label>
            ))}
            <label className="col-span-full">
              {t('sheet.chart.legend')}
              <select
                className={SELECT}
                name="legend"
                defaultValue={chart.legend === undefined ? 'auto' : chart.legend ? 'on' : 'off'}
              >
                <option value="auto">{t('sheet.chart.auto')}</option>
                <option value="on">{t('sheet.chart.show')}</option>
                <option value="off">{t('sheet.chart.hide')}</option>
              </select>
            </label>
            {invalid && (
              <p role="alert" className="col-span-full text-destructive">
                {t('sheet.chart.invalid')}
              </p>
            )}
            <div className="col-span-full flex justify-end gap-2">
              <Button type="button" variant="ghost" onClick={onClose}>
                {t('sheet.chart.cancel')}
              </Button>
              <Button type="submit">{t('sheet.chart.apply')}</Button>
            </div>
          </form>
        </Dialog.Popup>
      </Dialog.Portal>
    </Dialog.Root>
  )
}
