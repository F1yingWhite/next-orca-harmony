import { util } from '@kit.ArkTS';
import {
  activeSessionTabOf,
  buildBlankWorkspaceCreateParams,
  createBlankWorkspace,
  createChatParams,
  hostProjectGroupsRead,
  launchAgentInExistingWorkspace,
  messageRequest,
  messageOutcome,
  readNewWorktreeRuntimeCapabilities,
  readRepoHooksSetupCommand,
  RepoCatalogOption,
  repoCatalogOptions,
  suggestCreatureWorkspaceName,
  supportsMobileExistingAgentLaunch
} from '../mobile/orca-mobile';
import {
  AgentSessionCreateRequest,
  WorkspaceCreateRequest
} from '../platform/contracts';
import { t } from '../i18n/harmony-i18n';
import { readResult, RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { loadSessions, SessionTab, Workspace } from './agent-catalog-service';

export interface WorkspaceCreateOutcome {
  worktreeId: string;
  name: string;
  warning?: string;
}

export interface AgentSessionCreateOutcome {
  sessionTab: SessionTab;
  promptDelivered?: boolean;
  worktreeId: string;
}

export interface RepoHooksSummary {
  hasSetup: boolean;
  setupRunPolicy: string;
  command: string;
  setupTrustHash?: string;
}

export interface AdmittedRepoSummary {
  id: string;
  path: string;
  displayName: string;
}

const AGENT_LAUNCH_FOLDER_CAPABILITY = 'agent.launch.create-folder-workspace.v1';
const cachedSetupTrustHashes: Map<string, string> = new Map();

function setupTrustCacheKey(repoId: string, baseBranch?: string): string {
  return `${repoId}|${(baseBranch ?? '').trim()}`;
}

const REPO_ADD_TIMEOUT_MS = 15000;
const REPO_CLONE_CANCEL_TIMEOUT_MS = 30000;
const REPO_CLONE_TIMEOUT_MS = 600000;

export async function loadReposForHost(client: DirectTransport): Promise<RepoCatalogOption[]> {
  const repoResult = readResult(await client.request('repo.list'));
  const repos = repoCatalogOptions(repoResult);
  const seenIds: Set<string> = new Set();
  for (const repo of repos) {
    seenIds.add(repo.id);
    if (repo.path) {
      seenIds.add('folder:' + repo.path);
    }
  }

  try {
    const groupResult = readResult(await client.request('projectGroup.list'));
    const decoded = hostProjectGroupsRead.interpret({
      id: 'project-groups',
      ok: true,
      result: groupResult
    });
    const groupsList = decoded.accepted && decoded.value ? decoded.value : [];
    for (const grp of groupsList) {
      const id = grp.id;
      const name = grp.name;
      const parentPath = grp.parentPath;
      if (!id || !parentPath) {
        continue;
      }
      const syntheticId = 'folder-workspace:' + id;
      if (seenIds.has(id) || seenIds.has(syntheticId)) {
        continue;
      }
      seenIds.add(id);
      seenIds.add(syntheticId);
      repos.push({
        id: syntheticId,
        value: name || parentPath,
        kind: 'folder',
        isGit: false,
        executionHostId: grp.executionHostId || 'local',
        connectionId: grp.connectionId ?? '',
        path: parentPath
      });
    }
  } catch {
    // Older hosts without projectGroup.list still return git repos
  }

  return repos;
}

function parseAdmittedRepo(result: Record<string, Object>): AdmittedRepoSummary {
  const repoObj = result['repo'] as Record<string, Object> | undefined;
  const id = repoObj && typeof repoObj['id'] === 'string' ? (repoObj['id'] as string) : '';
  const path = repoObj && typeof repoObj['path'] === 'string' ? (repoObj['path'] as string) : '';
  const displayName = repoObj && typeof repoObj['displayName'] === 'string'
    ? (repoObj['displayName'] as string)
    : '';
  if (!id) {
    throw new Error(t('home.createWorkspace.repoAdmissionFailed'));
  }
  return {
    id,
    path,
    displayName: displayName || path || id
  };
}

export async function loadDefaultCreateParent(client: DirectTransport): Promise<string> {
  try {
    const res = readResult(await client.request('repo.defaultCreateParent'));
    return typeof res['parentPath'] === 'string' ? (res['parentPath'] as string).trim() : '';
  } catch {
    return '';
  }
}

export async function addRepoOnHost(
  client: DirectTransport,
  repoPath: string,
  kind: 'git' | 'folder' = 'git'
): Promise<AdmittedRepoSummary> {
  const params: Record<string, Object> = {
    'path': repoPath.trim(),
    'kind': kind
  };
  const res = readResult(await client.request('repo.add', params, undefined, REPO_ADD_TIMEOUT_MS));
  return parseAdmittedRepo(res);
}

export async function cloneRepoOnHost(
  client: DirectTransport,
  url: string,
  destination: string,
  folderName?: string,
  operationId?: string
): Promise<AdmittedRepoSummary | null> {
  const baseParams: Record<string, Object> = {
    'url': url.trim(),
    'destination': destination.trim()
  };
  const trimmedFolder = (folderName ?? '').trim();
  if (trimmedFolder.length > 0) {
    baseParams['folderName'] = trimmedFolder;
  }

  if (operationId && operationId.trim().length > 0) {
    const cancellableParams: Record<string, Object> = {
      'url': url.trim(),
      'destination': destination.trim(),
      'operationId': operationId.trim()
    };
    if (trimmedFolder.length > 0) {
      cancellableParams['folderName'] = trimmedFolder;
    }
    try {
      const res = readResult(
        await client.request('repo.cloneCancellable', cancellableParams, undefined, REPO_CLONE_TIMEOUT_MS)
      );
      if (res['cancelled'] === true) {
        return null;
      }
      return parseAdmittedRepo(res);
    } catch (err) {
      if (!isUnsupportedLaunchRefusal(err as Object)) {
        throw err as Error;
      }
      // Fall back to legacy repo.clone on older hosts
    }
  }

  const res = readResult(await client.request('repo.clone', baseParams, undefined, REPO_CLONE_TIMEOUT_MS));
  return parseAdmittedRepo(res);
}

export async function cancelRepoCloneOnHost(
  client: DirectTransport,
  operationId: string
): Promise<void> {
  if (!operationId.trim()) {
    return;
  }
  const params: Record<string, Object> = {
    'operationId': operationId.trim()
  };
  try {
    await client.request('repo.cloneCancel', params, undefined, REPO_CLONE_CANCEL_TIMEOUT_MS);
  } catch {
    // Best-effort cancellation on older hosts
  }
}

export function suggestWorkspaceNameForHost(workspaces: Workspace[], retiredNames: string[] = []): string {
  const paths: string[] = [];
  for (const ws of workspaces) {
    if (ws.path) {
      paths.push(ws.path);
    }
  }
  return suggestCreatureWorkspaceName(paths, retiredNames);
}

export async function loadRetiredNamesForRepo(
  client: DirectTransport,
  repoId: string
): Promise<string[]> {
  if (!repoId.trim()) {
    return [];
  }
  try {
    const params: Record<string, Object> = { 'repo': 'id:' + repoId.trim() };
    const res = readResult(await client.request('worktree.listRetiredNames', params));
    const byRepo = res['retiredNamesByRepo'];
    if (!byRepo || typeof byRepo !== 'object') {
      return [];
    }
    const rec = byRepo as Record<string, Object>;
    const collected: string[] = [];
    const seen = new Set<string>();
    const addList = (val: Object | undefined): void => {
      if (!Array.isArray(val)) {
        return;
      }
      for (const item of val as Object[]) {
        if (typeof item === 'string' && item.trim().length > 0 && !seen.has(item.trim())) {
          seen.add(item.trim());
          collected.push(item.trim());
        }
      }
    };
    const direct = rec[repoId.trim()];
    if (Array.isArray(direct)) {
      addList(direct);
    } else {
      const keys = Object.keys(rec);
      for (let i = 0; i < keys.length; i++) {
        addList(rec[keys[i]]);
      }
    }
    return collected;
  } catch {
    return [];
  }
}

export async function loadRepoHooksSummary(
  client: DirectTransport,
  repoId: string,
  baseBranch?: string
): Promise<RepoHooksSummary> {
  try {
    const createSource: Record<string, Object> = { 'kind': 'base' };
    if (baseBranch && baseBranch.trim()) {
      createSource['baseBranch'] = baseBranch.trim();
    }
    const params: Record<string, Object> = {
      'repo': 'id:' + repoId,
      'createSource': createSource
    };
    const res = readResult(await client.request('repo.hooks', params));
    const command = readRepoHooksSetupCommand(res) ?? '';
    const policy = typeof res['setupRunPolicy'] === 'string' ? res['setupRunPolicy'] as string : 'run-by-default';
    const setupTrust = res['setupTrust'] && typeof res['setupTrust'] === 'object'
      ? (res['setupTrust'] as Record<string, Object>)
      : null;
    const setupTrustHash = setupTrust && typeof setupTrust['contentHash'] === 'string'
      ? (setupTrust['contentHash'] as string).trim()
      : '';
    const cacheKey = setupTrustCacheKey(repoId, baseBranch);
    if (setupTrustHash.length > 0) {
      cachedSetupTrustHashes.set(cacheKey, setupTrustHash);
    } else {
      cachedSetupTrustHashes.delete(cacheKey);
    }
    return {
      hasSetup: command.trim().length > 0,
      setupRunPolicy: policy,
      command: command,
      setupTrustHash: setupTrustHash || undefined
    };
  } catch {
    return { hasSetup: false, setupRunPolicy: 'run-by-default', command: '' };
  }
}

function stripReservedAgentFields(source: Record<string, Object>): Record<string, Object> {
  const copy: Record<string, Object> = {};
  const keys = Object.keys(source);
  for (const key of keys) {
    if (key !== 'startupAgent' && key !== 'createdWithAgent') {
      copy[key] = source[key];
    }
  }
  return copy;
}

function isUnsupportedLaunchRefusal(error: Object): boolean {
  if (error instanceof RpcRefusal) {
    return error.code === 'method_not_found' || error.code === 'method_not_supported' || error.code === 'unsupported';
  }
  const msg = (error as Error).message ?? '';
  return msg.includes('method_not_found') || msg.includes('Method not found');
}

function parseLaunchOutcome(result: Record<string, Object>, fallbackName: string): WorkspaceCreateOutcome {
  const worktreeId = typeof result['worktreeId'] === 'string' ? result['worktreeId'] as string : '';
  const worktree = result['worktree'] as Record<string, Object> | undefined;
  const resolvedId = worktreeId || (worktree && typeof worktree['id'] === 'string' ? worktree['id'] as string : '');
  const resolvedName =
    (worktree && typeof worktree['displayName'] === 'string' ? worktree['displayName'] as string : '') ||
    fallbackName;
  const warning = typeof result['warning'] === 'string' ? (result['warning'] as string).trim() : '';
  if (!resolvedId) {
    throw new Error(t('application.workspaceCreate.unconfirmed'));
  }
  return {
    worktreeId: resolvedId,
    name: resolvedName,
    warning: warning || undefined
  };
}

export async function createWorkspaceOnHost(
  client: DirectTransport,
  capabilities: string[],
  req: WorkspaceCreateRequest,
  language: string
): Promise<WorkspaceCreateOutcome> {
  void language;
  if (!req.isGit) {
    if (!req.repoId.startsWith('folder-workspace:')) {
      throw new Error(t('application.workspaceCreate.selectValidFolderGroup'));
    }
    const projectGroupId = req.repoId.slice('folder-workspace:'.length);
    if (!projectGroupId) {
      throw new Error(t('application.workspaceCreate.selectFolderGroup'));
    }
    const createPayload: Record<string, Object> = {
      'projectGroupId': projectGroupId
    };
    if (req.name.trim()) {
      createPayload['name'] = req.name.trim();
    }
    // For folder workspaces, req.baseBranch carries an optional custom folderPath selected in NewWorkspaceSheet.
    if (req.baseBranch.trim()) {
      createPayload['folderPath'] = req.baseBranch.trim();
    }
    const canLaunchFolder =
      !!req.agentId &&
      req.agentId !== '__blank__' &&
      capabilities.includes(AGENT_LAUNCH_FOLDER_CAPABILITY);
    if (canLaunchFolder) {
      try {
        const targetObj: Record<string, Object> = {
          'kind': 'create-folder-workspace',
          'create': createPayload
        };
        const launchParams: Record<string, Object> = {
          'agent': req.agentId,
          'target': targetObj
        };
        const launchRes = readResult(await client.request('agent.launch', launchParams));
        return parseLaunchOutcome(launchRes, req.name.trim());
      } catch (err) {
        if (!isUnsupportedLaunchRefusal(err as Object)) {
          throw err as Error;
        }
      }
    }
    const folderRes = readResult(await client.request('folderWorkspace.create', createPayload));
    const fw = folderRes['folderWorkspace'] as Record<string, Object> | undefined;
    const fwId = fw && typeof fw['id'] === 'string' ? fw['id'] as string : '';
    if (!fwId) {
      throw new Error(t('application.workspaceCreate.folderUnconfirmed'));
    }
    const fwName = fw && typeof fw['name'] === 'string' ? fw['name'] as string : req.name.trim();
    const warning = typeof folderRes['warning'] === 'string' ? (folderRes['warning'] as string).trim() : '';
    return {
      worktreeId: 'folder:' + fwId,
      name: fwName,
      warning: warning || undefined
    };
  }

  const trimmedName = req.name.trim();
  const trimmedBaseBranch = req.baseBranch.trim();
  const rpcClient = toRpcClientPort(client);
  const runtimeCaps = await readNewWorktreeRuntimeCapabilities(rpcClient);
  const createdWithAgent = req.agentId && req.agentId !== '__blank__' ? req.agentId : undefined;
  const cachedTrustHash = req.setupDecision === 'skip'
    ? undefined
    : (cachedSetupTrustHashes.get(setupTrustCacheKey(req.repoId, trimmedBaseBranch)) ??
      cachedSetupTrustHashes.get(setupTrustCacheKey(req.repoId, '')));

  if (trimmedBaseBranch.length > 0) {
    const mutationId = runtimeCaps && runtimeCaps.worktreeCreateIdempotency
      ? util.generateRandomUUID(true)
      : undefined;
    const rawParams = buildBlankWorkspaceCreateParams({
      repoId: req.repoId,
      name: trimmedName,
      nameWasGenerated: req.nameWasGenerated,
      agentId: createdWithAgent,
      setupDecision: req.setupDecision,
      baseBranch: trimmedBaseBranch,
      comment: req.comment.trim() ? req.comment.trim() : undefined,
      clientMutationId: mutationId
    }) as Record<string, Object>;
    if (cachedTrustHash) {
      rawParams['approvedSetupHash'] = cachedTrustHash;
    }
    if (createdWithAgent && runtimeCaps && runtimeCaps.agentLaunch) {
      try {
        const targetObj: Record<string, Object> = {
          'kind': 'create-worktree',
          'create': stripReservedAgentFields(rawParams)
        };
        const launchParams: Record<string, Object> = {
          'agent': createdWithAgent,
          'target': targetObj
        };
        const launchRes = readResult(await client.request('agent.launch', launchParams));
        return parseLaunchOutcome(launchRes, trimmedName);
      } catch (err) {
        if (!isUnsupportedLaunchRefusal(err as Object)) {
          throw err as Error;
        }
      }
    }
    const wtRes = readResult(await client.request('worktree.create', rawParams));
    const outcome = parseLaunchOutcome(wtRes, trimmedName);
    if (wtRes['setupTrustMismatch'] !== undefined && wtRes['setupTrustMismatch'] !== null) {
      const mismatchMsg = t('application.workspaceCreate.setupTrustChanged');
      outcome.warning = outcome.warning ? `${outcome.warning} · ${mismatchMsg}` : mismatchMsg;
    }
    return outcome;
  }

  const result = await createBlankWorkspace({
    client: rpcClient,
    repoId: req.repoId,
    baseName: trimmedName,
    createdWithAgentId: createdWithAgent,
    comment: req.comment.trim() ? req.comment.trim() : undefined,
    setupDecision: req.setupDecision,
    approvedSetupHash: cachedTrustHash,
    nameWasGenerated: req.nameWasGenerated,
    worktreeCreateIdempotency: runtimeCaps ? runtimeCaps.worktreeCreateIdempotency : false,
    agentLaunchSupported: runtimeCaps ? runtimeCaps.agentLaunch : false
  });
  if (result.error) {
    throw new Error(result.error);
  }
  if (!result.worktreeId) {
    throw new Error(t('application.workspaceCreate.unconfirmed'));
  }
  let warning = result.warning;
  if (result.setupTrustMismatch) {
    const mismatchMsg = t('application.workspaceCreate.setupTrustChanged');
    warning = warning ? `${warning} · ${mismatchMsg}` : mismatchMsg;
  }
  return {
    worktreeId: result.worktreeId,
    name: result.name ?? trimmedName,
    warning
  };
}

function isChatUnsupportedError(errOrMessage: Object | string): boolean {
  let combined = '';
  if (typeof errOrMessage === 'string') {
    combined = errOrMessage;
  } else if (errOrMessage instanceof RpcRefusal) {
    combined = `${errOrMessage.code} ${errOrMessage.message}`;
  } else if (errOrMessage instanceof Error) {
    combined = errOrMessage.message;
  } else if (errOrMessage && typeof errOrMessage === 'object') {
    const rec = errOrMessage as Record<string, Object>;
    const code = typeof rec['code'] === 'string' ? (rec['code'] as string) : '';
    const msg = typeof rec['message'] === 'string' ? (rec['message'] as string) : '';
    combined = `${code} ${msg}`;
  }
  const lower = combined.toLowerCase();
  return lower.includes('structured_agent_session_unsupported') ||
    lower.includes('structured_agent_sessions_unsupported') ||
    lower.includes('chat_unsupported') ||
    lower.includes('structured agent session') ||
    lower.includes('chat mode is not supported');
}

export async function createAgentSessionOnHost(
  client: DirectTransport,
  req: AgentSessionCreateRequest,
  language: string,
  capabilities: string[] = []
): Promise<AgentSessionCreateOutcome> {
  void language;
  const prompt = req.initialPrompt.trim();
  let forceTerminalFallback = false;

  if (req.agentId && req.agentId !== '__blank__' && supportsMobileExistingAgentLaunch(capabilities)) {
    const rpcClient = toRpcClientPort(client);
    const wantsChat = req.mode === 'chat';
    let launched = await launchAgentInExistingWorkspace({
      client: rpcClient,
      hostCapabilities: capabilities,
      worktreeId: req.worktreeId,
      agent: req.agentId,
      surface: wantsChat ? undefined : 'terminal',
      nativeChatDefault: wantsChat,
      prompt: prompt ? { text: prompt, delivery: 'submit' } : undefined,
      launchSource: 'harmony-mobile'
    });
    if (
      wantsChat &&
      (launched.kind === 'failed' || launched.kind === 'unknown') &&
      isChatUnsupportedError(launched.message || '')
    ) {
      forceTerminalFallback = true;
      launched = await launchAgentInExistingWorkspace({
        client: rpcClient,
        hostCapabilities: capabilities,
        worktreeId: req.worktreeId,
        agent: req.agentId,
        surface: 'terminal',
        nativeChatDefault: false,
        prompt: prompt ? { text: prompt, delivery: 'submit' } : undefined,
        launchSource: 'harmony-mobile'
      });
    }
    if (launched.kind === 'launched' && launched.result) {
      const tabs = await loadSessions(client, req.worktreeId);
      const target = launched.result.outcome;
      const exact = tabs.find((tab: SessionTab) => target.kind === 'structured'
        ? tab.providerId === target.sessionId || tab.id === target.tabId
        : tab.terminal === target.handle || (!!target.paneKey && tab.paneKey === target.paneKey));
      const matched = exact ?? activeSessionTabOf(tabs) ?? tabs[tabs.length - 1];
      if (matched) {
        return { sessionTab: matched, worktreeId: launched.result.worktreeId ?? req.worktreeId,
          promptDelivered: !!exact && launched.promptDelivered === true };
      }
      throw new Error(t('application.workspaceCreate.sessionListPending'));
    }
    if (launched.kind !== 'unsupported') {
      if (wantsChat && isChatUnsupportedError(launched.message || '')) {
        forceTerminalFallback = true;
      } else {
        throw new Error(launched.message || t('application.workspaceCreate.launchFailed'));
      }
    }
  }

  if (req.mode === 'chat' && !forceTerminalFallback) {
    const agent = req.agentId && req.agentId !== '__blank__' ? req.agentId : 'claude';
    const sessionId = util.generateRandomUUID();
    const probe: Record<string, Object> = {
      'agent': agent,
      'worktree': 'id:' + req.worktreeId
    };
    let chatSupported = false;
    try {
      const support = readResult(await client.request('agentSession.createSupport', probe));
      chatSupported = support['supported'] === true;
    } catch (err) {
      if (!isChatUnsupportedError(err as Object)) {
        throw err as Error;
      }
      chatSupported = false;
    }
    if (chatSupported) {
      try {
        const createRes = readResult(
          await client.request(
            'agentSession.create',
            createChatParams(req.worktreeId, agent, sessionId, util.generateRandomUUID())
          )
        );
        const value = createRes['value'] as Record<string, Object> | undefined;
        if (createRes['ok'] !== true || value?.['sessionId'] !== sessionId) {
          throw new Error(t('application.workspaceCreate.sessionCreateUnconfirmed'));
        }

        let promptDelivered = false;
        if (prompt) {
          try {
            const histParams: Record<string, Object> = {
              'sessionId': sessionId,
              'direction': 'tail',
              'limit': 5
            };
            const hist = readResult(await client.request('agentSession.history', histParams));
            const page = hist['page'] as Record<string, Object> | undefined;
            const fence = page && typeof page['fence'] === 'number' ? page['fence'] as number : 0;
            const sendParams = messageRequest(sessionId, fence, prompt, util.generateRandomUUID());
            promptDelivered = messageOutcome(await client.request('agentSession.send', sendParams)) === 'accepted';
          } catch {
            // Session is already created; do not fail session navigation if initial prompt send races
          }
        }

        const tabs = await loadSessions(client, req.worktreeId);
        const created = tabs.find((tab: SessionTab) => tab.providerId === sessionId && !tab.terminal);
        if (!created) {
          throw new Error(t('application.workspaceCreate.sessionListPending'));
        }
        return { sessionTab: created, worktreeId: req.worktreeId, promptDelivered };
      } catch (err) {
        if (!isChatUnsupportedError(err as Object)) {
          throw err as Error;
        }
        // Fall through cleanly to TUI (session.tabs.createTerminal) when Chat is unsupported
      }
    }
    // Fall through cleanly to TUI (session.tabs.createTerminal) when Chat is unsupported
  }

  const termParams: Record<string, Object> = {
    'worktree': 'id:' + req.worktreeId,
    'clientMutationId': util.generateRandomUUID(),
    'activate': false,
    'select': true,
    'navigation': 'caller'
  };
  if (req.agentId && req.agentId !== '__blank__') {
    termParams['agent'] = req.agentId;
  }
  if (prompt) {
    termParams['agentPrompt'] = prompt;
  }
  const termRes = readResult(await client.request('session.tabs.createTerminal', termParams));
  const createdTabObj = termRes['tab'] as Record<string, Object> | undefined;
  const createdTabId = createdTabObj && typeof createdTabObj['id'] === 'string' ? createdTabObj['id'] as string : '';
  const createdTerminal = typeof termRes['terminal'] === 'string'
    ? termRes['terminal'] as string
    : (createdTabObj && typeof createdTabObj['terminal'] === 'string' ? createdTabObj['terminal'] as string : '');

  const tabs = await loadSessions(client, req.worktreeId);
  const matched =
    (createdTabId ? tabs.find((tab: SessionTab) => tab.id === createdTabId) : undefined) ??
    (createdTerminal ? tabs.find((tab: SessionTab) => tab.terminal === createdTerminal) : undefined) ??
    activeSessionTabOf(tabs) ??
    (tabs.length > 0 ? tabs[tabs.length - 1] : undefined);

  if (!matched) {
    throw new Error(t('application.workspaceCreate.terminalListPending'));
  }
  return { sessionTab: matched, worktreeId: req.worktreeId };
}
