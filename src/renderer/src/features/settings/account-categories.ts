export const personal = {
  terminal: ['font-size', 'font-family', 'ctrl-copy-paste'],
  usage: ['sidebar', 'indicators', 'token-unit', 'turn-display'],
  artifacts: ['document-project-files'],
  archived: [],
  sharing: [],
  providers: [],
  'ssh-servers': [],
}
export type Category = keyof typeof personal

export function accountCategory(id: string): id is Category {
  return Object.hasOwn(personal, id)
}
