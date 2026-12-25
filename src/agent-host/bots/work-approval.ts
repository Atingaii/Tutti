import type { BotWorkPermissionAnswer } from '@shared/bots'
import type { FromDevice, ToolEntry } from '@shared/thread'
import { answeredFields, checkedValues } from '../elicitation'
import { invalidParams } from '../errors'
import { questionsResult } from '../question-answers'
import type { BotWorkPermissionSnapshot } from '../sessions'

export function heldResult(
  { permission, requestId }: BotWorkPermissionSnapshot,
  answer: BotWorkPermissionAnswer,
  device?: FromDevice,
): Exclude<NonNullable<ToolEntry['permissionResult']>, string> {
  if ('answers' in answer) {
    if (!permission.questions?.length) throw invalidParams('This request has no questions.')
    return questionsResult(permission.questions, answer.answers, device)
  }
  const form = permission.elicitation?.kind === 'form' ? permission.elicitation : null
  if ('values' in answer) {
    const submit = permission.options.find((o) => o.kind === 'allow_once')
    if (!form || !submit) throw invalidParams('This request has no form.')
    const values = checkedValues(form.fields, answer.values)
    return {
      optionId: submit.id,
      kind: submit.kind,
      fields: answeredFields(form.fields, values),
      ...(device ? { device } : {}),
    }
  }
  const option = permission.options.find((o) => o.id === answer.optionId)
  if (
    !option ||
    (!option.note && answer.note !== undefined) ||
    (form && (option.kind === 'allow_once' || option.kind === 'allow_always'))
  ) {
    throw invalidParams('Invalid option for request ' + requestId)
  }
  return {
    optionId: option.id,
    kind: option.kind,
    ...(answer.note ? { note: answer.note } : {}),
    ...(device ? { device } : {}),
  }
}
