import {
  getMobileTerminalTabHostAgentIdentity,
  isMobileTerminalTabRunningAgent,
  resolveMobileTerminalTabOwnedAgentId,
  resolveMobileTerminalTabSmartKeys
} from '../../mobile/src/session/tabs/mobile-terminal-tab-agent'
import { agentTurnStopWrite } from '../../src/shared/terminal/input/agent-smart-keys'
import { phoneKey } from './terminal-adapter'

export { AGENT_SMART_KEY_STEP_MS as smartKeyDelay } from '../../src/shared/terminal/input/agent-smart-keys'

type TerminalTab = Parameters<typeof resolveMobileTerminalTabSmartKeys>[0]
type TerminalIdentities = Parameters<typeof resolveMobileTerminalTabSmartKeys>[1]

export function terminalKeyProfile(tab: TerminalTab, terminals: TerminalIdentities = []) {
  if (tab?.type !== 'terminal' || !isMobileTerminalTabRunningAgent(tab)) {
    return ''
  }
  const agent = resolveMobileTerminalTabOwnedAgentId(
    tab,
    getMobileTerminalTabHostAgentIdentity(tab, terminals)
  )
  return agent === 'agy' ? 'antigravity' : (agent ?? '')
}

export function smartKeys(tab: TerminalTab, terminals: TerminalIdentities = []) {
  const smart = resolveMobileTerminalTabSmartKeys(tab, terminals)
  if (smart) {
    return smart.keys.map((k) => ({
      id: k.id,
      label: k.combo,
      writes: k.writes,
      primary: k.primary === true
    }))
  }
  if (tab?.type !== 'terminal' || terminalKeyProfile(tab, terminals) !== 'antigravity') {
    return []
  }
  const state = tab.agentStatus?.state
  if (state === 'waiting' || state === 'blocked') {
    return ['arrowUp', 'arrowDown', 'tab', 'enter'].map((id) => {
      const key = phoneKey(id)
      return { id, label: key.label, writes: [key.bytes], primary: false }
    })
  }
  const keys: { id: string; label: string; writes: string[]; primary: boolean }[] = [
    { id: 'agy-btw', label: '/btw', writes: [], primary: false },
    {
      id: 'agy-board',
      label: 'Swarm Alt+S',
      writes: [phoneKey('s', false, true).bytes],
      primary: false
    }
  ]
  const stop = state === 'working' && agentTurnStopWrite('antigravity')
  if (stop) {
    keys.unshift({
      id: 'stop',
      label: 'Esc',
      writes: [stop],
      primary: false
    })
  }
  return keys
}
