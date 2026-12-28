import { serializeHostMentionsPrompt } from '@shared/host-mentions'
import { draftHostMentions } from './host-mentions'
import { serializeSessionMentionsPrompt } from '@shared/bot-session-mentions'
import { serializeModelMentionsPrompt } from '@shared/model-mentions'
import { draftQuotes, serializeComposerQuotes } from './draft-quotes'
import { draftModelMentions } from './model-mentions'
import { draftSessionMentions } from './session-mentions'
import type { Taken } from './use-prompt-box'

/** A send takes its own snapshot. A preview reads the live draft without consuming it. */
export function formatPromptReferences(
  text: string,
  source: string | Pick<Taken, 'quotes' | 'modelMentions' | 'sessionMentions' | 'hostMentions'>,
  includeMode = true,
  includeArtifactComments = true,
): string {
  const refs =
    typeof source === 'string'
      ? {
          quotes: draftQuotes(source),
          modelMentions: draftModelMentions(source),
          hostMentions: draftHostMentions(source),
          sessionMentions: draftSessionMentions(source),
        }
      : source
  const expanded = serializeComposerQuotes(text, refs.quotes, includeArtifactComments)
  return formatPromptMentions(expanded, refs, includeMode)
}

export function formatPromptMentions(
  expanded: string,
  refs: Pick<Taken, 'modelMentions' | 'sessionMentions' | 'hostMentions'>,
  includeMode: boolean,
): string {
  const withModels = serializeModelMentionsPrompt(expanded, refs.modelMentions, { includeMode })
  const withHosts = serializeHostMentionsPrompt(withModels, refs.hostMentions)
  return serializeSessionMentionsPrompt(withHosts, refs.sessionMentions)
}
