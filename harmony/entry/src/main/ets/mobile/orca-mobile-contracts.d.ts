export type HomeRow = {
  key?: string
  title: string
  detail: string
  workspace: string
  pane: string
  age?: string
  state?: string
  botId?: string
  botSession?: string
  uploadBotId?: string
  avatarVersion?: string
  avatarUri?: string
  mascot?: string
  avatarColor?: string
  avatarText?: string
  paused?: boolean
  botAgent?: string
  needsYou?: number
  groupTitle?: string
  group?: string
  place?: string
  hostId?: string
  unread?: boolean
  agentType?: string
  stateWord?: string
  forked?: boolean
  clearable?: boolean
  parentId?: string
  depth?: number
  workerCount?: number
  workers?: HomeRow[]
  desktopName?: string
  executionHost?: string
  executionHostId?: string
  asking?: boolean
  dot?: string
  stale?: boolean
  offline?: boolean
  activityAt?: number
  sidebarOrder?: number
}

export type PendingAgentActivity = {
  unread?: boolean
  cleared?: boolean
}

export type FeedCatalog = {
  id: string
  name?: string
  connected?: boolean
  offlineSince?: number
  workspaces: object[]
}

export type RepoOption = { id: string; value: string }

export type RepoCatalogOption = {
  id: string
  value: string
  kind: string
  isGit: boolean
  executionHostId: string
  connectionId: string
  path: string
}

export type BlankWorkspaceCreateArgs = {
  repoId: string
  name: string
  nameWasGenerated: boolean
  agentId?: string
  setupDecision?: 'run' | 'skip' | 'inherit'
  baseBranch?: string
  comment?: string
  clientMutationId?: string
}

export type TerminalView = {
  write(text: string): void
  dispose(): void
}

export type TerminalQueryReplyPort = {
  sendRequest(method: string, params?: object, opts?: object): Promise<object>
}

export type TerminalSubscriptionSet = {
  has(handle: string): boolean
}

export type ProbeRpcClient = {
  sendRequest(method: string, params?: object, options?: object): Promise<object>
  getState(): string
  onStateChange(listener: (state: string) => void): () => void
  close(): void
}

export type RelayCredentialEntry = {
  token: string
  hash: string
  version: number
  expiresAt: number
}

export type PendingRelayCredentialEntry = {
  token: string
  hash: string
  reqId: string
}

export type MobileRelayCredentialBundle = {
  v: 1
  hostId: string
  deviceToken: string
  current: RelayCredentialEntry
  grace?: RelayCredentialEntry
  pending?: PendingRelayCredentialEntry
  invite?: { token: string; expiresAt: number }
}

export type DeviceResumeConfirmed = {
  acceptedAs: 'current' | 'grace'
  renewed: boolean
  currentVersion: number
  resumeExpiresAt: number
  graceExpiresAt?: number
}

export type RelayRequestPort = {
  sendRequest(method: string, params?: object): Promise<object>
}

export type AdapterRpcClient = {
  sendRequest(method: string, params?: object, options?: object): Promise<object>
  subscribe(
    method: string,
    params: object,
    onData: (result: object) => void,
    options?: object
  ): () => void
  updateTerminalSubscriptionViewport(
    terminal: string,
    viewport: { cols: number; rows: number }
  ): void
  getState(): string
  getGeneration?(): number
  getReconnectAttempt(): number
  getLastConnectedAt(): number | null
  onStateChange(listener: (state: string) => void): () => void
  notifyForeground(reason?: string): void
  close(): void
}

export type NewWorktreeRuntimeCapabilities = {
  tasksSupported: boolean
  worktreeCreateIdempotency: { dedupeTtlMs: number } | false
  agentLaunch: { replay: boolean; reportsSetupTrustMismatch?: boolean } | false
  branchIntentV2: boolean
  branchIntentV2Request: boolean
  hostPlatform: string | null
}

export type KeyEntry = { id: string; label: string; bytes: string }

export type ChatAgent = { id: string; label: string }

export type SmartKey = { id: string; label: string; writes: string[]; primary?: boolean }

export type CardAgent = {
  pane: string
  agent: string
  depth: number
  state: string
  stateLabel: string
  title: string
  age: string
}

export type ComputerCard = {
  id: string
  title: string
  active: boolean
  unread: boolean
  state: string
  count: number
  pr: string
  repo: string
  meta: string
  host: string
  executionHostId?: string
  compactAgents: boolean
  agents: CardAgent[]
  pinned?: boolean
  isFolder?: boolean
  branch?: string
  path?: string
  activityAt?: number
}

export type ComputerSection = { key: string; title: string; cards: ComputerCard[] }

export type QuickLaunchOptions = {
  startupCommand?: string
  startupCommandDelivery?: string
  agentPrompt?: string
  initialPrompt?: string
}

export type QuickLaunch = {
  agent?: string
  options: QuickLaunchOptions
}

export type TerminalOutputAckController = {
  readonly capabilities: Record<string, number>
  start(subscribed: Record<string, object>): void
  owe(event: Record<string, object>): (() => void) | null
}
