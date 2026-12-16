import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { t } from '../i18n/harmony-i18n';
import {
  buildMobileQuickCommandLaunch,
  continueTerminalChat,
  conversationCommandRequest,
  createChatParams,
  deriveMobileAiVaultScopePaths,
  draftToQuickCommand,
  mobileAiVaultScanScopeArgs,
  parseNormalizedTerminalQuickCommands,
  resumeTerminalHistory,
  selectBulkCloseTabs,
  setOptionRequest,
  terminalChatAction,
  terminalQuickCommandMatchesRepo,
  terminalTranscriptReadable
} from '../mobile/orca-mobile';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { loadSessions, SessionTab, Workspace } from './agent-catalog-service';
import { sendChat } from './chat-transcript';
import { SessionCommandService } from './session-command-service';

export interface AiVaultScopeWorktree {
  worktreeId: string;
  path: string;
  repoId: string;
  priorWorktreeIds?: string[];
}

export interface SessionOptionItem {
  id: string;
  label: string;
  efforts?: string[];
}

export interface SessionContextUsage {
  usedTokens: number;
  maxTokens: number;
  percent: number;
}

export interface SessionOptionsState {
  models: SessionOptionItem[];
  efforts: string[];
  permissionModes: SessionOptionItem[];
  currentModel: string;
  currentEffort: string;
  currentPermissionMode: string;
  planFirst: boolean;
  contextUsage: SessionContextUsage | null;
  commands: string[];
}

export interface SessionOptionsLoadContext {
  agentId: string;
  workspaceId: string;
  fallbackModel: string;
  fallbackPermissionMode: string;
  defaultPermissionModes: SessionOptionItem[];
}

export interface TerminalDisplayState {
  terminalMode: string;
  chatAction: string;
  workerKept: boolean;
}

export interface QuickCommandMutationDraft {
  id?: string;
  label: string;
  body: string;
  agent: string;
  appendEnter: boolean;
  projectScope: boolean;
}

export interface AiVaultHistoryResult {
  scopePaths: string[];
  sessions: Record<string, Object>[];
}

export interface TerminalCreateResult {
  tabId: string;
  terminal: string;
}

interface CatalogQueryScope {
  label: string;
  params: Record<string, Object>;
}

function parseModelOptionsFromRaw(rawModels: Object | undefined): SessionOptionItem[] {
  const models: SessionOptionItem[] = [];
  if (!Array.isArray(rawModels)) {
    return models;
  }
  for (let i = 0; i < (rawModels as Object[]).length; i++) {
    const m = (rawModels as Object[])[i] as Record<string, Object>;
    if (!m || typeof m !== 'object') {
      continue;
    }
    const id = typeof m['id'] === 'string' ? (m['id'] as string).trim() : '';
    if (!id) {
      continue;
    }
    const label = typeof m['label'] === 'string' && (m['label'] as string).trim()
      ? (m['label'] as string).trim()
      : (typeof m['name'] === 'string' && (m['name'] as string).trim() ? (m['name'] as string).trim() : id);
    const effortsRaw = m['efforts'] ?? m['chatEfforts'] ?? m['reasoningEfforts'];
    const modelEfforts: string[] = [];
    if (Array.isArray(effortsRaw)) {
      for (let j = 0; j < (effortsRaw as Object[]).length; j++) {
        const ef = (effortsRaw as Object[])[j];
        if (typeof ef === 'string' && ef.trim()) {
          modelEfforts.push(ef.trim());
        } else if (ef && typeof ef === 'object') {
          const efId = (ef as Record<string, Object>)['id'] ?? (ef as Record<string, Object>)['value'];
          if (typeof efId === 'string' && efId.trim()) {
            modelEfforts.push(efId.trim());
          }
        }
      }
    }
    models.push({
      id: id,
      label: label,
      efforts: modelEfforts.length > 0 ? modelEfforts : undefined
    });
  }
  return models;
}

export async function loadSessionOptions(
  client: DirectTransport | null,
  sessionId: string,
  context: SessionOptionsLoadContext
): Promise<SessionOptionsState> {
  const permissionModes: SessionOptionItem[] = context.defaultPermissionModes.slice();
  let models: SessionOptionItem[] = [];
  let modelsKnown = true;
  let listedModelCount = -1;
  let currentModel = context.fallbackModel;
  let currentEffort = '';
  let currentPermissionMode = context.fallbackPermissionMode || 'default';
  let planFirst = false;
  let contextUsage: SessionContextUsage | null = null;
  const commands: string[] = [];

  if (client && sessionId) {
    try {
      const params: Record<string, Object> = { 'sessionId': sessionId };
      const raw = readResult(await client.request('agentSession.options', params));
      models = parseModelOptionsFromRaw(raw['models'] ?? raw['options']);
      modelsKnown = raw['modelsKnown'] !== false;
      listedModelCount = Array.isArray(raw['listedModelIds']) ? (raw['listedModelIds'] as Object[]).length : -1;

      const currentObj = (raw['current'] ?? {}) as Record<string, Object>;
      const reportedModel = typeof currentObj['model'] === 'string' && (currentObj['model'] as string).trim()
        ? (currentObj['model'] as string).trim()
        : (typeof currentObj['reportedModel'] === 'string' ? (currentObj['reportedModel'] as string).trim() : '');
      if (reportedModel) {
        currentModel = reportedModel;
      }
      currentEffort = typeof currentObj['effort'] === 'string' && (currentObj['effort'] as string).trim()
        ? (currentObj['effort'] as string).trim()
        : (typeof currentObj['reportedEffort'] === 'string' ? (currentObj['reportedEffort'] as string).trim() : '');
      const reportedPerm = typeof currentObj['permissionMode'] === 'string' && (currentObj['permissionMode'] as string).trim()
        ? (currentObj['permissionMode'] as string).trim()
        : (typeof currentObj['reportedPermissionMode'] === 'string' ? (currentObj['reportedPermissionMode'] as string).trim() : '');
      if (reportedPerm) {
        currentPermissionMode = reportedPerm;
      }
      planFirst = currentObj['interactionMode'] === 'plan';

      const ctxWrap = raw['contextUsage'] as Record<string, Object> | undefined;
      const ctxCurrent = (ctxWrap?.['current'] ?? ctxWrap) as Record<string, Object> | undefined;
      if (ctxCurrent && typeof ctxCurrent === 'object') {
        const used = typeof ctxCurrent['usedTokens'] === 'number'
          ? (ctxCurrent['usedTokens'] as number)
          : (typeof ctxCurrent['totalTokens'] === 'number'
            ? (ctxCurrent['totalTokens'] as number)
            : (typeof ctxCurrent['inputTokens'] === 'number' ? (ctxCurrent['inputTokens'] as number) : 0));
        const max = typeof ctxCurrent['maxTokens'] === 'number'
          ? (ctxCurrent['maxTokens'] as number)
          : (typeof ctxCurrent['contextWindow'] === 'number' ? (ctxCurrent['contextWindow'] as number) : 0);
        let pct = typeof ctxCurrent['percent'] === 'number' ? (ctxCurrent['percent'] as number) : -1;
        if (pct < 0 && typeof ctxCurrent['ratio'] === 'number') {
          pct = Math.round((ctxCurrent['ratio'] as number) * 100);
        }
        if (pct < 0 && max > 0) {
          pct = Math.min(100, Math.round((used / max) * 100));
        }
        if (used > 0 || max > 0 || pct >= 0) {
          contextUsage = {
            usedTokens: Math.max(0, used),
            maxTokens: Math.max(0, max),
            percent: Math.max(0, Math.min(100, pct >= 0 ? pct : 0))
          };
        }
      }

      const rawCommands = raw['conversationCommands'];
      if (Array.isArray(rawCommands)) {
        for (let i = 0; i < (rawCommands as Object[]).length; i++) {
          const cmd = (rawCommands as Object[])[i];
          if (typeof cmd === 'string' && cmd.trim()) {
            commands.push(cmd.trim());
          } else if (cmd && typeof cmd === 'object') {
            const name = (cmd as Record<string, Object>)['name'];
            if (typeof name === 'string' && name.trim()) {
              commands.push(name.trim());
            }
          }
        }
      }
    } catch {
      // Fall through to modelCatalog / bot fallback
    }

    if (models.length <= 1 || !modelsKnown || listedModelCount === 0) {
      const agentId = context.agentId.trim().toLowerCase();
      const workspaceId = context.workspaceId.trim();
      if (agentId) {
        const CATALOG_TIMEOUT_MS = 35000;
        const CATALOG_MAX_WAITS = 3;
        const queryCatalogScope = async (
          baseScope: Record<string, Object>,
          scopeLabel: string
        ): Promise<SessionOptionItem[]> => {
          try {
            let catRaw = readResult(
              await client.request('agentSession.modelCatalog', baseScope, undefined, CATALOG_TIMEOUT_MS)
            );
            let catModels = parseModelOptionsFromRaw(catRaw['models']);
            for (let wait = 0; wait < CATALOG_MAX_WAITS && catRaw['listingInProgress'] === true; wait++) {
              const waitScope: Record<string, Object> = {};
              const keys = Object.keys(baseScope);
              for (let k = 0; k < keys.length; k++) {
                waitScope[keys[k]] = baseScope[keys[k]];
              }
              waitScope['waitForListing'] = true;
              catRaw = readResult(
                await client.request('agentSession.modelCatalog', waitScope, undefined, CATALOG_TIMEOUT_MS)
              );
              catModels = parseModelOptionsFromRaw(catRaw['models']);
            }
            if (catModels.length <= 1) {
              hilog.warn(
                0x0001,
                'OrcaModelCatalog',
                'scope=%{public}s agent=%{public}s count=%{public}d origin=%{public}s listing=%{public}s',
                scopeLabel,
                agentId,
                catModels.length,
                typeof catRaw['origin'] === 'string' ? (catRaw['origin'] as string) : 'none',
                String(catRaw['listingInProgress'] === true)
              );
            }
            return catModels;
          } catch (err) {
            hilog.warn(
              0x0001,
              'OrcaModelCatalog',
              'scope=%{public}s agent=%{public}s failed: %{public}s',
              scopeLabel,
              agentId,
              (err as Error).message || t('application.sessionOptions.unknownError')
            );
            return [];
          }
        };

        const scopes: CatalogQueryScope[] = [];
        if (workspaceId) {
          const wtSelector = workspaceId.startsWith('id:') ? workspaceId : ('id:' + workspaceId);
          const wtParams: Record<string, Object> = { 'agent': agentId, 'worktree': wtSelector };
          scopes.push({ label: 'worktree', params: wtParams });
        }
        if (sessionId) {
          const sessParams: Record<string, Object> = { 'agent': agentId, 'sessionId': sessionId };
          scopes.push({ label: 'session', params: sessParams });
        }
        const agentOnlyParams: Record<string, Object> = { 'agent': agentId };
        scopes.push({ label: 'agent-only', params: agentOnlyParams });

        let bestCatalog: SessionOptionItem[] = [];
        for (let s = 0; s < scopes.length; s++) {
          const candidate = await queryCatalogScope(scopes[s].params, scopes[s].label);
          if (candidate.length > bestCatalog.length) {
            bestCatalog = candidate;
          }
          if (bestCatalog.length > 1) {
            break;
          }
        }

        if (bestCatalog.length > 0) {
          const merged: SessionOptionItem[] = [];
          const seenIds = new Set<string>();
          for (let i = 0; i < bestCatalog.length; i++) {
            if (!seenIds.has(bestCatalog[i].id)) {
              seenIds.add(bestCatalog[i].id);
              merged.push(bestCatalog[i]);
            }
          }
          for (let i = 0; i < models.length; i++) {
            if (!seenIds.has(models[i].id)) {
              seenIds.add(models[i].id);
              merged.push(models[i]);
            }
          }
          models = merged;
        }
      } else {
        hilog.warn(0x0001, 'OrcaModelCatalog', 'skipping modelCatalog: empty agentId for session=%{public}s', sessionId);
      }
    }
  }

  if (currentModel && !models.some((item: SessionOptionItem) => item.id === currentModel)) {
    models.unshift({ id: currentModel, label: currentModel });
  }
  if (currentPermissionMode && !permissionModes.some((p: SessionOptionItem) => p.id === currentPermissionMode)) {
    permissionModes.push({ id: currentPermissionMode, label: currentPermissionMode });
  }
  const selectedModelItem = models.find((item: SessionOptionItem) => item.id === currentModel);
  const efforts: string[] = selectedModelItem?.efforts && selectedModelItem.efforts.length > 0
    ? selectedModelItem.efforts.slice()
    : ['low', 'medium', 'high'];

  return {
    models: models,
    efforts: efforts,
    permissionModes: permissionModes,
    currentModel: currentModel,
    currentEffort: currentEffort,
    currentPermissionMode: currentPermissionMode,
    planFirst: planFirst,
    contextUsage: contextUsage,
    commands: commands
  };
}

export interface SessionOptionUpdateOutcome {
  ok: boolean;
  updatedFence: number;
}

export type AgentSessionInteractionMode = 'plan' | 'default';

export interface AgentSessionInteractionCommand {
  mode: AgentSessionInteractionMode;
  token: '/plan' | '/default';
  prompt: string;
}

export type InteractionModeSwitchStatus = 'accepted' | 'rejected' | 'unconfirmed';

export interface InteractionModeSwitchResult {
  status: InteractionModeSwitchStatus;
  updatedFence: number;
  error: string;
}

export interface AgentSlashCommandEntry {
  id: string;
  command: string;
  label: string;
  description?: string;
}

export interface AgentSlashCatalogResult {
  commands: AgentSlashCommandEntry[];
  supportsInteractionMode: boolean;
}

/** Line-leading `/plan` (and Codex `/default`) with optional prompt text. */
export function parseAgentSessionInteractionCommand(
  agent: string,
  draft: string
): AgentSessionInteractionCommand | null {
  if (!draft.startsWith('/')) {
    return null;
  }
  const match = /^\/([^\s]+)(?:[^\S\r\n]*\r?\n([\s\S]*)|[^\S\r\n]+([\s\S]*))?$/.exec(
    draft.trimEnd()
  );
  if (!match || !match[1]) {
    return null;
  }
  const command = match[1].toLowerCase();
  const normalizedAgent = agent.trim().toLowerCase();
  let mode: AgentSessionInteractionMode | null = null;
  if (command === 'plan') {
    mode = 'plan';
  } else if (command === 'default' && normalizedAgent === 'codex') {
    mode = 'default';
  }
  if (mode === null) {
    return null;
  }
  const prompt = match[2] !== undefined
    ? match[2].replace(/^(?:[^\S\r\n]*\r?\n)+/, '')
    : (match[3] !== undefined ? match[3].trimStart() : '');
  return {
    mode: mode,
    token: mode === 'plan' ? '/plan' : '/default',
    prompt: prompt
  };
}

export async function switchInteractionModeConfirmed(
  client: DirectTransport,
  sessionId: string,
  currentFence: number,
  mode: AgentSessionInteractionMode
): Promise<InteractionModeSwitchResult> {
  if (!sessionId || !client.isAuthenticated()) {
    return { status: 'unconfirmed', updatedFence: currentFence, error: '' };
  }
  let resolvedFence = currentFence;
  const fetchFreshFence = async (): Promise<number> => {
    try {
      const histParams: Record<string, Object> = {
        'sessionId': sessionId,
        'direction': 'tail',
        'limit': 1
      };
      const hist = readResult(await client.request('agentSession.history', histParams));
      const page = hist['page'] as Record<string, Object> | undefined;
      if (page && typeof page['fence'] === 'number' && (page['fence'] as number) > 0) {
        return page['fence'] as number;
      }
    } catch {
      // Ignore history fence probe failure
    }
    return -1;
  };
  try {
    if (resolvedFence <= 0) {
      resolvedFence = await fetchFreshFence();
    }
    if (resolvedFence <= 0) {
      return { status: 'unconfirmed', updatedFence: resolvedFence, error: '' };
    }
    const req = setOptionRequest(sessionId, resolvedFence, 'interactionMode', mode, util.generateRandomUUID());
    let resp = await client.request('agentSession.setOption', req);
    if (!resp.ok) {
      const freshFence = await fetchFreshFence();
      if (freshFence > 0 && freshFence !== resolvedFence) {
        resolvedFence = freshFence;
        const retryReq = setOptionRequest(sessionId, freshFence, 'interactionMode', mode, util.generateRandomUUID());
        resp = await client.request('agentSession.setOption', retryReq);
      }
    }
    if (!resp.ok) {
      return {
        status: 'rejected',
        updatedFence: resolvedFence,
        error: resp.error?.message ?? ''
      };
    }
    const result = readResult(resp);
    if (result['outcome'] === 'unknown' || result['unconfirmed'] === true) {
      return { status: 'unconfirmed', updatedFence: resolvedFence, error: '' };
    }
    if (result['ok'] === false || result['accepted'] === false) {
      const errMsg = typeof result['error'] === 'string'
        ? (result['error'] as string)
        : (typeof result['reason'] === 'string' ? (result['reason'] as string) : '');
      return { status: 'rejected', updatedFence: resolvedFence, error: errMsg };
    }
    return { status: 'accepted', updatedFence: resolvedFence, error: '' };
  } catch (err) {
    const msg = (err as Error).message ?? '';
    return { status: 'unconfirmed', updatedFence: resolvedFence, error: msg };
  }
}

function appendSlashCommandsFromRaw(
  rawList: Object | undefined,
  target: AgentSlashCommandEntry[],
  seen: Set<string>,
  prefix: string,
  agentFilter: string
): void {
  if (!Array.isArray(rawList)) {
    return;
  }
  const items = rawList as Object[];
  for (let i = 0; i < items.length; i++) {
    const entry = items[i];
    if (typeof entry === 'string') {
      const trimmed = entry.trim();
      if (!trimmed) {
        continue;
      }
      const cmd = trimmed.startsWith('/') ? trimmed : `/${trimmed}`;
      const key = cmd.toLowerCase();
      if (!seen.has(key)) {
        seen.add(key);
        target.push({
          id: `${prefix}:${key}`,
          command: cmd,
          label: cmd.slice(1)
        });
      }
      continue;
    }
    if (!entry || typeof entry !== 'object') {
      continue;
    }
    const rec = entry as Record<string, Object>;
    if (agentFilter) {
      const entryAgents = rec['agents'];
      if (Array.isArray(entryAgents) && (entryAgents as Object[]).length > 0) {
        let matches = false;
        for (let a = 0; a < (entryAgents as Object[]).length; a++) {
          const val = (entryAgents as Object[])[a];
          if (typeof val === 'string' && val.trim().toLowerCase() === agentFilter) {
            matches = true;
            break;
          }
        }
        if (!matches) {
          continue;
        }
      }
      const singleAgent = typeof rec['agent'] === 'string' ? (rec['agent'] as string).trim().toLowerCase() : '';
      if (singleAgent && singleAgent !== agentFilter) {
        continue;
      }
    }
    const rawName = typeof rec['name'] === 'string'
      ? (rec['name'] as string).trim()
      : (typeof rec['command'] === 'string' ? (rec['command'] as string).trim() : '');
    if (!rawName) {
      continue;
    }
    const cmd = rawName.startsWith('/') ? rawName : `/${rawName}`;
    const key = cmd.toLowerCase();
    if (seen.has(key)) {
      continue;
    }
    seen.add(key);
    const desc = typeof rec['description'] === 'string'
      ? (rec['description'] as string).trim()
      : (typeof rec['hint'] === 'string' ? (rec['hint'] as string).trim() : '');
    const label = typeof rec['label'] === 'string' && (rec['label'] as string).trim()
      ? (rec['label'] as string).trim()
      : (desc || cmd.slice(1));
    target.push({
      id: `${prefix}:${key}`,
      command: cmd,
      label: label,
      description: desc || undefined
    });
  }
}

export async function loadAgentSlashCatalog(
  client: DirectTransport | null,
  sessionId: string,
  agentId: string,
  worktreeId: string,
  language: string
): Promise<AgentSlashCatalogResult> {
  const normalizedAgent = agentId.trim().toLowerCase();
  const isZh = language.toLowerCase().startsWith('zh');
  const commands: AgentSlashCommandEntry[] = [];
  const seen = new Set<string>();
  let supportsInteractionMode = normalizedAgent === 'claude' || normalizedAgent === 'codex';

  if (client && client.isAuthenticated()) {
    if (sessionId) {
      try {
        const optParams: Record<string, Object> = { 'sessionId': sessionId };
        const raw = readResult(await client.request('agentSession.options', optParams));
        const currentObj = (raw['current'] ?? {}) as Record<string, Object>;
        if (typeof currentObj['interactionMode'] === 'string') {
          supportsInteractionMode = true;
        }
        const snapshotRaw = raw['snapshot'] ?? raw['options'];
        if (Array.isArray(snapshotRaw)) {
          const snaps = snapshotRaw as Object[];
          for (let i = 0; i < snaps.length; i++) {
            const item = snaps[i] as Record<string, Object>;
            if (item && typeof item === 'object' && item['id'] === 'interactionMode') {
              supportsInteractionMode = true;
              break;
            }
          }
        }
        if (supportsInteractionMode) {
          seen.add('/plan');
          commands.push({
            id: 'mode:/plan',
            command: '/plan',
            label: isZh ? '切换到计划模式' : 'Switch to plan mode',
            description: isZh ? '先制定方案再执行' : 'Plan before making changes'
          });
          if (normalizedAgent === 'codex') {
            seen.add('/default');
            commands.push({
              id: 'mode:/default',
              command: '/default',
              label: isZh ? '切换到默认模式' : 'Switch to default mode',
              description: isZh ? '恢复常规执行模式' : 'Return to default execution mode'
            });
          }
        }
        appendSlashCommandsFromRaw(raw['conversationCommands'], commands, seen, 'conv', '');
        appendSlashCommandsFromRaw(raw['sessionCommands'], commands, seen, 'sess', normalizedAgent);
        appendSlashCommandsFromRaw(raw['commands'], commands, seen, 'cmd', normalizedAgent);
        appendSlashCommandsFromRaw(raw['skills'], commands, seen, 'skill', normalizedAgent);
      } catch {
        // Fall through to picked-agent command query
      }
    }

    if (commands.length === 0 && supportsInteractionMode) {
      seen.add('/plan');
      commands.push({
        id: 'mode:/plan',
        command: '/plan',
        label: isZh ? '切换到计划模式' : 'Switch to plan mode',
        description: isZh ? '先制定方案再执行' : 'Plan before making changes'
      });
      if (normalizedAgent === 'codex') {
        seen.add('/default');
        commands.push({
          id: 'mode:/default',
          command: '/default',
          label: isZh ? '切换到默认模式' : 'Switch to default mode',
          description: isZh ? '恢复常规执行模式' : 'Return to default execution mode'
        });
      }
    }

    // Query picked agent's at-rest command & skill catalog when available on host.
    if (normalizedAgent || sessionId) {
      try {
        const cmdParams: Record<string, Object> = {};
        if (sessionId) {
          cmdParams['sessionId'] = sessionId;
        }
        if (normalizedAgent) {
          cmdParams['agent'] = normalizedAgent;
        }
        if (worktreeId) {
          cmdParams['worktree'] = worktreeId.startsWith('id:') ? worktreeId : `id:${worktreeId}`;
        }
        const cmdRaw = readResult(await client.request('agentSession.commands', cmdParams));
        appendSlashCommandsFromRaw(cmdRaw['commands'], commands, seen, 'picked', normalizedAgent);
        appendSlashCommandsFromRaw(cmdRaw['skills'], commands, seen, 'picked-skill', normalizedAgent);
      } catch {
        // Older hosts may not expose agentSession.commands; keep options-derived list.
      }
    }
  } else if (supportsInteractionMode) {
    seen.add('/plan');
    commands.push({
      id: 'mode:/plan',
      command: '/plan',
      label: isZh ? '切换到计划模式' : 'Switch to plan mode',
      description: isZh ? '先制定方案再执行' : 'Plan before making changes'
    });
    if (normalizedAgent === 'codex') {
      seen.add('/default');
      commands.push({
        id: 'mode:/default',
        command: '/default',
        label: isZh ? '切换到默认模式' : 'Switch to default mode',
        description: isZh ? '恢复常规执行模式' : 'Return to default execution mode'
      });
    }
  }

  return {
    commands: commands,
    supportsInteractionMode: supportsInteractionMode
  };
}

const RENDERABLE_IMAGE_URI_RE = /^(file:|data:|https?:|content:|blob:|datashare:)/i;

export function isRenderableImageUri(uri: string | undefined): boolean {
  return typeof uri === 'string' && RENDERABLE_IMAGE_URI_RE.test(uri.trim());
}

/** Reads a composer image thumbnail back from the host when a restored draft lacks a loadable local URI. */
export async function readHostComposerImageUri(
  client: DirectTransport | null,
  worktreeId: string,
  hostPath: string
): Promise<string | null> {
  const cleanPath = hostPath.trim();
  if (!client || !client.isAuthenticated() || !cleanPath) {
    return null;
  }
  const parseReplyToDataUri = (raw: Record<string, Object>): string | null => {
    const directUri = typeof raw['dataUri'] === 'string'
      ? (raw['dataUri'] as string)
      : (typeof raw['uri'] === 'string' ? (raw['uri'] as string) : '');
    if (isRenderableImageUri(directUri)) {
      return directUri;
    }
    const base64 = typeof raw['base64'] === 'string'
      ? (raw['base64'] as string)
      : (typeof raw['contentBase64'] === 'string' ? (raw['contentBase64'] as string) : '');
    if (base64.length > 0) {
      const mime = typeof raw['mimeType'] === 'string' && (raw['mimeType'] as string).trim()
        ? (raw['mimeType'] as string).trim()
        : 'image/png';
      return `data:${mime};base64,${base64}`;
    }
    return null;
  };

  try {
    const attachParams: Record<string, Object> = { 'path': cleanPath };
    const attachRaw = readResult(await client.request('agentSessionAttachment.read', attachParams));
    const resolved = parseReplyToDataUri(attachRaw);
    if (resolved) {
      return resolved;
    }
  } catch {
    // Fall through to files.readChatImage for non-store host paths
  }

  try {
    const fileParams: Record<string, Object> = { 'path': cleanPath };
    if (worktreeId) {
      fileParams['worktree'] = worktreeId.startsWith('id:') ? worktreeId : `id:${worktreeId}`;
    }
    const fileRaw = readResult(await client.request('files.readChatImage', fileParams));
    return parseReplyToDataUri(fileRaw);
  } catch {
    return null;
  }
}

export async function updateSessionOptionOnClient(
  client: DirectTransport,
  sessionId: string,
  currentFence: number,
  key: string,
  value: string | boolean
): Promise<SessionOptionUpdateOutcome> {
  const wireKey = key === 'planFirst' ? 'interactionMode' : key;
  const wireVal = key === 'planFirst' ? (value === true ? 'plan' : 'default') : String(value);
  let resolvedFence = currentFence;
  const fetchFreshFence = async (): Promise<number> => {
    try {
      const histParams: Record<string, Object> = {
        'sessionId': sessionId,
        'direction': 'tail',
        'limit': 1
      };
      const hist = readResult(await client.request('agentSession.history', histParams));
      const page = hist['page'] as Record<string, Object> | undefined;
      if (page && typeof page['fence'] === 'number' && (page['fence'] as number) > 0) {
        return page['fence'] as number;
      }
    } catch {
      // Ignore history fence probe failure
    }
    return -1;
  };
  try {
    if (resolvedFence <= 0) {
      resolvedFence = await fetchFreshFence();
    }
    if (resolvedFence > 0) {
      const req = setOptionRequest(sessionId, resolvedFence, wireKey, wireVal, util.generateRandomUUID());
      let resp = await client.request('agentSession.setOption', req);
      if (!resp.ok) {
        const freshFence = await fetchFreshFence();
        if (freshFence > 0 && freshFence !== resolvedFence) {
          resolvedFence = freshFence;
          const retryReq = setOptionRequest(sessionId, freshFence, wireKey, wireVal, util.generateRandomUUID());
          resp = await client.request('agentSession.setOption', retryReq);
        }
      }
      if (resp.ok) {
        return { ok: true, updatedFence: resolvedFence };
      }
    }
  } catch {
    // Caller may fall back to bots.update if this is a bot session
  }
  return { ok: false, updatedFence: resolvedFence };
}

export async function compactSessionOnClient(
  client: DirectTransport,
  sessionId: string,
  fence: number
): Promise<boolean> {
  if (fence >= 0) {
    try {
      const params = conversationCommandRequest(sessionId, fence, 'compact', util.generateRandomUUID());
      const res = readResult(await client.request('agentSession.conversationCommand', params));
      if (res['accepted'] !== false && res['state'] !== 'unknown') {
        return true;
      }
    } catch {
      // Fall back to /compact slash message on older hosts
    }
  }
  const outcome = await sendChat(client, sessionId, fence, '/compact');
  return outcome === 'accepted';
}

export async function createStandaloneChatSession(
  client: DirectTransport,
  workspaceId: string,
  agent: string,
  sessionId: string
): Promise<void> {
  const probe: Record<string, Object> = { 'agent': agent, 'worktree': 'id:' + workspaceId };
  const support = readResult(await client.request('agentSession.createSupport', probe));
  if (support['supported'] !== true) {
    throw new Error(t('application.sessionOptions.tuiOnly'));
  }
  const result = readResult(
    await client.request('agentSession.create', createChatParams(workspaceId, agent, sessionId, util.generateRandomUUID()))
  );
  const value = result['value'] as Record<string, Object>;
  if (result['ok'] !== true || value?.['sessionId'] !== sessionId) {
    throw new Error(t('application.sessionOptions.createUnconfirmed'));
  }
}

export async function createLegacyTerminalTab(
  client: DirectTransport,
  workspaceId: string
): Promise<void> {
  const params: Record<string, Object> = { 'worktree': workspaceId };
  try {
    readResult(await client.request('terminal.create', params));
  } catch {
    const altParams: Record<string, Object> = { 'worktreeId': workspaceId };
    readResult(await client.request('terminal.create', altParams));
  }
}

export async function createBrowserTabOnClient(
  client: DirectTransport,
  workspaceId: string,
  url: string
): Promise<boolean> {
  try {
    const params: Record<string, Object> = {
      'worktree': workspaceId,
      'url': url
    };
    const res = readResult(await client.request('browser.tabCreate', params));
    return res['accepted'] !== false && res['ok'] !== false;
  } catch {
    return false;
  }
}

export async function createTerminalTabOnClient(
  client: DirectTransport,
  workspaceId: string,
  afterTabId?: string,
  sourceChatSessionId?: string
): Promise<TerminalCreateResult> {
  const params: Record<string, Object> = {
    'worktree': 'id:' + workspaceId,
    'clientMutationId': util.generateRandomUUID(true),
    'activate': false,
    'select': true,
    'navigation': 'caller'
  };
  if (afterTabId) {
    params['afterTabId'] = afterTabId;
  }
  if (sourceChatSessionId) {
    const sourceChatFork: Record<string, Object> = { 'sessionId': sourceChatSessionId };
    params['sourceChatFork'] = sourceChatFork;
  }
  const reply = readResult(await client.request(
    'session.tabs.createTerminal', params, undefined, sourceChatSessionId ? 120000 : undefined
  ));
  const created = reply['tab'] as Record<string, Object> | undefined;
  return {
    tabId: created && typeof created['id'] === 'string' ? (created['id'] as string) : '',
    terminal: typeof reply['terminal'] === 'string'
      ? (reply['terminal'] as string)
      : (created && typeof created['terminal'] === 'string' ? (created['terminal'] as string) : '')
  };
}

export async function closeWorkspaceTabWithFallback(
  client: DirectTransport,
  worktreeId: string,
  tab: SessionTab
): Promise<void> {
  let closedRemotely = false;
  try {
    const params: Record<string, Object> = {
      'worktree': worktreeId ? ('id:' + worktreeId) : '',
      'tabId': tab.id
    };
    if (tab.paneKey) {
      params['paneKey'] = tab.paneKey;
    }
    const res = readResult(await client.request('session.tabs.close', params));
    closedRemotely = res['closed'] !== false && res['accepted'] !== false;
  } catch {
    // Fall back to terminal.close when tab is terminal-backed
  }
  if (!closedRemotely && tab.terminal) {
    try {
      const termParams: Record<string, Object> = { 'handle': tab.terminal };
      readResult(await client.request('terminal.close', termParams));
    } catch {
      // Best-effort remote close
    }
  }
}

export async function closeBotSessionOnClient(
  client: DirectTransport,
  _botId: string,
  chatId: string,
  worktreeId: string = ''
): Promise<void> {
  try {
    const params: Record<string, Object> = { 'sessionId': chatId };
    readResult(await client.request('agentSession.close', params));
  } catch {
    if (worktreeId) {
      try {
        const fallbackParams: Record<string, Object> = {
          'worktree': worktreeId.startsWith('id:') ? worktreeId : ('id:' + worktreeId),
          'tabId': chatId
        };
        readResult(await client.request('session.tabs.close', fallbackParams));
      } catch {
        // Best-effort close
      }
    }
  }
}

export async function closeBulkSessionTabsOnClient(
  client: DirectTransport,
  workspaceId: string,
  anchorTabId: string,
  targets: SessionTab[],
  isCurrent: () => boolean,
  onTabClosed: (tab: SessionTab) => void
): Promise<void> {
  const candidates = targets.some((item: SessionTab) => item.id === anchorTabId)
    ? targets
    : selectBulkCloseTabs(await loadSessions(client, workspaceId), anchorTabId);
  for (const target of targets.filter((item: SessionTab) =>
    candidates.some((eligible: SessionTab) => eligible.id === item.id && eligible.terminal === item.terminal)
  )) {
    if (!isCurrent()) {
      return;
    }
    const params: Record<string, Object> = { 'worktree': 'id:' + workspaceId, 'tabId': target.id, 'reason': 'user' };
    if (target.terminal) {
      params['terminal'] = target.terminal;
    }
    const reply = readResult(await client.request('session.tabs.close', params));
    if (reply['refused'] === true || reply['closed'] === false) {
      throw new Error(String(reply['reason'] ?? t('application.sessionOptions.closeRefused')));
    }
    if (isCurrent()) {
      onTabClosed(target);
    }
  }
}

export async function readTerminalDisplayState(
  client: DirectTransport,
  tab: SessionTab,
  selectedWorkspace: string,
  capabilities: string[]
): Promise<TerminalDisplayState> {
  const subject: Record<string, Object> = { 'terminal': tab.terminal };
  let terminalMode = '';
  try {
    const result = readResult(await client.request('terminal.getDisplayMode', subject));
    terminalMode = typeof result['mode'] === 'string' ? String(result['mode']) : '';
  } catch {
    // Display mode support is independent of transcript access.
  }
  const readable = await terminalTranscriptReadable(
    (method: string, params?: Object) => client.request(method, params),
    selectedWorkspace
  );
  const chatAction = terminalChatAction(tab.raw, capabilities, readable);
  let workerKept = false;
  if (capabilities.includes('orchestration.worker-keep-open.v1')) {
    try {
      const reply = readResult(await client.request('orchestration.workerAutoClose', subject));
      const state = reply['autoClose'] as Record<string, Object> | undefined;
      workerKept = state?.['kept'] === true;
    } catch {
      // A non-worker terminal may not expose this option.
    }
  }
  return { terminalMode, chatAction, workerKept };
}

export async function setTerminalDisplayModeOnClient(
  client: DirectTransport,
  terminal: string,
  mode: string,
  subscriberId?: string,
  cols?: number,
  rows?: number
): Promise<string> {
  const params: Record<string, Object> = { 'terminal': terminal, 'mode': mode };
  if (subscriberId) {
    const subscriber: Record<string, Object> = { 'id': subscriberId, 'type': 'mobile' };
    params['client'] = subscriber;
    if (mode === 'auto' && cols !== undefined && rows !== undefined) {
      const viewport: Record<string, Object> = { 'cols': cols, 'rows': rows };
      params['viewport'] = viewport;
    }
  }
  const reply = readResult(await client.request('terminal.setDisplayMode', params));
  return typeof reply['mode'] === 'string' ? (reply['mode'] as string) : '';
}

export async function setWorkerTerminalKeepOpenOnClient(
  client: DirectTransport,
  terminal: string,
  keep: boolean
): Promise<boolean> {
  const subject: Record<string, Object> = { 'terminal': terminal, 'keep': keep };
  const reply = readResult(await client.request('orchestration.workerKeepOpen', subject));
  return (reply['autoClose'] as Record<string, Object> | undefined)?.['kept'] === true;
}

export async function clearTerminalBufferOnClient(
  client: DirectTransport,
  terminal: string
): Promise<void> {
  const subject: Record<string, Object> = { 'terminal': terminal };
  const reply = readResult(await client.request('terminal.clearBuffer', subject));
  if ((reply['clear'] as Record<string, Object> | undefined)?.['cleared'] !== true) {
    throw new Error(t('application.sessionOptions.clearFailed'));
  }
}

export async function renameSessionOnClient(
  client: DirectTransport,
  tab: SessionTab,
  trimmedTitle: string
): Promise<void> {
  if (tab.terminal) {
    const subject: Record<string, Object> = { 'terminal': tab.terminal, 'title': trimmedTitle };
    readResult(await client.request('terminal.rename', subject));
    return;
  }
  if (tab.providerId) {
    const renameParams: Record<string, Object> = {
      'sessionId': tab.providerId,
      'name': trimmedTitle
    };
    readResult(await client.request('agentSession.rename', renameParams));
  }
}

export async function mutateTerminalQuickCommandsOnClient(
  client: DirectTransport,
  action: 'quick' | 'saveQuick' | 'deleteQuick',
  repoId: string,
  draft?: QuickCommandMutationDraft,
  deleteCommandId?: Object
): Promise<Record<string, Object>[]> {
  const mutation: Record<string, Object> = {};
  if (action === 'saveQuick' && draft) {
    const scope: Record<string, Object> = draft.projectScope
      ? { 'type': 'repo', 'repoId': repoId }
      : { 'type': 'global' };
    const rawDraft: Record<string, Object> = {
      'label': draft.label,
      'action': draft.agent ? 'agent-prompt' : 'terminal-command',
      'command': draft.body,
      'prompt': draft.body,
      'agent': draft.agent,
      'appendEnter': draft.appendEnter,
      'scope': scope
    };
    if (draft.id) {
      rawDraft['id'] = draft.id;
    }
    const cmd = draftToQuickCommand(rawDraft);
    if (!cmd) {
      throw new Error(t('application.sessionOptions.invalidQuickCommand'));
    }
    mutation['type'] = 'upsert';
    mutation['command'] = cmd;
  } else if (action === 'deleteQuick' && deleteCommandId !== undefined) {
    mutation['type'] = 'delete';
    mutation['id'] = deleteCommandId;
  }
  const params: Record<string, Object> = { 'mutation': mutation };
  const reply = readResult(
    action === 'quick'
      ? await client.request('settings.getTerminalQuickCommands')
      : await client.request('settings.updateTerminalQuickCommands', params)
  );
  const rows = parseNormalizedTerminalQuickCommands(reply['terminalQuickCommands']);
  if (!rows) {
    throw new Error(t('application.sessionOptions.invalidQuickCommandsReply'));
  }
  return rows.filter((item: Record<string, Object>) =>
    terminalQuickCommandMatchesRepo(item, repoId)
  );
}

export async function launchQuickCommandInWorkspace(
  client: DirectTransport,
  commands: SessionCommandService,
  hostId: string,
  workspaceId: string,
  afterTabId: string,
  row: Record<string, Object>,
  isCurrent: () => boolean
): Promise<string> {
  const launch = buildMobileQuickCommandLaunch(row as Record<string, object>);
  if (!launch) {
    throw new Error(t('application.sessionOptions.editQuickCommandFirst'));
  }
  const params: Record<string, Object> = {
    'worktree': 'id:' + workspaceId,
    'afterTabId': afterTabId,
    'clientMutationId': util.generateRandomUUID(true),
    'activate': false,
    'select': true,
    'navigation': 'caller'
  };
  if (launch.agent) {
    params['agent'] = launch.agent;
  }
  if (launch.options.agentPrompt) {
    params['agentPrompt'] = launch.options.agentPrompt;
  }
  if (launch.options.startupCommand) {
    params['command'] = launch.options.startupCommand;
    params['startupCommandDelivery'] = 'shell-ready';
  }
  const reply = readResult(await client.request('session.tabs.createTerminal', params));
  const created = reply['tab'] as Record<string, Object>;
  if (typeof created?.['id'] !== 'string') {
    throw new Error(t('application.sessionOptions.missingCreatedTab'));
  }
  const nextId = String(created['id']);
  if (launch.options.initialPrompt && isCurrent()) {
    if (
      typeof created['terminal'] !== 'string' ||
      await commands.sendCommand(
        client,
        String(created['terminal']),
        launch.options.initialPrompt,
        false,
        commands.getClientId(hostId)
      ) !== 'accepted'
    ) {
      throw new Error(t('application.sessionOptions.terminalInputUnconfirmed'));
    }
  }
  return nextId;
}

export async function listAiVaultHistorySessions(
  client: DirectTransport,
  scope: 'workspace' | 'project' | 'all',
  activeWorktree: Workspace | undefined,
  allWorkspaces: Workspace[]
): Promise<AiVaultHistoryResult> {
  if (!activeWorktree?.path) {
    throw new Error(t('application.sessionOptions.workspacePathUnavailable'));
  }
  const activeWt: AiVaultScopeWorktree = {
    worktreeId: activeWorktree.id,
    path: activeWorktree.path,
    repoId: typeof activeWorktree.raw['repoId'] === 'string'
      ? (activeWorktree.raw['repoId'] as string)
      : activeWorktree.repo
  };
  const liveWts: AiVaultScopeWorktree[] = allWorkspaces.map((item: Workspace): AiVaultScopeWorktree => ({
    worktreeId: item.id,
    path: item.path,
    repoId: typeof item.raw['repoId'] === 'string' ? (item.raw['repoId'] as string) : item.repo
  }));
  const scopePaths = deriveMobileAiVaultScopePaths(scope, activeWt, liveWts);
  const scanArgs = mobileAiVaultScanScopeArgs(scope, scopePaths);
  const params: Record<string, Object> = {
    'scopePaths': scanArgs.scopePaths,
    'scopeOnly': scanArgs.scopeOnly,
    'includeAntigravityIdeSessions': true,
    'limit': 500,
    'force': false
  };
  const reply = readResult(await client.request('aiVault.listSessions', params));
  if (!Array.isArray(reply['sessions'])) {
    throw new Error(t('application.sessionOptions.invalidHistoryReply'));
  }
  return {
    scopePaths: scanArgs.scopePaths,
    sessions: reply['sessions'] as Record<string, Object>[]
  };
}

export async function continueTerminalInChatOnClient(
  client: DirectTransport,
  workspaceId: string,
  tabRaw: Object,
  capabilities: string[],
  isCurrent: () => boolean
): Promise<string> {
  return continueTerminalChat(
    (method: string, params?: Object) => client.request(method, params),
    workspaceId,
    tabRaw,
    capabilities,
    isCurrent
  );
}

export async function resumeHistorySessionOnClient(
  client: DirectTransport,
  workspaceId: string,
  row: Record<string, Object>,
  mutationId: string,
  existingSessions: SessionTab[],
  allWorkspaces: Workspace[],
  isCurrent: () => boolean
): Promise<string> {
  const owner = row['structuredSession'] as Record<string, Object> | undefined;
  if (owner && typeof owner['sessionId'] === 'string') {
    const existing = existingSessions.find((item: SessionTab) => item.providerId === owner['sessionId']);
    if (!existing) {
      throw new Error(t('application.sessionOptions.openInOwningWorkspace'));
    }
    return existing.id;
  }
  return resumeTerminalHistory(
    (method: string, params?: Object) => client.request(method, params),
    workspaceId,
    row as Record<string, object>,
    mutationId,
    isCurrent,
    allWorkspaces.map((item: Workspace): Record<string, object> => item.raw as Record<string, object>)
  );
}
