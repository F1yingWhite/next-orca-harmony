import { ConfigurationConstant } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import {
  BotGroupMessageEntry,
  BotGroupOwnedItem,
  BotGroupRecord,
  BotGroupThreadEntry,
  BotGroupTurnEntry,
  closeBotGroupItem,
  commentOnBotGroupItem,
  deleteBotGroupOnHost,
  listBotGroupMemberItems,
  readBotGroupRoom,
  sendBotGroupMessage,
  startNewBotGroupThread,
  stopBotGroupTurns,
  updateBotGroupOnHost
} from '../../application/bot-groups-service';
import { t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import {
  showConfirmDialog,
  showHarmonySnackBar,
  showToastMessage
} from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  orcaImmersiveSurface,
  orcaPointLight,
  orcaStatusGlow
} from '../../ui/OrcaImmersiveLight';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView } from '../../ui/StatusViews';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';

const EMPTY_GROUP: BotGroupRecord = {
  id: '',
  hostId: '',
  hostName: '',
  name: '',
  revision: 1,
  createdAt: 0,
  members: [],
  threads: [],
  replyModeKind: 'all',
  replyModeBotId: ''
};

type GroupRoomTab = 'chat' | 'items' | 'members';

@ComponentV2
export struct BotGroupRoomSheet {
  @Param store: AppStore = new AppStore();
  @Param initialGroup: BotGroupRecord = EMPTY_GROUP;
  @Event onClose: () => void = () => {};
  @Event onGroupUpdated: (group: BotGroupRecord) => void = () => {};
  @Event onGroupDeleted: (hostId: string, groupId: string) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private readonly chatScroller: Scroller = new Scroller();

  @Local private group: BotGroupRecord = EMPTY_GROUP;
  @Local private activeTab: GroupRoomTab = 'chat';
  @Local private selectedThreadId: string = '';
  @Local private messages: BotGroupMessageEntry[] = [];
  @Local private hasEarlier: boolean = false;
  @Local private loadingChat: boolean = false;
  @Local private loadingEarlier: boolean = false;
  @Local private sending: boolean = false;
  @Local private stopping: boolean = false;
  @Local private draftText: string = '';
  @Local private errorText: string = '';

  @Local private items: BotGroupOwnedItem[] = [];
  @Local private loadingItems: boolean = false;
  @Local private itemReplyUid: string = '';
  @Local private itemReplyDraft: string = '';
  @Local private itemActionBusy: boolean = false;

  @Local private editingName: string = '';
  @Local private editingMemberIds: string[] = [];
  @Local private editingReplyMode: 'all' | 'mentions' = 'all';
  @Local private savingMembers: boolean = false;
  @Local private deleting: boolean = false;

  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.group = this.initialGroup;
    this.syncMemberEditor();
    void this.loadRoom(false);
    this.startPolling();
  }

  aboutToDisappear(): void {
    this.stopPolling();
  }

  private isDarkTheme(): boolean {
    if (this.store.themeIndex === 2) {
      return true;
    }
    if (this.store.themeIndex === 1) {
      return false;
    }
    return this.store.context?.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  private syncMemberEditor(): void {
    this.editingName = this.group.name;
    this.editingMemberIds = this.group.members.map((m) => m.botId);
    this.editingReplyMode = this.group.replyModeKind === 'mentions' ? 'mentions' : 'all';
  }

  private hasActiveTurns(): boolean {
    for (let i = 0; i < this.messages.length; i++) {
      const turns = this.messages[i].turns;
      for (let j = 0; j < turns.length; j++) {
        if (turns[j].inProgress) {
          return true;
        }
      }
    }
    return false;
  }

  private startPolling(): void {
    this.stopPolling();
    this.pollTimer = setInterval(() => {
      if (this.activeTab === 'chat' && !this.loadingChat && !this.sending && this.hasActiveTurns()) {
        void this.loadRoom(true);
      }
    }, 3500);
  }

  private stopPolling(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private botsOnHost(): HomeRow[] {
    if (!this.group.hostId) {
      return [];
    }
    const raw = this.store.catalogStore.hostBotsByHost.get(this.group.hostId) ?? [];
    return raw.filter((row: HomeRow) => Boolean(row.botId) && !row.executionHostId);
  }

  private botNameMap(): Map<string, string> {
    const map: Map<string, string> = new Map();
    const list = this.botsOnHost();
    for (let i = 0; i < list.length; i++) {
      const row = list[i];
      if (row.botId) {
        map.set(row.botId, row.title || row.botId);
      }
    }
    return map;
  }

  private findBotRow(botId: string): HomeRow | null {
    const list = this.botsOnHost();
    for (let i = 0; i < list.length; i++) {
      if (list[i].botId === botId) {
        return list[i];
      }
    }
    return null;
  }

  private async loadRoom(silent: boolean): Promise<void> {
    if (!this.group.id || !this.group.hostId || !this.store.service) {
      return;
    }
    if (!silent) {
      this.loadingChat = true;
      this.errorText = '';
    }
    try {
      const client = this.store.service.client(this.group.hostId);
      const res = await readBotGroupRoom(
        client,
        this.group.hostId,
        this.group.hostName,
        this.group.id,
        this.selectedThreadId || undefined
      );
      this.group = res.group;
      this.messages = res.messages;
      this.hasEarlier = res.hasEarlier;
      if (!silent) {
        this.syncMemberEditor();
      }
    } catch (error) {
      if (!silent) {
        this.errorText = (error as Error).message || t('bots.harmony.groups.loadFailed');
      }
    } finally {
      if (!silent) {
        this.loadingChat = false;
      }
    }
  }

  private async loadEarlierMessages(): Promise<void> {
    if (this.loadingEarlier || !this.hasEarlier || this.messages.length === 0 || !this.store.service) {
      return;
    }
    this.loadingEarlier = true;
    try {
      const oldestSeq = this.messages[0].sequence;
      const client = this.store.service.client(this.group.hostId);
      const res = await readBotGroupRoom(
        client,
        this.group.hostId,
        this.group.hostName,
        this.group.id,
        this.selectedThreadId || undefined,
        oldestSeq
      );
      this.group = res.group;
      this.hasEarlier = res.hasEarlier;
      this.messages = res.messages.concat(this.messages);
    } catch (error) {
      showHarmonySnackBar(this.getUIContext(), (error as Error).message, true);
    } finally {
      this.loadingEarlier = false;
    }
  }

  private async handleSend(): Promise<void> {
    const text = this.draftText.trim();
    if (!text || this.sending || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.sending = true;
    this.errorText = '';
    try {
      const client = this.store.service.client(this.group.hostId);
      const sent = await sendBotGroupMessage(
        client,
        this.group.id,
        this.group.revision,
        text,
        this.selectedThreadId || undefined
      );
      this.draftText = '';
      this.messages = this.messages.concat([sent]);
      setTimeout(() => {
        void this.loadRoom(true);
      }, 600);
    } catch (error) {
      const msg = (error as Error).message || t('bots.harmony.groups.sendFailed');
      this.errorText = msg;
      showHarmonySnackBar(uiContext, msg, true);
    } finally {
      this.sending = false;
    }
  }

  private async handleStopTurns(): Promise<void> {
    if (this.stopping || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.stopping = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      await stopBotGroupTurns(client, this.group.id, this.selectedThreadId || undefined);
      showToastMessage(t('bots.harmony.groups.stoppedToast'), 1600, uiContext);
      await this.loadRoom(true);
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.stopping = false;
    }
  }

  private async handleNewThread(): Promise<void> {
    if (!this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    try {
      const client = this.store.service.client(this.group.hostId);
      const updated = await startNewBotGroupThread(client, this.group.hostId, this.group.hostName, this.group.id);
      this.group = updated;
      const latestThread = updated.threads.length > 0 ? updated.threads[updated.threads.length - 1] : null;
      this.selectedThreadId = latestThread ? latestThread.id : '';
      this.onGroupUpdated(updated);
      await this.loadRoom(false);
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    }
  }

  private async loadItems(): Promise<void> {
    if (this.loadingItems || !this.store.service) {
      return;
    }
    this.loadingItems = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      this.items = await listBotGroupMemberItems(client, this.group.members, this.botNameMap());
    } catch (error) {
      showHarmonySnackBar(this.getUIContext(), (error as Error).message, true);
    } finally {
      this.loadingItems = false;
    }
  }

  private async handleReplyItem(entry: BotGroupOwnedItem): Promise<void> {
    const text = this.itemReplyDraft.trim();
    if (!text || this.itemActionBusy || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.itemActionBusy = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      await commentOnBotGroupItem(client, entry.item.uid, text);
      this.itemReplyUid = '';
      this.itemReplyDraft = '';
      showToastMessage(t('bots.harmony.groups.replySent'), 1600, uiContext);
      await this.loadItems();
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.itemActionBusy = false;
    }
  }

  private async handleCloseItem(entry: BotGroupOwnedItem): Promise<void> {
    if (this.itemActionBusy || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.itemActionBusy = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      await closeBotGroupItem(client, entry.item.uid);
      showToastMessage(t('bots.harmony.groups.markedDone'), 1600, uiContext);
      await this.loadItems();
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.itemActionBusy = false;
    }
  }

  private toggleEditingMember(botId: string): void {
    if (this.editingMemberIds.includes(botId)) {
      if (this.editingMemberIds.length <= 1) {
        return;
      }
      this.editingMemberIds = this.editingMemberIds.filter((id: string) => id !== botId);
    } else {
      this.editingMemberIds = this.editingMemberIds.concat([botId]);
    }
  }

  private async handleSaveMembers(): Promise<void> {
    if (this.savingMembers || !this.editingName.trim() || this.editingMemberIds.length === 0 || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.savingMembers = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      const updated = await updateBotGroupOnHost(
        client,
        this.group.hostId,
        this.group.hostName,
        this.group.id,
        this.group.revision,
        this.editingName.trim(),
        this.editingMemberIds,
        this.editingReplyMode
      );
      this.group = updated;
      this.syncMemberEditor();
      this.onGroupUpdated(updated);
      showToastMessage(t('bots.harmony.groups.savedToast'), 1600, uiContext);
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.savingMembers = false;
    }
  }

  private confirmDeleteGroup(): void {
    const uiContext = this.getUIContext();
    showConfirmDialog({
      title: t('bots.harmony.groups.deleteTitle'),
      message: t('bots.harmony.groups.deleteMessage', { 'name': this.group.name }),
      confirmLabel: t('common.delete'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.executeDeleteGroup();
      }
    }, uiContext);
  }

  private async executeDeleteGroup(): Promise<void> {
    if (this.deleting || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.deleting = true;
    try {
      const client = this.store.service.client(this.group.hostId);
      await deleteBotGroupOnHost(client, this.group.id);
      showToastMessage(t('bots.harmony.groups.deletedToast'), 1600, uiContext);
      this.onGroupDeleted(this.group.hostId, this.group.id);
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.deleting = false;
    }
  }

  private turnDisplayText(turn: BotGroupTurnEntry): string {
    if (turn.error) {
      return turn.error;
    }
    if (turn.reply && turn.answer && !turn.reply.includes(turn.answer)) {
      return `${turn.reply}\n\n${turn.answer}`;
    }
    if (turn.reply) {
      return turn.reply;
    }
    if (turn.answer) {
      return turn.answer;
    }
    if (turn.inProgress) {
      return t('bots.harmony.groups.workingDetail');
    }
    return t('bots.harmony.groups.noReply');
  }

  @Builder
  private chatTabView() {
    Column() {
      if (this.group.threads.length > 0 || !this.loadingChat) {
        Scroll() {
          Row({ space: OrcaSpacing.XSM }) {
            OrcaFilterChip({
              label: t('bots.harmony.groups.mainThread'),
              selected: this.selectedThreadId === '',
              onTap: () => {
                if (this.selectedThreadId !== '') {
                  this.selectedThreadId = '';
                  void this.loadRoom(false);
                }
              }
            })
            ForEach(this.group.threads, (th: BotGroupThreadEntry, idx: number) => {
              OrcaFilterChip({
                label: th.title || t('bots.harmony.groups.threadLabel', { 'index': idx + 1 }),
                selected: this.selectedThreadId === th.id,
                onTap: () => {
                  if (this.selectedThreadId !== th.id) {
                    this.selectedThreadId = th.id;
                    void this.loadRoom(false);
                  }
                }
              })
            }, (th: BotGroupThreadEntry) => th.id)
            OrcaFilterChip({
              label: t('bots.harmony.groups.newThread'),
              selected: false,
              onTap: () => {
                void this.handleNewThread();
              }
            })
          }
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (this.errorText.length > 0) {
        Column() {
          OrcaInlineBanner({
            message: this.errorText,
            tone: 'error',
            cardRadius: OrcaRadius.SURFACE
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, bottom: OrcaSpacing.XS })
      }

      List({ scroller: this.chatScroller, space: OrcaSpacing.MD }) {
        if (this.hasEarlier) {
          ListItem() {
            Row() {
              Button(
                this.loadingEarlier
                  ? t('bots.harmony.groups.loading')
                  : t('bots.harmony.groups.loadEarlier'),
                { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }
              )
                .height(30)
                .padding({ left: 14, right: 14 })
                .fontSize($r('app.float.orca_badge_size'))
                .fontColor($r('app.color.orca_blue'))
                .enabled(!this.loadingEarlier)
                .attributeModifier(orcaImmersiveSurface('pill', true, 'pill'))
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  void this.loadEarlierMessages();
                })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
          }
        }

        if (this.loadingChat && this.messages.length === 0) {
          ListItem() {
            Row({ space: OrcaSpacing.SM }) {
              LoadingProgress().width(20).height(20).color($r('app.color.orca_blue'))
              Text(t('bots.harmony.groups.loadingChat'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: OrcaSpacing.XL })
          }
        } else if (this.messages.length === 0) {
          ListItem() {
            Text(t('bots.harmony.groups.emptyChat'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .textAlign(TextAlign.Center)
              .width('100%')
              .padding({ top: OrcaSpacing.XL, left: OrcaSpacing.LG, right: OrcaSpacing.LG })
          }
        } else {
          ForEach(this.messages, (msg: BotGroupMessageEntry) => {
            ListItem() {
              Column({ space: OrcaSpacing.SM }) {
                if (msg.text.length > 0) {
                  Column({ space: 4 }) {
                    Text(msg.authorKind === 'owner'
                      ? t('bots.harmony.groups.you')
                      : (msg.authorName || msg.authorId))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(msg.authorKind === 'owner'
                        ? $r('app.color.orca_blue')
                        : $r('app.color.orca_muted'))
                    Text(msg.text)
                      .fontSize($r('app.float.orca_body_size'))
                      .fontColor($r('app.color.orca_foreground'))
                      .copyOption(CopyOptions.LocalDevice)
                  }
                  .width('100%')
                  .padding(OrcaSpacing.MD)
                  .borderRadius(OrcaRadius.CARD)
                  .backgroundColor(msg.authorKind === 'owner'
                    ? $r('app.color.orca_chat_user_surface')
                    : $r('app.color.orca_card'))
                  .border({
                    width: 0.5,
                    color: msg.authorKind === 'owner'
                      ? $r('app.color.orca_chat_user_border')
                      : $r('app.color.orca_border')
                  })
                  .attributeModifier(orcaPointLight('card'))
                  .alignItems(HorizontalAlign.Start)
                }

                ForEach(msg.turns, (turn: BotGroupTurnEntry) => {
                  Column({ space: OrcaSpacing.XS }) {
                    Row({ space: OrcaSpacing.SM }) {
                      if (this.findBotRow(turn.botId) !== null) {
                        BotAvatarView({
                          mascot: this.findBotRow(turn.botId)!.mascot ?? '',
                          avatarColor: this.findBotRow(turn.botId)!.avatarColor ?? '',
                          avatarUri: this.findBotRow(turn.botId)!.avatarUri ?? '',
                          avatarText: this.findBotRow(turn.botId)!.avatarText ?? (turn.botName || turn.botId),
                          avatarSize: 24
                        })
                      }
                      Text(turn.botName || turn.botId)
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.orca_foreground'))
                        .layoutWeight(1)
                      if (turn.inProgress) {
                        OrcaStatusPill({
                          label: t('bots.harmony.groups.working'),
                          tone: 'accent'
                        })
                      } else if (turn.error) {
                        OrcaStatusPill({
                          label: t('bots.harmony.groups.error'),
                          tone: 'destructive'
                        })
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    MarkdownMessageView({
                      content: this.turnDisplayText(turn),
                      isDark: this.isDarkTheme(),
                      fontSize: 14,
                      role: 'assistant',
                      showBubble: false,
                      isBot: true
                    })
                  }
                  .width('100%')
                  .padding(OrcaSpacing.MD)
                  .borderRadius(OrcaRadius.CARD)
                  .backgroundColor($r('app.color.orca_card'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .attributeModifier(
                    turn.inProgress
                      ? orcaStatusGlow('working')
                      : (turn.error ? orcaStatusGlow('destructive') : orcaPointLight('card'))
                  )
                  .alignItems(HorizontalAlign.Start)
                }, (turn: BotGroupTurnEntry) => `${turn.operationId}:${turn.reply.length}:${turn.error.length}:${turn.inProgress ? 1 : 0}`)
              }
              .width('100%')
            }
          }, (msg: BotGroupMessageEntry) => `${msg.id}:${msg.sequence}:${msg.turns.length}`)
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .fadingEdge(true)

      // Floating immersive composer bar
      Column() {
        Row({ space: OrcaSpacing.SM }) {
          TextInput({
            text: this.draftText,
            placeholder: t('bots.harmony.groups.messagePlaceholder')
          })
            .layoutWeight(1)
            .height(40)
            .fontSize($r('app.float.orca_body_size'))
            .fontColor($r('app.color.orca_foreground'))
            .placeholderColor($r('app.color.orca_muted'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 12, right: 8 })
            .onChange((val: string) => {
              this.draftText = val;
            })
            .onSubmit(() => {
              void this.handleSend();
            })

          if (this.hasActiveTurns()) {
            Button(t('bots.harmony.groups.stop'), { type: ButtonType.Capsule })
              .height(36)
              .padding({ left: 14, right: 14 })
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_destructive'))
              .fontColor($r('app.color.orca_on_destructive'))
              .enabled(!this.stopping)
              .attributeModifier(orcaPointLight('fab', 'destructive'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                void this.handleStopTurns();
              })
          } else {
            Button(
              this.sending ? t('bots.harmony.groups.sending') : t('bots.harmony.groups.send'),
              { type: ButtonType.Capsule }
            )
              .height(36)
              .padding({ left: 16, right: 16 })
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_button_primary_bg'))
              .fontColor($r('app.color.orca_button_primary_fg'))
              .enabled(!this.sending && this.draftText.trim().length > 0)
              .attributeModifier(orcaPointLight('fab', 'working'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                void this.handleSend();
              })
          }
        }
        .width('100%')
        .padding({ left: 6, right: 6, top: 4, bottom: 4 })
        .borderRadius(24)
        .alignItems(VerticalAlign.Center)
        .attributeModifier(orcaImmersiveSurface('composer', false, 'card'))
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.MD,
        right: OrcaSpacing.MD,
        top: OrcaSpacing.XS,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp) + OrcaSpacing.SM
      })
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  private itemsTabView() {
    Scroll() {
      Column({ space: OrcaSpacing.SM }) {
        if (this.loadingItems) {
          Row({ space: OrcaSpacing.SM }) {
            LoadingProgress().width(20).height(20).color($r('app.color.orca_blue'))
            Text(t('bots.harmony.groups.loadingItems'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: OrcaSpacing.XL })
        } else if (this.items.length === 0) {
          Text(t('bots.harmony.groups.emptyItems'))
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ top: OrcaSpacing.XL })
        } else {
          ForEach(this.items, (entry: BotGroupOwnedItem) => {
            Column({ space: OrcaSpacing.XS }) {
              Row({ space: OrcaSpacing.XSM }) {
                OrcaStatusPill({
                  label: entry.botName,
                  tone: 'accent'
                })
                OrcaStatusPill({
                  label: entry.item.status,
                  tone: entry.item.needsYou ? 'question' : 'muted'
                })
                Blank()
                if (entry.item.age) {
                  Text(entry.item.age)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              .width('100%')

              Text(entry.item.title)
                .fontSize($r('app.float.orca_body_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
              if (entry.item.description) {
                Text(entry.item.description)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              Row({ space: OrcaSpacing.SM }) {
                Button(t('bots.harmony.groups.reply'), { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL })
                  .height(28)
                  .padding({ left: 12, right: 12 })
                  .fontSize($r('app.float.orca_badge_size'))
                  .backgroundColor($r('app.color.orca_button_secondary_bg'))
                  .fontColor($r('app.color.orca_blue'))
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.itemReplyUid = this.itemReplyUid === entry.item.uid ? '' : entry.item.uid;
                    this.itemReplyDraft = '';
                  })
                if (entry.item.status !== 'done' && entry.item.status !== 'canceled') {
                  Button(t('bots.harmony.groups.markDone'), { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL })
                    .height(28)
                    .padding({ left: 12, right: 12 })
                    .fontSize($r('app.float.orca_badge_size'))
                    .backgroundColor($r('app.color.orca_button_secondary_bg'))
                    .fontColor($r('app.color.orca_foreground'))
                    .enabled(!this.itemActionBusy)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                    .onClick(() => {
                      void this.handleCloseItem(entry);
                    })
                }
              }

              if (this.itemReplyUid === entry.item.uid) {
                Row({ space: OrcaSpacing.XS }) {
                  TextInput({
                    text: this.itemReplyDraft,
                    placeholder: t('bots.harmony.groups.replyPlaceholder')
                  })
                    .layoutWeight(1)
                    .height(36)
                    .fontSize($r('app.float.orca_meta_size'))
                    .backgroundColor($r('app.color.orca_composer_surface'))
                    .borderRadius(18)
                    .padding({ left: 12, right: 12 })
                    .onChange((v: string) => {
                      this.itemReplyDraft = v;
                    })
                  Button(t('bots.harmony.groups.send'), { type: ButtonType.Capsule })
                    .height(36)
                    .fontSize($r('app.float.orca_badge_size'))
                    .backgroundColor($r('app.color.orca_button_primary_bg'))
                    .fontColor($r('app.color.orca_button_primary_fg'))
                    .enabled(!this.itemActionBusy && this.itemReplyDraft.trim().length > 0)
                    .onClick(() => {
                      void this.handleReplyItem(entry);
                    })
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(OrcaSpacing.MD)
            .borderRadius(OrcaRadius.CARD)
            .backgroundColor($r('app.color.orca_card'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .attributeModifier(entry.item.needsYou ? orcaStatusGlow('needs_you') : orcaPointLight('card'))
            .alignItems(HorizontalAlign.Start)
          }, (entry: BotGroupOwnedItem) => `${entry.botId}:${entry.item.uid}:${entry.item.updatedAt}`)
        }
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.MD,
        right: OrcaSpacing.MD,
        top: OrcaSpacing.SM,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp) + OrcaSpacing.LG
      })
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  private membersTabView() {
    Scroll() {
      Column({ space: OrcaSpacing.MD }) {
        OrcaGroupedCard() {
          Column({ space: OrcaSpacing.SM }) {
            OrcaTextField({
              label: t('bots.harmony.groups.groupName'),
              placeholder: t('bots.harmony.groups.groupName'),
              value: this.editingName,
              maxLength: 60,
              onChange: (val: string) => {
                this.editingName = val;
              }
            })

            Text(t('bots.harmony.groups.replyMode'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
            }) {
              OrcaFilterChip({
                label: t('bots.harmony.groups.allBotsReply'),
                selected: this.editingReplyMode === 'all',
                onTap: () => {
                  this.editingReplyMode = 'all';
                }
              })
              OrcaFilterChip({
                label: t('bots.harmony.groups.mentionsOnly'),
                selected: this.editingReplyMode === 'mentions',
                onTap: () => {
                  this.editingReplyMode = 'mentions';
                }
              })
            }
          }
          .width('100%')
          .padding(OrcaSpacing.MD)
          .alignItems(HorizontalAlign.Start)
        }

        OrcaGroupedCard() {
          Column({ space: OrcaSpacing.SM }) {
            Text(t('bots.harmony.groups.members'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            ForEach(this.botsOnHost(), (bot: HomeRow) => {
              Row({ space: OrcaSpacing.SM }) {
                BotAvatarView({
                  mascot: bot.mascot ?? '',
                  avatarColor: bot.avatarColor ?? '',
                  avatarUri: bot.avatarUri ?? '',
                  avatarText: bot.avatarText ?? bot.title,
                  avatarSize: 32
                })
                Text(bot.title)
                  .fontSize($r('app.float.orca_body_size'))
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                Checkbox()
                  .select(this.editingMemberIds.includes(bot.botId ?? ''))
                  .selectedColor($r('app.color.orca_blue'))
                  .onChange(() => {
                    if (bot.botId) {
                      this.toggleEditingMember(bot.botId);
                    }
                  })
              }
              .width('100%')
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
              .borderRadius(OrcaRadius.CONTROL)
              .alignItems(VerticalAlign.Center)
              .attributeModifier(orcaPointLight('row'))
              .onClick(() => {
                if (bot.botId) {
                  this.toggleEditingMember(bot.botId);
                }
              })
            }, (bot: HomeRow) => `${bot.botId ?? bot.key ?? bot.title}:${this.editingMemberIds.includes(bot.botId ?? '') ? 1 : 0}`)
          }
          .width('100%')
          .padding(OrcaSpacing.MD)
          .alignItems(HorizontalAlign.Start)
        }

        OrcaPrimaryButton({
          label: this.savingMembers
            ? t('bots.harmony.groups.saving')
            : t('bots.harmony.groups.saveChanges'),
          isEnabled: !this.savingMembers && this.editingName.trim().length > 0 && this.editingMemberIds.length > 0,
          loading: this.savingMembers,
          onTap: () => {
            void this.handleSaveMembers();
          }
        })

        OrcaPrimaryButton({
          label: this.deleting
            ? t('bots.harmony.groups.deleting')
            : t('bots.harmony.groups.deleteGroup'),
          destructive: true,
          isEnabled: !this.deleting,
          loading: this.deleting,
          onTap: () => {
            this.confirmDeleteGroup();
          }
        })
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: OrcaSpacing.SM,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp) + OrcaSpacing.LG
      })
    }
    .layoutWeight(1)
    .width('100%')
  }

  build() {
    Column() {
      Column() {
        OrcaSheetHeader({
          title: this.group.name || t('bots.harmony.groups.sectionTitle'),
          cancelLabel: t('common.close'),
          actionLabel: this.activeTab === 'chat'
            ? t('bots.harmony.groups.refresh')
            : '',
          actionEnabled: !this.loadingChat,
          onCancel: () => this.onClose(),
          onAction: () => {
            void this.loadRoom(false);
          }
        })

        Row({ space: OrcaSpacing.XSM }) {
          OrcaFilterChip({
            label: t('bots.harmony.groups.chatTab'),
            selected: this.activeTab === 'chat',
            onTap: () => {
              this.activeTab = 'chat';
            }
          })
          OrcaFilterChip({
            label: t('bots.harmony.groups.itemsTab', { 'count': this.items.length }),
            selected: this.activeTab === 'items',
            onTap: () => {
              this.activeTab = 'items';
              void this.loadItems();
            }
          })
          OrcaFilterChip({
            label: t('bots.harmony.groups.membersTab', { 'count': this.group.members.length }),
            selected: this.activeTab === 'members',
            onTap: () => {
              this.activeTab = 'members';
              this.syncMemberEditor();
            }
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, bottom: OrcaSpacing.SM })
      }
      .width('100%')
      .attributeModifier(orcaImmersiveSurface('bar', false))

      if (this.activeTab === 'chat') {
        this.chatTabView()
      } else if (this.activeTab === 'items') {
        this.itemsTabView()
      } else {
        this.membersTabView()
      }
    }
    .width('100%')
    .height('100%')
  }
}
