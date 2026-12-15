import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

interface CachedBotsListReply {
  fetchedAt: number;
  result: Record<string, Object>;
}

const BOTS_LIST_DEDUP_MS = 2000;

class BotListReader {
  private active?: Promise<Record<string, Object>>;
  private queued?: Promise<Record<string, Object>>;
  private cached?: CachedBotsListReply;

  read(client: DirectTransport, force: boolean): Promise<Record<string, Object>> {
    if (this.queued) {
      return this.queued;
    }
    if (this.active) {
      if (!force) {
        return this.active;
      }
      // A write may have landed after the active read started.
      const next = (): Promise<Record<string, Object>> => {
        this.queued = undefined;
        return this.start(client);
      };
      this.queued = this.active.then(next, next);
      return this.queued;
    }
    if (!force && this.cached && Date.now() - this.cached.fetchedAt < BOTS_LIST_DEDUP_MS) {
      return Promise.resolve(this.cached.result);
    }
    return this.start(client);
  }

  private start(client: DirectTransport): Promise<Record<string, Object>> {
    this.cached = undefined;
    const request = this.fetch(client).finally(() => {
      this.active = undefined;
    });
    this.active = request;
    return request;
  }

  private async fetch(client: DirectTransport): Promise<Record<string, Object>> {
    const result = readResult(await client.request('bots.list'));
    this.cached = { fetchedAt: Date.now(), result };
    return result;
  }
}

const botLists: WeakMap<DirectTransport, BotListReader> = new WeakMap();

export function fetchBotsListDeduped(
  client: DirectTransport,
  force: boolean = false
): Promise<Record<string, Object>> {
  let reader = botLists.get(client);
  if (!reader) {
    reader = new BotListReader();
    botLists.set(client, reader);
  }
  return reader.read(client, force);
}
