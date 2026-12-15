export {
  buildMobileQuickCommandLaunch,
  getQuickCommandDisplayPreview
} from '../../mobile/src/terminal/quick-commands/quick-commands'
export {
  terminalQuickCommandMatchesWorkspaceProject,
  type TerminalQuickCommandProjectSetup
} from '../../src/shared/terminal/quick-commands/terminal-quick-command-project-scope'
export { searchTerminalQuickCommands } from '../../src/shared/terminal/quick-commands/terminal-quick-command-search'
import {
  getTerminalQuickCommandScope,
  parseNormalizedTerminalQuickCommands,
  supportsTerminalAgentQuickCommand
} from '../../src/shared/terminal/quick-commands/terminal-quick-commands'
import type { TerminalQuickCommand } from '../../src/shared/terminal/quick-commands/terminal-quick-command-types'

export { parseNormalizedTerminalQuickCommands, supportsTerminalAgentQuickCommand }

export function terminalQuickCommandMatchesRepo(
  command: TerminalQuickCommand,
  repoId: string | null
): boolean {
  const scope = getTerminalQuickCommandScope(command)
  return scope.type === 'global' || (repoId !== null && scope.repoId === repoId)
}
