import type { LayerContract, LayerFork, LayerStart } from '@shared/layerfs'
import type { Handlers, RequestContext } from '../rpc'
import type { LayerHistory } from './history'
import type { LayerManager } from './manager'
import { layerActor, layerViewer } from './gate'

const actor = ({ device }: RequestContext) => layerActor(device)
const viewer = ({ device }: RequestContext) => layerViewer(device)

export function layerHandlers(
  layers: LayerManager,
  history: LayerHistory,
  ready: () => Promise<unknown>,
  create: (
    p: LayerStart | LayerFork,
    context: RequestContext,
    actor: string,
  ) => Promise<LayerContract['sessions.createLayerfs']['result']>,
  issued: (sessionId: string, portId: string) => void,
): Pick<Handlers, keyof LayerContract> {
  function view<R>(p: { sessionId: string; grantId?: string }, ctx: RequestContext, run: () => R) {
    history.requireViewer(p.sessionId, viewer(ctx), p.grantId)
    return run()
  }
  const launch = async (p: LayerStart | LayerFork, ctx: RequestContext) => {
    await ready()
    return create(p, ctx, actor(ctx))
  }
  return {
    'layerfs.capabilities': async (p) => {
      if (layers.enabled) await ready()
      return layers.capabilities(p)
    },
    'sessions.createLayerfs': launch,
    'layerfs.fork': launch,
    'layerfs.operation': (p, ctx) => layers.receipt(actor(ctx), p.intentId),
    'layerfs.cancel': (p, ctx) => layers.cancel(actor(ctx), p.intentId),
    'layerfs.status': (p) => layers.status(p.sessionId),
    'layerfs.history': (p) => layers.history(p.sessionId, p.before),
    'layerfs.save': (p, ctx) => layers.mutate('save', p, actor(ctx)),
    'layerfs.reviewDispatch': (p, ctx) =>
      layers.mutate('reviewDispatch', p, actor(ctx), viewer(ctx)),
    'layerfs.autoSave': (p, ctx) => layers.mutate('autoSave', p, actor(ctx)),
    'layerfs.suspend': (p, ctx) => layers.mutate('suspend', p, actor(ctx)),
    'layerfs.resume': (p, ctx) => layers.mutate('resume', p, actor(ctx)),
    'layerfs.previewDelivery': (p, ctx) => layers.preview(p.sessionId, p.generation, actor(ctx)),
    'layerfs.deliver': (p, ctx) => layers.mutate('deliver', p, actor(ctx)),
    'layerfs.access': (p, ctx) => history.viewerAccess(p.sessionId, viewer(ctx)),
    'layerfs.share': async (p, ctx) => {
      const access = await history.share(p, viewer(ctx))
      issued(p.sessionId, ctx.portId)
      return access
    },
    'layerfs.subscribe': (p, ctx) => view(p, ctx, () => history.subscribe(p.sessionId, p)),
    'layerfs.query': (p, ctx) => view(p, ctx, () => history.query(p)),
    'layerfs.compare': (p, ctx) =>
      view(p, ctx, () => history.compare(p.sessionId, p.grantId, p.eventId)),
    'layerfs.file': (p, ctx) =>
      view(p, ctx, () => history.file(p.sessionId, p.grantId, p.eventId, p.path)),
    'layerfs.ack': (p, ctx) => view(p, ctx, () => history.ack(p.sessionId, p.watermark)),
  }
}
