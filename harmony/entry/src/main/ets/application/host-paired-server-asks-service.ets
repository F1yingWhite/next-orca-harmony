import { appLog } from '../platform/diagnostic-log-service';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export const PAIRED_SERVER_ASKS_LIST_METHOD = 'pairedServerAsks.list';
export const PAIRED_SERVER_ASKS_DECIDE_METHOD = 'pairedServerAsks.decide';

/**
 * A server's prompt answers once, allow, or not_now; an older host's per-message card answers once, always, or deny.
 */
export type PairedServerAskDecision = 'once' | 'allow' | 'not_now' | 'always' | 'deny';

export type PairedServerAskKind = 'server_access' | 'message';

export interface PairedServerAskCard {
  messageId: string;
  botId: string;
  botName: string;
  sourceServerName: string;
  prompt: string;
  kind: PairedServerAskKind;
  /** Receiving host confirmed the request was admitted into its bot mailbox; absent from older hosts. */
  delivered?: boolean;
  senderChatId?: string;
  createdAt?: number;
}

export interface PairedServerAskEntry {
  hostId: string;
  card: PairedServerAskCard;
}

export interface PairedServerAskOption {
  decision: PairedServerAskDecision;
  labelKey: string;
  fallbackLabel: string;
  tone: 'primary' | 'secondary' | 'neutral';
}

export function pairedServerAskEntryKey(hostId: string, messageId: string): string {
  return `${hostId}::${messageId}`;
}

/**
 * Merges home-host and sender-chat paired-server-ask prompts without duplicating the same held card (adf3ca634).
 */
export function mergePairedServerAskEntries(
  homeHostId: string | null,
  homeCards: PairedServerAskCard[],
  senderEntries: PairedServerAskEntry[]
): PairedServerAskEntry[] {
  const seen: Set<string> = new Set();
  const merged: PairedServerAskEntry[] = [];
  if (homeHostId && homeHostId.length > 0) {
    for (let i = 0; i < homeCards.length; i++) {
      const card = homeCards[i];
      const key = pairedServerAskEntryKey(homeHostId, card.messageId);
      if (!seen.has(key)) {
        seen.add(key);
        merged.push({ hostId: homeHostId, card });
      }
    }
  }
  for (let i = 0; i < senderEntries.length; i++) {
    const entry = senderEntries[i];
    const key = pairedServerAskEntryKey(entry.hostId, entry.card.messageId);
    if (!seen.has(key)) {
      seen.add(key);
      merged.push(entry);
    }
  }
  return merged;
}

/**
 * Returns the permission choices for a paired-server-ask card (adf3ca634):
 * - `server_access`: Allow once (`once`), Always allow (`allow`), one-shot Not now (`not_now`)
 * - legacy `message`: Allow once (`once`), Always allow (`always`), Deny (`deny`)
 */
export function buildPairedServerAskOptions(card: PairedServerAskCard): PairedServerAskOption[] {
  if (card.kind === 'server_access') {
    return [
      { decision: 'once', labelKey: 'chat.permission.allowOnce', fallbackLabel: 'Allow once', tone: 'primary' },
      { decision: 'allow', labelKey: 'chat.permission.alwaysAllow', fallbackLabel: 'Always allow', tone: 'secondary' },
      { decision: 'not_now', labelKey: 'chat.permission.notNow', fallbackLabel: 'Not now', tone: 'neutral' }
    ];
  }
  return [
    { decision: 'once', labelKey: 'chat.permission.allowOnce', fallbackLabel: 'Allow once', tone: 'primary' },
    { decision: 'always', labelKey: 'chat.permission.alwaysAllow', fallbackLabel: 'Always allow', tone: 'secondary' },
    { decision: 'deny', labelKey: 'chat.permission.deny', fallbackLabel: 'Deny', tone: 'neutral' }
  ];
}

/**
 * Omit the footer's "Not now" fold link when the choices already include one (`server_access` cards).
 */
export function shouldHideCollapseFooterForAsk(card: PairedServerAskCard): boolean {
  return card.kind === 'server_access';
}

function readStringField(rec: Record<string, Object>, key: string): string {
  const val = rec[key];
  return typeof val === 'string' ? val : '';
}

function parsePairedServerAskCard(raw: Object): PairedServerAskCard | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    return null;
  }
  const rec = raw as Record<string, Object>;
  const messageId = readStringField(rec, 'messageId') || readStringField(rec, 'id');
  if (!messageId) {
    return null;
  }
  const rawKind = readStringField(rec, 'kind');
  const kind: PairedServerAskKind = rawKind === 'message' ? 'message' : 'server_access';
  const card: PairedServerAskCard = {
    messageId,
    botId: readStringField(rec, 'botId'),
    botName: readStringField(rec, 'botName'),
    sourceServerName: readStringField(rec, 'sourceServerName') || readStringField(rec, 'serverLabel'),
    prompt: readStringField(rec, 'prompt') || readStringField(rec, 'summary') || readStringField(rec, 'message'),
    kind
  };
  if (typeof rec['delivered'] === 'boolean') {
    card.delivered = rec['delivered'] as boolean;
  }
  const senderChatId = readStringField(rec, 'senderChatId') || readStringField(rec, 'chatId');
  if (senderChatId) {
    card.senderChatId = senderChatId;
  }
  if (typeof rec['createdAt'] === 'number') {
    card.createdAt = rec['createdAt'] as number;
  }
  return card;
}

/**
 * Manages `pairedServerAsks.list` and `pairedServerAsks.decide` RPC operations and submitting state.
 */
export class HostPairedServerAsksService {
  private readonly submitting: Map<string, PairedServerAskDecision> = new Map();

  isSubmitting(hostId: string, messageId: string): boolean {
    return this.submitting.has(pairedServerAskEntryKey(hostId, messageId));
  }

  pendingDecision(hostId: string, messageId: string): PairedServerAskDecision | null {
    return this.submitting.get(pairedServerAskEntryKey(hostId, messageId)) ?? null;
  }

  clearHost(hostId: string): void {
    const prefix = `${hostId}::`;
    const keys: string[] = [];
    this.submitting.forEach((_val: PairedServerAskDecision, key: string) => {
      if (key.startsWith(prefix)) {
        keys.push(key);
      }
    });
    for (let i = 0; i < keys.length; i++) {
      this.submitting.delete(keys[i]);
    }
  }

  clearAll(): void {
    this.submitting.clear();
  }

  async list(client: DirectTransport, botId?: string): Promise<PairedServerAskCard[]> {
    if (!client.isAuthenticated()) {
      return [];
    }
    const params: Record<string, Object> = {};
    if (botId && botId.length > 0) {
      params['botId'] = botId;
    }
    try {
      const res = readResult(await client.request(PAIRED_SERVER_ASKS_LIST_METHOD, params));
      const rawList = res['asks'] ?? res['items'] ?? res['cards'];
      if (!Array.isArray(rawList)) {
        return [];
      }
      const items = rawList as Object[];
      const cards: PairedServerAskCard[] = [];
      for (let i = 0; i < items.length; i++) {
        const parsed = parsePairedServerAskCard(items[i]);
        if (parsed) {
          cards.push(parsed);
        }
      }
      return cards;
    } catch {
      // Host may not support pairedServerAsks.list yet.
      return [];
    }
  }

  async decide(
    hostId: string,
    client: DirectTransport,
    messageId: string,
    decision: PairedServerAskDecision
  ): Promise<boolean> {
    if (!client.isAuthenticated() || !messageId) {
      return false;
    }
    const key = pairedServerAskEntryKey(hostId, messageId);
    if (this.submitting.has(key)) {
      return false;
    }
    this.submitting.set(key, decision);
    try {
      const params: Record<string, Object> = {
        'messageId': messageId,
        'decision': decision
      };
      readResult(await client.request(PAIRED_SERVER_ASKS_DECIDE_METHOD, params));
      return true;
    } catch (err) {
      appLog.warn(
        'OrcaPairedAsks',
        `pairedServerAsks.decide failed host=${hostId} msg=${messageId} decision=${decision} err=${(err as Error).message}`
      );
      return false;
    } finally {
      this.submitting.delete(key);
    }
  }
}
