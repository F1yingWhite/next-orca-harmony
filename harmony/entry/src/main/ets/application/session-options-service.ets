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
  terminalQuickCommandMatchesWorkspaceProject,
  TerminalQuickCommandProjectSetup,
  terminalTranscriptReadable
} from '../mobile/orca-mobile';
import { readResult, RpcResponse } from '../protocol/reply-readers';
import { sha256, utf8 } from '../security/byte-codec';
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

export const AGENT_SESSION_PHONE_REWIND_CAPABILITY = 'agent-session.rewind.phone.v1';
export const AGENT_SESSION_REWIND_FILES_CAPABILITY = 'agent-session.rewind-files.v1';
export const AGENT_SESSION_CREATE_FORK_CAPABILITY = 'agentSession.create.fork.v1';
export const AGENT_SESSION_CREATE_TAB_PLACEMENT_CAPABILITY = 'agentSession.create.tab-placement.v1';
export const AGENT_SESSION_RENAME_EXPECTED_NAME_CAPABILITY = 'agent-session.rename.expected-name.v1';
export const AGENT_SESSION_SWITCH_PROVIDER_CAPABILITY = 'agent-session.switch-provider.v2';
export const AGENT_SESSION_STAGED_TARGET_SELECTION_CAPABILITY = 'agent-session.staged-target-selection.v1';
export const AGENT_SESSION_PHONE_THREAD_GOAL_CAPABILITY = 'agent-session.thread-goal.phone.v1';
export const AGENT_SESSION_MODEL_CATALOG_SAVED_ONLY_CAPABILITY = 'agent-session.model-catalog.saved-only.v1';
export const AGENT_SESSION_MODEL_CATALOG_RELIST_CAPABILITY = 'agent-session.model-catalog.relist.v1';
export const AGENT_SESSION_FIND_SEARCH_VARIANTS_CAPABILITY = 'agent-session.find-search-variants.v1';

export interface SessionOptionItem {
  id: string;
  label: string;
  efforts?: string[];
  serviceTiers?: SessionOptionItem[];
}

export interface SessionContextUsage {
  usedTokens: number;
  maxTokens: number;
  percent: number;
}

export interface SessionTargetSelection {
  agent: string;
  model?: string;
  effort?: string;
  permissionMode?: string;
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
  fastMode?: boolean;
  supportsFastMode?: boolean;
  currentServiceTier?: string;
  serviceTiers?: SessionOptionItem[];
  steering?: string;
  compactInstructionsSupported?: boolean;
  threadGoalObjective?: string;
  threadGoalStatus?: string;
  supportsThreadGoal?: boolean;
  rewindSupported?: boolean;
  forkSupported?: boolean;
  stagedTargetAgent?: string;
  stagedTargetModel?: string;
}

export interface SessionOptionsLoadContext {
  agentId: string;
  workspaceId: string;
  fallbackModel: string;
  fallbackPermissionMode: string;
  defaultPermissionModes: SessionOptionItem[];
  hostCapabilities?: string[];
  relistModels?: boolean;
}

export interface RewindCheckpointAvailability {
  canRestoreFiles: boolean;
  reason: string;
}

export interface StructuredMutationOutcome {
  ok: boolean;
  updatedFence: number;
  error: string;
}

export interface ForkChatOutcome {
  ok: boolean;
  sessionId: string;
  error: string;
}

export interface SessionFindHit {
  itemId: string;
  sequence: number;
  occurrence: number;
  index: number;
}

export interface SessionFindEntry {
  itemId: string;
  sequence: number;
  count: number;
  startIndex: number;
}

export interface SessionFindResult {
  totalMatches: number;
  complete: boolean;
  match: SessionFindHit | null;
  covered: SessionFindEntry[];
}

export interface RenameSessionOptions {
  expectedName?: string | null;
  expectedNameSource?: 'user' | null;
  hostCapabilities?: string[];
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
  agentPromptMaxLength?: number | null;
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
    const tiersRaw = m['serviceTiers'];
    const serviceTiers: SessionOptionItem[] = [];
    if (Array.isArray(tiersRaw)) {
      for (let j = 0; j < (tiersRaw as Object[]).length; j++) {
        const tier = (tiersRaw as Object[])[j];
        if (typeof tier === 'string' && tier.trim()) {
          serviceTiers.push({ id: tier.trim(), label: tier.trim() });
        } else if (tier && typeof tier === 'object') {
          const tRec = tier as Record<string, Object>;
          const tid = typeof tRec['id'] === 'string'
            ? (tRec['id'] as string).trim()
            : (typeof tRec['value'] === 'string' ? (tRec['value'] as string).trim() : '');
          if (tid) {
            const tLabel = typeof tRec['label'] === 'string' && (tRec['label'] as string).trim()
              ? (tRec['label'] as string).trim()
              : tid;
            serviceTiers.push({ id: tid, label: tLabel });
          }
        }
      }
    }
    models.push({
      id: id,
      label: label,
      efforts: modelEfforts.length > 0 ? modelEfforts : undefined,
      serviceTiers: serviceTiers.length > 0 ? serviceTiers : undefined
    });
  }
  return models;
}

function canonicalizeForFingerprint(value: Object | null | undefined): string {
  if (value === null || value === undefined || typeof value !== 'object') {
    return JSON.stringify(value ?? null);
  }
  if (Array.isArray(value)) {
    const arr = value as Object[];
    const parts: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      parts.push(canonicalizeForFingerprint(arr[i]));
    }
    return `[${parts.join(',')}]`;
  }
  const rec = value as Record<string, Object | null | undefined>;
  const keys = Object.keys(rec).filter((k: string) => rec[k] !== undefined).sort();
  const parts: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    parts.push(`${JSON.stringify(k)}:${canonicalizeForFingerprint(rec[k])}`);
  }
  return `{${parts.join(',')}}`;
}

function computeStructuredPayloadFingerprint(
  method: string,
  sessionId: string,
  fields: Record<string, Object | null | undefined>
): string {
  const payload: Record<string, Object> = {
    'method': method,
    'sessionId': sessionId,
    'fields': fields as Object
  };
  const digest = sha256(utf8(canonicalizeForFingerprint(payload)));
  const hexParts: string[] = [];
  for (let i = 0; i < digest.length; i++) {
    hexParts.push(digest[i].toString(16).padStart(2, '0'));
  }
  return hexParts.join('');
}

function createStructuredOpId(): string {
  const ts = Math.trunc(Date.now()).toString();
  const entropy = util.generateRandomUUID(true).replace(/-/g, '').toLowerCase();
  return `${ts}-${entropy}`;
}

function buildStructuredEnvelope(
  method: string,
  sessionId: string,
  expectedRuntimeFence: number | null,
  fields: Record<string, Object | null | undefined>
): Record<string, Object | null> {
  return {
    'sessionId': sessionId,
    'clientOperationId': createStructuredOpId(),
    'expectedRuntimeFence': expectedRuntimeFence,
    'payloadFingerprint': computeStructuredPayloadFingerprint(method, sessionId, fields)
  };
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
  let fastMode = false;
  let supportsFastMode = false;
  let currentServiceTier = '';
  let steering = '';
  let compactInstructionsSupported = false;
  let threadGoalObjective = '';
  let threadGoalStatus = '';
  let supportsThreadGoal = false;
  let rewindSupported = false;
  let forkSupported = true;
  let contextUsage: SessionContextUsage | null = null;
  const commands: string[] = [];
  const hostCaps = context.hostCapabilities ?? [];
  const supportsSavedOnly = hostCaps.includes(AGENT_SESSION_MODEL_CATALOG_SAVED_ONLY_CAPABILITY);
  const supportsRelist = hostCaps.includes(AGENT_SESSION_MODEL_CATALOG_RELIST_CAPABILITY);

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
      if (typeof currentObj['fastMode'] === 'boolean') {
        fastMode = currentObj['fastMode'] as boolean;
      }
      const fastSupport = raw['fastModeSupport'];
      if (fastSupport === 'supported' || (fastSupport && typeof fastSupport === 'object' && (fastSupport as Record<string, Object>)['supported'] === true)) {
        supportsFastMode = true;
      } else if (typeof currentObj['fastMode'] === 'boolean') {
        supportsFastMode = true;
      }
      if (typeof currentObj['serviceTier'] === 'string' && (currentObj['serviceTier'] as string).trim()) {
        currentServiceTier = (currentObj['serviceTier'] as string).trim();
      }
      if (typeof raw['steering'] === 'string' && (raw['steering'] as string).trim()) {
        steering = (raw['steering'] as string).trim();
      }
      compactInstructionsSupported = raw['compactInstructions'] === true;
      const goalWrap = (raw['threadGoal'] ?? raw['reportedThreadGoal']) as Record<string, Object> | undefined;
      if (raw['threadGoal'] !== undefined || hostCaps.includes(AGENT_SESSION_PHONE_THREAD_GOAL_CAPABILITY)) {
        supportsThreadGoal = raw['threadGoal'] !== undefined;
      }
      const goalCurrent = goalWrap?.['current'] as Record<string, Object> | undefined;
      if (goalCurrent && typeof goalCurrent === 'object') {
        if (typeof goalCurrent['objective'] === 'string') {
          threadGoalObjective = (goalCurrent['objective'] as string).trim();
        }
        if (typeof goalCurrent['status'] === 'string') {
          threadGoalStatus = (goalCurrent['status'] as string).trim();
        }
      }
      const rewindRaw = raw['rewind'];
      if (rewindRaw === 'supported' || (rewindRaw && typeof rewindRaw === 'object' && (rewindRaw as Record<string, Object>)['supported'] === true)) {
        rewindSupported = true;
      }
      if (raw['forkSupport'] === 'unsupported') {
        forkSupported = false;
      }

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

    if (models.length <= 1 || !modelsKnown || listedModelCount === 0 || context.relistModels === true) {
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
            const firstScope: Record<string, Object> = {};
            const baseKeys = Object.keys(baseScope);
            for (let k = 0; k < baseKeys.length; k++) {
              firstScope[baseKeys[k]] = baseScope[baseKeys[k]];
            }
            if (context.relistModels === true && supportsRelist) {
              firstScope['relist'] = true;
            } else if (supportsSavedOnly && context.relistModels !== true) {
              firstScope['savedOnly'] = true;
            }
            let catRaw = readResult(
              await client.request('agentSession.modelCatalog', firstScope, undefined, CATALOG_TIMEOUT_MS)
            );
            let catModels = parseModelOptionsFromRaw(catRaw['models']);
            if (firstScope['savedOnly'] === true && catModels.length <= 1) {
              catRaw = readResult(
                await client.request('agentSession.modelCatalog', baseScope, undefined, CATALOG_TIMEOUT_MS)
              );
              catModels = parseModelOptionsFromRaw(catRaw['models']);
            }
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
  const serviceTiers: SessionOptionItem[] = selectedModelItem?.serviceTiers
    ? selectedModelItem.serviceTiers.slice()
    : [];

  return {
    models: models,
    efforts: efforts,
    permissionModes: permissionModes,
    currentModel: currentModel,
    currentEffort: currentEffort,
    currentPermissionMode: currentPermissionMode,
    planFirst: planFirst,
    contextUsage: contextUsage,
    commands: commands,
    fastMode: fastMode,
    supportsFastMode: supportsFastMode,
    currentServiceTier: currentServiceTier,
    serviceTiers: serviceTiers,
    steering: steering,
    compactInstructionsSupported: compactInstructionsSupported,
    threadGoalObjective: threadGoalObjective,
    threadGoalStatus: threadGoalStatus,
    supportsThreadGoal: supportsThreadGoal,
    rewindSupported: rewindSupported,
    forkSupported: forkSupported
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

    // Query session's on-demand command & skill catalog when available on host (strict CommandsParams: { sessionId }).
    if (sessionId) {
      try {
        const cmdParams: Record<string, Object> = { 'sessionId': sessionId };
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

function isMutationAccepted(resp: RpcResponse): boolean {
  if (!resp.ok || !resp.result || typeof resp.result !== 'object') {
    return false;
  }
  const rec = resp.result as Record<string, Object>;
  return rec['ok'] === true;
}

function readMutationRefusalCode(resp: RpcResponse): string {
  if (!resp.ok) {
    return resp.error?.code ?? '';
  }
  if (!resp.result || typeof resp.result !== 'object') {
    return '';
  }
  const rec = resp.result as Record<string, Object>;
  const refusal = rec['refusal'] as Record<string, Object> | undefined;
  return typeof refusal?.['code'] === 'string' ? (refusal['code'] as string) : '';
}

function isUnsupportedRpcCode(code: string, message: string): boolean {
  const lower = message.toLowerCase();
  return code === 'method_not_found' ||
    code === 'method_not_supported' ||
    code === 'unsupported' ||
    lower.includes('method_not_found') ||
    lower.includes('unknown method') ||
    lower.includes('method not found');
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
      if (!isMutationAccepted(resp)) {
        const refusalCode = readMutationRefusalCode(resp);
        const shouldRetryFence = !resp.ok ||
          refusalCode === 'agent_session_fence_mismatch' ||
          refusalCode === 'fence_mismatch' ||
          refusalCode === '';
        if (shouldRetryFence) {
          const freshFence = await fetchFreshFence();
          if (freshFence > 0 && freshFence !== resolvedFence) {
            resolvedFence = freshFence;
            const retryReq = setOptionRequest(sessionId, freshFence, wireKey, wireVal, util.generateRandomUUID());
            resp = await client.request('agentSession.setOption', retryReq);
          }
        }
      }
      if (isMutationAccepted(resp)) {
        return { ok: true, updatedFence: resolvedFence };
      }
    }
  } catch {
    // Caller may fall back to bots.update if this is a bot session
  }
  return { ok: false, updatedFence: resolvedFence };
}

function buildCompactCommandParams(
  sessionId: string,
  fence: number,
  instructions?: string
): Object {
  const trimmed = (instructions ?? '').trim();
  if (!trimmed) {
    return conversationCommandRequest(sessionId, fence, 'compact', util.generateRandomUUID());
  }
  const fields: Record<string, Object | null | undefined> = {
    'command': 'compact',
    'instructions': trimmed
  };
  const params: Record<string, Object | null> = {
    'envelope': buildStructuredEnvelope('agentSession.conversationCommand', sessionId, fence, fields),
    'command': 'compact',
    'instructions': trimmed
  };
  return params as Object;
}

export async function compactSessionOnClient(
  client: DirectTransport,
  sessionId: string,
  fence: number,
  instructions?: string
): Promise<boolean> {
  let resolvedFence = fence;
  const trimmedInstructions = (instructions ?? '').trim();
  const fallbackSlashText = trimmedInstructions ? `/compact ${trimmedInstructions}` : '/compact';
  if (resolvedFence >= 0) {
    try {
      const params = buildCompactCommandParams(sessionId, resolvedFence, trimmedInstructions);
      let resp = await client.request('agentSession.conversationCommand', params);
      if (isMutationAccepted(resp)) {
        return true;
      }
      const refusalCode = readMutationRefusalCode(resp);
      if (refusalCode === 'agent_session_fence_mismatch' || refusalCode === 'fence_mismatch') {
        try {
          const histParams: Record<string, Object> = {
            'sessionId': sessionId,
            'direction': 'tail',
            'limit': 1
          };
          const hist = readResult(await client.request('agentSession.history', histParams));
          const page = hist['page'] as Record<string, Object> | undefined;
          const freshFence = page && typeof page['fence'] === 'number' ? (page['fence'] as number) : -1;
          if (freshFence >= 0 && freshFence !== resolvedFence) {
            resolvedFence = freshFence;
            const retryParams = buildCompactCommandParams(sessionId, resolvedFence, trimmedInstructions);
            resp = await client.request('agentSession.conversationCommand', retryParams);
            if (isMutationAccepted(resp)) {
              return true;
            }
          }
        } catch {
          // Ignore fence probe failure
        }
      }
      if (!resp.ok && isUnsupportedRpcCode(resp.error?.code ?? '', resp.error?.message ?? '')) {
        const outcome = await sendChat(client, sessionId, resolvedFence, fallbackSlashText);
        return outcome === 'accepted';
      }
      return false;
    } catch (err) {
      const msg = (err as Error)?.message ?? '';
      if (!isUnsupportedRpcCode('', msg)) {
        return false;
      }
      // Fall back to /compact slash message on older hosts
    }
  }
  const outcome = await sendChat(client, sessionId, resolvedFence, fallbackSlashText);
  return outcome === 'accepted';
}

function readMutationRefusalMessage(resp: RpcResponse): string {
  if (!resp.ok) {
    return resp.error?.message ?? '';
  }
  if (!resp.result || typeof resp.result !== 'object') {
    return '';
  }
  const rec = resp.result as Record<string, Object>;
  const refusal = rec['refusal'] as Record<string, Object> | undefined;
  if (refusal && typeof refusal['message'] === 'string' && (refusal['message'] as string).trim()) {
    return refusal['message'] as string;
  }
  return typeof refusal?.['code'] === 'string' ? (refusal['code'] as string) : '';
}

async function fetchSessionFenceFromHistory(client: DirectTransport, sessionId: string): Promise<number> {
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
}

export async function probeRewindCheckpointOnClient(
  client: DirectTransport,
  sessionId: string,
  itemId: string
): Promise<RewindCheckpointAvailability> {
  if (!sessionId || !itemId || !client.isAuthenticated()) {
    return { canRestoreFiles: false, reason: 'unavailable' };
  }
  try {
    const params: Record<string, Object> = {
      'sessionId': sessionId,
      'itemId': itemId
    };
    const res = readResult(await client.request('agentSession.rewindCheckpoint', params));
    return {
      canRestoreFiles: res['canRestoreFiles'] === true,
      reason: typeof res['reason'] === 'string' ? (res['reason'] as string) : ''
    };
  } catch {
    return { canRestoreFiles: false, reason: 'checkpoint-unavailable' };
  }
}

export async function rewindSessionOnClient(
  client: DirectTransport,
  sessionId: string,
  currentFence: number,
  itemId: string,
  expectedEpoch: string,
  restoreFiles?: boolean,
  supportsFileRewind: boolean = false
): Promise<StructuredMutationOutcome> {
  let resolvedFence = currentFence;
  if (!sessionId || !itemId || !expectedEpoch) {
    return { ok: false, updatedFence: resolvedFence, error: 'Missing rewind target' };
  }
  if (resolvedFence <= 0) {
    resolvedFence = await fetchSessionFenceFromHistory(client, sessionId);
  }
  if (resolvedFence <= 0) {
    return { ok: false, updatedFence: resolvedFence, error: 'Session fence unavailable' };
  }
  const buildParams = (fence: number): Object => {
    const fields: Record<string, Object | null | undefined> = {
      'itemId': itemId,
      'expectedEpoch': expectedEpoch
    };
    if (supportsFileRewind && restoreFiles !== undefined) {
      fields['restoreFiles'] = restoreFiles;
    }
    const payload: Record<string, Object | null> = {
      'envelope': buildStructuredEnvelope('agentSession.rewind', sessionId, fence, fields),
      'itemId': itemId,
      'expectedEpoch': expectedEpoch
    };
    if (supportsFileRewind && restoreFiles !== undefined) {
      payload['restoreFiles'] = restoreFiles;
    }
    return payload as Object;
  };
  try {
    let resp = await client.request('agentSession.rewind', buildParams(resolvedFence), undefined, 195000);
    if (!isMutationAccepted(resp)) {
      const code = readMutationRefusalCode(resp);
      if (code === 'agent_session_fence_mismatch' || code === 'fence_mismatch') {
        const freshFence = await fetchSessionFenceFromHistory(client, sessionId);
        if (freshFence > 0 && freshFence !== resolvedFence) {
          resolvedFence = freshFence;
          resp = await client.request('agentSession.rewind', buildParams(resolvedFence), undefined, 195000);
        }
      }
    }
    if (isMutationAccepted(resp)) {
      return { ok: true, updatedFence: resolvedFence, error: '' };
    }
    return { ok: false, updatedFence: resolvedFence, error: readMutationRefusalMessage(resp) || 'Rewind refused' };
  } catch (err) {
    return { ok: false, updatedFence: resolvedFence, error: (err as Error).message || 'Rewind failed' };
  }
}

export async function forkStructuredChatOnClient(
  client: DirectTransport,
  worktreeId: string,
  agent: string,
  sourceSessionId: string,
  throughItemId: string,
  afterTabId?: string,
  hostCapabilities: string[] = []
): Promise<ForkChatOutcome> {
  if (!worktreeId || !agent || !sourceSessionId || !throughItemId) {
    return { ok: false, sessionId: '', error: 'Missing fork context' };
  }
  const newSessionId = util.generateRandomUUID(true);
  const worktreeSelector = worktreeId.startsWith('id:') ? worktreeId : ('id:' + worktreeId);
  const forkFrom: Record<string, Object> = {
    'sessionId': sourceSessionId,
    'throughItemId': throughItemId
  };
  const fields: Record<string, Object | null | undefined> = {
    'worktree': worktreeSelector,
    'agent': agent,
    'forkFrom': forkFrom
  };
  const params: Record<string, Object | null> = {
    'envelope': buildStructuredEnvelope('agentSession.create', newSessionId, null, fields),
    'worktree': worktreeSelector,
    'agent': agent,
    'forkFrom': forkFrom
  };
  if (afterTabId && hostCapabilities.includes(AGENT_SESSION_CREATE_TAB_PLACEMENT_CAPABILITY)) {
    const placement: Record<string, Object> = { 'afterTabId': afterTabId };
    params['tabPlacement'] = placement;
  }
  try {
    const resp = await client.request('agentSession.create', params as Object, undefined, 60000);
    if (isMutationAccepted(resp)) {
      const rec = resp.result as Record<string, Object>;
      const val = rec['value'] as Record<string, Object> | undefined;
      const createdId = val && typeof val['sessionId'] === 'string' ? (val['sessionId'] as string) : newSessionId;
      return { ok: true, sessionId: createdId, error: '' };
    }
    return { ok: false, sessionId: '', error: readMutationRefusalMessage(resp) || 'Fork refused' };
  } catch (err) {
    return { ok: false, sessionId: '', error: (err as Error).message || 'Fork failed' };
  }
}

export async function setTargetSelectionOnClient(
  client: DirectTransport,
  sessionId: string,
  currentFence: number,
  targetSelection: SessionTargetSelection | null
): Promise<StructuredMutationOutcome> {
  let resolvedFence = currentFence;
  if (!sessionId) {
    return { ok: false, updatedFence: resolvedFence, error: 'Missing sessionId' };
  }
  if (resolvedFence <= 0) {
    resolvedFence = await fetchSessionFenceFromHistory(client, sessionId);
  }
  if (resolvedFence <= 0) {
    return { ok: false, updatedFence: resolvedFence, error: 'Session fence unavailable' };
  }
  const wireTarget = buildWireTargetSelection(targetSelection);
  const buildParams = (fence: number): Object => {
    const fields: Record<string, Object | null | undefined> = {
      'targetSelection': wireTarget
    };
    const payload: Record<string, Object | null> = {
      'envelope': buildStructuredEnvelope('agentSession.setTargetSelection', sessionId, fence, fields),
      'targetSelection': wireTarget
    };
    return payload as Object;
  };
  try {
    let resp = await client.request('agentSession.setTargetSelection', buildParams(resolvedFence));
    if (!isMutationAccepted(resp)) {
      const code = readMutationRefusalCode(resp);
      if (code === 'agent_session_fence_mismatch' || code === 'fence_mismatch') {
        const freshFence = await fetchSessionFenceFromHistory(client, sessionId);
        if (freshFence > 0 && freshFence !== resolvedFence) {
          resolvedFence = freshFence;
          resp = await client.request('agentSession.setTargetSelection', buildParams(resolvedFence));
        }
      }
    }
    if (isMutationAccepted(resp)) {
      return { ok: true, updatedFence: resolvedFence, error: '' };
    }
    return { ok: false, updatedFence: resolvedFence, error: readMutationRefusalMessage(resp) || 'Switch refused' };
  } catch (err) {
    return { ok: false, updatedFence: resolvedFence, error: (err as Error).message || 'Switch failed' };
  }
}

function buildWireTargetSelection(target: SessionTargetSelection | null): Record<string, Object> | null {
  if (!target || !target.agent.trim()) {
    return null;
  }
  const wire: Record<string, Object> = {
    'agent': target.agent.trim()
  };
  const opts: Record<string, Object> = {};
  let hasOpts = false;
  if (target.model && target.model.trim()) {
    opts['model'] = target.model.trim();
    hasOpts = true;
  }
  if (target.effort && target.effort.trim()) {
    opts['effort'] = target.effort.trim();
    hasOpts = true;
  }
  if (hasOpts) {
    wire['options'] = opts;
  }
  if (target.permissionMode && target.permissionMode.trim()) {
    wire['permissionMode'] = target.permissionMode.trim();
  }
  return wire;
}

export function buildStructuredSendWithTargetParams(
  sessionId: string,
  fence: number,
  text: string,
  imagePaths: string[],
  targetSelection: SessionTargetSelection | null,
  optionsAgent?: string
): Object {
  const blocks: Object[] = [];
  if (text.trim().length > 0) {
    const textBlock: Record<string, Object> = {
      'type': 'text',
      'text': text.trimEnd()
    };
    blocks.push(textBlock);
  }
  for (let i = 0; i < imagePaths.length; i++) {
    const imgBlock: Record<string, Object> = {
      'type': 'image-ref',
      'path': imagePaths[i]
    };
    blocks.push(imgBlock);
  }
  const body: Record<string, Object> = {
    'kind': 'message',
    'role': 'user',
    'blocks': blocks
  };
  const wireTarget = buildWireTargetSelection(targetSelection);
  const fields: Record<string, Object | null | undefined> = {
    'body': body
  };
  if (optionsAgent && optionsAgent.trim()) {
    fields['optionsAgent'] = optionsAgent.trim();
  }
  if (wireTarget) {
    fields['targetSelection'] = wireTarget;
  }
  const payload: Record<string, Object | null> = {
    'envelope': buildStructuredEnvelope('agentSession.send', sessionId, fence, fields),
    'body': body
  };
  if (optionsAgent && optionsAgent.trim()) {
    payload['optionsAgent'] = optionsAgent.trim();
  }
  if (wireTarget) {
    payload['targetSelection'] = wireTarget;
  }
  return payload as Object;
}

export async function updateThreadGoalOnClient(
  client: DirectTransport,
  sessionId: string,
  currentFence: number,
  kind: 'set' | 'status' | 'clear',
  objective?: string,
  status?: 'active' | 'paused'
): Promise<StructuredMutationOutcome> {
  let resolvedFence = currentFence;
  if (!sessionId) {
    return { ok: false, updatedFence: resolvedFence, error: 'Missing sessionId' };
  }
  if (resolvedFence <= 0) {
    resolvedFence = await fetchSessionFenceFromHistory(client, sessionId);
  }
  if (resolvedFence <= 0) {
    return { ok: false, updatedFence: resolvedFence, error: 'Session fence unavailable' };
  }
  const change: Record<string, Object> = { 'kind': kind };
  if (kind === 'set') {
    const trimmed = (objective ?? '').trim();
    if (!trimmed) {
      return { ok: false, updatedFence: resolvedFence, error: 'Objective is empty' };
    }
    change['objective'] = trimmed;
  } else if (kind === 'status') {
    change['status'] = status === 'paused' ? 'paused' : 'active';
  }
  const buildParams = (fence: number): Object => {
    const fields: Record<string, Object | null | undefined> = { 'change': change };
    const payload: Record<string, Object | null> = {
      'envelope': buildStructuredEnvelope('agentSession.threadGoal', sessionId, fence, fields),
      'change': change
    };
    return payload as Object;
  };
  try {
    let resp = await client.request('agentSession.threadGoal', buildParams(resolvedFence));
    if (!isMutationAccepted(resp)) {
      const code = readMutationRefusalCode(resp);
      if (code === 'agent_session_fence_mismatch' || code === 'fence_mismatch') {
        const freshFence = await fetchSessionFenceFromHistory(client, sessionId);
        if (freshFence > 0 && freshFence !== resolvedFence) {
          resolvedFence = freshFence;
          resp = await client.request('agentSession.threadGoal', buildParams(resolvedFence));
        }
      }
    }
    if (isMutationAccepted(resp)) {
      return { ok: true, updatedFence: resolvedFence, error: '' };
    }
    return { ok: false, updatedFence: resolvedFence, error: readMutationRefusalMessage(resp) || 'Goal update refused' };
  } catch (err) {
    return { ok: false, updatedFence: resolvedFence, error: (err as Error).message || 'Goal update failed' };
  }
}

export async function findInSessionTranscriptOnClient(
  client: DirectTransport,
  sessionId: string,
  query: string,
  index?: number,
  hostCapabilities: string[] = []
): Promise<SessionFindResult> {
  const empty: SessionFindResult = { totalMatches: 0, complete: true, match: null, covered: [] };
  const trimmed = query.trim();
  if (!sessionId || !trimmed || !client.isAuthenticated()) {
    return empty;
  }
  const params: Record<string, Object> = {
    'sessionId': sessionId,
    'query': trimmed
  };
  if (index !== undefined && index >= 0) {
    params['index'] = Math.floor(index);
  }
  if (hostCapabilities.includes(AGENT_SESSION_FIND_SEARCH_VARIANTS_CAPABILITY)) {
    params['foldSearchVariants'] = true;
  }
  const res = readResult(await client.request('agentSession.find', params));
  const rawMatch = res['match'] as Record<string, Object> | null | undefined;
  let match: SessionFindHit | null = null;
  if (rawMatch && typeof rawMatch === 'object' && typeof rawMatch['itemId'] === 'string') {
    match = {
      itemId: rawMatch['itemId'] as string,
      sequence: typeof rawMatch['sequence'] === 'number' ? (rawMatch['sequence'] as number) : 0,
      occurrence: typeof rawMatch['occurrence'] === 'number' ? (rawMatch['occurrence'] as number) : 0,
      index: typeof rawMatch['index'] === 'number' ? (rawMatch['index'] as number) : 0
    };
  }
  const covered: SessionFindEntry[] = [];
  const rawCovered = res['covered'];
  if (Array.isArray(rawCovered)) {
    const list = rawCovered as Object[];
    for (let i = 0; i < list.length; i++) {
      const entry = list[i] as Record<string, Object>;
      if (entry && typeof entry === 'object' && typeof entry['itemId'] === 'string') {
        covered.push({
          itemId: entry['itemId'] as string,
          sequence: typeof entry['sequence'] === 'number' ? (entry['sequence'] as number) : 0,
          count: typeof entry['count'] === 'number' ? (entry['count'] as number) : 0,
          startIndex: typeof entry['startIndex'] === 'number' ? (entry['startIndex'] as number) : 0
        });
      }
    }
  }
  return {
    totalMatches: typeof res['totalMatches'] === 'number' ? (res['totalMatches'] as number) : 0,
    complete: res['complete'] !== false,
    match: match,
    covered: covered
  };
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
      const termParams: Record<string, Object> = { 'terminal': tab.terminal };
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
  trimmedTitle: string,
  options?: RenameSessionOptions
): Promise<void> {
  if (tab.terminal) {
    const subject: Record<string, Object> = { 'terminal': tab.terminal, 'title': trimmedTitle };
    readResult(await client.request('terminal.rename', subject));
    return;
  }
  if (tab.providerId) {
    const renameParams: Record<string, Object | null> = {
      'sessionId': tab.providerId,
      'name': trimmedTitle
    };
    const supportsExpectedName =
      options?.hostCapabilities?.includes(AGENT_SESSION_RENAME_EXPECTED_NAME_CAPABILITY) === true;
    if (supportsExpectedName && options?.expectedName !== undefined) {
      renameParams['expectedName'] = options.expectedName;
      if (options.expectedNameSource !== undefined) {
        renameParams['expectedNameSource'] = options.expectedNameSource;
      }
    }
    const res = readResult(await client.request('agentSession.rename', renameParams as Object));
    if (supportsExpectedName && res['applied'] === false) {
      throw new Error('The chat was renamed elsewhere.');
    }
  }
}

async function loadProjectHostSetupsForQuickCommands(
  client: DirectTransport
): Promise<TerminalQuickCommandProjectSetup[]> {
  try {
    const reply = readResult(await client.request('projectHostSetup.list'));
    const rawSetups = reply['setups'];
    if (!Array.isArray(rawSetups)) {
      return [];
    }
    const setups: TerminalQuickCommandProjectSetup[] = [];
    const items = rawSetups as Object[];
    for (let i = 0; i < items.length; i++) {
      const rec = items[i] as Record<string, Object>;
      if (!rec || typeof rec !== 'object') {
        continue;
      }
      const hostId = typeof rec['hostId'] === 'string' ? (rec['hostId'] as string).trim() : '';
      const projectId = typeof rec['projectId'] === 'string' ? (rec['projectId'] as string).trim() : '';
      const repoId = typeof rec['repoId'] === 'string' ? (rec['repoId'] as string).trim() : '';
      if (hostId && projectId && repoId) {
        setups.push({ hostId: hostId, projectId: projectId, repoId: repoId });
      }
    }
    return setups;
  } catch {
    return [];
  }
}

export async function mutateTerminalQuickCommandsOnClient(
  client: DirectTransport,
  action: 'quick' | 'saveQuick' | 'deleteQuick',
  repoId: string,
  draft?: QuickCommandMutationDraft,
  deleteCommandId?: Object,
  targetHostId: string = 'local'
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
    const cmd = draftToQuickCommand(rawDraft, draft.agentPromptMaxLength ?? null);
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
  const projectHostSetups = await loadProjectHostSetupsForQuickCommands(client);
  if (projectHostSetups.length > 0) {
    const normalizedHostId = targetHostId.trim() || 'local';
    const normalizedRepoId = repoId.trim() || null;
    return rows.filter((item: Record<string, Object>) =>
      terminalQuickCommandMatchesWorkspaceProject(item as Record<string, object>, {
        commandHostId: 'local',
        projectHostSetups: projectHostSetups,
        targetHostId: normalizedHostId,
        targetRepoId: normalizedRepoId
      })
    );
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
