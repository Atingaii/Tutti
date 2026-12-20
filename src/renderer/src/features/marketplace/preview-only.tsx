import { useTranslation } from 'react-i18next'
import type { Directory } from './public-directory'

export function PreviewOnly({
  origin,
  snapshot,
  query,
}: {
  origin: string
  snapshot: Directory | null
  query: string
}) {
  const { t } = useTranslation('marketplace')
  const rows = snapshot?.items.filter(
    (i) =>
      (origin === 'all' || i.official === (origin === 'official')) &&
      (i.kind === 'avatar-pack' || i.kind === 'agent') &&
      [i.name, i.description, i.handle]
        .join(' ')
        .toLowerCase()
        .includes(query.trim().toLowerCase()),
  )
  if (!rows?.length) return null
  return (
    <section className="mx-sec">
      <h2 className="text-heading font-medium">{t('multi.preview')}</h2>
      <p className="text-small text-secondary">
        {rows.some((i) => i.kind === 'avatar-pack') ? t('multi.packGuide') : t('multi.previewNote')}
      </p>
      <div className="mx-grid mt-3">
        {rows.map((i) => (
          <article key={i.id} className="rounded-xl border border-border bg-card p-3 text-ui">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <b className="break-words">{i.name}</b>
              <span className="text-small text-secondary">{i.version}</span>
            </div>
            <div className="mb-2 text-small text-secondary">
              {i.official ? 'Kettu' : '@' + i.handle} ·{' '}
              {i.kind === 'avatar-pack' ? t('multi.packs') : t('multi.agent')}
            </div>
            <p className="line-clamp-2">{i.description}</p>
          </article>
        ))}
      </div>
    </section>
  )
}
