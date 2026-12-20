import path from 'node:path'
import { CONFIG_VARIABLES } from '@shared/settings'
import type { AgentDefinition } from '../catalog'

// TRAE CLI in its ACP mode, checked on traecli 0.223.0. Its ACP mode declares only the enterprise
// sign-ins, so the personal one and the TRAE app's run `traecli login` in a terminal.
export const TRAE: AgentDefinition = {
  id: 'trae',
  name: 'TRAE CLI',
  registryId: 'trae',
  launch: { kind: 'binary', command: 'traecli', args: ['acp', 'serve'] },
  protocol: 'acp-folders',
  install: {
    hint: 'detect.hint.archive',
    url: 'https://docs.trae.cn/cli_agent-client-protocol',
    guide: 'https://docs.trae.cn/cli_get-started-with-trae-cli',
  },
  // TRAE_HOME moves ~/.trae, and the CLI's own folder (sign-in, sessions, logs) with it unless
  // TRAECLI_HOME names another; an added agent sets both, so nothing of it is left in ~/.trae.
  configVariable: CONFIG_VARIABLES.trae,
  folderVariables: (folder) => ({ TRAECLI_HOME: path.join(folder, 'cli') }),
  // A folder's own config, its MCP servers included, loads only once the folder is trusted.
  mcpConfig: { project: '.trae/traecli.toml' },
  limitsReason: 'not-yet-supported',
}
