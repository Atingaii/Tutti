// Sending comment threads to a session.

import type { ArtifactCommentDelivery, CommentThread } from '@shared/artifact-comments'
import { artifactHost, sessionHost } from '@renderer/lib/host'
import { commentsPrompt } from './anchors'
import { NEW_SESSION, sendToSession } from './send-targets'

export interface CommentsArtifact {
  id: string
  title: string
  version: number
  project: string
}

function deliveryFor(
  artifactId: string,
  threads: readonly CommentThread[],
): ArtifactCommentDelivery | undefined {
  const selected: ArtifactCommentDelivery['threads'] = []
  for (const thread of threads) {
    if (!thread.deliveryRevision) return undefined
    const commentIds: string[] = []
    for (const comment of thread.comments) {
      if (comment.author.session !== null) continue
      if (!comment.deliveryId) return undefined
      commentIds.push(comment.deliveryId)
    }
    if (commentIds.length === 0) return undefined
    selected.push({ id: thread.id, revision: thread.deliveryRevision, commentIds })
  }
  return selected.length > 0 ? { artifactId, threads: selected } : undefined
}
export async function sendThreads(
  artifact: CommentsArtifact,
  threads: readonly CommentThread[],
  target: string,
): Promise<'sent' | 'drafted'> {
  const sameHost = target === NEW_SESSION || sessionHost(target) === artifactHost(artifact.id)
  const delivery = sameHost ? deliveryFor(artifact.id, threads) : undefined
  return sendToSession(artifact.project, target, commentsPrompt(artifact, threads), [], delivery)
}
