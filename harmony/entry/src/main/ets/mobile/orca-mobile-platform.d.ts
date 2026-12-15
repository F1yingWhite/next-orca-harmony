import type { AdapterRpcClient, KeyEntry } from './orca-mobile-contracts'
import type {
  MobileAgentHistoryCard,
  MobileAgentHistorySection,
  NotificationDeliveryPreferences,
  PushNotificationIdentity
} from './orca-mobile-session-contracts'

export function isTerminalViewportRefitTargetCurrent(state: {
  activeHandle: string | null
  expectedHandle: string
  currentRef: object | null
  expectedRef: object | null
  nativeChatCovered: boolean
  disposed: boolean
  runSeq: number
  currentRunSeq: number
}): boolean

export class TerminalViewportResubscribeBudget {
  attempts(handle: string): number
  chargeAttempt(handle: string): void
  retryGeneration(handle: string): Record<string, object>
  isRetryGenerationCurrent(handle: string, generation: Record<string, object>): boolean
  trackInFlightResize(handle: string, dims: { cols: number; rows: number }): () => boolean
  observeResize(
    handle: string,
    data: Record<string, object>,
    viewport: { cols: number; rows: number } | null
  ): readonly [number, number]
  markConverged(handle: string): void
  shouldAnnounceExhaustion(handle: string): boolean
  noteConverged(handle: string): void
  notifyListedHandles(liveHandles: Set<string>): void
  claimExhaustionNotice(handle: string): boolean
  forget(handle: string): void
  clear(): void
}

export function resolveTerminalViewportResubscribe(args: {
  hostCols: number | null
  hostRows: number | null
  viewportMeasured: boolean
  viewport: { cols: number; rows: number } | null
  attempts: number
  displayMode?: string | null
}): { kind: 'resubscribe' | 'converged' | 'hold' | 'exhausted'; delayMs?: number }

export function readTerminalViewportDims(data: Record<string, object>): {
  hostCols: number | null
  hostRows: number | null
}

export const MAX_TERMINAL_VIEWPORT_RESUBSCRIBE_ATTEMPTS: number

export const TERMINAL_BASE_FONT_PX: number

export const TERMINAL_MIN_FONT_PX: number

export const TERMINAL_MAX_FONT_PX: number

export function terminalFontPxForScale(scale: number): number

export function terminalTextScaleForPx(px: number): number

export const MIN_TERMINAL_TEXT_SCALE: number

export const MAX_TERMINAL_TEXT_SCALE: number

export function snapTerminalTextScale(scale: number): number

export function pinchedTerminalTextScale(current: number, pinched: number): number

export const PHONE_DOCK_SHORTCUTS: KeyEntry[]

export function encodeTerminalKeyForModes(
  bytes: string,
  modes:
    | {
        altScreen?: boolean
        mouseTrackingMode?: string
        kittyKeyboardFlags?: number
        applicationCursorKeysMode?: boolean
        modifyOtherKeys?: number
      }
    | undefined,
  hostPlatform?: string
): string

export const BOT_QUIET_MARKER: string

export function isQuietBotResult(message: string): boolean

export function stripQuietBotMarker(message: string): string

export function quietBotResultText(message: string): string

export function quietBotSaysNothingToReport(row: {
  inAutomationTurn: boolean
  inActingTurn: boolean
}): boolean

export function quietBotAnswer(
  words: string,
  row: {
    botAnswer: boolean
    streaming: boolean
    inAutomationTurn: boolean
    inActingTurn: boolean
  }
): { quiet: boolean; words: string; nothingToReport: boolean }

export const NATIVE_CHAT_TOOL_ICON_NAMES: Record<string, string>

export function nativeChatToolCategory(
  rowWord: string,
  mcpIdentity?: { server?: string; tool?: string; toolName?: string },
  input?: object
): string | null

export function nativeChatToolIconName(
  rowWord: string,
  mcpIdentity?: { server?: string; tool?: string; toolName?: string },
  input?: object
): string

export const MAX_TOOL_DETAIL_LENGTH: number

export function summarizeToolInput(input: object | string | number | boolean | undefined): string

export function createToolInputDisplay(input: object | string | number | boolean | undefined): {
  label: string
  filePath: string | null
  hasDetail: boolean
  formatDetail(): string
}

export function describeToolInput(input: object | string | number | boolean | undefined): string

export function truncateToolDetail(text: string): string

export function formatToolInput(input: object | string | number | boolean | undefined): string

export function pairNativeChatToolResults(blocks: Record<string, object>[]): {
  resultByCall: Map<Record<string, object>, Record<string, object>>
  pairedResults: Set<Record<string, object>>
}

export const AGENT_SESSION_CURRENT_REQUESTS_CLIENT_CAPABILITY: string

export function createAgentSessionCurrentRequestsReader(args: {
  read: (request: { sessionId: string; version: string; cursor: number }) => Promise<object>
  complete: (marker: Record<string, object>, items: Record<string, object>[]) => void
  replaceMarker: (marker: Record<string, object>) => void
  error: (error: object) => void
}): {
  observe(marker?: Record<string, object>): void
  invalidate(): void
}

export function deriveMobileAiVaultScopePaths(
  scope: 'workspace' | 'project' | 'all',
  activeWorktree: {
    worktreeId: string
    path: string
    repoId: string
    priorWorktreeIds?: string[]
  } | null,
  liveWorktrees: {
    worktreeId: string
    path: string
    repoId: string
    priorWorktreeIds?: string[]
  }[],
  projectSetups?: { projectId: string; repoId: string; path: string }[]
): string[]

export function mobileAiVaultScanScopeArgs(
  scope: 'workspace' | 'project' | 'all',
  scopePaths: string[]
): { scopePaths: string[]; scopeOnly: boolean }

export function buildMobileAgentHistorySections(
  sessions: Record<string, object>[],
  options: {
    query: string
    agents: string[]
    sort: 'newest' | 'oldest'
    scope: 'workspace' | 'project' | 'all'
    scopeFilterPaths: string[]
    activeWorktreePath: string | null
    now: number
  },
  t: (key: string, fallback: string) => string
): MobileAgentHistorySection[]

export function buildMobileAgentHistoryCard(
  session: Record<string, object>,
  activeWorktreePath: string | null,
  now: number,
  t: (key: string, fallback: string) => string
): MobileAgentHistoryCard

export const WORKTREE_PS_FULL_LIMIT: number

export class WorktreeCatalogSnapshotClient {
  constructor(
    request?: (
      client: AdapterRpcClient,
      hostId: string,
      params: { snapshotId: string | null }
    ) => Promise<object>
  )
  fetch(client: AdapterRpcClient, hostId: string): Promise<Record<string, object>>
  read(client: AdapterRpcClient, hostId: string): Promise<Record<string, object>[] | null>
  admit(pending: Record<string, object>): Record<string, object>[] | null
}

export function sendAgentActivity(
  client: AdapterRpcClient,
  paneKeys: string[],
  change: { unread: boolean } | { cleared: true },
  options?: { timeoutMs?: number; upToTimestamp?: number }
): Promise<void>

export function adapterTranslate(
  key: string,
  fallback: string,
  options?: Record<string, object | string | number | boolean>
): string

export const DEFAULT_NOTIFICATION_DELIVERY: NotificationDeliveryPreferences

export function notificationPreferencesFilter(value: NotificationDeliveryPreferences): {
  onlyWhenDesktopAway: boolean
  onlyWhenAgentNeedsInput: boolean
  sound: boolean
}

export function mapPushAgentState(
  source: string,
  state: string | undefined
): 'needs-input' | 'finished' | null | undefined

export function isAgentNeedsInputAlert(
  source: string | undefined,
  agentState: string | undefined
): boolean

export function allowsMobilePushDelivery(
  filter: {
    onlyWhenDesktopAway?: boolean
    onlyWhenAgentNeedsInput?: boolean
    sound?: boolean
  },
  event: Record<string, object>
): boolean

export function mobilePushAlertContent(event: Record<string, object>): {
  source: string
  agentState: 'needs-input' | 'finished' | null
  notificationSeq: number
  notificationEpoch: string
  title: string
  body: string
} | null

export const NOTIFICATION_COOLDOWN_MS: number

export function reserveNotificationCooldown(
  recentNotifications: Map<string, number>,
  dedupeKey: string,
  now: number
): boolean

export function readPushNotificationIdentity(value: object): PushNotificationIdentity | null

export function registerLocaleCatalog(locale: string, catalog: object): void

export function setLocaleCatalogLoader(
  loader: ((locale: string) => object | Promise<object>) | null
): void
