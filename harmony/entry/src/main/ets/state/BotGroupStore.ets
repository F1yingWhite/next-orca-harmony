import { util } from '@kit.ArkTS';
import {
  BOTS_GROUPS_CAPABILITY,
  BOTS_GROUP_ATTACHMENTS_CAPABILITY,
  BotGroupMessageRecord,
  BotGroupRecord,
  BotGroupUpdatePatch,
  createBotGroup,
  createBotGroupThread,
  deleteBotGroup,
  hasRunningGroupTurn,
  loadHostBotGroups,
  mergeBotGroupEarlierMessages,
  readBotGroupRoom,
  renameBotGroupThread,
  sendBotGroupMessage,
  stopBotGroupRoom,
  updateBotGroup
} from '../application/bot-group-service';
import { uploadSessionAttachment } from '../application/chat-transcript';
import { HostConnectionService } from '../application/host-connection-service';
import { RelayedServerInfo } from '../application/host-relay-servers-service';
import { t } from '../i18n/harmony-i18n';
import { AGENT_SESSION_ATTACHMENT_MAX_BYTES, HomeRow } from '../mobile/orca-mobile';
import { PickedAttachment, SystemKitsFacade } from '../platform/contracts';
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
  @Trace pendingImages: PickedAttachment[] = [];
  @Trace uploadingImages: boolean = false;
  @Trace mutatingGroup: boolean = false;

  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly bridge: StoreBridge;
  private service: HostConnectionService | null = null;
  private kits: SystemKitsFacade | null = null;
  private pollTimer: number = -1;
  private pollInFlight: boolean = false;
  private postSendPollUntil: number = 0;

  constructor(settingsState: SettingsState, catalogStore: CatalogStore, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.bridge = bridge;
  }

  attachRuntime(service: HostConnectionService, kits: SystemKitsFacade | null = null): void {
    this.service = service;
    this.kits = kits;
  }

  supportsGroups(hostId: string): boolean {
    if (!this.service || !hostId) {
      return false;
    }
    const caps = this.service.capabilities.get(hostId) ?? [];
    return caps.includes(BOTS_GROUPS_CAPABILITY);
  }

  supportsGroupAttachments(hostId: string): boolean {
    if (!this.service || !hostId) {
      return false;
    }
    const caps = this.service.capabilities.get(hostId) ?? [];
    return caps.includes(BOTS_GROUP_ATTACHMENTS_CAPABILITY);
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
    this.pendingImages = [];
    this.uploadingImages = false;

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
    this.pendingImages = [];
    this.uploadingImages = false;
    this.mutatingGroup = false;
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

  async pickGroupImages(): Promise<void> {
    if (!this.kits?.photos || !this.activeHostId || !this.activeGroup) {
      return;
    }
    if (!this.supportsGroupAttachments(this.activeHostId) || this.activeGroup.members.length === 0) {
      return;
    }
    const remaining = Math.max(0, 20 - this.pendingImages.length);
    if (remaining <= 0) {
      return;
    }
    try {
      const picked = await this.kits.photos.pickMedia({ maxSelectNumber: remaining, allowVideo: false });
      if (picked.length === 0) {
        return;
      }
      const next = this.pendingImages.slice();
      for (let i = 0; i < picked.length; i++) {
        const item = picked[i];
        if (!item.uri || next.some((existing: PickedAttachment) => existing.uri === item.uri)) {
          continue;
        }
        if (next.length >= 20) {
          break;
        }
        next.push(item);
      }
      this.pendingImages = next;
    } catch {
      // Ignore cancelled picker.
    } finally {
      this.bridge.notify('home');
    }
  }

  removePendingImage(uri: string): void {
    this.pendingImages = this.pendingImages.filter((item: PickedAttachment) => item.uri !== uri);
    this.bridge.notify('home');
  }

  async sendMessage(rawText: string): Promise<boolean> {
    const text = rawText.trim();
    const imagesToSend = this.pendingImages.slice();
    if ((!text && imagesToSend.length === 0) || this.sending || !this.activeHostId || !this.activeGroupId) {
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
      const uploadedPaths: string[] = [];
      if (imagesToSend.length > 0) {
        const uploadSessionId = this.activeGroup?.members[0]?.sessionId ?? '';
        if (!uploadSessionId || !this.kits?.files) {
          this.bridge.emitToast(t('bots.groups.requestFailed'));
          return false;
        }
        this.uploadingImages = true;
        try {
          for (let i = 0; i < imagesToSend.length; i++) {
            const picked = imagesToSend[i];
            const base64 = await this.kits.files.readFileAsBase64(picked.uri, AGENT_SESSION_ATTACHMENT_MAX_BYTES);
            if (!base64 || base64.length === 0) {
              throw new Error(t('bots.groups.requestFailed'));
            }
            const uploaded = await uploadSessionAttachment(
              client,
              uploadSessionId,
              picked.name,
              base64,
              picked.uri,
              true
            );
            uploadedPaths.push(uploaded.path);
          }
        } finally {
          this.uploadingImages = false;
        }
      }

      await sendBotGroupMessage(
        client,
        targetGroupId,
        revision,
        text,
        messageId,
        targetThreadId || undefined,
        uploadedPaths.length > 0 ? uploadedPaths : undefined
      );
      this.composerDraft = '';
      this.pendingImages = [];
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
      this.uploadingImages = false;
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
    this.pendingImages = [];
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
        this.pendingImages = [];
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

  async createGroup(
    hostId: string,
    name: string,
    botIds: string[],
    executionHostId: string = ''
  ): Promise<BotGroupRecord | null> {
    if (this.mutatingGroup || !hostId) {
      return null;
    }
    const resolvedExecHost = executionHostId || hostId;
    const client = this.roomClient(hostId, resolvedExecHost);
    if (!client) {
      return null;
    }
    this.mutatingGroup = true;
    try {
      const created = await createBotGroup(client, hostId, resolvedExecHost, name, botIds);
      if (created) {
        this.upsertCachedGroup(hostId, created);
      }
      return created;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return null;
    } finally {
      this.mutatingGroup = false;
      this.bridge.notify('home');
    }
  }

  async updateActiveGroup(patch: BotGroupUpdatePatch): Promise<boolean> {
    if (this.mutatingGroup || !this.activeHostId || !this.activeGroupId) {
      return false;
    }
    const execHost = this.activeExecutionHostId || this.activeHostId;
    const client = this.roomClient(this.activeHostId, execHost);
    if (!client) {
      return false;
    }
    this.mutatingGroup = true;
    try {
      const revision = this.activeGroup?.revision ?? 1;
      const updated = await updateBotGroup(
        client,
        this.activeHostId,
        execHost,
        this.activeGroupId,
        revision,
        patch
      );
      if (updated) {
        this.activeGroup = updated;
        this.upsertCachedGroup(this.activeHostId, updated);
      }
      return updated !== null;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.mutatingGroup = false;
      this.bridge.notify('home');
    }
  }

  async renameThread(threadId: string, title: string): Promise<boolean> {
    if (this.mutatingGroup || !this.activeHostId || !this.activeGroupId || !threadId) {
      return false;
    }
    const execHost = this.activeExecutionHostId || this.activeHostId;
    const client = this.roomClient(this.activeHostId, execHost);
    if (!client) {
      return false;
    }
    this.mutatingGroup = true;
    try {
      const updated = await renameBotGroupThread(
        client,
        this.activeHostId,
        execHost,
        this.activeGroupId,
        threadId,
        title
      );
      if (updated) {
        this.activeGroup = updated;
        this.upsertCachedGroup(this.activeHostId, updated);
      }
      return updated !== null;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.mutatingGroup = false;
      this.bridge.notify('home');
    }
  }

  async deleteActiveGroup(): Promise<boolean> {
    if (this.mutatingGroup || !this.activeHostId || !this.activeGroupId) {
      return false;
    }
    const hostId = this.activeHostId;
    const groupId = this.activeGroupId;
    const execHost = this.activeExecutionHostId || hostId;
    const client = this.roomClient(hostId, execHost);
    if (!client) {
      return false;
    }
    this.mutatingGroup = true;
    try {
      const deleted = await deleteBotGroup(client, groupId);
      if (!deleted) {
        return false;
      }
      const next = (this.groupsByHost.get(hostId) ?? []).filter(
        (g: BotGroupRecord) => !(g.id === groupId && g.executionHostId === execHost)
      );
      this.groupsByHost.set(hostId, next);
      this.closeGroup();
      return true;
    } catch (err) {
      const msg = err instanceof RpcRefusal ? err.message : t('bots.groups.requestFailed');
      this.bridge.emitToast(msg);
      return false;
    } finally {
      this.mutatingGroup = false;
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
