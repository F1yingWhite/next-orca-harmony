import { SessionTab, Workspace } from '../application/agent-catalog-service';
import { ChatPage, ChatRow, ChatToolItem } from '../application/chat-transcript';
import { BotAutomationEntry, BotDetailSnapshot, BotSettingsData } from '../application/home-catalog';
import {
  agentRows,
  ApprovalCard,
  BotChatEntry,
  BotItemEntry,
  HomeRow,
  parseAccountsSnapshotFromReply,
  parseHomeStatsRow
} from '../mobile/orca-mobile';
import { PairedHost } from '../persistence/host-store';
import { FeedCardActionStrip, FeedQuickActionOption } from '../platform/contracts';
import { ConnectionState } from '../transport/direct-transport';
import { ConnectionPath } from '../transport/transport-types';
import { DEMO_SHOWCASE_HOST_PREFIX } from './demo-mode-mask';
import { SessionOptionsState } from './SessionStore';

export const DEMO_HOST_MAC_ID: string = `${DEMO_SHOWCASE_HOST_PREFIX}1`;
export const DEMO_HOST_LINUX_ID: string = `${DEMO_SHOWCASE_HOST_PREFIX}2`;

export const DEMO_WS_PODPILOT_ID: string = 'demo-ws-podpilot-ios';
export const DEMO_WS_GATEWAY_ID: string = 'demo-ws-cloud-gateway';
export const DEMO_WS_DOCS_ID: string = 'demo-ws-docs-site';
export const DEMO_WS_WORKER_ID: string = 'demo-ws-edge-worker';

export const DEMO_SESSION_PODPILOT_ID: string = 'demo-sess-podpilot';
export const DEMO_SESSION_GATEWAY_ID: string = 'demo-sess-gateway';
export const DEMO_SESSION_DOCS_ID: string = 'demo-sess-docs';
export const DEMO_SESSION_WORKER_ID: string = 'demo-sess-worker';
export const DEMO_SESSION_BOT_RELEASE_ID: string = 'demo-sess-bot-release';
export const DEMO_SESSION_BOT_CI_ID: string = 'demo-sess-bot-ci';

export const DEMO_PANE_PODPILOT: string = `structured-agent-session-${DEMO_SESSION_PODPILOT_ID}:pane-1`;
export const DEMO_PANE_GATEWAY: string = `structured-agent-session-${DEMO_SESSION_GATEWAY_ID}:pane-1`;
export const DEMO_PANE_DOCS: string = `structured-agent-session-${DEMO_SESSION_DOCS_ID}:pane-1`;
export const DEMO_PANE_WORKER: string = `structured-agent-session-${DEMO_SESSION_WORKER_ID}:pane-1`;

export const DEMO_BOT_RELEASE_ID: string = 'demo-bot-release';
export const DEMO_BOT_CI_ID: string = 'demo-bot-ci';

export interface DemoShowcaseDataset {
  hosts: PairedHost[];
  connectedIds: string[];
  hostStates: Map<string, ConnectionState>;
  hostPaths: Map<string, ConnectionPath>;
  hostLatencyMs: Map<string, number>;
  hostCatalogs: Map<string, Workspace[]>;
  hostBotsByHost: Map<string, HomeRow[]>;
  hostUiMap: Map<string, Record<string, Object>>;
  hostSettingsMap: Map<string, Record<string, Object>>;
  hostPlatformMap: Map<string, Record<string, Object>>;
  feedStrips: Map<string, FeedCardActionStrip>;
  usageSnapshotsByHost: Map<string, object>;
  usageStatsByHost: Map<string, object>;
}

function isZhLanguage(language: string): boolean {
  return language.trim().toLowerCase().startsWith('zh');
}

function buildDemoHosts(): PairedHost[] {
  return [
    {
      id: DEMO_HOST_MAC_ID,
      name: 'Demo MacBook Pro',
      endpoint: 'ws://192.168.1.24:6768',
      vpnEndpoint: 'ws://100.64.12.8:6768',
      publicKeyB64: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      fingerprint: 'demo-fp-macbook-pro',
      connectionPreference: 'auto',
      relay: {
        v: 1,
        directorUrl: 'https://relay.demo-host.local',
        cellUrl: 'https://cell.demo-host.local',
        assignmentEpoch: 3,
        relayHostId: 'demo-relay-host',
        e2eeFraming: 2
      }
    },
    {
      id: DEMO_HOST_LINUX_ID,
      name: 'Build Server #2',
      endpoint: 'ws://192.168.1.48:6768',
      vpnEndpoint: 'ws://100.64.12.19:6768',
      publicKeyB64: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=',
      fingerprint: 'demo-fp-build-server-2',
      connectionPreference: 'tailscale',
      relay: {
        v: 1,
        directorUrl: 'https://relay.demo-host.local',
        cellUrl: 'https://cell.demo-host.local',
        assignmentEpoch: 5,
        relayHostId: 'demo-relay-host',
        e2eeFraming: 2
      }
    }
  ];
}

function makeRawAgent(
  paneKey: string,
  agentType: string,
  state: string,
  status: string,
  title: string,
  lastAssistantMessage: string,
  sortAt: number,
  unread: boolean,
  clearable: boolean
): Record<string, Object> {
  const activity: Record<string, Object> = {
    'listed': true,
    'status': status,
    'title': title,
    'unread': unread,
    'clearable': clearable,
    'sortAt': sortAt
  };
  return {
    'paneKey': paneKey,
    'agentType': agentType,
    'state': state,
    'stateStartedAt': sortAt,
    'conversationName': title,
    'lastAssistantMessage': lastAssistantMessage,
    'hasLivePty': true,
    'activity': activity
  };
}

function makeWorkspace(
  worktreeId: string,
  repoId: string,
  repo: string,
  path: string,
  branch: string,
  displayName: string,
  prNumber: number,
  liveTerminalCount: number,
  isActive: boolean,
  isPinned: boolean,
  unread: boolean,
  sidebarStatus: string,
  lastOutputAt: number,
  rawAgents: Record<string, Object>[]
): Workspace {
  const linkedPR: Record<string, Object> = { 'number': prNumber };
  const raw: Record<string, Object> = {
    'worktreeId': worktreeId,
    'repoId': repoId,
    'repo': repo,
    'path': path,
    'branch': branch,
    'displayName': displayName,
    'liveTerminalCount': liveTerminalCount,
    'hasAttachedPty': liveTerminalCount > 0,
    'unread': unread,
    'isActive': isActive,
    'isPinned': isPinned,
    'sidebarStatus': sidebarStatus,
    'linkedPR': linkedPR,
    'lastOutputAt': lastOutputAt,
    'agents': rawAgents as Object[]
  };
  return new Workspace(worktreeId, displayName, repo, path, sidebarStatus, agentRows([raw]), raw);
}

function buildShowcaseFeedStrips(zh: boolean): Map<string, FeedCardActionStrip> {
  const strips: Map<string, FeedCardActionStrip> = new Map();
  const options: FeedQuickActionOption[] = [
    {
      id: 'allow',
      label: zh ? '允许一次' : 'Allow once',
      detail: '',
      tone: 'primary',
      recommended: true,
      selected: false
    },
    {
      id: 'allow-workspace',
      label: zh ? '始终允许此命令' : 'Always allow',
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    },
    {
      id: 'deny',
      label: zh ? '拒绝' : 'Deny',
      detail: '',
      tone: 'danger',
      recommended: false,
      selected: false
    }
  ];
  const podpilotStrip: FeedCardActionStrip = {
    kind: 'agent-approval',
    hostId: DEMO_HOST_MAC_ID,
    sessionId: DEMO_SESSION_PODPILOT_ID,
    fence: 4,
    itemId: 'demo-approval-podpilot-1',
    revision: 1,
    questionId: '',
    botId: '',
    botItemUid: '',
    askEventId: '',
    decisionIndex: 0,
    accessRequestId: '',
    promptText: zh
      ? '请求执行测试命令: swift test --filter OfflineSyncQueueTests'
      : 'Run test suite: swift test --filter OfflineSyncQueueTests',
    options: options,
    supportsOtherInput: false,
    supportsFeedback: false,
    supportsOpenChat: true,
    busy: false,
    errorText: ''
  };
  strips.set(`agent:${DEMO_HOST_MAC_ID}:${DEMO_PANE_PODPILOT}`, podpilotStrip);
  return strips;
}

interface ShowcaseClaudeAccount {
  id: string;
  email: string;
  displayName: string;
  managedAuthRuntime: string;
  authMethod: string;
}

interface ShowcaseCodexAccount {
  id: string;
  email: string;
  displayName: string;
  managedHomeRuntime: string;
  updatedAt: number;
}

interface ShowcaseClaudeSection {
  accounts: ShowcaseClaudeAccount[];
  activeAccountId: string;
}

interface ShowcaseCodexSection {
  accounts: ShowcaseCodexAccount[];
  activeAccountId: string;
}

interface ShowcaseUsageWindow {
  usedPercent: number;
  windowMinutes: number;
  resetsAt: number;
  resetDescription: string | null;
}

interface ShowcaseReadingAccount {
  accountId: string;
  runtime: string;
  wslDistro: string | null;
}

interface ShowcaseUsageMetadata {
  readingAccount: ShowcaseReadingAccount;
}

interface ShowcaseProviderRateLimit {
  provider: string;
  session: ShowcaseUsageWindow;
  weekly: ShowcaseUsageWindow;
  updatedAt: number;
  error: string | null;
  status: string;
  usageMetadata: ShowcaseUsageMetadata;
}

interface ShowcaseRateLimits {
  claude: ShowcaseProviderRateLimit;
  codex: ShowcaseProviderRateLimit;
  inactiveClaudeAccounts: ShowcaseClaudeAccount[];
  inactiveCodexAccounts: ShowcaseCodexAccount[];
}

interface ShowcaseUsagePayload {
  claude: ShowcaseClaudeSection;
  codex: ShowcaseCodexSection;
  rateLimits: ShowcaseRateLimits;
}

function buildShowcaseUsageSnapshot(now: number, claudeUsedPct: number, codexUsedPct: number): object {
  const fiveHourReset = now + 2 * 3600 * 1000 + 35 * 60 * 1000;
  const weeklyReset = now + 4 * 24 * 3600 * 1000;
  const raw: ShowcaseUsagePayload = {
    claude: {
      accounts: [
        {
          id: 'demo-claude-pro',
          email: 'demo-engineer@example.invalid',
          displayName: 'Demo Engineer',
          managedAuthRuntime: 'host',
          authMethod: 'subscription-oauth'
        }
      ],
      activeAccountId: 'demo-claude-pro'
    },
    codex: {
      accounts: [
        {
          id: 'demo-codex-team',
          email: 'ci-bot@example.invalid',
          displayName: 'Demo Workspace',
          managedHomeRuntime: 'host',
          updatedAt: now - 300000
        }
      ],
      activeAccountId: 'demo-codex-team'
    },
    rateLimits: {
      claude: {
        provider: 'claude',
        session: {
          usedPercent: claudeUsedPct,
          windowMinutes: 300,
          resetsAt: fiveHourReset,
          resetDescription: null
        },
        weekly: {
          usedPercent: Math.min(95, claudeUsedPct + 14),
          windowMinutes: 10080,
          resetsAt: weeklyReset,
          resetDescription: null
        },
        updatedAt: now - 90000,
        error: null,
        status: 'ok',
        usageMetadata: {
          readingAccount: {
            accountId: 'demo-claude-pro',
            runtime: 'host',
            wslDistro: null
          }
        }
      },
      codex: {
        provider: 'codex',
        session: {
          usedPercent: codexUsedPct,
          windowMinutes: 300,
          resetsAt: fiveHourReset + 45 * 60 * 1000,
          resetDescription: null
        },
        weekly: {
          usedPercent: Math.min(90, codexUsedPct + 9),
          windowMinutes: 10080,
          resetsAt: weeklyReset + 12 * 3600 * 1000,
          resetDescription: null
        },
        updatedAt: now - 120000,
        error: null,
        status: 'ok',
        usageMetadata: {
          readingAccount: {
            accountId: 'demo-codex-team',
            runtime: 'host',
            wslDistro: null
          }
        }
      },
      inactiveClaudeAccounts: [],
      inactiveCodexAccounts: []
    }
  };
  const parsed = parseAccountsSnapshotFromReply(raw);
  return parsed.snapshot ?? raw;
}

export function buildDemoShowcaseDataset(language: string, now: number = Date.now()): DemoShowcaseDataset {
  const zh = isZhLanguage(language);
  const hosts = buildDemoHosts();
  const connectedIds = [DEMO_HOST_MAC_ID, DEMO_HOST_LINUX_ID];

  const hostStates: Map<string, ConnectionState> = new Map();
  hostStates.set(DEMO_HOST_MAC_ID, 'connected');
  hostStates.set(DEMO_HOST_LINUX_ID, 'connected');

  const hostPaths: Map<string, ConnectionPath> = new Map();
  hostPaths.set(DEMO_HOST_MAC_ID, 'lan');
  hostPaths.set(DEMO_HOST_LINUX_ID, 'tailscale');

  const hostLatencyMs: Map<string, number> = new Map();
  hostLatencyMs.set(DEMO_HOST_MAC_ID, 12);
  hostLatencyMs.set(DEMO_HOST_LINUX_ID, 28);

  const wsPodpilot = makeWorkspace(
    DEMO_WS_PODPILOT_ID,
    'demo-repo-podpilot-ios',
    'podpilot-ios',
    '/Users/demo/Developer/podpilot-ios',
    'refs/heads/feat/offline-sync',
    'podpilot-ios',
    148,
    2,
    true,
    true,
    false,
    'permission',
    now - 2 * 60 * 1000,
    [
      makeRawAgent(
        DEMO_PANE_PODPILOT,
        'claude',
        'waiting',
        'permission',
        zh ? '离线队列与本地缓存同步' : 'Offline sync queue & local cache',
        zh
          ? '已更新 SyncQueueStore.swift 并发重试逻辑，请求运行单元测试。'
          : 'Updated SyncQueueStore.swift retry backoff; requesting permission to run unit tests.',
        now - 2 * 60 * 1000,
        false,
        false
      )
    ]
  );

  const wsGateway = makeWorkspace(
    DEMO_WS_GATEWAY_ID,
    'demo-repo-cloud-gateway',
    'cloud-gateway',
    '/Users/demo/Developer/cloud-gateway',
    'refs/heads/fix/rate-limit-burst',
    'cloud-gateway',
    94,
    1,
    true,
    false,
    true,
    'done',
    now - 8 * 60 * 1000,
    [
      makeRawAgent(
        DEMO_PANE_GATEWAY,
        'codex',
        'done',
        'done',
        zh ? '修复令牌桶突发限流竞态' : 'Fix token-bucket burst race condition',
        zh
          ? '已完成原子 CAS 扣减修复，28 项并发压测全部通过。'
          : 'Applied atomic CAS refill fix; all 28 concurrency stress tests passed.',
        now - 8 * 60 * 1000,
        true,
        true
      )
    ]
  );

  const wsDocs = makeWorkspace(
    DEMO_WS_DOCS_ID,
    'demo-repo-docs-site',
    'docs-site',
    '/home/demo/services/docs-site',
    'refs/heads/chore/sdk-v2-guide',
    'docs-site',
    61,
    2,
    true,
    false,
    false,
    'working',
    now - 45 * 1000,
    [
      makeRawAgent(
        DEMO_PANE_DOCS,
        'claude',
        'working',
        'working',
        zh ? '生成 SDK v2 指南与死链校验' : 'Build SDK v2 guide & verify links',
        zh
          ? '正在构建静态索引并校验 184 个内部文档锚点…'
          : 'Building static search index and verifying 184 internal anchors…',
        now - 45 * 1000,
        false,
        false
      )
    ]
  );

  const wsWorker = makeWorkspace(
    DEMO_WS_WORKER_ID,
    'demo-repo-edge-worker',
    'edge-worker',
    '/home/demo/services/edge-worker',
    'refs/heads/perf/wasm-cold-start',
    'edge-worker',
    39,
    0,
    false,
    false,
    false,
    'done',
    now - 52 * 60 * 1000,
    [
      makeRawAgent(
        DEMO_PANE_WORKER,
        'gemini',
        'done',
        'done',
        zh ? '优化 WASM 冷启动初始化路径' : 'Trim WASM cold-start init path',
        zh
          ? '冷启动耗时从 41ms 降至 14ms，已提交基准对比报告。'
          : 'Reduced cold-start latency from 41ms to 14ms with benchmark summary.',
        now - 52 * 60 * 1000,
        false,
        true
      )
    ]
  );

  const hostCatalogs: Map<string, Workspace[]> = new Map();
  hostCatalogs.set(DEMO_HOST_MAC_ID, [wsPodpilot, wsGateway]);
  hostCatalogs.set(DEMO_HOST_LINUX_ID, [wsDocs, wsWorker]);

  const botRelease: HomeRow = {
    key: `bot:${DEMO_HOST_MAC_ID}:${DEMO_BOT_RELEASE_ID}`,
    botId: DEMO_BOT_RELEASE_ID,
    hostId: DEMO_HOST_MAC_ID,
    desktopName: 'Demo MacBook Pro',
    title: 'Release Shepherd',
    detail: zh
      ? '正在监控 Nightly 构建 #218 并汇总变更日志'
      : 'Monitoring Nightly build #218 and drafting release notes',
    workspace: DEMO_WS_PODPILOT_ID,
    pane: `chat:${DEMO_SESSION_BOT_RELEASE_ID}`,
    botSession: DEMO_SESSION_BOT_RELEASE_ID,
    age: zh ? '1分钟前' : '1m',
    state: 'working',
    dot: 'working',
    botAgent: 'claude',
    agentType: 'claude',
    mascot: 'otter',
    avatarColor: '#2563EB',
    avatarText: 'R',
    paused: false,
    needsYou: 0,
    unread: false,
    offline: false,
    stale: false,
    activityAt: now - 60 * 1000
  };

  const botCi: HomeRow = {
    key: `bot:${DEMO_HOST_LINUX_ID}:${DEMO_BOT_CI_ID}`,
    botId: DEMO_BOT_CI_ID,
    hostId: DEMO_HOST_LINUX_ID,
    desktopName: 'Build Server #2',
    title: 'CI Watchdog',
    detail: zh
      ? 'main 分支 42 项集成测试已全部通过，耗时 1m 48s'
      : 'All 42 integration checks passed on main in 1m 48s',
    workspace: DEMO_WS_DOCS_ID,
    pane: `chat:${DEMO_SESSION_BOT_CI_ID}`,
    botSession: DEMO_SESSION_BOT_CI_ID,
    age: zh ? '12分钟前' : '12m',
    state: 'done',
    dot: 'done',
    botAgent: 'codex',
    agentType: 'codex',
    mascot: 'owl',
    avatarColor: '#059669',
    avatarText: 'C',
    paused: false,
    needsYou: 0,
    unread: true,
    offline: false,
    stale: false,
    activityAt: now - 12 * 60 * 1000
  };

  const hostBotsByHost: Map<string, HomeRow[]> = new Map();
  hostBotsByHost.set(DEMO_HOST_MAC_ID, [botRelease]);
  hostBotsByHost.set(DEMO_HOST_LINUX_ID, [botCi]);

  const cardUi: Record<string, Object> = {
    'ui': JSON.parse('{"groupBy":"none","worktreeCardProperties":["inline-agents","host","pr","branch"]}') as Object
  };
  const emptySettings: Record<string, Object> = {};
  const macPlatform: Record<string, Object> = { 'platform': 'darwin' };
  const linuxPlatform: Record<string, Object> = { 'platform': 'linux' };

  const hostUiMap: Map<string, Record<string, Object>> = new Map();
  hostUiMap.set(DEMO_HOST_MAC_ID, cardUi);
  hostUiMap.set(DEMO_HOST_LINUX_ID, cardUi);

  const hostSettingsMap: Map<string, Record<string, Object>> = new Map();
  hostSettingsMap.set(DEMO_HOST_MAC_ID, emptySettings);
  hostSettingsMap.set(DEMO_HOST_LINUX_ID, emptySettings);

  const hostPlatformMap: Map<string, Record<string, Object>> = new Map();
  hostPlatformMap.set(DEMO_HOST_MAC_ID, macPlatform);
  hostPlatformMap.set(DEMO_HOST_LINUX_ID, linuxPlatform);

  const usageSnapshotsByHost: Map<string, object> = new Map();
  usageSnapshotsByHost.set(DEMO_HOST_MAC_ID, buildShowcaseUsageSnapshot(now, 34, 22));
  usageSnapshotsByHost.set(DEMO_HOST_LINUX_ID, buildShowcaseUsageSnapshot(now, 58, 41));

  const usageStatsByHost: Map<string, object> = new Map();
  usageStatsByHost.set(
    DEMO_HOST_MAC_ID,
    parseHomeStatsRow({
      'totalAgentsSpawned': 14,
      'totalPRsCreated': 6,
      'totalAgentTimeMs': 4 * 3600 * 1000 + 18 * 60 * 1000
    }) as Object
  );
  usageStatsByHost.set(
    DEMO_HOST_LINUX_ID,
    parseHomeStatsRow({
      'totalAgentsSpawned': 9,
      'totalPRsCreated': 4,
      'totalAgentTimeMs': 2 * 3600 * 1000 + 45 * 60 * 1000
    }) as Object
  );

  return {
    hosts: hosts,
    connectedIds: connectedIds,
    hostStates: hostStates,
    hostPaths: hostPaths,
    hostLatencyMs: hostLatencyMs,
    hostCatalogs: hostCatalogs,
    hostBotsByHost: hostBotsByHost,
    hostUiMap: hostUiMap,
    hostSettingsMap: hostSettingsMap,
    hostPlatformMap: hostPlatformMap,
    feedStrips: buildShowcaseFeedStrips(zh),
    usageSnapshotsByHost: usageSnapshotsByHost,
    usageStatsByHost: usageStatsByHost
  };
}

export function getDemoShowcaseSessions(workspaceId: string, language: string): SessionTab[] {
  const zh = isZhLanguage(language);
  if (workspaceId === DEMO_WS_PODPILOT_ID) {
    return [
      new SessionTab(
        DEMO_SESSION_PODPILOT_ID,
        zh ? '离线队列与本地缓存同步' : 'Offline sync queue & local cache',
        '',
        'waiting',
        'claude',
        DEMO_SESSION_PODPILOT_ID,
        '',
        DEMO_PANE_PODPILOT,
        [],
        true
      )
    ];
  }
  if (workspaceId === DEMO_WS_GATEWAY_ID) {
    return [
      new SessionTab(
        DEMO_SESSION_GATEWAY_ID,
        zh ? '修复令牌桶突发限流竞态' : 'Fix token-bucket burst race condition',
        '',
        'done',
        'codex',
        DEMO_SESSION_GATEWAY_ID,
        '',
        DEMO_PANE_GATEWAY,
        [],
        true
      )
    ];
  }
  if (workspaceId === DEMO_WS_DOCS_ID) {
    return [
      new SessionTab(
        DEMO_SESSION_DOCS_ID,
        zh ? '生成 SDK v2 指南与死链校验' : 'Build SDK v2 guide & verify links',
        '',
        'working',
        'claude',
        DEMO_SESSION_DOCS_ID,
        '',
        DEMO_PANE_DOCS,
        [],
        true
      )
    ];
  }
  if (workspaceId === DEMO_WS_WORKER_ID) {
    return [
      new SessionTab(
        DEMO_SESSION_WORKER_ID,
        zh ? '优化 WASM 冷启动初始化路径' : 'Trim WASM cold-start init path',
        '',
        'done',
        'gemini',
        DEMO_SESSION_WORKER_ID,
        '',
        DEMO_PANE_WORKER,
        [],
        true
      )
    ];
  }
  return [];
}

export function getDemoShowcaseSessionOptions(): SessionOptionsState {
  return {
    models: [
      { id: 'claude-sonnet-4-5', label: 'Claude Sonnet 4.5', efforts: ['low', 'medium', 'high'] },
      { id: 'gpt-5.2-codex', label: 'GPT-5.2 Codex', efforts: ['medium', 'high'] },
      { id: 'gemini-2.5-pro', label: 'Gemini 2.5 Pro', efforts: ['low', 'high'] }
    ],
    efforts: ['low', 'medium', 'high'],
    permissionModes: [
      { id: 'default', label: 'Default' },
      { id: 'auto', label: 'Auto' },
      { id: 'plan', label: 'Plan' }
    ],
    currentModel: 'claude-sonnet-4-5',
    currentEffort: 'high',
    currentPermissionMode: 'default',
    planFirst: false,
    contextUsage: {
      usedTokens: 42800,
      maxTokens: 200000,
      percent: 21
    },
    commands: ['/compact', '/plan', '/review']
  };
}

export function getDemoShowcaseChatPage(sessionId: string, language: string): ChatPage {
  const zh = isZhLanguage(language);

  if (sessionId === DEMO_SESSION_GATEWAY_ID) {
    const tools: ChatToolItem[] = [
      {
        callId: 'demo-tool-gw-1',
        name: 'Edit',
        category: 'fileChange',
        summary: 'src/limiter/token_bucket.ts',
        inputDetail: 'Replace non-atomic read-modify-write with compareAndSwapTokens()',
        output: 'Updated 1 file (+14 -6)',
        state: 'completed',
        endedAs: 'completed',
        isError: false,
        durationMs: 420
      },
      {
        callId: 'demo-tool-gw-2',
        name: 'Terminal',
        category: 'terminal',
        summary: 'pnpm test -- rate-limiter',
        inputDetail: 'pnpm test -- src/limiter/token_bucket.test.ts',
        output: 'PASS  src/limiter/token_bucket.test.ts (28 tests) in 1.42s',
        state: 'completed',
        endedAs: 'completed',
        isError: false,
        durationMs: 1420
      }
    ];
    const rows: ChatRow[] = [
      {
        id: 'demo-gw-1',
        role: 'user',
        text: zh
          ? '在高并发突发流量下，令牌桶会出现配额超扣，请排查并补齐并发单测。'
          : 'Token bucket over-allocates under burst concurrency. Diagnose and add concurrency tests.',
        timestamp: '14:12',
        messageCategory: 'user'
      },
      {
        id: 'demo-gw-2',
        role: 'assistant',
        hasRichContent: true,
        turnDurationMs: 18400,
        tools: tools,
        text: zh
          ? [
              '已定位原因：`takeTokens()` 在读取 `remaining` 与回写时间戳之间缺少原子保护。已改为单次 CAS 事务提交：',
              '',
              '```diff',
              '--- a/src/limiter/token_bucket.ts',
              '+++ b/src/limiter/token_bucket.ts',
              '@@ -41,8 +41,10 @@ export function takeTokens(state: BucketState, cost: number): boolean {',
              '-  if (state.tokens < cost) return false;',
              '-  state.tokens -= cost;',
              '-  return true;',
              '+  const next = Math.max(0, state.tokens - cost);',
              '+  if (state.tokens < cost) return false;',
              '+  return compareAndSwapTokens(state, state.tokens, next);',
              ' }',
              '```',
              '',
              '终端测试结果：',
              '',
              '```bash',
              '$ pnpm test -- src/limiter/token_bucket.test.ts',
              '✓ burst 64 concurrent callers never exceed capacity (312ms)',
              '✓ refill window monotonic across clock jitter (88ms)',
              'Test Files  1 passed (1) · Tests  28 passed (28)',
              '```'
            ].join('\n')
          : [
              'Root cause: `takeTokens()` updated `tokens` without an atomic guard between refill and deduct. Switched to CAS commit:',
              '',
              '```diff',
              '--- a/src/limiter/token_bucket.ts',
              '+++ b/src/limiter/token_bucket.ts',
              '@@ -41,8 +41,10 @@ export function takeTokens(state: BucketState, cost: number): boolean {',
              '-  if (state.tokens < cost) return false;',
              '-  state.tokens -= cost;',
              '-  return true;',
              '+  const next = Math.max(0, state.tokens - cost);',
              '+  if (state.tokens < cost) return false;',
              '+  return compareAndSwapTokens(state, state.tokens, next);',
              ' }',
              '```',
              '',
              'Test output:',
              '',
              '```bash',
              '$ pnpm test -- src/limiter/token_bucket.test.ts',
              '✓ burst 64 concurrent callers never exceed capacity (312ms)',
              '✓ refill window monotonic across clock jitter (88ms)',
              'Test Files  1 passed (1) · Tests  28 passed (28)',
              '```'
            ].join('\n'),
        timestamp: '14:13',
        messageCategory: 'assistant'
      }
    ];
    return { rows: rows, approvals: [], questions: [], fence: 5 };
  }

  if (sessionId === DEMO_SESSION_DOCS_ID) {
    const tools: ChatToolItem[] = [
      {
        callId: 'demo-tool-docs-1',
        name: 'Terminal',
        category: 'terminal',
        summary: 'pnpm docs:build && pnpm check:links',
        inputDetail: 'pnpm docs:build && pnpm check:links',
        output: 'Indexed 184 markdown pages · checking anchor graph (72%)…',
        state: 'running',
        endedAs: '',
        isError: false,
        durationMs: 3200
      }
    ];
    const rows: ChatRow[] = [
      {
        id: 'demo-docs-1',
        role: 'user',
        text: zh
          ? '重建 SDK v2 文档索引并检查所有交叉引用链接是否有效。'
          : 'Rebuild the SDK v2 docs search index and verify all cross-reference links.',
        timestamp: '14:21',
        messageCategory: 'user'
      },
      {
        id: 'demo-docs-2',
        role: 'assistant',
        hasRichContent: true,
        tools: tools,
        text: zh
          ? [
              '已完成 `guides/sdk-v2.md` 导航树生成，正在执行全站静态链接扫描：',
              '',
              '```bash',
              '$ pnpm docs:build && pnpm check:links',
              '[docs] compiled 184 pages in 1.8s',
              '[links] scanning 612 internal references... (72%)',
              '```'
            ].join('\n')
          : [
              'Generated `guides/sdk-v2.md` sidebar tree and running the static link check:',
              '',
              '```bash',
              '$ pnpm docs:build && pnpm check:links',
              '[docs] compiled 184 pages in 1.8s',
              '[links] scanning 612 internal references... (72%)',
              '```'
            ].join('\n'),
        timestamp: '14:22',
        messageCategory: 'assistant'
      }
    ];
    return { rows: rows, approvals: [], questions: [], fence: 3 };
  }

  if (sessionId === DEMO_SESSION_BOT_RELEASE_ID || sessionId === DEMO_SESSION_BOT_CI_ID) {
    const isRelease = sessionId === DEMO_SESSION_BOT_RELEASE_ID;
    const rows: ChatRow[] = [
      {
        id: 'demo-bot-msg-1',
        role: 'user',
        text: isRelease
          ? (zh ? '请汇总 Nightly #218 的打包进度与变更亮点。' : 'Summarize Nightly #218 build progress and changelog highlights.')
          : (zh ? '汇报最近一次 main 分支 CI 校验结果。' : 'Report the latest CI verification summary on main.'),
        timestamp: '14:05',
        messageCategory: 'user'
      },
      {
        id: 'demo-bot-msg-2',
        role: 'assistant',
        hasRichContent: true,
        turnDurationMs: 6400,
        text: isRelease
          ? (zh
            ? 'Nightly #218 已完成签名与归档，等待最终发布确认：\n\n```bash\n$ ./scripts/release-check.sh --channel nightly\n✓ arm64 artifact signed (SHA-256 verified)\n✓ changelog generated: 4 fixes, 2 perf improvements\n```'
            : 'Nightly #218 is signed and staged:\n\n```bash\n$ ./scripts/release-check.sh --channel nightly\n✓ arm64 artifact signed (SHA-256 verified)\n✓ changelog generated: 4 fixes, 2 perf improvements\n```')
          : (zh
            ? 'main 分支 42 项集成测试全部通过，覆盖率维持在 91.4%：\n\n```bash\n$ pnpm check:ci --filter=core\n✓ 42 passed · 0 failed · 1m 48s\n```'
            : 'All 42 integration tests passed on main (91.4% coverage):\n\n```bash\n$ pnpm check:ci --filter=core\n✓ 42 passed · 0 failed · 1m 48s\n```'),
        timestamp: '14:06',
        messageCategory: 'assistant'
      }
    ];
    return { rows: rows, approvals: [], questions: [], fence: 2 };
  }

  // Default: DEMO_SESSION_PODPILOT_ID (rich diff + terminal output + approval card)
  const podpilotTools: ChatToolItem[] = [
    {
      callId: 'demo-tool-pp-1',
      name: 'Read',
      category: 'read',
      summary: 'Sources/Sync/SyncQueueStore.swift',
      inputDetail: 'Sources/Sync/SyncQueueStore.swift (lines 1-140)',
      output: 'Read 140 lines',
      state: 'completed',
      endedAs: 'completed',
      isError: false,
      durationMs: 180
    },
    {
      callId: 'demo-tool-pp-2',
      name: 'Edit',
      category: 'fileChange',
      summary: 'Sources/Sync/SyncQueueStore.swift',
      inputDetail: 'Add exponential backoff & WAL transaction batching',
      output: 'Applied +18 -5 lines cleanly',
      state: 'completed',
      endedAs: 'completed',
      isError: false,
      durationMs: 540
    },
    {
      callId: 'demo-tool-pp-3',
      name: 'Terminal',
      category: 'terminal',
      summary: 'swift build --target SyncKit',
      inputDetail: 'swift build --target SyncKit',
      output: 'Build complete! (1.92s) — 0 warnings, 0 errors',
      state: 'completed',
      endedAs: 'completed',
      isError: false,
      durationMs: 1920
    }
  ];

  const podpilotRows: ChatRow[] = [
    {
      id: 'demo-pp-1',
      role: 'user',
      text: zh
        ? '为离线同步队列补充指数退避重试与 SQLite WAL 批量提交，然后跑一遍 SyncKit 单测。'
        : 'Add exponential backoff retries and SQLite WAL batching to the offline sync queue, then run SyncKit tests.',
      timestamp: '14:18',
      messageCategory: 'user'
    },
    {
      id: 'demo-pp-2',
      role: 'reasoning',
      text: zh
        ? '先检查 SyncQueueStore 的重试调度与事务边界，确保幂等键在网络抖动时不会重复写入，再运行单元测试验证。'
        : 'Inspecting SyncQueueStore retry scheduling and transaction boundaries to ensure idempotency keys remain safe across reconnects.',
      timestamp: '14:18',
      messageCategory: 'reasoning'
    },
    {
      id: 'demo-pp-3',
      role: 'assistant',
      hasRichContent: true,
      turnDurationMs: 12600,
      tools: podpilotTools,
      text: zh
        ? [
            '已完成 `SyncQueueStore.swift` 的指数退避调度与 WAL 批量写入改造，主要变更如下：',
            '',
            '```diff',
            '--- a/Sources/Sync/SyncQueueStore.swift',
            '+++ b/Sources/Sync/SyncQueueStore.swift',
            '@@ -68,7 +68,11 @@ actor SyncQueueStore {',
            '-  func nextDelay(attempt: Int) -> TimeInterval { 2.0 }',
            '+  func nextDelay(attempt: Int) -> TimeInterval {',
            '+    let capped = min(attempt, 6)',
            '+    return pow(2.0, Double(capped)) * 0.5',
            '+  }',
            ' }',
            '```',
            '',
            '编译检查已通过，准备运行单元测试：',
            '',
            '```bash',
            '$ swift build --target SyncKit',
            'Building for debugging... Build complete! (1.92s)',
            '```'
          ].join('\n')
        : [
            'Updated `SyncQueueStore.swift` with capped exponential backoff and WAL batch commits:',
            '',
            '```diff',
            '--- a/Sources/Sync/SyncQueueStore.swift',
            '+++ b/Sources/Sync/SyncQueueStore.swift',
            '@@ -68,7 +68,11 @@ actor SyncQueueStore {',
            '-  func nextDelay(attempt: Int) -> TimeInterval { 2.0 }',
            '+  func nextDelay(attempt: Int) -> TimeInterval {',
            '+    let capped = min(attempt, 6)',
            '+    return pow(2.0, Double(capped)) * 0.5',
            '+  }',
            ' }',
            '```',
            '',
            'Compilation succeeded; ready to run unit tests:',
            '',
            '```bash',
            '$ swift build --target SyncKit',
            'Building for debugging... Build complete! (1.92s)',
            '```'
          ].join('\n'),
      timestamp: '14:19',
      messageCategory: 'assistant'
    }
  ];

  const approvalCard: ApprovalCard = {
    itemId: 'demo-approval-podpilot-1',
    revision: 1,
    title: zh ? '确认执行单元测试命令' : 'Confirm unit test execution',
    detail: 'swift test --filter OfflineSyncQueueTests',
    inlineAllowed: true,
    options: [
      { label: zh ? '允许一次' : 'Allow once', send: 'allow' },
      { label: zh ? '始终允许' : 'Always allow', send: 'allow-workspace' },
      { label: zh ? '拒绝' : 'Deny', send: 'deny' }
    ]
  };

  return {
    rows: podpilotRows,
    approvals: [approvalCard],
    questions: [],
    fence: 4
  };
}

export interface DemoBotDetailBundle {
  items: BotItemEntry[];
  chats: BotChatEntry[];
  automations: BotAutomationEntry[];
  settings: BotSettingsData;
}

export function getDemoShowcaseBotDetail(hostId: string, botId: string, language: string): DemoBotDetailBundle {
  const zh = isZhLanguage(language);
  const now = Date.now();
  const isRelease = botId === DEMO_BOT_RELEASE_ID;
  const sessionId = isRelease ? DEMO_SESSION_BOT_RELEASE_ID : DEMO_SESSION_BOT_CI_ID;
  const items: BotItemEntry[] = [
    {
      uid: `${botId}-item-1`,
      number: isRelease ? 218 : 42,
      title: isRelease
        ? (zh ? 'Nightly #218 签名包就绪' : 'Nightly #218 signed build ready')
        : (zh ? 'main 分支 42 项测试通过' : '42 integration tests passed on main'),
      description: isRelease
        ? (zh ? '已完成 arm64 包签名与 SHA-256 校验' : 'arm64 artifact signed and SHA-256 verified')
        : (zh ? '覆盖率 91.4%，耗时 1m 48s' : '91.4% coverage in 1m 48s'),
      status: isRelease ? 'open' : 'closed',
      updatedAt: now - 5 * 60 * 1000,
      createdAt: now - 25 * 60 * 1000,
      age: zh ? '5分钟前' : '5m',
      needsYou: false,
      chatId: sessionId,
      chatTitle: isRelease ? 'Release Shepherd' : 'CI Watchdog',
      othersLastEventId: ''
    }
  ];
  const chats: BotChatEntry[] = [
    {
      id: sessionId,
      title: isRelease ? 'Release Shepherd' : 'CI Watchdog',
      lastActivityAt: now - 60 * 1000,
      age: zh ? '1分钟前' : '1m',
      lastAsked: '',
      lastSaid: isRelease
        ? (zh ? 'Nightly #218 已完成签名与归档。' : 'Nightly #218 is signed and staged.')
        : (zh ? '42 项集成测试全部通过。' : 'All 42 integration tests passed.'),
      home: true,
      closed: false
    }
  ];
  const automations: BotAutomationEntry[] = [
    {
      id: `${botId}-auto-1`,
      name: isRelease ? (zh ? '每日 Nightly 构建摘要' : 'Daily Nightly Digest') : (zh ? 'PR 集成守卫' : 'PR CI Watchdog'),
      enabled: true,
      nextRunAt: now + 3600 * 1000,
      nextRunLabel: isRelease ? '21:00' : (zh ? '15 分钟后' : 'in 15m'),
      updatedAt: now - 15 * 60 * 1000,
      rrule: isRelease ? 'FREQ=DAILY;BYHOUR=21;BYMINUTE=0' : 'FREQ=MINUTELY;INTERVAL=15',
      workspaceId: isRelease ? DEMO_WS_PODPILOT_ID : DEMO_WS_DOCS_ID,
      failing: false,
      lastRunStatus: 'completed',
      lastRunAt: now - 15 * 60 * 1000,
      isWait: false,
      triggerKind: 'scheduled',
      triggersSummary: isRelease ? '0 21 * * *' : 'every 15m'
    }
  ];
  const settings: BotSettingsData = {
    botId: botId,
    hostId: hostId,
    name: isRelease ? 'Release Shepherd' : 'CI Watchdog',
    agent: isRelease ? 'claude' : 'codex',
    paused: false,
    mascot: isRelease ? 'otter' : 'owl',
    avatarColor: isRelease ? '#2563EB' : '#059669',
    notificationsEnabled: true,
    notifyNeedsPermission: true,
    notifyTaskComplete: true,
    notifyCouldNotFinish: true,
    permissionMode: 'default',
    model: isRelease ? 'claude-sonnet-4-5' : 'gpt-5.2-codex'
  };
  return {
    items: items,
    chats: chats,
    automations: automations,
    settings: settings
  };
}
