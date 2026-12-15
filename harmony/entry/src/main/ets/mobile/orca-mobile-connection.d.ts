import type {
  HomeRow,
  PendingAgentActivity,
  FeedCatalog,
  RepoOption,
  RepoCatalogOption,
  BlankWorkspaceCreateArgs,
  TerminalView,
  TerminalQueryReplyPort,
  TerminalSubscriptionSet,
  ProbeRpcClient,
  MobileRelayCredentialBundle
} from './orca-mobile-contracts'

export function activeFeedRows(
  catalogs: FeedCatalog[],
  pendingActivity?: Record<string, PendingAgentActivity>
): HomeRow[]

export function agentRows(workspaces: object[]): HomeRow[]

export function automationRows(result: object): HomeRow[]

export function sessionTabPaneKey(row: object): string | undefined

export function projectStructuredItemsToNativeChat(items: object[]): Record<string, object>[]

export type MessageAttachmentRef = {
  path: string
  previewUri: string
}

export type AttachmentUploadChunk = {
  offset: number
  contentBase64: string
}

export const AGENT_SESSION_ATTACHMENT_MAX_BYTES: number

export function base64DecodedByteLength(base64: string): number

export function attachmentUploadChunks(contentBase64: string): AttachmentUploadChunk[]

export function messageRequest(
  sessionId: string,
  fence: number,
  text: string,
  uuid: string,
  attachments?: MessageAttachmentRef[]
): object
export function setOptionRequest(
  sessionId: string,
  fence: number,
  key: string,
  value: string,
  uuid: string
): object
export function conversationCommandRequest(
  sessionId: string,
  fence: number,
  command: 'clear' | 'compact',
  uuid: string
): object

export const AGENT_SESSION_CONVERSATION_STOP_RUNTIME_CAPABILITY: string

export function cancelRequest(
  sessionId: string,
  fence: number,
  uuid: string,
  turnId?: string
): object

export function cancelOutcome(result: object): 'accepted' | 'rejected' | 'unknown'

export function messageOutcome(result: object): 'accepted' | 'rejected' | 'unknown'

export function repoOptions(result: object): RepoOption[]

export function repoCatalogOptions(result: object): RepoCatalogOption[]

export function suggestCreatureWorkspaceName(
  existingPaths: string[],
  retiredNames?: string[],
  exhaustedTiers?: number
): string

export function buildBlankWorkspaceCreateParams(args: BlankWorkspaceCreateArgs): object

export function createTerminal(
  cols: number,
  rows: number,
  render: (text: string) => void
): TerminalView

export function taskRows(result: object): HomeRow[]

export function workspaceIds(rows: object[], query: string): string[]

export const PICKABLE_BOT_MASCOT_IDS: string[]

export const BOT_AVATAR_COLORS: string[]

export const DEFAULT_BOT_AVATAR_COLOR: string

export function isDarkBotAvatarColor(color: string): boolean

export function redactConnectionLogText(value: string): string

export const TERMINAL_GESTURE_INPUT_BUCKET_CAPACITY: number

export const TERMINAL_GESTURE_INPUT_REFILL_PER_SECOND: number

export const TERMINAL_GESTURE_INPUT_MAX_PENDING_SEQUENCES: number

export const TERMINAL_GESTURE_INPUT_MAX_QUEUE_AGE_MS: number

export function countTerminalGestureInputSequences(bytes: string): number | null

export function isGestureMouseTrackingMode(mode: string | undefined): boolean

export function isTerminalQueryReply(bytes: string): boolean

export const PROGRAM_STATUS_OSC_PREFIX: string

export const PROGRAM_STATUS_RUNTIME_CAPABILITY: string

export const TERMINAL_QUERY_REPLY_INPUT_RUNTIME_CAPABILITY: string

export function sendMobileTerminalQueryReply(options: {
  bytes: string
  client: TerminalQueryReplyPort | null
  clientId: string | null
  connected: boolean
  handle: string
  hostSupportsQueryReplyInput: boolean
  hostSupportsProgramStatus: boolean
  subscribedTerminals: TerminalSubscriptionSet
}): Promise<boolean>

export class MobileEndpointHysteresis {
  constructor()
  recordDirectSuccess(now: number, probeStartedAt?: number): boolean
  recordDirectNotFaster(now: number): void
  resetStreak(): void
  recordDirectFailure(now: number): void
  recordRelayTakeover(now: number, fromLiveDirect: boolean): void
  recordDirectMigration(): void
  recordNetworkArrival(): void
  arrivalWaitMs(now: number): number
  isArrival(): boolean
  canProbe(now: number, againstLiveRelay?: boolean): boolean
  nextProbeDelayMs(now: number, idleIntervalMs: number): number
}

export function directProbeTimeoutMsForEndpoint(endpoint: string): number

export class DirectReturnProbe {
  constructor(
    deps: {
      now: () => number
      setTimer: (callback: () => void, ms: number) => number
      clearTimer: (timer: number) => void
      openDirect: () => ProbeRpcClient
      directPath: 'lan' | 'tailscale'
      directProbeTimeoutMs: number
    },
    hooks: {
      hysteresis: MobileEndpointHysteresis
      canSchedule: () => boolean
      canAttempt: () => boolean
      adoptsAtOnce: () => boolean
      sampleRelayRoundTripMs: (signal: object) => Promise<number | null>
      onProbeResult: (reachable: boolean) => void
      beginOperation: () => void
      migrate: (
        client: ProbeRpcClient,
        path: 'lan' | 'tailscale' | 'relay',
        shouldAbort: () => boolean
      ) => Promise<void>
      onDirectMigrated: () => Promise<void>
      afterProbe: () => void
    }
  )
  schedule(delayMs?: number): void
  probeNow(): void
  arrive(): void
  clear(): void
  pause(): void
  abort(): void
  stop(): void
}

export class RelayLeaseRotationTimer {
  constructor(
    dependencies: {
      now: () => number
      setTimer: (callback: () => void, ms: number) => number
      clearTimer: (timer: number) => void
    },
    onRotate: () => void
  )
  scheduleFromLease(leaseExpiresAt: number | null): void
  armRetry(delayMs: number | null): void
  rearmAfterCooldown(deferral: { reason: string; remainingMs: number }, rotationDue: boolean): void
  readonly pending: boolean
  clear(): void
}

export const MobileRelayCredentialBundleSchema: {
  parse(input: object): MobileRelayCredentialBundle
}

export const RELAY_BACKGROUND_GRACE_MS: number

export const RELAY_FOREGROUND_HEDGE_MS: number

export class MobileRelayBackgroundGraceTimer {
  constructor(
    dependencies: {
      now: () => number
      setTimer: (callback: () => void, ms: number) => number
      clearTimer: (timer: number) => void
    },
    onExpired: () => void
  )
  arm(): void
  clear(): void
  consumeExpired(): boolean
  consumeExpiredOnResume(): boolean
}

export const RELAY_HOST_OFFLINE_RETRY_CEILING_MS: number

export const RELAY_STABLE_CONNECTION_MS: number

export class RelayRetryDelays {
  constructor(randomBytes: (length: number) => Uint8Array)
  transportDelayMs(consecutiveFailures: number, floorMs?: number): number
  failureDelayMs(hostOffline: boolean, failures: number, redial: boolean, floorMs: number): number
  hostOfflineDelayMs(consecutiveFailures: number, attachTimeoutRedial?: boolean): number
  spareDialDelayMs(streak: number, error: Error | null): number
  gateReprobeDelayMs(streak: number): number
}

export class RelayDirectorHttpError extends Error {
  constructor(status: number, retryAfterMs: number | null)
  readonly status: number
  readonly retryAfterMs: number | null
}

export class RelayDirectorResolveTimeoutError extends Error {
  constructor(timeoutMs: number)
  readonly timeoutMs: number
}

export class RelayResolveTimeoutBudget {
  readonly timeoutMs: number
  succeeded(): void
  failed(error: object): void
}

export const RELAY_DIRECTOR_RETRY_AFTER_MAX_MS: number

export function relayDirectorRetryAfterMs(error: Error | null): number

export function resolveRelayEndpointWithFetch(args: {
  relay: {
    v: number
    directorUrl: string
    cellUrl: string
    assignmentEpoch: number
    relayHostId: string
    e2eeFraming: number
  }
  resumeToken: string
  fetchImpl?: (url: string, init: object) => Promise<object>
  timeoutMs?: number
}): Promise<{
  v: number
  directorUrl: string
  cellUrl: string
  assignmentEpoch: number
  relayHostId: string
  e2eeFraming: number
}>

export class RelayDirectorRefusalStreak {
  constructor(now: () => number)
  note(error: Error | null): void
  clear(): void
  slowDelayMs(delays: RelayRetryDelays, failureCount: number, floorMs: number): number | null
}

export type NetworkStateReport = {
  isConnected?: boolean | null
  isInternetReachable?: boolean | null
  type?: string | null
}

export class ConnectivityHandoffs {
  constructor()
  note(state: NetworkStateReport): void
  current(): number
  isConnected(): boolean
}

export type RelayOriginKind = 'edge' | 'cell' | 'director' | 'other'

export function relayOriginKind(cellUrl: string, directorUrl?: string): RelayOriginKind

export function readMobileStagedReply(
  response: object,
  session: { sendRequest(method: string, params?: object, options?: object): Promise<object> },
  options?: object,
  code?: string
): Promise<object>

export type ConnectionLogEntry = {
  id: string
  ts: number
  level: 'info' | 'success' | 'warn' | 'error'
  message: string
  detail?: string
  code?: string
  path?: 'lan' | 'tailscale' | 'relay'
  relayCloseCode?: number
  relayOriginKind?: RelayOriginKind
  relayCredentialRejected?: boolean
  repeatCount?: number
  firstTs?: number
}

export type ConnectionDiagnosis = {
  likelyCause: string
  nextStep: string
  reportability: 'none' | 'orca-relay'
}

export function diagnoseConnection(
  args: {
    endpoint: string
    state: string
    activePath?: 'lan' | 'tailscale' | 'relay'
    pendingPath?: 'lan' | 'tailscale' | 'relay' | null
    entries: readonly ConnectionLogEntry[]
  },
  t?: (
    key: string,
    fallback: string,
    options?: Record<string, object | string | number | boolean>
  ) => string
): ConnectionDiagnosis
