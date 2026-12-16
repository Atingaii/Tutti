import { useState } from 'react'
import {
  Activity01Icon,
  Alert02Icon,
  ArrowRight01Icon,
  CheckmarkCircle02Icon,
  ComputerIcon,
  Megaphone01Icon,
  Ticket01Icon,
  UserGroupIcon,
  Wrench01Icon,
} from '@hugeicons/core-free-icons'
import { Badge } from '@renderer/components/ui/badge'
import { Button } from '@renderer/components/ui/button'
import { Glyph } from './console-controls'
import { copy as c } from './management'
import {
  actionToneOf,
  buildActivityBuckets,
  buildAttentionQueue,
  buildPlatformSummary,
  buildRegistrationTrend,
  clientIconOf,
  copyLabel,
  displayNameOf,
  fmt,
  formatDate,
  formatRelative,
  isDeviceWaiting,
  registrationLabel,
  resolveEntityLabel,
  type DrillTarget,
  type EntityMaps,
  type Overview,
  type TrendWindow,
} from './admin-model'
import { MemberAvatar } from './admin-sections'

const TREND_RANGES: readonly TrendWindow[] = [7, 14, 30]

export function AdminOverview({
  data,
  now,
  maps,
  showReview,
  onDrill,
}: {
  data: Overview
  now: number
  maps: EntityMaps
  showReview: boolean
  onDrill: (target: DrillTarget) => void
}) {
  const [trendWindow, setTrendWindow] = useState<TrendWindow>(14)
  const [hoveredDay, setHoveredDay] = useState<number | null>(null)

  const adminCount = data.users.filter((u) => !u.disabled && u.role === 'admin').length
  const activity = buildActivityBuckets(data.users, now)
  const activeRate =
    activity.enabledTotal > 0 ? Math.round((activity.active7d / activity.enabledTotal) * 100) : 0

  const activeDevices = data.devices.filter((d) => !d.revoked)
  const onlineDevices = activeDevices.filter((d) => d.online).length
  const offlineDevices = activeDevices.filter((d) => !d.online).length
  const waitingDevices = activeDevices.filter(isDeviceWaiting).length
  const revokedDevices = data.devices.length - activeDevices.length

  const attention = buildAttentionQueue(data, now, showReview)
  const attentionTotal = attention.reduce((sum, item) => sum + item.count, 0)
  const trend = buildRegistrationTrend(data.users, now, trendWindow)
  const recentRegistrations7d = trend.days.slice(-7).reduce((sum, day) => sum + day.count, 0)
  const platforms = buildPlatformSummary(data.versions)
  const recentEvents = data.events.slice(0, 8)
  const focusedDay = hoveredDay !== null ? (trend.days[hoveredDay] ?? null) : null

  const regVariant =
    data.policy.registration === 'open'
      ? 'success'
      : data.policy.registration === 'invite'
        ? 'info'
        : 'warning'

  return (
    <div className="space-y-5">
      <div className="console-posture">
        <div className="flex flex-wrap items-center gap-2">
          <Badge variant={regVariant}>
            {fmt(c.postureRegistration, { mode: registrationLabel(data.policy.registration) })}
          </Badge>
          {(data.policy.registration === 'invite' || data.invites > 0) && (
            <Badge variant="neutral">
              <Glyph icon={Ticket01Icon} size={11} />
              {fmt(c.postureInvites, { count: data.invites })}
            </Badge>
          )}
          {data.policy.maintenance && (
            <Badge variant="warning">
              <Glyph icon={Wrench01Icon} size={11} />
              {c.postureMaintenance}
            </Badge>
          )}
          {data.policy.announcement.trim() && (
            <Badge variant="info">
              <Glyph icon={Megaphone01Icon} size={11} />
              {c.postureAnnouncement}
            </Badge>
          )}
        </div>
        <Button type="button" variant="ghost" size="xs" onClick={() => onDrill({ page: 'policy' })}>
          {c.managePolicy}
          <Glyph icon={ArrowRight01Icon} size={13} />
        </Button>
      </div>

      <section
        aria-label={c.overview}
        className="grid grid-cols-2 gap-2.5 sm:gap-3.5 lg:grid-cols-4"
      >
        <button
          type="button"
          className="console-kpi"
          onClick={() => onDrill({ page: 'users', filter: 'all' })}
        >
          <span className="console-kpi__head">
            <span className="console-kpi__label">
              <Glyph icon={UserGroupIcon} size={15} />
              {c.total}
            </span>
            <span className="console-kpi__arrow">
              <Glyph icon={ArrowRight01Icon} size={14} />
            </span>
          </span>
          <strong className="console-kpi__value">{data.users.length}</strong>
          <span className="console-kpi__meta">
            {fmt(c.kpiRegisteredSub, { recent: recentRegistrations7d, admins: adminCount })}
          </span>
        </button>

        <button
          type="button"
          className="console-kpi"
          onClick={() => onDrill({ page: 'users', filter: 'active7d' })}
        >
          <span className="console-kpi__head">
            <span className="console-kpi__label">
              <Glyph icon={Activity01Icon} size={15} />
              {c.kpiActive7d}
            </span>
            <span className="console-kpi__arrow">
              <Glyph icon={ArrowRight01Icon} size={14} />
            </span>
          </span>
          <span className="flex items-baseline gap-2">
            <strong className="console-kpi__value">{activity.active7d}</strong>
            {activity.enabledTotal > 0 && (
              <span
                className="text-small text-secondary tabular-nums"
                title={fmt(c.kpiActiveRate, { rate: activeRate })}
              >
                {activeRate}%
              </span>
            )}
          </span>
          <span className="console-kpi__meta">
            {fmt(c.kpiActiveSub, { day: activity.active24h, month: activity.active30d })}
          </span>
        </button>

        <button
          type="button"
          className="console-kpi"
          onClick={() => onDrill({ page: 'devices', filter: 'connected' })}
        >
          <span className="console-kpi__head">
            <span className="console-kpi__label">
              <Glyph icon={ComputerIcon} size={15} />
              {c.online}
            </span>
            <span className="console-kpi__arrow">
              <Glyph icon={ArrowRight01Icon} size={14} />
            </span>
          </span>
          <span className="flex items-baseline gap-2">
            <strong className="console-kpi__value flex items-center gap-2">
              <span
                className={`size-2 rounded-full ${
                  onlineDevices > 0 ? 'bg-success' : 'bg-(--text-disabled)'
                }`}
              />
              {onlineDevices}
            </strong>
            <span className="text-small text-tertiary tabular-nums">/ {activeDevices.length}</span>
          </span>
          <span className="console-kpi__meta">
            {activeDevices.length === 0
              ? c.kpiNoComputers
              : offlineDevices === 0 && waitingDevices === 0
                ? c.kpiOnlineAllGood
                : fmt(c.kpiOnlineSub, { offline: offlineDevices, waiting: waitingDevices })}
          </span>
        </button>

        <button
          type="button"
          className="console-kpi"
          data-tone={attentionTotal > 0 ? 'warning' : 'ok'}
          aria-controls="admin-attention"
          onClick={() => {
            const panel = document.getElementById('admin-attention')
            panel?.scrollIntoView({ block: 'center' })
            panel?.focus({ preventScroll: true })
          }}
        >
          <span className="console-kpi__head">
            <span className="console-kpi__label">
              <Glyph icon={attentionTotal > 0 ? Alert02Icon : CheckmarkCircle02Icon} size={15} />
              {c.kpiAttention}
            </span>
            <span className="console-kpi__arrow">
              <Glyph icon={ArrowRight01Icon} size={14} />
            </span>
          </span>
          <strong
            className={`console-kpi__value ${attentionTotal > 0 ? 'text-warning' : 'text-success'}`}
          >
            {attentionTotal}
          </strong>
          <span className="console-kpi__meta">
            {attentionTotal > 0
              ? fmt(c.kpiAttentionSub, { count: attention.length })
              : c.kpiAttentionClear}
          </span>
        </button>
      </section>

      <section className="grid grid-cols-1 gap-4 lg:grid-cols-12">
        <div className="console-card flex flex-col justify-between p-5 lg:col-span-7">
          <div>
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div>
                <h2 className="text-subheading font-semibold text-primary">{c.trendTitle}</h2>
                <p className="mt-0.5 text-small text-secondary tabular-nums">
                  {focusedDay
                    ? `${focusedDay.fullLabel} · ${fmt(c.trendTotal, { count: focusedDay.count })}`
                    : c.trendSubtitle}
                </p>
              </div>
              <div className="console-segment" role="group" aria-label={c.trendTitle}>
                {TREND_RANGES.map((days) => (
                  <button
                    key={days}
                    type="button"
                    aria-pressed={trendWindow === days}
                    className="console-segment__btn"
                    onClick={() => {
                      setTrendWindow(days)
                      setHoveredDay(null)
                    }}
                  >
                    {days === 7 ? c.range7d : days === 14 ? c.range14d : c.range30d}
                  </button>
                ))}
              </div>
            </div>

            <div className="mt-3 flex flex-wrap items-baseline justify-between gap-2 text-small">
              <span className="font-medium text-primary tabular-nums">
                {fmt(c.trendTotal, { count: trend.total })}
              </span>
              {trend.peak && (
                <span className="text-secondary tabular-nums">
                  {fmt(c.trendPeak, { count: trend.peak.count, day: trend.peak.shortLabel })}
                </span>
              )}
            </div>

            {trend.total === 0 ? (
              <div className="mt-4 flex h-36 items-center justify-center rounded-xl border border-dashed border-(--border-subtle) text-small text-secondary">
                {fmt(c.trendEmpty, { days: trendWindow })}
              </div>
            ) : (
              <div className="mt-4">
                <div className="console-trend-plot" onMouseLeave={() => setHoveredDay(null)}>
                  <span className="console-trend-axis" aria-hidden="true">
                    {trend.max}
                  </span>
                  <div className="console-trend-bars">
                    {trend.days.map((day, idx) => {
                      const ratio = trend.max > 0 ? day.count / trend.max : 0
                      const heightPct = day.count > 0 ? Math.max(8, Math.round(ratio * 100)) : 0
                      return (
                        <button
                          key={day.start}
                          type="button"
                          className="console-trend-col"
                          data-active={hoveredDay === idx || undefined}
                          aria-label={`${day.fullLabel}: ${day.count}`}
                          title={`${day.fullLabel} · ${day.count}`}
                          onMouseEnter={() => setHoveredDay(idx)}
                          onFocus={() => setHoveredDay(idx)}
                          onBlur={() => setHoveredDay((curr) => (curr === idx ? null : curr))}
                        >
                          <span
                            className="console-trend-bar"
                            data-empty={day.count === 0 || undefined}
                            style={{ height: day.count > 0 ? `${heightPct}%` : '3px' }}
                          />
                        </button>
                      )
                    })}
                  </div>
                </div>
                <div className="mt-1.5 flex items-center justify-between pl-7 text-caption text-tertiary tabular-nums">
                  <span>{trend.days[0]?.shortLabel}</span>
                  <span>{trend.days[Math.floor(trend.days.length / 2)]?.shortLabel}</span>
                  <span>{trend.days[trend.days.length - 1]?.shortLabel}</span>
                </div>
              </div>
            )}

            {trend.missingCreated > 0 && (
              <p className="mt-2 text-caption text-tertiary">
                {fmt(c.trendMissing, { count: trend.missingCreated })}
              </p>
            )}
          </div>

          <div className="mt-5 border-t border-(--border-subtle) pt-4">
            <div className="flex items-center justify-between gap-2 text-small">
              <span className="font-medium text-primary">{c.activityBreakdown}</span>
              <span className="text-tertiary tabular-nums">
                {fmt(c.accountsCount, { count: activity.enabledTotal })}
              </span>
            </div>
            <div className="console-stack-bar mt-2.5" aria-hidden="true">
              {activity.enabledTotal > 0 ? (
                <>
                  {activity.within24h > 0 && (
                    <span className="bg-success" style={{ flexGrow: activity.within24h }} />
                  )}
                  {activity.days2to7 > 0 && (
                    <span className="bg-control-on" style={{ flexGrow: activity.days2to7 }} />
                  )}
                  {activity.days8to30 > 0 && (
                    <span className="bg-info" style={{ flexGrow: activity.days8to30 }} />
                  )}
                  {activity.unknown > 0 && (
                    <span className="bg-subtle" style={{ flexGrow: activity.unknown }} />
                  )}
                  {activity.dormant > 0 && (
                    <span className="bg-(--border-strong)" style={{ flexGrow: activity.dormant }} />
                  )}
                </>
              ) : (
                <span className="bg-subtle" style={{ flexGrow: 1 }} />
              )}
            </div>
            <div className="mt-2.5 flex flex-wrap gap-x-4 gap-y-1.5 text-caption text-secondary tabular-nums">
              <span className="inline-flex items-center gap-1.5">
                <span className="size-2 rounded-full bg-success" />
                {c.activity24h} · <strong className="text-primary">{activity.within24h}</strong>
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="size-2 rounded-full bg-control-on" />
                {c.activity7d} · <strong className="text-primary">{activity.days2to7}</strong>
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="size-2 rounded-full bg-info" />
                {c.activity30d} · <strong className="text-primary">{activity.days8to30}</strong>
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="size-2 rounded-full bg-(--border-strong)" />
                {c.activityDormant} · <strong className="text-primary">{activity.dormant}</strong>
              </span>{' '}
              {activity.unknown > 0 && (
                <span>
                  {c.unknown} · <strong className="text-primary">{activity.unknown}</strong>
                </span>
              )}
            </div>
          </div>
        </div>

        <div
          id="admin-attention"
          tabIndex={-1}
          className="console-card flex flex-col p-5 lg:col-span-5 focus-visible:ring-2 focus-visible:ring-(--focus)"
        >
          <div className="flex items-center justify-between gap-2">
            <h2 className="text-subheading font-semibold text-primary">{c.attentionTitle}</h2>
            <Badge variant={attentionTotal > 0 ? 'warning' : 'success'}>{attentionTotal}</Badge>
          </div>
          {attention.length === 0 ? (
            <div className="flex flex-1 flex-col items-center justify-center gap-2 py-10 text-center">
              <span className="grid size-10 place-items-center rounded-xl bg-success-tint text-success">
                <Glyph icon={CheckmarkCircle02Icon} size={20} />
              </span>
              <p className="font-medium text-primary">{c.attentionEmptyTitle}</p>
              <p className="max-w-xs text-small text-secondary">{c.attentionEmptyBody}</p>
            </div>
          ) : (
            <div className="mt-3 flex-1 divide-y divide-(--border-subtle)">
              {attention.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  className="console-queue-row"
                  onClick={() => onDrill(item.target)}
                >
                  <span
                    className={`mt-1 size-2 shrink-0 rounded-full ${
                      item.tone === 'danger'
                        ? 'bg-danger'
                        : item.tone === 'warning'
                          ? 'bg-warning'
                          : item.tone === 'info'
                            ? 'bg-control-on'
                            : 'bg-(--text-disabled)'
                    }`}
                  />
                  <span className="min-w-0 flex-1 text-left">
                    <span className="block font-medium text-primary">{item.label}</span>
                    <span className="block text-caption text-secondary">{item.hint}</span>
                  </span>
                  <span className="flex shrink-0 items-center gap-1.5 tabular-nums">
                    <Badge variant={item.tone === 'danger' ? 'error' : item.tone}>
                      {item.count}
                    </Badge>
                    <Glyph icon={ArrowRight01Icon} size={14} />
                  </span>
                </button>
              ))}
            </div>
          )}
        </div>
      </section>

      <section className="grid grid-cols-1 gap-4 lg:grid-cols-12">
        <div className="console-card flex flex-col justify-between gap-5 p-5 lg:col-span-5">
          <div>
            <div className="flex items-center justify-between gap-2">
              <h2 className="text-subheading font-semibold text-primary">{c.fleetTitle}</h2>
              <span className="text-caption text-tertiary tabular-nums">{data.devices.length}</span>
            </div>
            <p className="mt-0.5 text-small text-secondary">{c.fleetStatus}</p>

            <div className="console-stack-bar mt-3" aria-hidden="true">
              {data.devices.length > 0 ? (
                <>
                  {onlineDevices > 0 && (
                    <span className="bg-success" style={{ flexGrow: onlineDevices }} />
                  )}
                  {offlineDevices > 0 && (
                    <span className="bg-(--border-strong)" style={{ flexGrow: offlineDevices }} />
                  )}
                  {revokedDevices > 0 && (
                    <span className="bg-danger" style={{ flexGrow: revokedDevices }} />
                  )}
                </>
              ) : (
                <span className="bg-subtle" style={{ flexGrow: 1 }} />
              )}
            </div>

            <div className="mt-3 grid grid-cols-2 gap-2">
              <button
                type="button"
                className="console-stat-pill"
                onClick={() => onDrill({ page: 'devices', filter: 'connected' })}
              >
                <span className="inline-flex items-center gap-1.5 text-secondary">
                  <span className="size-2 rounded-full bg-success" />
                  {c.connected}
                </span>
                <strong className="text-primary tabular-nums">{onlineDevices}</strong>
              </button>
              <button
                type="button"
                className="console-stat-pill"
                onClick={() => onDrill({ page: 'devices', filter: 'offline' })}
              >
                <span className="inline-flex items-center gap-1.5 text-secondary">
                  <span className="size-2 rounded-full bg-(--text-disabled)" />
                  {c.offline}
                </span>
                <strong className="text-primary tabular-nums">{offlineDevices}</strong>
              </button>
              <button
                type="button"
                className="console-stat-pill"
                onClick={() => onDrill({ page: 'devices', filter: 'waiting' })}
              >
                <span className="inline-flex items-center gap-1.5 text-secondary">
                  <span className="size-2 rounded-full bg-warning" />
                  {c.waiting}
                </span>
                <strong className="text-primary tabular-nums">{waitingDevices}</strong>
              </button>
              <button
                type="button"
                className="console-stat-pill"
                onClick={() => onDrill({ page: 'devices', filter: 'revoked' })}
              >
                <span className="inline-flex items-center gap-1.5 text-secondary">
                  <span className="size-2 rounded-full bg-danger" />
                  {c.revoked}
                </span>
                <strong className="text-primary tabular-nums">{revokedDevices}</strong>
              </button>
            </div>
          </div>

          <div className="border-t border-(--border-subtle) pt-4">
            <div className="flex items-center justify-between gap-2">
              <h3 className="text-small font-medium text-primary">{c.fleetClients}</h3>
              <Button
                type="button"
                variant="ghost"
                size="xs"
                onClick={() => onDrill({ page: 'version' })}
              >
                {c.viewAllVersions}
                <Glyph icon={ArrowRight01Icon} size={13} />
              </Button>
            </div>
            {platforms.length === 0 ? (
              <p className="mt-2 text-small text-secondary">{c.fleetClientsEmpty}</p>
            ) : (
              <div className="mt-3 space-y-2.5">
                {platforms.map((platform) => (
                  <div key={platform.client} className="space-y-1">
                    <div className="flex items-center justify-between gap-2 text-small">
                      <span className="inline-flex items-center gap-1.5 text-primary">
                        <Glyph icon={clientIconOf(platform.client)} size={14} />
                        {platform.label}
                      </span>
                      <span className="text-secondary tabular-nums">
                        {platform.count} ({platform.share}%)
                      </span>
                    </div>
                    <div className="console-bar-track" aria-hidden="true">
                      <div
                        className="console-bar-fill"
                        style={{ width: `${Math.max(platform.share, 4)}%` }}
                      />
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>

        <div className="console-card flex flex-col p-5 lg:col-span-7">
          <div className="flex items-center justify-between gap-2">
            <h2 className="text-subheading font-semibold text-primary">{c.recentTitle}</h2>
            <Button
              type="button"
              variant="ghost"
              size="xs"
              onClick={() => onDrill({ page: 'audit', filter: 'auditAll' })}
            >
              {c.viewAllAudit}
              <Glyph icon={ArrowRight01Icon} size={13} />
            </Button>
          </div>
          {recentEvents.length === 0 ? (
            <p className="py-10 text-center text-small text-secondary">{c.recentEmpty}</p>
          ) : (
            <div className="mt-3 divide-y divide-(--border-subtle)">
              {recentEvents.map((e, idx) => {
                const tone = actionToneOf(e.action)
                const actorUser = maps.users.get(e.actor)
                const targetUser = e.target ? maps.users.get(e.target) : undefined
                const targetDevice = e.target ? maps.devices.get(e.target) : undefined
                const detailLabel = e.detail ? resolveEntityLabel(e.detail, maps) : null

                return (
                  <div
                    key={`${e.at}-${e.actor}-${e.action}-${idx}`}
                    className="flex flex-wrap items-center justify-between gap-2 py-2.5"
                  >
                    <div className="flex min-w-0 flex-1 flex-wrap items-center gap-1.5 text-small wrap-anywhere">
                      <Badge variant={tone === 'danger' ? 'error' : tone}>
                        {copyLabel(e.action)}
                      </Badge>
                      {actorUser ? (
                        <button
                          type="button"
                          className="console-inline-link inline-flex items-center gap-1.5 font-medium text-primary"
                          onClick={() =>
                            onDrill({
                              page: 'users',
                              filter: 'all',
                              query: actorUser.email,
                              expandUserId: actorUser.id,
                            })
                          }
                        >
                          <MemberAvatar user={actorUser} size="sm" />
                          <span>{displayNameOf(actorUser)}</span>
                        </button>
                      ) : (
                        <span className="font-medium text-primary">
                          {resolveEntityLabel(e.actor, maps)}
                        </span>
                      )}
                      {e.target && (
                        <>
                          <span className="text-tertiary" aria-hidden="true">
                            →
                          </span>
                          {targetUser ? (
                            <button
                              type="button"
                              className="console-inline-link text-secondary"
                              onClick={() =>
                                onDrill({
                                  page: 'users',
                                  filter: 'all',
                                  query: targetUser.email,
                                  expandUserId: targetUser.id,
                                })
                              }
                            >
                              {displayNameOf(targetUser)}
                            </button>
                          ) : targetDevice ? (
                            <button
                              type="button"
                              className="console-inline-link text-secondary"
                              onClick={() =>
                                onDrill({
                                  page: 'devices',
                                  filter: 'all',
                                  query: targetDevice.name,
                                })
                              }
                            >
                              {targetDevice.name}
                            </button>
                          ) : (
                            <span className="text-secondary">
                              {resolveEntityLabel(e.target, maps)}
                            </span>
                          )}
                        </>
                      )}
                      {detailLabel && (
                        <span className="text-caption text-tertiary">· {detailLabel}</span>
                      )}
                    </div>
                    <span
                      className="shrink-0 text-caption text-tertiary tabular-nums"
                      title={formatDate(e.at)}
                    >
                      {formatRelative(e.at, now)}
                    </span>
                  </div>
                )
              })}
            </div>
          )}
        </div>
      </section>
    </div>
  )
}
