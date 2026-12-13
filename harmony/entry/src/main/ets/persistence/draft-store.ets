import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { PickedAttachment } from '../platform/contracts';

const MAX_DRAFT_ENTRIES = 200;
const FLUSH_DEBOUNCE_MS = 300;
const ATTACHMENT_KEY_PREFIX = 'attach:';

export class DraftStore {
  private readonly store: preferences.Preferences | null = null;
  private readonly cache: Map<string, string> = new Map();
  private readonly dirtySets: Map<string, string> = new Map();
  private readonly dirtyDeletes: Set<string> = new Set();
  private flushTimer: number = -1;
  private retryCount: number = 0;

  constructor(context: common.Context) {
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'orca-harmony-drafts' });
      this.loadInitial();
    } catch {
      this.store = null;
    }
  }

  private loadInitial(): void {
    if (!this.store) {
      return;
    }
    try {
      const all = this.store.getAllSync() as Record<string, Object>;
      const entries = Object.keys(all);
      for (let i = 0; i < entries.length && this.cache.size < MAX_DRAFT_ENTRIES; i++) {
        const key = entries[i];
        const val = all[key];
        if (typeof val === 'string' && val.length > 0) {
          this.cache.set(key, val);
        }
      }
    } catch {
      // Ignore corrupt initial draft map
    }
  }

  get(hostId: string, terminal: string): string {
    const key = this.key(hostId, terminal);
    const hit = this.cache.get(key);
    if (hit !== undefined) {
      this.cache.delete(key);
      this.cache.set(key, hit);
      return hit;
    }
    if (!this.store) {
      return '';
    }
    try {
      const stored = this.store.getSync(key, '') as string;
      if (stored) {
        this.putLru(key, stored);
      }
      return stored;
    } catch {
      return '';
    }
  }

  set(hostId: string, terminal: string, value: string): void {
    const key = this.key(hostId, terminal);
    if (value) {
      this.putLru(key, value);
      this.dirtyDeletes.delete(key);
      this.dirtySets.set(key, value);
    } else {
      this.cache.delete(key);
      this.dirtySets.delete(key);
      this.dirtyDeletes.add(key);
    }
    this.scheduleFlush();
  }

  has(hostId: string, terminal: string): boolean {
    return this.get(hostId, terminal).trim().length > 0;
  }

  clear(hostId: string, terminal: string): void {
    const key = this.key(hostId, terminal);
    this.cache.delete(key);
    this.dirtySets.delete(key);
    this.dirtyDeletes.add(key);
    this.clearAttachments(hostId, terminal);
    this.scheduleFlush();
  }

  getAttachments(hostId: string, terminal: string): PickedAttachment[] {
    if (!hostId || !terminal) {
      return [];
    }
    const raw = this.getRawByKey(this.attachmentKey(hostId, terminal));
    if (!raw) {
      return [];
    }
    try {
      const parsed = JSON.parse(raw) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const out: PickedAttachment[] = [];
      const arr = parsed as Object[];
      for (let i = 0; i < arr.length; i++) {
        const entry = arr[i] as Record<string, Object>;
        if (!entry || typeof entry !== 'object') {
          continue;
        }
        const uri = typeof entry['uri'] === 'string' ? (entry['uri'] as string) : '';
        const name = typeof entry['name'] === 'string' ? (entry['name'] as string) : '';
        if (!uri && !name) {
          continue;
        }
        const kindRaw = entry['kind'];
        const kind: 'image' | 'video' | 'file' =
          kindRaw === 'image' ? 'image' : (kindRaw === 'video' ? 'video' : 'file');
        out.push({
          uri: uri,
          name: name,
          mimeType: typeof entry['mimeType'] === 'string' ? (entry['mimeType'] as string) : '',
          sizeBytes: typeof entry['sizeBytes'] === 'number' ? (entry['sizeBytes'] as number) : 0,
          kind: kind
        });
      }
      return out;
    } catch {
      return [];
    }
  }

  setAttachments(hostId: string, terminal: string, attachments: PickedAttachment[]): void {
    if (!hostId || !terminal) {
      return;
    }
    const key = this.attachmentKey(hostId, terminal);
    if (attachments.length === 0) {
      this.cache.delete(key);
      this.dirtySets.delete(key);
      this.dirtyDeletes.add(key);
    } else {
      const encoded = JSON.stringify(attachments);
      this.putLru(key, encoded);
      this.dirtyDeletes.delete(key);
      this.dirtySets.set(key, encoded);
    }
    this.scheduleFlush();
  }

  clearAttachments(hostId: string, terminal: string): void {
    if (!hostId || !terminal) {
      return;
    }
    const key = this.attachmentKey(hostId, terminal);
    this.cache.delete(key);
    this.dirtySets.delete(key);
    this.dirtyDeletes.add(key);
    this.scheduleFlush();
  }

  private getRawByKey(key: string): string {
    const hit = this.cache.get(key);
    if (hit !== undefined) {
      return hit;
    }
    if (!this.store) {
      return '';
    }
    try {
      const stored = this.store.getSync(key, '') as string;
      if (stored) {
        this.putLru(key, stored);
      }
      return stored;
    } catch {
      return '';
    }
  }

  private attachmentKey(hostId: string, terminal: string): string {
    return `${ATTACHMENT_KEY_PREFIX}${hostId}:${terminal}`;
  }

  removeHost(hostId: string): void {
    if (!hostId) {
      return;
    }
    const prefix = `${hostId}:`;
    const toRemove: string[] = [];
    this.cache.forEach((_val: string, key: string) => {
      if (key.startsWith(prefix)) {
        toRemove.push(key);
      }
    });
    if (this.store) {
      try {
        const all = this.store.getAllSync() as Record<string, Object>;
        for (const key of Object.keys(all)) {
          if (key.startsWith(prefix) && !toRemove.includes(key)) {
            toRemove.push(key);
          }
        }
      } catch {
        // Fall back to cached keys
      }
    }
    for (const key of toRemove) {
      this.cache.delete(key);
      this.dirtySets.delete(key);
      this.dirtyDeletes.add(key);
    }
    if (toRemove.length > 0) {
      this.flushNow();
    }
  }

  private putLru(key: string, value: string): void {
    this.cache.delete(key);
    this.cache.set(key, value);
    while (this.cache.size > MAX_DRAFT_ENTRIES) {
      const oldest = this.cache.keys().next();
      if (oldest.done) {
        break;
      }
      const evictKey: string = oldest.value;
      this.cache.delete(evictKey);
      this.dirtySets.delete(evictKey);
      this.dirtyDeletes.add(evictKey);
    }
  }

  private scheduleFlush(delayMs: number = FLUSH_DEBOUNCE_MS): void {
    if (this.flushTimer >= 0) {
      clearTimeout(this.flushTimer);
    }
    this.flushTimer = setTimeout(() => {
      this.flushTimer = -1;
      this.flushNow();
    }, delayMs);
  }

  private flushNow(): void {
    if (this.flushTimer >= 0) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    if (this.dirtySets.size === 0 && this.dirtyDeletes.size === 0) {
      return;
    }
    if (!this.store) {
      this.dirtyDeletes.clear();
      this.dirtySets.clear();
      return;
    }
    const store = this.store;
    const flushedDeletes = Array.from(this.dirtyDeletes);
    const flushedSets = new Map<string, string>();
    this.dirtySets.forEach((val: string, key: string) => {
      flushedSets.set(key, val);
    });
    try {
      for (let i = 0; i < flushedDeletes.length; i++) {
        store.deleteSync(flushedDeletes[i]);
      }
      flushedSets.forEach((val: string, key: string) => {
        store.putSync(key, val);
      });
      store.flush().then(() => {
        this.retryCount = 0;
        for (let i = 0; i < flushedDeletes.length; i++) {
          const delKey = flushedDeletes[i];
          if (!this.dirtySets.has(delKey)) {
            this.dirtyDeletes.delete(delKey);
          }
        }
        flushedSets.forEach((flushedVal: string, key: string) => {
          if (this.dirtySets.get(key) === flushedVal) {
            this.dirtySets.delete(key);
          }
        });
      }).catch(() => {
        this.scheduleRetryFlush();
      });
    } catch {
      this.scheduleRetryFlush();
    }
  }

  private scheduleRetryFlush(): void {
    if (this.retryCount >= 3) {
      return;
    }
    this.retryCount++;
    this.scheduleFlush(FLUSH_DEBOUNCE_MS * (1 << this.retryCount));
  }

  private key(hostId: string, terminal: string): string {
    return `${hostId}:${terminal}`;
  }
}
