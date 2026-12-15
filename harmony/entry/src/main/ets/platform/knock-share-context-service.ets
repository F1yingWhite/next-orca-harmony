import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { harmonyShare, systemShare } from '@kit.ShareKit';
import { diagnosticLogService } from './diagnostic-log-service';

export type KnockShareContextKind = 'session' | 'bot' | 'source-control' | 'about' | 'custom';

export interface KnockSharePayload {
  title: string;
  description?: string;
  markdownSummary?: string;
  deepLinkUri?: string;
  hyperlinkUri?: string;
}

export interface SessionKnockShareInput {
  hostId: string;
  hostName: string;
  worktreeId: string;
  workspaceName: string;
  paneKey: string;
  sessionTitle: string;
  agentLabel?: string;
  statusLabel?: string;
  lastSnippet?: string;
}

export interface BotKnockShareInput {
  hostId: string;
  hostName: string;
  botId: string;
  botName: string;
  agentLabel?: string;
  modelLabel?: string;
  pendingItemsCount?: number;
  openChatsCount?: number;
  paused?: boolean;
  worktreeId?: string;
  homeSessionKey?: string;
}

export interface SourceControlKnockShareInput {
  hostId: string;
  hostName: string;
  worktreeId: string;
  workspaceName: string;
  branchName?: string;
  changedCount: number;
  stagedCount: number;
  selectedFilePath?: string;
}

interface RegisteredKnockShareEntry {
  id: string;
  kind: KnockShareContextKind;
  provider: () => KnockSharePayload | null;
}

const MAX_KNOCK_TEXT_CHARS = 8000;
const MAX_SNIPPET_CHARS = 320;
const FORBIDDEN_URI_PATTERNS: RegExp[] = [
  /^orca:\/\/pair\b/i,
  /[?&](code|offer|token|secret|ticket|password|key|pairing)=/i
];

function isHarmonyShareSupported(): boolean {
  try {
    return canIUse('SystemCapability.Collaboration.HarmonyShare');
  } catch {
    return false;
  }
}

function isSafeShareUri(uri: string): boolean {
  const trimmed = uri.trim();
  if (!trimmed) {
    return false;
  }
  for (let i = 0; i < FORBIDDEN_URI_PATTERNS.length; i++) {
    if (FORBIDDEN_URI_PATTERNS[i].test(trimmed)) {
      return false;
    }
  }
  return true;
}

function clipInline(raw: string, maxChars: number): string {
  const single = raw.replace(/\s+/g, ' ').trim();
  if (single.length <= maxChars) {
    return single;
  }
  return `${single.slice(0, Math.max(1, maxChars - 1)).trimEnd()}…`;
}

function buildSafeOrcaLink(hostId: string, worktreeId: string = '', paneKey: string = ''): string {
  if (!hostId.trim()) {
    return '';
  }
  const query: string[] = [`hostId=${encodeURIComponent(hostId.trim())}`];
  if (worktreeId.trim()) {
    query.push(`worktreeId=${encodeURIComponent(worktreeId.trim())}`);
  }
  if (paneKey.trim()) {
    query.push(`paneKey=${encodeURIComponent(paneKey.trim())}`);
  }
  const route = paneKey.trim() ? 'session' : 'host';
  const uri = `orca://${route}?${query.join('&')}`;
  return isSafeShareUri(uri) ? uri : '';
}

export function buildSessionKnockSharePayload(input: SessionKnockShareInput): KnockSharePayload {
  const title = input.sessionTitle.trim() || 'Orca Session';
  const metaParts: string[] = [];
  if (input.hostName.trim()) {
    metaParts.push(input.hostName.trim());
  }
  if (input.workspaceName.trim()) {
    metaParts.push(input.workspaceName.trim());
  }
  if (input.agentLabel && input.agentLabel.trim()) {
    metaParts.push(input.agentLabel.trim());
  }
  const deepLinkUri = buildSafeOrcaLink(input.hostId, input.worktreeId, input.paneKey);
  const lines: string[] = [`# ${title}`];
  if (metaParts.length > 0) {
    lines.push(metaParts.join(' · '));
  }
  if (input.statusLabel && input.statusLabel.trim()) {
    lines.push(`Status: ${input.statusLabel.trim()}`);
  }
  if (input.lastSnippet && input.lastSnippet.trim()) {
    lines.push('');
    lines.push(`> ${clipInline(input.lastSnippet, MAX_SNIPPET_CHARS)}`);
  }
  if (deepLinkUri) {
    lines.push('');
    lines.push(`Open in Orca: ${deepLinkUri}`);
  }
  return {
    title,
    description: metaParts.join(' · ') || 'Orca Session',
    markdownSummary: lines.join('\n'),
    deepLinkUri
  };
}

export function buildBotKnockSharePayload(input: BotKnockShareInput): KnockSharePayload {
  const title = input.botName.trim() || 'Orca Bot';
  const metaParts: string[] = [];
  if (input.hostName.trim()) {
    metaParts.push(input.hostName.trim());
  }
  if (input.agentLabel && input.agentLabel.trim()) {
    metaParts.push(input.agentLabel.trim());
  }
  if (input.modelLabel && input.modelLabel.trim()) {
    metaParts.push(input.modelLabel.trim());
  }
  const deepLinkUri = buildSafeOrcaLink(input.hostId, input.worktreeId || '', input.homeSessionKey || '');
  const lines: string[] = [`# Bot: ${title}`];
  if (metaParts.length > 0) {
    lines.push(metaParts.join(' · '));
  }
  const stats: string[] = [];
  if (typeof input.pendingItemsCount === 'number') {
    stats.push(`Needs you: ${input.pendingItemsCount}`);
  }
  if (typeof input.openChatsCount === 'number') {
    stats.push(`Open chats: ${input.openChatsCount}`);
  }
  if (input.paused === true) {
    stats.push('Paused');
  }
  if (stats.length > 0) {
    lines.push(stats.join(' · '));
  }
  if (deepLinkUri) {
    lines.push('');
    lines.push(`Open in Orca: ${deepLinkUri}`);
  }
  return {
    title,
    description: metaParts.join(' · ') || 'Orca Bot',
    markdownSummary: lines.join('\n'),
    deepLinkUri
  };
}

export function buildSourceControlKnockSharePayload(input: SourceControlKnockShareInput): KnockSharePayload {
  const wsName = input.workspaceName.trim() || 'Workspace';
  const branch = input.branchName?.trim() || '';
  const title = branch ? `${wsName} (${branch})` : wsName;
  const metaParts: string[] = [];
  if (input.hostName.trim()) {
    metaParts.push(input.hostName.trim());
  }
  metaParts.push(`${input.changedCount} changed`);
  if (input.stagedCount > 0) {
    metaParts.push(`${input.stagedCount} staged`);
  }
  const deepLinkUri = buildSafeOrcaLink(input.hostId, input.worktreeId);
  const lines: string[] = [`# Source Control: ${title}`];
  lines.push(metaParts.join(' · '));
  if (input.selectedFilePath && input.selectedFilePath.trim()) {
    lines.push(`File: \`${input.selectedFilePath.trim()}\``);
  }
  if (deepLinkUri) {
    lines.push('');
    lines.push(`Open in Orca: ${deepLinkUri}`);
  }
  return {
    title,
    description: metaParts.join(' · '),
    markdownSummary: lines.join('\n'),
    deepLinkUri
  };
}

export class HarmonyKnockShareContextService {
  private readonly stack: RegisteredKnockShareEntry[] = [];
  private listenerRegistered: boolean = false;
  private readonly knockShareHandler = (target: harmonyShare.SharableTarget): void => {
    this.handleKnockShare(target);
  };

  isSupported(): boolean {
    return isHarmonyShareSupported();
  }

  /**
   * Register an active screen's knock-to-share context provider.
   * The most recently registered screen wins when bumped; returns an unregister callback.
   */
  registerContext(
    id: string,
    kind: KnockShareContextKind,
    provider: () => KnockSharePayload | null
  ): () => void {
    const existingIdx = this.stack.findIndex((entry: RegisteredKnockShareEntry) => entry.id === id);
    if (existingIdx >= 0) {
      this.stack.splice(existingIdx, 1);
    }
    this.stack.push({ id, kind, provider });
    this.ensureListener();
    return () => {
      this.unregisterContext(id);
    };
  }

  unregisterContext(id: string): void {
    const idx = this.stack.findIndex((entry: RegisteredKnockShareEntry) => entry.id === id);
    if (idx >= 0) {
      this.stack.splice(idx, 1);
    }
    if (this.stack.length === 0) {
      this.teardownListener();
    }
  }

  private ensureListener(): void {
    if (this.listenerRegistered || !isHarmonyShareSupported()) {
      return;
    }
    try {
      harmonyShare.on('knockShare', this.knockShareHandler);
      this.listenerRegistered = true;
    } catch {
      this.listenerRegistered = false;
    }
  }

  private teardownListener(): void {
    if (!this.listenerRegistered) {
      return;
    }
    this.listenerRegistered = false;
    try {
      harmonyShare.off('knockShare', this.knockShareHandler);
    } catch {
      // Ignore cleanup failure
    }
  }

  private handleKnockShare(target: harmonyShare.SharableTarget): void {
    try {
      const payload = this.resolveTopPayload();
      if (!payload) {
        void target.reject(harmonyShare.SharableErrorCode.NO_CONTENT_ERROR).catch(() => {});
        return;
      }

      if (payload.hyperlinkUri && isSafeShareUri(payload.hyperlinkUri)) {
        const linkData = new systemShare.SharedData({
          utd: utd.UniformDataType.HYPERLINK,
          content: payload.hyperlinkUri.trim(),
          title: payload.title || 'Orca',
          description: payload.description || ''
        });
        void target.share(linkData).catch(() => {});
        return;
      }

      const rawText = (payload.markdownSummary || '').trim() ||
        (payload.deepLinkUri && isSafeShareUri(payload.deepLinkUri) ? payload.deepLinkUri.trim() : '');
      if (!rawText) {
        void target.reject(harmonyShare.SharableErrorCode.NO_CONTENT_ERROR).catch(() => {});
        return;
      }

      const safeText = rawText.length > MAX_KNOCK_TEXT_CHARS
        ? `${rawText.slice(0, MAX_KNOCK_TEXT_CHARS - 1).trimEnd()}…`
        : rawText;
      const shareData = new systemShare.SharedData({
        utd: utd.UniformDataType.PLAIN_TEXT,
        content: safeText,
        title: payload.title || 'Orca',
        label: 'TEXT',
        description: clipInline(payload.description || safeText, 120)
      });
      void target.share(shareData).catch(() => {});
    } catch {
      diagnosticLogService.info('OrcaKnockShare', 'Knock-share callback failed');
    }
  }

  private resolveTopPayload(): KnockSharePayload | null {
    for (let i = this.stack.length - 1; i >= 0; i--) {
      try {
        const candidate = this.stack[i].provider();
        if (!candidate) {
          continue;
        }
        if (candidate.deepLinkUri && !isSafeShareUri(candidate.deepLinkUri)) {
          continue;
        }
        if (candidate.hyperlinkUri && !isSafeShareUri(candidate.hyperlinkUri)) {
          continue;
        }
        return candidate;
      } catch {
        // Try next context in stack
      }
    }
    return null;
  }
}

export const knockShareContextService: HarmonyKnockShareContextService = new HarmonyKnockShareContextService();
