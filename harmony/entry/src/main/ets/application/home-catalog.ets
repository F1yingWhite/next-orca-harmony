import { fetchBotsListDeduped } from './bot-list-reader';
import {
  BotHostMeta,
  botRows,
  BotRowsExtras,
  HomeRow
} from '../mobile/orca-mobile';
import { appLog } from '../platform/diagnostic-log-service';
import { readResult } from '../protocol/reply-readers';
import { botAvatarRegistry } from '../state/BotAvatarRegistry';
import { DirectTransport } from '../transport/direct-transport';
import {
  BotAutomationEntry,
  BotAutomationTriggerKind,
  BotDetailSnapshot,
  BotHomeChatOpenResult,
  BotItemActivityEvent,
  BotItemDetailResult,
  BotItemGroup,
  botItemGroupOf,
  BotItemRespondExtra,
  BotNotificationsPatchBase,
  BotSettingsData,
  BotSettingsPatch,
  BotSnoozePreset,
  BotWorkspaceTarget,
  computeBotSnoozeUntil,
  CreateBotInput,
  createHostBot,
  decideBotAccessRequest,
  deleteHostBot,
  filterOpenBotChats,
  filterOpenBotItems,
  isClosedBotItemStatus,
  isOpenBotItemStatus,
  isSnoozedBotItem,
  loadBotAccessRequests,
  loadBotAutomationsList,
  loadBotChats,
  loadBotDetailSnapshot,
  loadBotItems,
  loadBotWorkspaceTarget,
  markBotChatsSeen,
  markBotItemsOpened,
  openBotHomeChat,
  readBotItemDetail,
  readBotItemOpenAsk,
  resetBotHomeChat,
  respondToBotItem,
  setBotAutomationEnabled,
  startBotHomeChat,
  startBotSession,
  triggerBotAutomationNow,
  updateHostBot
} from './bot-management-service';

export {
  BotAutomationEntry,
  BotAutomationTriggerKind,
  BotDetailSnapshot,
  BotHomeChatOpenResult,
  BotItemActivityEvent,
  BotItemDetailResult,
  BotItemGroup,
  botItemGroupOf,
  BotItemRespondExtra,
  BotNotificationsPatchBase,
  BotSettingsData,
  BotSettingsPatch,
  BotSnoozePreset,
  BotWorkspaceTarget,
  computeBotSnoozeUntil,
  CreateBotInput,
  createHostBot,
  decideBotAccessRequest,
  deleteHostBot,
  filterOpenBotChats,
  filterOpenBotItems,
  isClosedBotItemStatus,
  isOpenBotItemStatus,
  isSnoozedBotItem,
  loadBotAccessRequests,
  loadBotAutomationsList,
  loadBotChats,
  loadBotDetailSnapshot,
  loadBotItems,
  loadBotWorkspaceTarget,
  markBotChatsSeen,
  markBotItemsOpened,
  openBotHomeChat,
  readBotItemDetail,
  readBotItemOpenAsk,
  resetBotHomeChat,
  respondToBotItem,
  setBotAutomationEnabled,
  startBotHomeChat,
  startBotSession,
  triggerBotAutomationNow,
  updateHostBot
};

export async function homeRows(
  client: DirectTransport,
  tab: number,
  workspaces?: object[],
  hostMeta?: BotHostMeta
): Promise<HomeRow[]> {
  if (tab !== 1) {
    return [];
  }
  return loadHostBots(client, workspaces, hostMeta);
}

function buildOwnByBot(rawOwn: Record<string, Object>): Record<string, object> | undefined {
  const chatsMap = rawOwn['chats'] as Record<string, Object> | undefined;
  const othersMap = rawOwn['othersWork'] as Record<string, Object> | undefined;
  const botIds: Set<string> = new Set();
  if (chatsMap && typeof chatsMap === 'object' && !Array.isArray(chatsMap)) {
    const keys = Object.keys(chatsMap);
    for (let i = 0; i < keys.length; i++) {
      botIds.add(keys[i]);
    }
  }
  if (othersMap && typeof othersMap === 'object' && !Array.isArray(othersMap)) {
    const keys = Object.keys(othersMap);
    for (let i = 0; i < keys.length; i++) {
      botIds.add(keys[i]);
    }
  }
  if (botIds.size === 0) {
    return undefined;
  }
  const ownByBot: Record<string, object> = {};
  botIds.forEach((botId: string) => {
    const entry: Record<string, Object> = {};
    if (chatsMap && Array.isArray(chatsMap[botId])) {
      entry['chats'] = chatsMap[botId];
    }
    if (othersMap && othersMap[botId] && typeof othersMap[botId] === 'object') {
      entry['others'] = othersMap[botId];
    }
    ownByBot[botId] = entry as object;
  });
  return ownByBot;
}

async function readHostBotsExtras(client: DirectTransport, offline: boolean): Promise<BotRowsExtras | undefined> {
  if (offline || !client.isAuthenticated()) {
    return undefined;
  }
  const emptyParams: Record<string, Object> = {};
  const ownTask = async (): Promise<Record<string, object> | undefined> => {
    try {
      const raw = readResult(await client.request('bots.chats.own', emptyParams));
      return buildOwnByBot(raw);
    } catch {
      return undefined;
    }
  };
  const accessTask = async (): Promise<object[] | undefined> => {
    try {
      const raw = readResult(await client.request('bots.access.list'));
      const list = Array.isArray(raw['value'])
        ? raw['value'] as Object[]
        : (Array.isArray(raw['requests']) ? raw['requests'] as Object[] : []);
      return list.length > 0 ? (list as object[]) : undefined;
    } catch {
      return undefined;
    }
  };
  const settled = await Promise.all([ownTask(), accessTask()]);
  const ownByBot = settled[0];
  const accessRequests = settled[1];
  if (!ownByBot && !accessRequests) {
    return undefined;
  }
  const extras: BotRowsExtras = {};
  if (ownByBot) {
    extras.ownByBot = ownByBot;
  }
  if (accessRequests) {
    extras.accessRequests = accessRequests;
  }
  return extras;
}

export async function loadHostBots(
  client: DirectTransport,
  workspaces?: object[],
  hostMeta?: BotHostMeta,
  force: boolean = false
): Promise<HomeRow[]> {
  const isOffline = hostMeta?.offline === true;
  const settled = await Promise.all([
    fetchBotsListDeduped(client, force),
    readHostBotsExtras(client, isOffline)
  ]);
  return botRows(settled[0], workspaces, hostMeta, settled[1]);
}

class BotPicture {
  version: string = '';
  uri: string = '';
}

interface BotPictureTarget {
  botId: string;
  version: string;
}

const BOT_AVATAR_CACHE_MAX_BYTES = 8 * 1024 * 1024;
const BOT_AVATAR_RETRY_DELAY_MS = 1500;
const pictures: WeakMap<DirectTransport, Map<string, BotPicture>> = new WeakMap();
const inFlightPictures: WeakMap<DirectTransport, Map<string, Promise<string | null>>> = new WeakMap();
const pictureReadChains: WeakMap<DirectTransport, Promise<void>> = new WeakMap();

function getPictureCache(client: DirectTransport): Map<string, BotPicture> {
  let cache = pictures.get(client);
  if (!cache) {
    cache = new Map<string, BotPicture>();
    pictures.set(client, cache);
  }
  return cache;
}

function getInFlightMap(client: DirectTransport): Map<string, Promise<string | null>> {
  let map = inFlightPictures.get(client);
  if (!map) {
    map = new Map<string, Promise<string | null>>();
    inFlightPictures.set(client, map);
  }
  return map;
}

function storePictureInCache(cache: Map<string, BotPicture>, botId: string, version: string, uri: string): void {
  const picture: BotPicture = { version: version, uri: uri };
  cache.delete(botId);
  cache.set(botId, picture);
  let size = 0;
  cache.forEach((entry: BotPicture) => {
    size += entry.uri.length;
  });
  for (const key of cache.keys()) {
    if (size <= BOT_AVATAR_CACHE_MAX_BYTES) {
      break;
    }
    const evicted = cache.get(key);
    if (evicted) {
      size -= evicted.uri.length;
    }
    cache.delete(key);
  }
}

function enqueuePictureRead(client: DirectTransport, botId: string, version: string): Promise<string | null> {
  const previous = pictureReadChains.get(client) ?? Promise.resolve();
  let resolveResult: (uri: string | null) => void = () => {};
  const resultPromise = new Promise<string | null>((resolve) => {
    resolveResult = resolve;
  });
  const nextChain = previous.then(async (): Promise<void> => {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const params: Record<string, Object> = { 'botId': botId };
        const result = readResult(await client.request('bots.avatar.read', params));
        const png = result['png'];
        if (typeof png === 'string') {
          const cleaned = png.trim();
          if (cleaned.length > 0) {
            const uri = botAvatarRegistry.saveBase64Png(botId, version, cleaned);
            resolveResult(uri || null);
            return;
          }
        }
        resolveResult(null);
        return;
      } catch (err) {
        if (attempt === 0 && client.isAuthenticated()) {
          appLog.warn('OrcaAvatar', `bots.avatar.read retry botId=${botId} err=${(err as Error).message}`);
          await new Promise<void>((resolve) => {
            setTimeout(resolve, BOT_AVATAR_RETRY_DELAY_MS);
          });
          continue;
        }
        appLog.warn('OrcaAvatar', `bots.avatar.read failed botId=${botId} err=${(err as Error).message}`);
        resolveResult(null);
        return;
      }
    }
    resolveResult(null);
  });
  pictureReadChains.set(client, nextChain.catch(() => {}));
  return resultPromise;
}

export function cloneHomeRowWithAvatarUri(row: HomeRow, avatarUri: string): HomeRow {
  return {
    key: row.key,
    title: row.title,
    detail: row.detail,
    workspace: row.workspace,
    pane: row.pane,
    age: row.age,
    state: row.state,
    botId: row.botId,
    botSession: row.botSession,
    uploadBotId: row.uploadBotId,
    avatarVersion: row.avatarVersion,
    avatarUri: avatarUri,
    mascot: row.mascot,
    avatarColor: row.avatarColor,
    avatarText: row.avatarText,
    paused: row.paused,
    botAgent: row.botAgent,
    needsYou: row.needsYou,
    groupTitle: row.groupTitle,
    group: row.group,
    place: row.place,
    hostId: row.hostId,
    unread: row.unread,
    agentType: row.agentType,
    stateWord: row.stateWord,
    forked: row.forked,
    clearable: row.clearable,
    parentId: row.parentId,
    depth: row.depth,
    workerCount: row.workerCount,
    workers: row.workers,
    desktopName: row.desktopName,
    executionHost: row.executionHost,
    executionHostId: row.executionHostId,
    asking: row.asking,
    dot: row.dot,
    stale: row.stale,
    offline: row.offline,
    activityAt: row.activityAt
  };
}

export function applyCachedBotPictures(client: DirectTransport, rows: HomeRow[]): boolean {
  const cache = pictures.get(client);
  let applied = false;
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const id = row.uploadBotId;
    const version = row.avatarVersion;
    if (!id || !version) {
      continue;
    }
    const diskUri = botAvatarRegistry.getCachedUri(id, version);
    if (diskUri) {
      if (cache) {
        storePictureInCache(cache, id, version, diskUri);
      }
      if (row.avatarUri !== diskUri) {
        row.avatarUri = diskUri;
        applied = true;
      }
      continue;
    }
    if (!cache || cache.size === 0) {
      continue;
    }
    const cached = cache.get(id);
    if (cached && cached.version === version && row.avatarUri !== cached.uri) {
      row.avatarUri = cached.uri;
      applied = true;
    }
  }
  return applied;
}

export async function loadBotPictures(
  client: DirectTransport,
  rows: HomeRow[],
  onLoaded: (botId: string, version: string, uri: string) => void
): Promise<void> {
  const cache = getPictureCache(client);
  const inFlight = getInFlightMap(client);
  const targets: BotPictureTarget[] = [];
  const seenKeys: Set<string> = new Set();

  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const id = row.uploadBotId;
    const version = row.avatarVersion;
    if (!id || !version) {
      continue;
    }
    const diskUri = botAvatarRegistry.getCachedUri(id, version);
    if (diskUri) {
      storePictureInCache(cache, id, version, diskUri);
      if (row.avatarUri !== diskUri) {
        onLoaded(id, version, diskUri);
      }
      continue;
    }
    const cached = cache.get(id);
    if (cached && cached.version === version) {
      if (row.avatarUri !== cached.uri) {
        onLoaded(id, version, cached.uri);
      }
      continue;
    }
    const key = `${id}:${version}`;
    if (!seenKeys.has(key)) {
      seenKeys.add(key);
      targets.push({ botId: id, version: version });
    }
  }

  await Promise.all(
    targets.map(async (target: BotPictureTarget): Promise<void> => {
      const key = `${target.botId}:${target.version}`;
      let existing = inFlight.get(key);
      if (!existing) {
        const created: Promise<string | null> = enqueuePictureRead(client, target.botId, target.version).finally(() => {
          if (inFlight.get(key) === created) {
            inFlight.delete(key);
          }
        });
        inFlight.set(key, created);
        existing = created;
      }
      const pendingRequest: Promise<string | null> = existing;
      const uri = await pendingRequest;
      if (!uri) {
        return;
      }
      storePictureInCache(cache, target.botId, target.version, uri);
      onLoaded(target.botId, target.version, uri);
    })
  );
}
