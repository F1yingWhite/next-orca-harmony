import type {
  HomeRow,
  PendingAgentActivity,
  FeedCatalog,
  AdapterRpcClient,
  KeyEntry,
  ChatAgent,
  SmartKey,
  ComputerSection,
  QuickLaunch,
  TerminalOutputAckController
} from './orca-mobile-contracts'
import type {
  TerminalDocumentWritesHandle,
  TerminalFrameHeightRefitState
} from './orca-mobile-session-contracts'

export function translate(
  key: string,
  fallback: string,
  options?: Record<string, object | string | number | boolean>
): string

export function setLanguage(locale: string): Promise<void>

export const terminalKeys: KeyEntry[]

export const chatAgents: ChatAgent[]

export function createChatParams(
  worktree: string,
  agent: string,
  sessionUuid: string,
  operationUuid: string
): object

export function agentSections(
  catalogs: FeedCatalog[],
  query: string,
  showWorkers?: boolean,
  unreadOnly?: boolean,
  groupBy?: string,
  hostFilter?: string | null,
  pendingActivity?: Record<string, PendingAgentActivity>
): HomeRow[]

export const smartKeyDelay: number

export function terminalKeyProfile(
  tab: object,
  terminals?: { handle: string; agentIdentity?: string }[]
): string

export function smartKeys(
  tab: object,
  terminals?: { handle: string; agentIdentity?: string }[]
): SmartKey[]

export const chatCapabilities: string[]

export function vpnCandidates(raw: object): string[]

export function isTailscaleEndpoint(endpoint: string): boolean

export type RepoHostInput = {
  id: string
  connectionId?: string | null
  executionHostId?: string | null
}

export function computerSections(
  rows: object[],
  search: string,
  ui: object,
  settings: object,
  botHomes: string[],
  platform: object,
  repos?: readonly RepoHostInput[]
): ComputerSection[]

export function activeSessionTabOf<T extends { id: string; isActive: boolean }>(tabs: T[]): T | null

export function terminalGrid(
  cellWidth: number,
  cellHeight: number,
  width: number,
  height: number
): { cols: number; rows: number }

export function buildMobileQuickCommandLaunch(row: Record<string, object>): QuickLaunch | null

export function getQuickCommandDisplayPreview(row: Record<string, object>): string

export function parseNormalizedTerminalQuickCommands(raw: object): Record<string, object>[] | null

export function terminalQuickCommandMatchesRepo(
  row: Record<string, object>,
  repo: string | null
): boolean

export type TerminalQuickCommandProjectSetup = {
  hostId: string
  projectId: string
  repoId: string
}

export function terminalQuickCommandMatchesWorkspaceProject(
  command: Record<string, object>,
  context: {
    commandHostId: string
    projectHostSetups: readonly TerminalQuickCommandProjectSetup[]
    targetHostId: string
    targetRepoId: string | null
  }
): boolean

export function searchTerminalQuickCommands(
  commands: readonly Record<string, object>[],
  rawQuery: string
): Record<string, object>[]

export function resumeTerminalHistory(
  request: (method: string, params?: object) => Promise<object>,
  workspace: string,
  row: Record<string, object>,
  mutationId: string,
  current: () => boolean,
  worktrees?: Record<string, object>[]
): Promise<string>

export function draftToQuickCommand(
  row: Record<string, object>,
  agentPromptMaxLength?: number | null
): Record<string, object> | null

export function supportsTerminalAgentQuickCommand(id: string): boolean

export function canForkChatToTerminal(agent: string, hostCapabilities: string[]): boolean

export function terminalChatAction(row: object, capabilities: string[], readable: boolean): string

export function terminalTranscriptReadable(
  request: (method: string, params?: object) => Promise<object>,
  workspace: string
): Promise<boolean>

export function continueTerminalChat(
  request: (method: string, params?: object) => Promise<object>,
  workspace: string,
  row: object,
  capabilities: string[],
  current: () => boolean
): Promise<string>

export function windowFitsSideBySide(width: number): boolean

export function terminalPaneDirection(
  frame: { width: number; height: number },
  layout?: string,
  windowWidth?: number
): string

export function selectBulkCloseTabs<T extends { id: string }>(tabs: T[], anchor: string): T[]

export const phoneKeyRows: {
  main: string[]
  shortcuts: string[]
  keys: string[]
  functionKeys: string[]
}

export function phoneKey(id: string, ctrl?: boolean, alt?: boolean, shift?: boolean): KeyEntry

export function createTerminalOutputAck(args: {
  client: { sendRequest(method: string, params?: object): Promise<object> }
  capabilities: Record<string, number>
  terminal?: { writeWithParseAck?: (data: string, onParsed: () => void) => void }
  isCurrent: () => boolean
}): TerminalOutputAckController

export function writeTerminalStreamOutput(args: {
  handle: string
  chunk: string
  terminal?: {
    write(data: string): void
    writeWithParseAck?: (data: string, onParsed: () => void) => void
  }
  initialized: boolean
  settle: (() => void) | null
}): void

export function createTerminalDocumentWrites(
  post: (command: Record<string, object>) => void,
  options: { coalesce?: boolean }
): TerminalDocumentWritesHandle

export function createTerminalWriteCoalescer(
  deliver: (data: string) => void,
  options?: { coalesce?: boolean }
): {
  clear(): void
  flushNow(): void
  markInteractive(): void
  write(data: string): void
}

export const TERMINAL_WRITE_FLUSH_WINDOW_MS: number

export const TERMINAL_INTERACTIVE_WRITE_WINDOW_MS: number

export const TERMINAL_INTERACTIVE_WRITE_DURATION_MS: number

export const TERMINAL_WRITE_MAX_PENDING_UNITS: number

export function createTerminalWebViewPendingMessages(
  onDropWrite?: (msg: Record<string, object>) => void
): {
  clear(): void
  flush(send: (msg: Record<string, object>) => void): void
  queue(msg: Record<string, object>): void
}

export const AGENT_SESSION_PHONE_RENAME_RUNTIME_CAPABILITY: string
export const TERMINAL_ORDERED_INPUT_CAPABILITY: string

export const TERMINAL_ORDERED_INPUT_MAX_BYTES: number

export const TERMINAL_ORDERED_INPUT_MAX_WAITERS: number

export function terminalOrderedInputByteLength(params: {
  text?: string
  terminal?: string
  enter?: boolean
  interrupt?: boolean
  client?: { id: string; type: string }
}): number

export class MobileTerminalInputSender {
  request(
    client: AdapterRpcClient,
    params: {
      terminal: string
      text?: string
      enter?: boolean
      interrupt?: boolean
      client?: { id: string; type: string }
      inputKind?: string
    },
    options: object | undefined,
    capable: boolean,
    enqueue?: {
      onAdmission?: (accepted: boolean) => void
      control?: boolean
      gestureDeadline?: number
      isCurrent?: () => boolean
    }
  ): Promise<{
    id: string
    ok: boolean
    result?: object
    error?: { code?: string; message?: string }
  }>
  requestSequence(
    client: AdapterRpcClient,
    chunks: readonly {
      terminal: string
      text?: string
      enter?: boolean
      interrupt?: boolean
      client?: { id: string; type: string }
      inputKind?: string
    }[],
    options: object | undefined,
    capable: boolean
  ): Promise<{
    id: string
    ok: boolean
    result?: object
    error?: { code?: string; message?: string }
  }>
  cancelAll(): void
}

export function acceptTerminalLayoutSeq(
  marks: Map<string, number>,
  handle: string,
  data: Record<string, object>
): boolean

export function resolveTerminalUpdateViewportCapability(response: {
  id: string
  ok: boolean
  result?: object
  error?: { code?: string; message?: string }
}): 'unknown' | 'supported' | 'unsupported'

export function reduceTerminalFrameHeightRefit(
  state: TerminalFrameHeightRefitState,
  event:
    | { type: 'frame-height'; height: number }
    | { type: 'keyboard-visibility'; visible: boolean }
    | { type: 'refit-committed' }
): { state: TerminalFrameHeightRefitState; shouldRefit: boolean }

export const terminalHostSettingsRead: {
  interpret(reply: object): {
    accepted: boolean
    value?: {
      scrollbackRows: number
      wordSeparator: string
      scrollOnUserInput: boolean
    }
  }
}

export function computeUnifiedDiffLines(
  originalContent: string,
  modifiedContent: string,
  contextLines?: number
): string[]
