import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import type { TerminalCustomKey, UiLanguagePreference } from '../persistence/settings-store';

export type { TerminalCustomKey, UiLanguagePreference };

export interface KitOperationResult {
  ok: boolean;
  message: string;
  code?: number;
}

// ---------------------------------------------------------------------------
// AuthKit (UserAuthenticationKit: biometric / PIN gate)
// ---------------------------------------------------------------------------
export type BiometricKind = 'face' | 'fingerprint' | 'pin' | 'none';

export interface AuthAvailability {
  available: boolean;
  supportedKinds: BiometricKind[];
  message: string;
}

export interface AuthPromptOptions {
  title: string;
  reason: string;
  allowPinFallback?: boolean;
}

export interface AuthResult {
  authenticated: boolean;
  cancelled: boolean;
  message: string;
  code?: number;
}

export interface AuthKitService {
  isAvailable(): Promise<AuthAvailability>;
  authenticate(options: AuthPromptOptions): Promise<AuthResult>;
}

// ---------------------------------------------------------------------------
// DocumentPicker & PhotoPicker (CoreFileKit / MediaLibraryKit)
// ---------------------------------------------------------------------------
export type AttachmentKind = 'file' | 'image' | 'video';

export interface PickedAttachment {
  uri: string;
  name: string;
  mimeType: string;
  sizeBytes: number;
  kind: AttachmentKind;
}

export interface DocumentPickOptions {
  maxSelectNumber?: number;
  fileSuffixFilters?: string[];
}

export interface DocumentSaveOptions {
  suggestedFileName: string;
  content: string;
  mimeType?: string;
}

export interface SaveDocumentResult {
  ok: boolean;
  uri: string;
  message: string;
}

export interface FilePickerService {
  pickDocuments(options?: DocumentPickOptions): Promise<PickedAttachment[]>;
  saveDocument(options: DocumentSaveOptions): Promise<SaveDocumentResult>;
  readFileAsText(uri: string, maxBytes?: number): Promise<string>;
  readFileAsBase64(uri: string, maxBytes?: number): Promise<string>;
}

export interface PhotoPickOptions {
  maxSelectNumber?: number;
  allowVideo?: boolean;
}

export interface PhotoPickerService {
  pickMedia(options?: PhotoPickOptions): Promise<PickedAttachment[]>;
}

// ---------------------------------------------------------------------------
// Pasteboard (BasicServicesKit pasteboard)
// ---------------------------------------------------------------------------
export interface PasteboardReadResult {
  ok: boolean;
  text: string;
  empty: boolean;
  denied: boolean;
  error: string;
}

export interface PasteboardService {
  copyText(text: string): Promise<boolean>;
  readText(): Promise<string>;
  readTextDetailed(): Promise<PasteboardReadResult>;
  copyUri(uri: string, mimeType?: string): Promise<boolean>;
  hasText(): Promise<boolean>;
}

// ---------------------------------------------------------------------------
// ScanKit (QR scan + QR generation)
// ---------------------------------------------------------------------------
export interface ScanQrResult {
  ok: boolean;
  cancelled: boolean;
  text: string;
  message: string;
}

export interface QrGenerateResult {
  ok: boolean;
  pixelMap: image.PixelMap | null;
  message: string;
}

export interface ScanKitService {
  scanQrCode(context: common.UIAbilityContext): Promise<ScanQrResult>;
  generateQrPixelMap(content: string, sizePx?: number): Promise<QrGenerateResult>;
}

// ---------------------------------------------------------------------------
// Dictation (CoreSpeechKit speechRecognizer)
// ---------------------------------------------------------------------------
export interface DictationOptions {
  language?: string;
  maxAudioDurationMs?: number;
}

export interface DictationCallbacks {
  onPartialResult?: (text: string) => void;
  onFinalResult?: (text: string) => void;
  onError?: (code: number, message: string) => void;
  onStateChange?: (listening: boolean) => void;
}

export interface DictationService {
  isAvailable(): boolean;
  startListening(options: DictationOptions, callbacks: DictationCallbacks): Promise<KitOperationResult>;
  stopListening(): Promise<void>;
  cancel(): Promise<void>;
  isListening(): boolean;
}

// ---------------------------------------------------------------------------
// (AudioSessionService removed - unused)

// ---------------------------------------------------------------------------
// Haptics (SensorServiceKit vibrator)
// ---------------------------------------------------------------------------
export type HapticStyle = 'light' | 'medium' | 'heavy' | 'selection';
export type HapticNotificationKind = 'success' | 'warning' | 'error';

export interface HapticsService {
  impact(style?: HapticStyle): void;
  notify(kind: HapticNotificationKind): void;
  setEnabled(enabled: boolean): void;
  isEnabled(): boolean;
}

// ---------------------------------------------------------------------------
// KeepAwake (ArkUI Window keepScreenOn)
// ---------------------------------------------------------------------------
export interface KeepAwakeService {
  setKeepScreenOn(enabled: boolean): Promise<boolean>;
  isKeepScreenOn(): boolean;
}

// ---------------------------------------------------------------------------
// ShareKit (systemShare)
// ---------------------------------------------------------------------------
export interface ShareTextPayload {
  title: string;
  text: string;
  description?: string;
}

export interface ShareFilePayload {
  title: string;
  fileUri: string;
  mimeType: string;
  description?: string;
}

export interface ShareKitService {
  shareText(payload: ShareTextPayload): Promise<KitOperationResult>;
  shareFile(payload: ShareFilePayload): Promise<KitOperationResult>;
}

// ---------------------------------------------------------------------------
// PdfExport (PDFKit pdfService)
// ---------------------------------------------------------------------------
export interface PdfExportSection {
  heading: string;
  body: string;
}

export interface PdfExportRequest {
  title: string;
  subtitle?: string;
  fileName?: string;
  sections: PdfExportSection[];
}

export interface PdfExportResult {
  ok: boolean;
  filePath: string;
  fileUri: string;
  pageCount: number;
  message: string;
}

export interface PdfExportService {
  exportReportToPdf(request: PdfExportRequest): Promise<PdfExportResult>;
  exportAndSharePdf(request: PdfExportRequest): Promise<PdfExportResult>;
}

// ---------------------------------------------------------------------------
// AppLinking (orca:// deep-link routing)
// ---------------------------------------------------------------------------
export type DeepLinkRouteKind = 'host' | 'session' | 'pair' | 'tasks' | 'settings';

export interface DeepLinkTarget {
  kind: DeepLinkRouteKind;
  rawUri: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
  pairCode: string;
}

export interface AppLinkingService {
  parseDeepLink(uri: string): DeepLinkTarget | null;
  buildHostDeepLink(hostId: string, worktreeId?: string, paneKey?: string): string;
  publishDeepLink(target: DeepLinkTarget): void;
  consumePendingDeepLink(): DeepLinkTarget | null;
  subscribe(listener: (target: DeepLinkTarget) => void): () => void;
}

// ---------------------------------------------------------------------------
// LiveViewKit (liveViewManager agent status / approval)
// ---------------------------------------------------------------------------
export type LiveViewPhase = 'running' | 'approval' | 'completed' | 'error';
export type LiveViewSupportIssue = 'none' | 'system-disabled' | 'no-entitlement';

export interface LiveViewSessionItem {
  title: string;
  agentName: string;
  hostName?: string;
  phase: LiveViewPhase;
  isBot?: boolean;
}

export interface LiveViewAgentPayload {
  liveViewId?: number;
  hostId: string;
  hostName: string;
  worktreeId: string;
  paneKey: string;
  agentName: string;
  agentType?: string;
  botId?: string;
  botMascot?: string;
  isBot?: boolean;
  title: string;
  statusText: string;
  phase: LiveViewPhase;
  progress?: number;
  startedAtMs?: number;
  sound?: boolean;
  forceProbe?: boolean;
  sessions?: LiveViewSessionItem[];
  totalSessionCount?: number;
}

export interface LiveViewService {
  isSupported(): Promise<boolean>;
  getSupportIssue(): LiveViewSupportIssue;
  upsertAgentStatus(payload: LiveViewAgentPayload): Promise<KitOperationResult>;
  stopAgentStatus(liveViewId?: number): Promise<KitOperationResult>;
  stopAll(): Promise<void>;
}

// ---------------------------------------------------------------------------
// PushKit (pushService token + dismiss hook; graceful degradation w/o AGC)
// ---------------------------------------------------------------------------
export interface PushInitResult {
  supported: boolean;
  token: string;
  statusNote: string;
}

export interface PushKitService {
  initialize(): Promise<PushInitResult>;
  getCachedToken(): string;
  isSupported(): boolean;
  isRegistered(): boolean;
  isRegisteredForHost(hostId: string): boolean;
  markRegistered(hostId: string): void;
  markUnregistered(hostId: string): void;
  subscribeTokenReady(listener: (token: string) => void): () => void;
  subscribeStatusChange(listener: () => void): () => void;
  getStatusNote(): string;
  dismissNotification(notificationId: number): Promise<void>;
}

// ---------------------------------------------------------------------------
// (RdbStoreService removed - unused write-only cache)

// ---------------------------------------------------------------------------
// SettingsStore (ArkData Preferences for user preferences)
// ---------------------------------------------------------------------------
export type ThemePreference = 'system' | 'light' | 'dark';
export type LanguagePreference = UiLanguagePreference;
export type HomeTabId = 'feed' | 'bots' | 'agents' | 'workspaces' | 'tasks';
export type AgentGroupByPreference = 'status' | 'workspace' | 'project' | 'agent' | 'desktop';
export type BotsFilterPreference = 'all' | 'needs-you' | 'active' | 'paused';
export type FeedFilterPreference = 'all' | 'needs-you' | 'running';
export type AgentsFilterPreference = 'all' | 'needs-you' | 'running' | 'unread';
export type WorkspacesGroupBy = 'desktop' | 'recent';

export type TasksProvider = 'github' | 'gitlab' | 'linear' | 'jira';
export type GitHubTaskKind = 'issues' | 'prs';
export type GitHubTaskPreset = 'issues' | 'my_issues' | 'prs' | 'my_prs' | 'review_requested';
export type GitLabTaskView = 'issues' | 'mrs' | 'todos';
export type GitLabTaskFilter = 'opened' | 'merged' | 'closed' | 'all';
export type LinearTaskFilter = 'assigned' | 'created' | 'completed' | 'all';
export type LinearTaskGroupBy = 'status' | 'assignee' | 'priority' | 'team' | 'none';
export type LinearTaskOrderBy = 'priority' | 'updated' | 'identifier';
export type JiraTaskFilter = 'assigned' | 'reported' | 'all';
export type TasksSortBy = 'updated' | 'repository';

export interface FeedFilterState {
  filter: FeedFilterPreference;
  searchQuery: string;
}

export interface WorkspacesFilterState {
  groupBy: WorkspacesGroupBy;
  onlyActive: boolean;
  hideFolders: boolean;
  searchQuery: string;
}

export interface TasksFilterState {
  provider: TasksProvider;
  searchQuery: string;
  githubKind: GitHubTaskKind;
  githubPreset: GitHubTaskPreset;
  githubRepoIds: string[];
  gitlabView: GitLabTaskView;
  gitlabFilter: GitLabTaskFilter;
  linearFilter: LinearTaskFilter;
  linearGroupBy: LinearTaskGroupBy;
  linearOrderBy: LinearTaskOrderBy;
  linearWorkspaceId: string;
  jiraFilter: JiraTaskFilter;
  jiraSiteId: string;
  sortBy: TasksSortBy;
}

export type FeedQuickActionKind =
  | 'agent-approval'
  | 'agent-question'
  | 'bot-item-options'
  | 'bot-access-request'
  | 'running-controls';

export type FeedQuickActionOptionTone = 'primary' | 'danger' | 'neutral' | 'recommended';

export interface FeedQuickActionOption {
  id: string;
  label: string;
  detail: string;
  tone: FeedQuickActionOptionTone;
  recommended: boolean;
  selected: boolean;
}

export interface FeedCardActionStrip {
  kind: FeedQuickActionKind;
  hostId: string;
  sessionId: string;
  fence: number;
  itemId: string;
  revision: number;
  questionId: string;
  botId: string;
  botItemUid: string;
  askEventId: string;
  othersLastEventId?: string;
  decisionIndex: number;
  accessRequestId: string;
  promptText: string;
  contextText?: string;
  options: FeedQuickActionOption[];
  supportsOtherInput: boolean;
  supportsFeedback: boolean;
  supportsOpenChat: boolean;
  busy: boolean;
  errorText: string;
}

export type SetupDecisionMode = 'inherit' | 'run' | 'skip';
export type AgentSessionMode = 'chat' | 'terminal';

export interface WorkspaceCreateRequest {
  hostId: string;
  repoId: string;
  isGit: boolean;
  name: string;
  nameWasGenerated: boolean;
  baseBranch: string;
  agentId: string;
  setupDecision: SetupDecisionMode;
  comment: string;
}

export interface AgentSessionCreateRequest {
  hostId: string;
  worktreeId: string;
  mode: AgentSessionMode;
  agentId: string;
  initialPrompt: string;
}

export interface TaskCommentModel {
  id: string;
  author: string;
  body: string;
  createdAt: string;
  age: string;
}

export interface TaskDetailModel {
  body: string;
  labels: string[];
  assignees: string[];
  state: string;
  url: string;
  mergeable: string;
  comments: TaskCommentModel[];
}

export interface AppSettings {
  theme: ThemePreference;
  language: LanguagePreference;
  terminalFontSize: number;
  terminalFontFamily: string;
  keepScreenOn: boolean;
  hapticsEnabled: boolean;
  biometricGuardEnabled: boolean;
  notificationsEnabled: boolean;
  notifyOnlyWhenDesktopAway: boolean;
  notifyOnlyWhenAgentNeedsInput: boolean;
  notifySound: boolean;
  notifySuppressWhileViewing: boolean;
  onboardingCompleted: boolean;
  agentGroupBy: AgentGroupByPreference;
  agentShowWorkers: boolean;
  agentUnreadOnly: boolean;
  botsFilter: BotsFilterPreference;
  deviceSidebarOpen: boolean;
  feedFilter: FeedFilterPreference;
  agentsFilter: AgentsFilterPreference;
  workspacesGroupBy: WorkspacesGroupBy;
  workspacesOnlyActive: boolean;
  workspacesHideFolders: boolean;
  tasksProvider: TasksProvider;
  splitLayout: string;
  smartRail: boolean;
  hiddenTerminalKeys: string[];
  liveViewEnabled: boolean;
  privacyPolicyAccepted: boolean;
  diagnosticLogsEnabled: boolean;
  demoModeEnabled: boolean;
  demoSessionFilter: string;
}

export interface AppSettingsPatch {
  theme?: ThemePreference;
  language?: LanguagePreference;
  terminalFontSize?: number;
  terminalFontFamily?: string;
  keepScreenOn?: boolean;
  hapticsEnabled?: boolean;
  biometricGuardEnabled?: boolean;
  notificationsEnabled?: boolean;
  notifyOnlyWhenDesktopAway?: boolean;
  notifyOnlyWhenAgentNeedsInput?: boolean;
  notifySound?: boolean;
  notifySuppressWhileViewing?: boolean;
  onboardingCompleted?: boolean;
  agentGroupBy?: AgentGroupByPreference;
  agentShowWorkers?: boolean;
  agentUnreadOnly?: boolean;
  botsFilter?: BotsFilterPreference;
  deviceSidebarOpen?: boolean;
  feedFilter?: FeedFilterPreference;
  agentsFilter?: AgentsFilterPreference;
  workspacesGroupBy?: WorkspacesGroupBy;
  workspacesOnlyActive?: boolean;
  workspacesHideFolders?: boolean;
  tasksProvider?: TasksProvider;
  splitLayout?: string;
  smartRail?: boolean;
  hiddenTerminalKeys?: string[];
  liveViewEnabled?: boolean;
  privacyPolicyAccepted?: boolean;
  diagnosticLogsEnabled?: boolean;
  demoModeEnabled?: boolean;
  demoSessionFilter?: string;
}

export interface SettingsStoreService {
  load(): Promise<AppSettings>;
  save(settings: AppSettings): Promise<void>;
  patch(partial: AppSettingsPatch): Promise<AppSettings>;
  getCached(): AppSettings;
  getUiLanguagePreference(): UiLanguagePreference;
  setUiLanguagePreference(language: UiLanguagePreference): Promise<UiLanguagePreference>;
  loadCustomTerminalKeys(): TerminalCustomKey[];
  saveCustomTerminalKeys(keys: TerminalCustomKey[]): Promise<void>;
}

export type OrcaWidgetItemTone = 'attention' | 'running' | 'done' | 'idle';

export interface OrcaWidgetFocusItem {
  title: string;
  subtitle: string;
  tone: OrcaWidgetItemTone;
  badge: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
  targetTab: string;
  canCancel?: boolean;
}

export interface OrcaCardSummaryInput {
  title?: string;
  hostCount: number;
  onlineHostCount?: number;
  activeAgents: number;
  pendingApprovals: number;
  statusText?: string;
  items?: OrcaWidgetFocusItem[];
}

// ---------------------------------------------------------------------------
// Unified SystemKitsFacade
// ---------------------------------------------------------------------------
export interface SystemKitsFacade {
  readonly auth: AuthKitService;
  readonly files: FilePickerService;
  readonly photos: PhotoPickerService;
  readonly pasteboard: PasteboardService;
  readonly scan: ScanKitService;
  readonly dictation: DictationService;
  readonly haptics: HapticsService;
  readonly keepAwake: KeepAwakeService;
  readonly share: ShareKitService;
  readonly pdf: PdfExportService;
  readonly appLinking: AppLinkingService;
  readonly liveView: LiveViewService;
  readonly push: PushKitService;
  readonly settings: SettingsStoreService;

  init(context: common.UIAbilityContext): Promise<void>;
  isInitialized(): boolean;
  syncWidgetSummary(summary: OrcaCardSummaryInput): Promise<number>;
  refreshWidgetLocale(): Promise<number>;
  setWidgetRefreshHandler(handler: (() => Promise<void>) | null): void;
  triggerSilentWidgetRefresh(context?: common.Context): Promise<void>;
  subscribeLocaleChange(listener: (resolvedLocale: string) => void): () => void;
}
