import { util } from '@kit.ArkTS';
import {
  BOTS_GROUPS_CAPABILITY,
  BotGroupMessageRecord,
  BotGroupRecord,
  createBotGroupThread,
  hasRunningGroupTurn,
  loadHostBotGroups,
  mergeBotGroupEarlierMessages,
  readBotGroupRoom,
  sendBotGroupMessage,
  stopBotGroupRoom
} from '../application/bot-group-service';
import { HostConnectionService } from '../application/host-connection-service';
import { RelayedServerInfo } from '../application/host-relay-servers-service';
import { t } from '../i18n/harmony-i18n';
import { HomeRow } from '../mobile/orca-mobile';
import { RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { CatalogStore } from './CatalogStore';
import { isDemoModeEffective, isDemoShowcaseHostId } from './demo-mode-mask';
import { SettingsState, StoreBridge } from './SettingsState';

const GROUP_POLL_INTERVAL_MS = 2500;
const POST_SEND_POLL_WINDOW_MS = 15000;

@ObservedV2
export class BotGroupStore {
  @Trace groupsByHost: Map<string, BotGroupRecord[]> = new Map();
  @Trace loadingHosts: Map<string, boolean> = new Map();
  @Trace activeHostId: string = '';
  @Trace activeExecutionHostId: string = '';
  @Trace activeGroupId: string = '';
  @Trace activeThreadId: string = '';
  @Trace activeGroup: BotGroupRecord | null = null;
  @Trace messages: BotGroupMessageRecord[] = [];
  @Trace hasEarlier: boolean = false;
  @Trace loadingRoom: boolean = false;
  @Trace loadingEarlier: boolean = false;
  @Trace sending: boolean = false;
  @Trace stopping: boolean = false;
  @Trace creatingThread: boolean = false;
  @Trace roomError: string = '';
  @Trace composerDraft: string = '';

  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly bridge: StoreBridge;
  private service: HostConnectionService | null = null;
  private pollTimer: number = -1;
  private pollInFlight: boolean = false;
  private postSendPollUntil: number = 0;

  constructor(settingsState: SettingsState, catalogStore: CatalogStore, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.bridge = bridge;
  }

  attachRuntime(service: HostConnectionService): void {
    this.service = service;
  }

  supportsGroups(hostId: string): boolean {
    if (!this.service || !hostId) {
      return false;
    }
    const caps = this.service.capabilities.get(hostId) ?? [];
    return caps.includes(BOTS_GROUPS_CAPABILITY);
  }

  groupsForHost(hostId: string): BotGroupRecord[] {
    return (this.groupsByHost.get(hostId) ?? []).slice();
  }

  botNamesByIdForHost(hostId: string): Map<string, string> {
    const out: Map<string, string> = new Map();
    const rows: HomeRow[] = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
    for (let i = 0; i < rows.length; i++) {
      const botId = rows[i].botId ?? '';
      if (botId && rows[i].title) {
        out.set(botId, rows[i].title);
      }
    }
    if (this.activeGroup && this.activeGroup.hostId === hostId) {
      for (let i = 0; i < this.activeGroup.remoteMembers.length; i++) {
        const rm = this.activeGroup.remoteMembers[i];
        if (rm.botId && rm.name && !out.has(rm.botId)) {
          out.set(rm.botId, rm.name);
        }
      }
    }
    return out;
  }

  findBotRow(hostId: string, botId: string): HomeRow | null {
    const rows: HomeRow[] = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
    for (let i = 0; i < rows.length; i++) {
      if ((rows[i].botId ?? '') === botId) {
        return rows[i];
      }
    }
    return null;
  }

  private roomClient(hostId: string, executionHostId: string): DirectTransport | null {
    if (!this.service || !hostId) {
      return null;
    }
    return this.service.scopedClient(hostId, executionHostId || hostId);
  }

  private upsertCachedGroup(hostId: string, group: BotGroupRecord): void {
    const existing = (this.groupsByHost.get(hostId) ?? []).slice();
    let replaced = false;
    for (let i = 0; i < existing.length; i++) {
      if (existing[i].id === group.id && existing[i].executionHostId === group.executionHostId) {
        existing[i] = group;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      existing.push(group);
    }
    this.groupsByHost.set(hostId, existing);
  }

  async loadGroupsForHost(hostId: string): Promise<void> {
    if (!this.service || !hostId || (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId))) {
      return;
    }
    if (!this.supportsGroups(hostId)) {
      if (this.groupsByHost.has(hostId)) {
        this.groupsByHost.delete(hostId);
      }
      return;
    }
    const client = this.service.client(hostId);
    const isOnline = this.catalogStore.connectedIds.includes(hostId) || client.isAuthenticated();
    if (!isOnline) {
      return;
    }
    this.loadingHosts.set(hostId, true);
    try {
      const combined: BotGroupRecord[] = [];
      try {
        const primary = await loadHostBotGroups(client, hostId, hostId);
        for (let i = 0; i < primary.length; i++) {
          combined.push(primary[i]);
        }
      } catch {
        // Keep trying ready relayed execution hosts even if the primary host query fails.
      }
      const relayedHosts: RelayedServerInfo[] = this.catalogStore.relayedHostsForDesktop(hostId);
      const readyRelayed = relayedHosts.filter((srv: RelayedServerInfo) =>
        srv.relay === 'ready' && !srv.stoppedOnDesktop && !srv.unavailableOnDesktop && srv.hostId && srv.hostId !== hostId
      );
      if (readyRelayed.length > 0) {
        await Promise.allSettled(readyRelayed.map(async (srv: RelayedServerInfo): Promise<void> => {
          try {
            const scoped = this.service!.scopedClient(hostId, srv.hostId);
            const list = await loadHostBotGroups(scoped, hostId, srv.hostId);
            for (let i = 0; i < list.length; i++) {
              combined.push(list[i]);
            }
          } catch {
            // Relayed servers without bots.groups.v1 support are ignored gracefully.
          }
        }));
      }
      this.groupsByHost.set(hostId, combined);
    } finally {
      this.loadingHosts.set(hostId, false);
      this.bridge.notify('home');
    }
  }

  clearHost(hostId: string): void {
    this.groupsByHost.delete(hostId);
    this.loadingHosts.delete(hostId);
    if (this.activeHostId === hostId) {
      this.closeGroup();
    }
  }

  async openGroup(hostId: string, groupId: string, executionHostId: string = '', threadId: string = ''): Promise<void> {
    this.stopPollTimer();
    const resolvedExecHost = executionHostId || hostId;
    this.activeHostId = hostId;
    this.activeExecutionHostId = resolvedExecHost;
    this.activeGroupId = groupId;
    this.activeThreadId = threadId;
    this.roomError = '';
    this.hasEarlier = false;
    this.messages = [];
    this.composerDraft = '';

    const cached = (this.groupsByHost.get(hostId) ?? []).find((g: BotGroupRecord) =>
      g.id === groupId && (g.executionHostId === resolvedExecHost || !executionHostId)
    ) ?? null;
    this.activeGroup = cached;
    await this.refreshActiveRoom(false);
    this.ensurePollTimer();
  }

  closeGroup(): void {
    this.stopPollTimer();
    this.postSendPollUntil = 0;
    this.activeHostId = '';
    this.activeExecutionHostId = '';
    this.activeGroupId = '';
    this.activeThreadId = '';
    this.activeGroup = null;
    this.messages = [];
    this.hasEarlier = false;
    this.loadingRoom = false;
    this.loadingEarlier = false;
    this.sending = false;
    this.stopping = false;
    this.creatingThread = false;
    this.roomError = '';
    this.composerDraft = '';
  }

  async refreshActiveRoom(silent: boolean = false): Promise<void> {
    if (!this.activeHostId || !this.activeGroupId) {
      return;
    }
    const targetHostId = this.activeHostId;
    const targetExecHost = this.activeExecutionHostId || targetHostId;
    const targetGroupId = this.activeGroupId;
    const targetThreadId = this.activeThreadId;
    const client = this.roomClient(targetHostId, targetExecHost);
    if (!client) {
      if (!silent) {
        this.roomError = t('bots.groups.failedToLoad');
      }
      return;
    }
    if (!silent) {
      this.loadingRoom = true;
      this.roomError = '';
    }
    try {
      const readRes = await readBotGroupRoom(client, targetHostId, targetExecHost, targetGroupId, targetThreadId || undefined);
      if (
        this.activeHostId !== targetHostId ||
        this.activeGroupId !== targetGroupId ||
        this.activeThreadId !== targetThreadId
      ) {
        return;
      }
      if (!readRes) {
        if (!silent) {
          this.roomError = t('bots.groups.failedToLoad');
        }
        return;
      }
      if (readRes.group) {
        this.activeGroup = readRes.group;
        this.upsertCachedGroup(targetHostId, readRes.group);
      }
      this.messages = readRes.messages;
      this.hasEarlier = readRes.hasEarlier;
      this.roomError = '';
    } catch (err) {
      if (!silent) {
        this.roomError = err instanceof RpcRefusal ? err.message : t('bots.groups.failedToLoad');
      }
    } finally {
      if (!silent) {
        this.loadingRoom = false;
      }
      this.updatePollSchedule();
      this.bridge.notify('home');
    }
  }

  async loadEarlierMessages(): Promise<void> {
    if (this.loadingEarlier || !this.hasEarlier || this.messages.length === 0) {
      return;
    }
    const client = this.roomClient(this.activeHostId, this.activeExecutionHostId);
    if (!client) {
      return;
    }
    const targetHostId = this.activeHostId;
    const targetExecHost = this.activeExecutionHostId || targetHostId;
    const targetGroupId = this.activeGroupId;
    const targetThreadId = this.activeThreadId;
    const earliestSeq = this.messages[0].sequence;
    this.loadingEarlier = true;
    try {
      const readRes = await readBotGroupRoom(
        client,
        targetHostId,
        targetExecHost,
        targetGroupId,
        targetThreadId || undefined,
        earliestSeq
      );
      if (
        !readRes ||
        this.activeHostId !== targetHostId ||
        this.activeGroupId !== targetGroupId ||
        this.activeThreadId !== targetThreadId
      ) {
        return;
      }
      if (readRes.group) {
        this.activeGroup = readRes.group;
      }
      this.messages = mergeBotGroupEarlierMessages(readRes.messages, this.messages);
      this.hasEarlier = readRes.hasEarlier;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.failedToLoad');
      this.bridge.emitToast(msg);
    } finally {
      this.loadingEarlier = false;
      this.bridge.notify('home');
    }
  }

  async sendMessage(rawText: string): Promise<boolean> {
    const text = rawText.trim();
    if (!text || this.sending || !this.activeHostId || !this.activeGroupId) {
      return false;
    }
    const client = this.roomClient(this.activeHostId, this.activeExecutionHostId);
    if (!client) {
      return false;
    }
    const revision = this.activeGroup?.revision ?? 1;
    const messageId = util.generateRandomUUID();
    const targetGroupId = this.activeGroupId;
    const targetThreadId = this.activeThreadId;
    this.sending = true;
    try {
      await sendBotGroupMessage(
        client,
        targetGroupId,
        revision,
        text,
        messageId,
        targetThreadId || undefined
      );
      this.composerDraft = '';
      this.postSendPollUntil = Date.now() + POST_SEND_POLL_WINDOW_MS;
      await this.refreshActiveRoom(true);
      this.ensurePollTimer();
      return true;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.sending = false;
      this.bridge.notify('home');
    }
  }

  async stopRoom(botId?: string): Promise<boolean> {
    if (this.stopping || !this.activeHostId || !this.activeGroupId) {
      return false;
    }
    const client = this.roomClient(this.activeHostId, this.activeExecutionHostId);
    if (!client) {
      return false;
    }
    this.stopping = true;
    try {
      await stopBotGroupRoom(client, this.activeGroupId, this.activeThreadId || undefined, botId);
      this.postSendPollUntil = 0;
      await this.refreshActiveRoom(true);
      return true;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.stopping = false;
      this.bridge.notify('home');
    }
  }

  async switchThread(threadId: string): Promise<void> {
    if (!this.activeHostId || !this.activeGroupId || this.activeThreadId === threadId) {
      return;
    }
    this.activeThreadId = threadId;
    this.messages = [];
    this.hasEarlier = false;
    this.postSendPollUntil = 0;
    await this.refreshActiveRoom(false);
  }

  async startNewThread(): Promise<boolean> {
    if (this.creatingThread || !this.activeHostId || !this.activeGroupId) {
      return false;
    }
    const client = this.roomClient(this.activeHostId, this.activeExecutionHostId);
    if (!client) {
      return false;
    }
    this.creatingThread = true;
    try {
      const res = await createBotGroupThread(client, this.activeGroupId);
      if (res.group) {
        res.group.hostId = this.activeHostId;
        res.group.executionHostId = this.activeExecutionHostId || this.activeHostId;
        this.activeGroup = res.group;
        this.upsertCachedGroup(this.activeHostId, res.group);
      }
      if (res.threadId) {
        this.activeThreadId = res.threadId;
        this.messages = [];
        this.hasEarlier = false;
        this.postSendPollUntil = 0;
        await this.refreshActiveRoom(false);
      }
      return true;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.creatingThread = false;
      this.bridge.notify('home');
    }
  }

  isRoomRunning(): boolean {
    return hasRunningGroupTurn(this.messages);
  }

  private shouldPoll(): boolean {
    if (!this.activeHostId || !this.activeGroupId) {
      return false;
    }
    return hasRunningGroupTurn(this.messages) || Date.now() < this.postSendPollUntil;
  }

  private ensurePollTimer(): void {
    if (!this.shouldPoll() || this.pollTimer >= 0) {
      return;
    }
    this.pollTimer = setInterval(() => {
      if (!this.shouldPoll()) {
        this.stopPollTimer();
        return;
      }
      if (this.pollInFlight) {
        return;
      }
      this.pollInFlight = true;
      this.refreshActiveRoom(true).finally(() => {
        this.pollInFlight = false;
      });
    }, GROUP_POLL_INTERVAL_MS);
  }

  private updatePollSchedule(): void {
    if (this.shouldPoll()) {
      this.ensurePollTimer();
    } else {
      this.stopPollTimer();
    }
  }

  private stopPollTimer(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
    }
    this.pollTimer = -1;
    this.pollInFlight = false;
  }
}
