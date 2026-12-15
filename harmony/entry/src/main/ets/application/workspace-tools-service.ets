import { t } from '../i18n/harmony-i18n';
import { readResult, RpcRefusal, RpcResponse } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export interface FileNodeEntry {
  name: string;
  path: string;
  isDir: boolean;
  size: number;
}

export interface GitChangeEntry {
  path: string;
  status: string;
  staged: boolean;
}

export interface GitStatusSnapshot {
  branch: string;
  ahead: number;
  behind: number;
  changes: GitChangeEntry[];
  readError?: string;
}

export interface McpServerItem {
  id: string;
  name: string;
  status: string;
  transport: string;
  command: string;
  toolCount: number;
}

export interface WorkspaceCardSettingsSnapshot {
  ui: Record<string, Object>;
  settingsEnvelope: Record<string, Object>;
  platform: Record<string, Object>;
}

function parseDirReply(reply: RpcResponse): Object[] {
  if (!reply.ok) {
    throw new RpcRefusal(reply.error?.message || t('application.workspaceTools.desktopRefused'), reply.error?.code || 'refused');
  }
  const raw = reply.result;
  if (!raw || typeof raw !== 'object') {
    throw new RpcRefusal(t('application.workspaceTools.invalidReply'), 'invalid_reply');
  }
  if (Array.isArray(raw)) {
    return raw as Object[];
  }
  const rec = raw as Record<string, Object>;
  if (rec['ok'] === false) {
    const inner = rec['error'] as Record<string, Object>;
    const message = inner && typeof inner['message'] === 'string'
      ? (inner['message'] as string)
      : t('application.workspaceTools.requestNotAccepted');
    throw new RpcRefusal(message);
  }
  const list = rec['entries'] ?? rec['files'];
  return Array.isArray(list) ? (list as Object[]) : [];
}

function isMethodUnavailable(error: Error): boolean {
  const msg = (error.message || '').toLowerCase();
  return msg.includes('method') || msg.includes('not found') || msg.includes('allowlist') || msg.includes('unsupported');
}

function parseDirectoryEntries(rawEntries: Object[], currentDir: string): FileNodeEntry[] {
  const parsed: FileNodeEntry[] = [];
  const seen = new Set<string>();
  const prefix = currentDir ? `${currentDir}/` : '';
  for (const item of rawEntries) {
    if (!item || typeof item !== 'object') {
      continue;
    }
    const rec = item as Record<string, Object>;
    if (typeof rec['name'] === 'string' && rec['name'].length > 0) {
      const name = rec['name'] as string;
      const fullPath = typeof rec['path'] === 'string'
        ? (rec['path'] as string)
        : `${prefix}${name}`;
      if (seen.has(fullPath)) {
        continue;
      }
      seen.add(fullPath);
      const isDir = rec['isDirectory'] === true || rec['type'] === 'directory' || rec['isDir'] === true;
      const size = typeof rec['size'] === 'number' ? (rec['size'] as number) : 0;
      parsed.push({ name: name, path: fullPath, isDir: isDir, size: size });
    } else if (typeof rec['relativePath'] === 'string') {
      const rel = rec['relativePath'] as string;
      if (prefix && !rel.startsWith(prefix)) {
        continue;
      }
      const tail = prefix ? rel.slice(prefix.length) : rel;
      if (!tail) {
        continue;
      }
      const slash = tail.indexOf('/');
      const name = slash >= 0 ? tail.slice(0, slash) : tail;
      const fullPath = `${prefix}${name}`;
      const isDir = slash >= 0;
      if (seen.has(fullPath)) {
        continue;
      }
      seen.add(fullPath);
      parsed.push({ name: name, path: fullPath, isDir: isDir, size: 0 });
    }
  }
  parsed.sort((a: FileNodeEntry, b: FileNodeEntry) => {
    if (a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    return a.name.localeCompare(b.name);
  });
  return parsed;
}

export async function readWorkspaceDirectory(
  client: DirectTransport,
  worktreeSelector: string,
  currentDir: string
): Promise<FileNodeEntry[]> {
  const params: Record<string, Object> = {
    'worktree': worktreeSelector,
    'relativePath': currentDir,
    'limit': 200
  };
  let rawEntries: Object[] = [];
  try {
    rawEntries = parseDirReply(await client.request('files.readDir', params));
  } catch (err) {
    const errorObj = err as Error;
    if (currentDir === '' && isMethodUnavailable(errorObj)) {
      const legacyParams: Record<string, Object> = { 'worktree': worktreeSelector };
      rawEntries = parseDirReply(await client.request('files.list', legacyParams));
    } else {
      throw errorObj;
    }
  }
  return parseDirectoryEntries(rawEntries, currentDir);
}

export async function readWorkspaceFilePreview(
  client: DirectTransport,
  worktreeSelector: string,
  relativePath: string
): Promise<string> {
  const params: Record<string, Object> = {
    'worktree': worktreeSelector,
    'relativePath': relativePath
  };
  try {
    const res = readResult(await client.request('files.read', params));
    return typeof res['content'] === 'string' ? (res['content'] as string) : '';
  } catch {
    const res = readResult(await client.request('files.readPreview', params));
    return typeof res['content'] === 'string' ? (res['content'] as string) : '';
  }
}

export async function createWorkspaceMarkdownNote(
  client: DirectTransport,
  workspaceId: string,
  title?: string
): Promise<void> {
  const cleaned = (title ?? '').trim().replace(/[^a-zA-Z0-9_\u4e00-\u9fa5-]+/g, '-');
  const stamp = Date.now().toString(36);
  const fileName = cleaned ? `${cleaned}.md` : `note-${stamp}.md`;
  const notePath = `notes/${fileName}`;
  const heading = (title ?? '').trim() || t('application.workspaceTools.newNoteTitle');
  const params: Record<string, Object> = {
    'worktree': workspaceId,
    'path': notePath,
    'content': `# ${heading}\n\n`
  };
  readResult(await client.request('files.createFile', params));
}

export async function listWorkspaceFilesAndSkills(
  client: DirectTransport,
  worktreeId: string
): Promise<string[]> {
  const collected: string[] = [];
  const seen = new Set<string>();
  const addEntry = (entry: string): void => {
    const clean = entry.trim();
    if (clean && !seen.has(clean)) {
      seen.add(clean);
      collected.push(clean);
    }
  };

  if (worktreeId) {
    try {
      const fileParams: Record<string, Object> = { 'worktree': worktreeId, 'limit': 50 };
      const res = readResult(await client.request('files.list', fileParams));
      const list = (res['files'] ?? res['entries'] ?? res['items']) as Object[] | undefined;
      if (Array.isArray(list)) {
        for (let i = 0; i < list.length && collected.length < 50; i++) {
          const item = list[i];
          if (typeof item === 'string') {
            addEntry('@' + item);
          } else if (item && typeof item === 'object') {
            const rec = item as Record<string, Object>;
            const p = typeof rec['path'] === 'string'
              ? (rec['path'] as string)
              : (typeof rec['name'] === 'string' ? (rec['name'] as string) : '');
            if (p) {
              addEntry('@' + p);
            }
          }
        }
      }
    } catch {
      // Optional RPC
    }
  }

  try {
    const skillParams: Record<string, Object> = worktreeId ? { 'worktreeId': worktreeId } : {};
    const res = readResult(await client.request('skills.discover', skillParams));
    const skills = (res['skills'] ?? res['items']) as Object[] | undefined;
    if (Array.isArray(skills)) {
      for (let i = 0; i < skills.length; i++) {
        const item = skills[i];
        if (typeof item === 'string') {
          addEntry('/' + item.replace(/^\//, ''));
        } else if (item && typeof item === 'object') {
          const name = (item as Record<string, Object>)['name'];
          if (typeof name === 'string' && name.trim()) {
            addEntry('/' + name.trim().replace(/^\//, ''));
          }
        }
      }
    }
  } catch {
    // Optional RPC
  }

  return collected;
}

function formatWorktreeSelector(worktreeId: string): string {
  const trimmed = worktreeId.trim();
  if (trimmed.startsWith('id:') || trimmed.startsWith('folder:')) {
    return trimmed;
  }
  return 'id:' + trimmed;
}

function normalizeBranchName(raw: string): string {
  const trimmed = raw.trim();
  if (trimmed.startsWith('refs/heads/')) {
    return trimmed.slice('refs/heads/'.length);
  }
  return trimmed;
}

function normalizeGitStatusCode(rawStatus: string, area: string): string {
  const cleaned = rawStatus.trim().toLowerCase();
  if (cleaned === 'modified' || cleaned === 'm') {
    return 'M';
  }
  if (cleaned === 'added' || cleaned === 'a') {
    return 'A';
  }
  if (cleaned === 'deleted' || cleaned === 'd') {
    return 'D';
  }
  if (cleaned === 'renamed' || cleaned === 'r') {
    return 'R';
  }
  if (cleaned === 'copied' || cleaned === 'c') {
    return 'C';
  }
  if (cleaned === 'untracked' || cleaned === '?' || cleaned === '??') {
    return '?';
  }
  if (cleaned === 'unmerged' || cleaned === 'u' || cleaned === 'conflict') {
    return 'U';
  }
  if (cleaned.length > 0) {
    return cleaned.slice(0, 1).toUpperCase();
  }
  return area === 'untracked' ? '?' : 'M';
}

function collectGitEntries(
  raw: Object | undefined,
  defaultStaged: boolean,
  target: GitChangeEntry[],
  seen: Set<string>
): void {
  if (!Array.isArray(raw)) {
    return;
  }
  for (const item of raw as Object[]) {
    if (typeof item === 'string') {
      const key = `${defaultStaged ? 'S' : 'U'}:${item}`;
      if (!seen.has(key)) {
        seen.add(key);
        target.push({ path: item, status: defaultStaged ? 'A' : '?', staged: defaultStaged });
      }
    } else if (item && typeof item === 'object') {
      const rec = item as Record<string, Object>;
      const path = typeof rec['path'] === 'string'
        ? rec['path'] as string
        : (typeof rec['filePath'] === 'string' ? rec['filePath'] as string : '');
      if (!path) {
        continue;
      }
      const area = typeof rec['area'] === 'string' ? (rec['area'] as string).trim().toLowerCase() : '';
      const rawStatus = typeof rec['status'] === 'string'
        ? rec['status'] as string
        : (typeof rec['indexStatus'] === 'string' ? rec['indexStatus'] as string : '');
      const status = normalizeGitStatusCode(rawStatus, area);
      const staged = typeof rec['staged'] === 'boolean'
        ? rec['staged'] as boolean
        : (area ? area === 'staged' : defaultStaged);
      const key = `${staged ? 'S' : 'U'}:${path}`;
      if (!seen.has(key)) {
        seen.add(key);
        target.push({ path: path, status: status, staged: staged });
      }
    }
  }
}

function splitDiffLines(text: string): string[] {
  if (!text) {
    return [];
  }
  const normalized = text.replace(/\r\n/g, '\n');
  const lines = normalized.split('\n');
  if (lines.length > 0 && lines[lines.length - 1] === '') {
    lines.pop();
  }
  return lines;
}

function buildUnifiedDiffFromContents(filePath: string, original: string, modified: string): string {
  if (original === modified) {
    return '';
  }
  const oldLines = splitDiffLines(original);
  const newLines = splitDiffLines(modified);
  const header: string[] = [`--- a/${filePath}`, `+++ b/${filePath}`];

  // Trim identical prefix and suffix first so large files with small edits stay fast.
  let prefix = 0;
  const minLen = Math.min(oldLines.length, newLines.length);
  while (prefix < minLen && oldLines[prefix] === newLines[prefix]) {
    prefix++;
  }
  let suffix = 0;
  while (
    suffix < oldLines.length - prefix &&
    suffix < newLines.length - prefix &&
    oldLines[oldLines.length - 1 - suffix] === newLines[newLines.length - 1 - suffix]
  ) {
    suffix++;
  }

  const oldMidStart = prefix;
  const oldMidEnd = oldLines.length - suffix;
  const newMidStart = prefix;
  const newMidEnd = newLines.length - suffix;
  const oldMidLen = oldMidEnd - oldMidStart;
  const newMidLen = newMidEnd - newMidStart;

  const contextCount = 3;
  const ctxStartOld = Math.max(0, oldMidStart - contextCount);
  const ctxStartNew = Math.max(0, newMidStart - contextCount);
  const ctxEndOld = Math.min(oldLines.length, oldMidEnd + contextCount);
  const ctxEndNew = Math.min(newLines.length, newMidEnd + contextCount);

  header.push(`@@ -${ctxStartOld + 1},${ctxEndOld - ctxStartOld} +${ctxStartNew + 1},${ctxEndNew - ctxStartNew} @@`);
  for (let i = ctxStartOld; i < oldMidStart; i++) {
    header.push(` ${oldLines[i]}`);
  }

  if (oldMidLen > 0 && newMidLen > 0 && oldMidLen * newMidLen <= 160000) {
    // Bounded LCS for readable inline diff hunks.
    const cols = newMidLen + 1;
    const dp: number[] = new Array((oldMidLen + 1) * cols).fill(0);
    for (let i = oldMidLen - 1; i >= 0; i--) {
      for (let j = newMidLen - 1; j >= 0; j--) {
        if (oldLines[oldMidStart + i] === newLines[newMidStart + j]) {
          dp[i * cols + j] = dp[(i + 1) * cols + (j + 1)] + 1;
        } else {
          const down = dp[(i + 1) * cols + j];
          const right = dp[i * cols + (j + 1)];
          dp[i * cols + j] = down >= right ? down : right;
        }
      }
    }
    let i = 0;
    let j = 0;
    while (i < oldMidLen && j < newMidLen) {
      if (oldLines[oldMidStart + i] === newLines[newMidStart + j]) {
        header.push(` ${oldLines[oldMidStart + i]}`);
        i++;
        j++;
      } else if (dp[(i + 1) * cols + j] >= dp[i * cols + (j + 1)]) {
        header.push(`-${oldLines[oldMidStart + i]}`);
        i++;
      } else {
        header.push(`+${newLines[newMidStart + j]}`);
        j++;
      }
    }
    while (i < oldMidLen) {
      header.push(`-${oldLines[oldMidStart + i]}`);
      i++;
    }
    while (j < newMidLen) {
      header.push(`+${newLines[newMidStart + j]}`);
      j++;
    }
  } else {
    for (let i = oldMidStart; i < oldMidEnd; i++) {
      header.push(`-${oldLines[i]}`);
    }
    for (let j = newMidStart; j < newMidEnd; j++) {
      header.push(`+${newLines[j]}`);
    }
  }

  for (let i = oldMidEnd; i < ctxEndOld; i++) {
    header.push(` ${oldLines[i]}`);
  }
  return header.join('\n');
}

export async function loadGitStatus(
  client: DirectTransport,
  worktreeId: string
): Promise<GitStatusSnapshot> {
  const params: Record<string, Object> = { 'worktree': formatWorktreeSelector(worktreeId) };
  const res = readResult(await client.request('git.status', params));
  const parsed: GitChangeEntry[] = [];
  const seen = new Set<string>();
  collectGitEntries(res['entries'], false, parsed, seen);
  collectGitEntries(res['staged'], true, parsed, seen);
  collectGitEntries(res['unstaged'], false, parsed, seen);
  collectGitEntries(res['untracked'], false, parsed, seen);
  collectGitEntries(res['files'], false, parsed, seen);
  parsed.sort((a: GitChangeEntry, b: GitChangeEntry) => {
    if (a.staged !== b.staged) {
      return a.staged ? -1 : 1;
    }
    return a.path.localeCompare(b.path);
  });

  const upstream = res['upstreamStatus'] && typeof res['upstreamStatus'] === 'object'
    ? (res['upstreamStatus'] as Record<string, Object>)
    : null;
  const ahead = upstream && typeof upstream['ahead'] === 'number'
    ? (upstream['ahead'] as number)
    : (typeof res['ahead'] === 'number' ? (res['ahead'] as number) : 0);
  const behind = upstream && typeof upstream['behind'] === 'number'
    ? (upstream['behind'] as number)
    : (typeof res['behind'] === 'number' ? (res['behind'] as number) : 0);
  const rawBranch = typeof res['branch'] === 'string'
    ? (res['branch'] as string)
    : (typeof res['head'] === 'string' ? (res['head'] as string) : '');
  const readError = typeof res['readError'] === 'string' ? (res['readError'] as string).trim() : '';

  return {
    branch: normalizeBranchName(rawBranch),
    ahead: ahead,
    behind: behind,
    changes: parsed,
    readError: readError || undefined
  };
}

export async function loadGitDiff(
  client: DirectTransport,
  worktreeId: string,
  filePath: string,
  staged: boolean
): Promise<string> {
  const params: Record<string, Object> = {
    'worktree': formatWorktreeSelector(worktreeId),
    'filePath': filePath,
    'staged': staged
  };
  const res = readResult(await client.request('git.diff', params));
  const kind = typeof res['kind'] === 'string' ? (res['kind'] as string) : '';
  if (kind === 'too-large' || res['tooLarge'] === true || res['tooLargeForConnection'] === true) {
    return t('sourceControl.harmony.noDiff');
  }
  if (kind === 'binary' || res['originalIsBinary'] === true || res['modifiedIsBinary'] === true) {
    return '';
  }
  const directDiff = res['diff'] ?? res['patch'] ?? res['content'];
  if (typeof directDiff === 'string' && directDiff.trim().length > 0) {
    return directDiff;
  }
  const hasOriginal = typeof res['originalContent'] === 'string';
  const hasModified = typeof res['modifiedContent'] === 'string';
  if (hasOriginal || hasModified) {
    const original = hasOriginal ? (res['originalContent'] as string) : '';
    const modified = hasModified ? (res['modifiedContent'] as string) : '';
    return buildUnifiedDiffFromContents(filePath, original, modified);
  }
  return '';
}

export async function setGitFileStaged(
  client: DirectTransport,
  worktreeId: string,
  filePath: string,
  staged: boolean
): Promise<void> {
  const method = staged ? 'git.stage' : 'git.unstage';
  const params: Record<string, Object> = {
    'worktree': formatWorktreeSelector(worktreeId),
    'filePath': filePath
  };
  readResult(await client.request(method, params));
}

export async function commitGitChanges(
  client: DirectTransport,
  worktreeId: string,
  message: string
): Promise<void> {
  const params: Record<string, Object> = {
    'worktree': formatWorktreeSelector(worktreeId),
    'message': message.trim()
  };
  const res = readResult(await client.request('git.commit', params));
  if (res['success'] === false || res['ok'] === false || res['accepted'] === false) {
    const errText = typeof res['error'] === 'string' && (res['error'] as string).trim().length > 0
      ? (res['error'] as string).trim()
      : 'git.commit rejected';
    throw new Error(errText);
  }
}

export async function loadMcpServers(client: DirectTransport): Promise<McpServerItem[]> {
  let rawList: Object[] = [];
  try {
    const emptyParams: Record<string, Object> = {};
    const res = readResult(await client.request('mcpServers.list', emptyParams));
    if (Array.isArray(res['servers'])) {
      rawList = res['servers'] as Object[];
    }
  } catch {
    const settingsRes = readResult(await client.request('settings.get'));
    const settingsObj = settingsRes['settings'] as Record<string, Object>;
    const mcpObj = settingsObj?.['mcpServers'] as Record<string, Object>;
    if (mcpObj && typeof mcpObj === 'object') {
      const keys = Object.keys(mcpObj);
      for (const key of keys) {
        const cfg = mcpObj[key] as Record<string, Object>;
        const entry: Record<string, Object> = {
          'id': key,
          'name': key,
          'status': cfg?.['disabled'] === true ? 'idle' : 'connected',
          'transport': typeof cfg?.['url'] === 'string' ? 'http' : 'stdio',
          'command': typeof cfg?.['command'] === 'string' ? cfg['command'] : (typeof cfg?.['url'] === 'string' ? cfg['url'] : '')
        };
        rawList.push(entry);
      }
    }
  }

  const parsed: McpServerItem[] = [];
  for (const item of rawList) {
    if (item && typeof item === 'object') {
      const rec = item as Record<string, Object>;
      const id = typeof rec['id'] === 'string' ? rec['id'] as string : (typeof rec['name'] === 'string' ? rec['name'] as string : '');
      if (!id) {
        continue;
      }
      const signInObj = rec['signIn'] && typeof rec['signIn'] === 'object'
        ? (rec['signIn'] as Record<string, Object>)
        : null;
      const signInState = signInObj && typeof signInObj['state'] === 'string'
        ? (signInObj['state'] as string)
        : '';
      const rawStatus = typeof rec['status'] === 'string' ? (rec['status'] as string) : '';
      const status = rawStatus || (signInState === 'required' ? 'idle' : 'connected');
      const command = typeof rec['command'] === 'string'
        ? (rec['command'] as string)
        : (typeof rec['detail'] === 'string' ? (rec['detail'] as string) : '');
      parsed.push({
        id: id,
        name: typeof rec['name'] === 'string' ? rec['name'] as string : id,
        status: status,
        transport: typeof rec['transport'] === 'string' ? rec['transport'] as string : 'stdio',
        command: command,
        toolCount: typeof rec['toolCount'] === 'number' ? rec['toolCount'] as number : 0
      });
    }
  }
  return parsed;
}

export async function setWorkspacePinnedOnClient(
  client: DirectTransport,
  worktreeId: string,
  pinned: boolean
): Promise<void> {
  const updates: Record<string, Object> = { 'isPinned': pinned };
  if (worktreeId.startsWith('folder:')) {
    const folderId = worktreeId.slice('folder:'.length);
    const params: Record<string, Object> = {
      'folderWorkspaceId': folderId,
      'updates': updates
    };
    readResult(await client.request('folderWorkspace.update', params));
  } else {
    const params: Record<string, Object> = {
      'worktree': 'id:' + worktreeId,
      'updates': updates
    };
    readResult(await client.request('worktree.set', params));
  }
}

export async function archiveWorkspaceOnClient(
  client: DirectTransport,
  worktreeId: string
): Promise<void> {
  if (worktreeId.startsWith('folder:')) {
    const folderId = worktreeId.slice('folder:'.length);
    const updates: Record<string, Object> = { 'isArchived': true };
    const params: Record<string, Object> = {
      'folderWorkspaceId': folderId,
      'updates': updates
    };
    readResult(await client.request('folderWorkspace.update', params));
  } else {
    const params: Record<string, Object> = {
      'worktree': 'id:' + worktreeId
    };
    readResult(await client.request('worktree.archive', params));
  }
}

export async function loadWorkspaceCardSettings(
  client: DirectTransport
): Promise<WorkspaceCardSettingsSnapshot> {
  const read = async (method: string): Promise<Record<string, Object>> => {
    try {
      return readResult(await client.request(method));
    } catch {
      return {};
    }
  };
  const replies = await Promise.all([read('ui.get'), read('settings.get'), read('host.platform')]);
  const raw = replies[1]['settings'] as Record<string, Object>;
  const layout: Record<string, Object> = {};
  for (const key of ['compactWorktreeCards', 'experimentalNewWorktreeCardStyle', 'showPinnedWorktreesInGroups']) {
    if (typeof raw?.[key] === 'boolean') {
      layout[key] = raw[key];
    }
  }
  const settingsEnvelope: Record<string, Object> = { 'settings': layout };
  return {
    ui: replies[0],
    settingsEnvelope: settingsEnvelope,
    platform: replies[2]
  };
}
