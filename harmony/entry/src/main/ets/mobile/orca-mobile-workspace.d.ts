import type {
  RelayCredentialEntry,
  PendingRelayCredentialEntry,
  MobileRelayCredentialBundle,
  DeviceResumeConfirmed,
  RelayRequestPort,
  AdapterRpcClient,
  NewWorktreeRuntimeCapabilities
} from './orca-mobile-contracts'

export class OfficialRelayOuterError extends Error {
  readonly code: number
  readonly rejectedByRelayHello: boolean
  readonly closeReason: string
  readonly originKind: 'edge' | 'cell' | 'director' | 'other'
  constructor(
    code: number,
    rejectedByRelayHello?: boolean,
    closeReason?: string,
    originKind?: 'edge' | 'cell' | 'director' | 'other'
  )
}

export class RelayHostOfflineStreak {
  constructor(lastConnectedAt: () => number | null, now?: () => number)
  shouldResolve(error: Error | null): boolean
}

export function isHostAttachTimeout(error: Error | null): boolean

export const MOBILE_RELAY_CLOSE_CODE: {
  BAD_OUTER_CREDENTIAL: number
  HOST_OFFLINE: number
  PEER_DROPPED: number
  WRONG_CELL: number
  LIMIT_EXCEEDED: number
  DRAINING: number
}

export const MOBILE_RELAY_PHONE_CLOSE_REASON: {
  HOST_ATTACH_TIMEOUT: string
}

export function evaluateProtocolCompat(input: {
  desktopProtocolVersion: number | undefined
  desktopMinCompatibleMobileVersion: number | undefined
}): {
  kind: 'ok' | 'blocked'
  reason?: 'mobile-too-old' | 'desktop-too-old'
  desktopVersion: number
  requiredMobileVersion?: number
  requiredDesktopVersion?: number
}

export function mobileConnectionPathLabel(
  path: 'lan' | 'tailscale' | 'relay',
  t: (key: string, fallback: string) => string
): string

export function mobileConnectionPathAccessibilityLabel(
  path: 'lan' | 'tailscale' | 'relay',
  t: (key: string, fallback: string) => string
): string

export class TerminalUnreadableFrameResets {
  report(streamId: number, opcode: number, reset: () => void): void
  forget(streamId: number): void
  clear(): void
}

export function buildRequestStreamUnsubscribe(
  method: string | undefined,
  params: object,
  requestId: string
): { method: string; params: Record<string, object> } | null

export const hostStatusSchema: {
  parse(input: object): Record<string, object>
}

export function extractPairingCodeFromUrl(url: string): string | null

export function parseOfficialPairingCode(input: string): Record<string, object> | null

export const PairingOfferSchema: {
  parse(input: object): Record<string, object>
}

export function readNewWorktreeRuntimeCapabilities(
  client: AdapterRpcClient
): Promise<NewWorktreeRuntimeCapabilities | null>

export function createBlankWorkspace(args: {
  client: AdapterRpcClient
  repoId: string
  baseName: string
  createdWithAgentId: string | undefined
  comment: string | undefined
  setupDecision: 'run' | 'skip' | 'inherit'
  approvedSetupHash?: string
  nameWasGenerated: boolean
  worktreeCreateIdempotency:
    | { dedupeTtlMs: number }
    | false
    | Promise<{ dedupeTtlMs: number } | false>
  agentLaunchSupported:
    | { replay: boolean; reportsSetupTrustMismatch?: boolean }
    | false
    | Promise<{ replay: boolean; reportsSetupTrustMismatch?: boolean } | false>
}): Promise<{
  worktreeId?: string
  name?: string
  warning?: string
  setupTrustMismatch?: { expectedHash: string; currentHash: string }
  error?: string
  replayed?: true
}>

export function readRepoHooksSetupCommand(reply: object): string | null

export function supportsMobileExistingAgentLaunch(
  hostCapabilities: string[] | null | undefined
): boolean

export function launchAgentInExistingWorkspace(args: {
  client: AdapterRpcClient
  hostCapabilities: string[] | null | undefined
  worktreeId: string
  agent: string
  surface?: 'chat' | 'terminal'
  nativeChatDefault?: boolean
  prompt?: { text: string; delivery: 'submit' | 'draft' }
  launchSource?: string
}): Promise<{
  promptDelivered?: boolean | null
  kind: 'launched' | 'unsupported' | 'failed' | 'unknown' | 'tab-closed'
  result?: {
    worktreeId?: string
    outcome: {
      kind: 'structured' | 'terminal'
      handle: string
      tabId?: string
      sessionId?: string
      paneKey?: string
    }
    warning?: string
  }
  message?: string
}>

export function markRpcDeliveryUnknown(error: Error): Error

export class LogicalClientCutoverError extends Error {
  constructor(cause?: object)
}

export const hostProjectGroupsRead: {
  interpret(reply: object): {
    accepted: boolean
    value?: {
      id: string
      name: string
      parentPath: string
      executionHostId?: string
      connectionId?: string
    }[]
  }
}

export function isWorktreeActive(row: object): boolean

export const botsListRead: {
  interpret(reply: object): {
    accepted: boolean
    value?: { bots: Record<string, object>[] }
  }
}

export const phoneBotSchema: {
  parse(input: object): Record<string, object>
}

export function relativePathInsideRoot(rootPath: string, candidatePath: string): string | null

export function scopeGitHubTaskSearch(query: string, kind: 'issues' | 'prs'): string

export const PER_REPO_FETCH_LIMIT: number

export const CROSS_REPO_DISPLAY_LIMIT: number

export function getTaskPagePerRepoLimit(
  repoCount: number,
  maxPerRepo: number,
  displayLimit: number
): number

export function searchJiraIssuesByInput(
  query: string,
  search: (jql: string) => Promise<Record<string, object>[]>,
  mode?: 'input' | 'jql'
): Promise<{
  issues: Record<string, object>[]
  jqlRejection: { reason: string; likelyTypo: boolean } | null
}>

export function resolveHydratedTaskViewState(args: {
  settings: Record<string, object>
  resume: Record<string, object>
  requestedTaskSource: 'github' | 'gitlab' | 'linear' | 'jira' | undefined
  visibleProviders: ('github' | 'gitlab' | 'linear' | 'jira')[]
}): {
  provider: 'github' | 'gitlab' | 'linear' | 'jira'
  githubKind: 'issues' | 'prs'
  githubPreset: 'issues' | 'my_issues' | 'prs' | 'my_prs' | 'review_requested'
  linearFilter: string
  jiraFilter: string
  query: string
}

export const githubWorkItemDetailSchema: {
  parse(input: object): Record<string, object> | null
}

export const gitlabWorkItemDetailSchema: {
  parse(input: object): Record<string, object> | null
}

export function hashRelayCredential(token: string): string

export function mintRelayCredential(randomBytes: (length: number) => Uint8Array): {
  token: string
  hash: string
}

export function installRelayResumeCredential(
  client: RelayRequestPort,
  pending: PendingRelayCredentialEntry,
  expectedCurrentHash?: string
): Promise<{
  installed: {
    currentVersion: number
    resumeExpiresAt: number
    graceExpiresAt?: number
  }
  relay: {
    v: number
    directorUrl: string
    cellUrl: string
    assignmentEpoch: number
    relayHostId: string
    e2eeFraming: number
  }
}>

export function mobileRelayCredentialNeedsRotation(
  bundle: MobileRelayCredentialBundle,
  now: number
): boolean

export function pendingRelayCredentialLease(
  bundle: MobileRelayCredentialBundle
): RelayCredentialEntry | null

export function applyResumeConfirmation(
  bundle: MobileRelayCredentialBundle,
  usedCredentialVersion: number,
  confirmation: DeviceResumeConfirmed
): MobileRelayCredentialBundle

export function persistResumeConfirmation(args: {
  session: {
    getResumeConfirmation(): {
      v: 1
      reqId: string
      currentVersion: number
      acceptedAs: 'current' | 'grace'
      renewed: boolean
      resumeExpiresAt: number
      graceExpiresAt?: number
    } | null
    getResumeExpiresAt(): number | null
  }
  bundle: MobileRelayCredentialBundle
  usedCredentialVersion: number
  writeBundle: (bundle: MobileRelayCredentialBundle) => Promise<void>
}): Promise<{ bundle: MobileRelayCredentialBundle; leaseExpiry: number | null }>

export function confirmRelayResume(
  client: RelayRequestPort,
  resumeConfirmReqId: string,
  relayHostId: string
): Promise<DeviceResumeConfirmed>

export function rotateMobileRelayCredential(args: {
  client: RelayRequestPort
  bundle: MobileRelayCredentialBundle
  writeBundle: (bundle: MobileRelayCredentialBundle) => Promise<void>
}): Promise<{
  bundle: MobileRelayCredentialBundle
  relay: {
    v: number
    directorUrl: string
    cellUrl: string
    assignmentEpoch: number
    relayHostId: string
    e2eeFraming: number
  }
}>
