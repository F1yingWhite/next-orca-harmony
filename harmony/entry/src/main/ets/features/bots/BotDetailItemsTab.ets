import { util } from '@kit.ArkTS';
import {
  BOTS_ITEM_REASSIGN_CAPABILITY,
  botItemQuestionSummary,
  BotItemReassignAssignee,
  computeBotSnoozeUntil,
  filterOpenBotItems,
  isClosedBotItemStatus,
  isSnoozedBotItem,
  loadBotItemsPage,
  reassignBotItem
} from '../../application/bot-management-service';
import { getHarmonyLocale, I18nParams, t } from '../../i18n/harmony-i18n';
import { BotItemEntry, HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { SystemKitsFacade } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { getActiveAppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import {
  horizontalInset,
  OrcaFeedback,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView, EmptyStateView } from '../../ui/StatusViews';
import { BotItemStatusPill } from './BotItemStatusPill';
import { BotVoiceDictationController } from './bot-voice-dictation';

@ComponentV2
export struct BotDetailItemsTab {
  @Param items: BotItemEntry[] = [];
  @Param itemsSupported: boolean = true;
  @Param actionBusy: boolean = false;
  @Param botRow: HomeRow | null = null;
  @Param botMascot: string = '';
  @Param botAvatarColor: string = '';
  @Param windowBreakpoint: BreakpointType = 'sm';
  @Param kits: SystemKitsFacade | null = null;
  @Param keepScreenOn: boolean = false;

  @Event onOpenHomeChat: () => void = () => {};
  @Event onOpenLinkedChat: (chatId: string) => void = () => {};
  @Event onItemAction: (
    item: BotItemEntry,
    action: string,
    reply?: string,
    requestId?: string,
    until?: number
  ) => Promise<boolean> = async () => false;
  @Event onDictationError: (message: string) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private readonly dictation: BotVoiceDictationController = new BotVoiceDictationController();
  @Local private showClosedItems: boolean = false;
  @Local private replyingItemUid: string = '';
  @Local private replyDraft: string = '';
  @Local private isDictating: boolean = false;
  @Local private extraClosedItems: BotItemEntry[] = [];
  @Local private nextClosedCursor: string = '';
  @Local private loadingMoreClosed: boolean = false;
  @Local private closedCursorProbed: boolean = false;
  @Local private reassignBusyUid: string = '';
  private lastBotId: string = '';
  private pendingRequestKey: string = '';
  private pendingRequestId: string = '';

  aboutToAppear(): void {
    this.lastBotId = this.resolvedBotId();
  }

  aboutToDisappear(): void {
    void this.dictation.stop(this.kits, this.keepScreenOn);
  }

  @Monitor('botRow')
  private onBotRowChanged(): void {
    const nextId = this.resolvedBotId();
    if (nextId !== this.lastBotId) {
      this.lastBotId = nextId;
      this.extraClosedItems = [];
      this.nextClosedCursor = '';
      this.loadingMoreClosed = false;
      this.closedCursorProbed = false;
      this.reassignBusyUid = '';
    }
  }

  private resolvedHostId(): string {
    const store = getActiveAppStore();
    return this.botRow?.hostId || store?.activeBotHostId || store?.currentHost?.id || '';
  }

  private resolvedBotId(): string {
    const store = getActiveAppStore();
    return this.botRow?.botId || store?.activeBotId || '';
  }

  private resolveBotClient(): DirectTransport | null {
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    if (!store || !store.service || !hostId || !store.connectedIds.includes(hostId)) {
      return null;
    }
    const execHost = this.botRow?.executionHostId || store.botDetailStore.activeBotExecutionHost || '';
    return store.service.clientForExecutionHost(hostId, execHost);
  }

  private hostSupportsReassign(): boolean {
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    if (!store || !store.service || !hostId || !store.connectedIds.includes(hostId)) {
      return false;
    }
    const caps = store.service.capabilities.get(hostId) ?? [];
    return caps.length === 0 || caps.includes(BOTS_ITEM_REASSIGN_CAPABILITY);
  }

  private peerBotsForReassign(): HomeRow[] {
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    const currentBotId = this.resolvedBotId();
    if (!store || !hostId) {
      return [];
    }
    const bots = store.hostBotsByHost.get(hostId) ?? [];
    const seen = new Set<string>();
    const out: HomeRow[] = [];
    for (let i = 0; i < bots.length; i++) {
      const b = bots[i];
      if (!b.botId || b.botId === currentBotId || seen.has(b.botId)) {
        continue;
      }
      seen.add(b.botId);
      out.push(b);
    }
    return out;
  }

  private async probeClosedCursorIfNeeded(): Promise<void> {
    if (this.closedCursorProbed || this.loadingMoreClosed) {
      return;
    }
    const client = this.resolveBotClient();
    const botId = this.resolvedBotId();
    if (!client || !botId) {
      return;
    }
    this.closedCursorProbed = true;
    try {
      const page = await loadBotItemsPage(client, botId);
      if (this.resolvedBotId() !== botId) {
        return;
      }
      this.nextClosedCursor = page.nextClosedCursor;
    } catch {
      // Non-fatal pagination probe
    }
  }

  private async loadMoreClosedItems(): Promise<void> {
    if (this.loadingMoreClosed || !this.nextClosedCursor) {
      return;
    }
    const client = this.resolveBotClient();
    const botId = this.resolvedBotId();
    if (!client || !botId) {
      return;
    }
    this.loadingMoreClosed = true;
    systemKits.haptics.impact('selection');
    try {
      const page = await loadBotItemsPage(client, botId, this.nextClosedCursor, true);
      if (this.resolvedBotId() !== botId) {
        return;
      }
      const existingUids = new Set<string>();
      for (let i = 0; i < this.items.length; i++) {
        existingUids.add(this.items[i].uid);
      }
      for (let i = 0; i < this.extraClosedItems.length; i++) {
        existingUids.add(this.extraClosedItems[i].uid);
      }
      const additions: BotItemEntry[] = [];
      for (let i = 0; i < page.items.length; i++) {
        const entry = page.items[i];
        if (!existingUids.has(entry.uid)) {
          existingUids.add(entry.uid);
          additions.push(entry);
        }
      }
      if (additions.length > 0) {
        this.extraClosedItems = this.extraClosedItems.concat(additions);
      }
      this.nextClosedCursor = page.nextClosedCursor;
    } catch (err) {
      const store = getActiveAppStore();
      store?.setBanner((err as Error)?.message || (this.isZhLocale() ? '加载更多失败' : 'Failed to load more items'), true);
    } finally {
      this.loadingMoreClosed = false;
    }
  }

  private async handleReassignItem(
    item: BotItemEntry,
    assignee: BotItemReassignAssignee,
    targetLabel: string
  ): Promise<void> {
    const client = this.resolveBotClient();
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    const botId = this.resolvedBotId();
    if (!client || !botId || this.reassignBusyUid.length > 0) {
      return;
    }
    this.reassignBusyUid = item.uid;
    systemKits.haptics.impact('light');
    try {
      await reassignBotItem(client, botId, item.uid, assignee);
      store?.kits?.haptics.notify('success');
      store?.setBanner(
        this.isZhLocale() ? `已转派给 ${targetLabel}` : `Reassigned to ${targetLabel}`,
        false
      );
      if (store && hostId) {
        await store.loadBotDetail(hostId, botId, true);
      }
    } catch (err) {
      store?.setBanner((err as Error)?.message || (this.isZhLocale() ? '转派失败' : 'Reassign failed'), true);
    } finally {
      this.reassignBusyUid = '';
    }
  }

  private supportsDictation(): boolean {
    return this.dictation.isAvailable(this.kits);
  }

  private handleToggleDictation(): void {
    systemKits.haptics.impact('selection');
    void this.dictation.toggle(this.kits, this.keepScreenOn, {
      getBaseDraft: () => this.replyDraft,
      onDraftChange: (nextText: string) => {
        this.replyDraft = nextText;
      },
      onListeningChange: (listening: boolean) => {
        this.isDictating = listening;
      },
      onError: (message: string) => {
        this.onDictationError(message);
      }
    });
  }

  private stopDictationIfActive(): void {
    if (this.isDictating || this.dictation.isListening()) {
      void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
        this.isDictating = listening;
      });
    }
  }

  @Computed
  private get activeItems(): BotItemEntry[] {
    const active = filterOpenBotItems(this.items);
    active.sort((a: BotItemEntry, b: BotItemEntry) => {
      const aNeed = a.needsYou || a.status === 'needs_you' ? 1 : 0;
      const bNeed = b.needsYou || b.status === 'needs_you' ? 1 : 0;
      if (bNeed !== aNeed) {
        return bNeed - aNeed;
      }
      return b.updatedAt - a.updatedAt;
    });
    return active;
  }

  @Computed
  private get closedItems(): BotItemEntry[] {
    const activeIds: string[] = this.activeItems.map((item: BotItemEntry) => item.uid);
    const seen = new Set<string>(activeIds);
    const closed: BotItemEntry[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const entry = this.items[i];
      if (!seen.has(entry.uid)) {
        seen.add(entry.uid);
        closed.push(entry);
      }
    }
    for (let i = 0; i < this.extraClosedItems.length; i++) {
      const entry = this.extraClosedItems[i];
      if (!seen.has(entry.uid)) {
        seen.add(entry.uid);
        closed.push(entry);
      }
    }
    return closed;
  }

  @Computed
  private get displayedItems(): BotItemEntry[] {
    if (!this.showClosedItems) {
      return this.activeItems;
    }
    return this.activeItems.concat(this.closedItems);
  }

  private showClosedLabel(): string {
    const p: I18nParams = {};
    p['count'] = this.closedItems.length;
    return t('bots.harmony.detailScreen.showClosedCount', p);
  }

  private waitingOnText(wait: string): string {
    const p: I18nParams = {};
    p['wait'] = wait;
    return t('bots.harmony.detailScreen.waitingOnPrefix', p);
  }

  private stableRequestIdFor(itemUid: string, questionId: string, replyText: string): string {
    const key = `${itemUid}|${questionId}|${replyText}`;
    if (this.pendingRequestKey !== key || !this.pendingRequestId) {
      this.pendingRequestKey = key;
      this.pendingRequestId = util.generateRandomUUID();
    }
    return this.pendingRequestId;
  }

  private async triggerAction(item: BotItemEntry, action: string, reply?: string, until?: number): Promise<void> {
    this.stopDictationIfActive();
    const requestId = action === 'reply'
      ? this.stableRequestIdFor(item.uid, item.question?.eventId ?? '', (reply ?? '').trim())
      : undefined;
    const ok = await this.onItemAction(item, action, reply, requestId, until);
    if (ok) {
      this.pendingRequestKey = '';
      this.pendingRequestId = '';
      if (this.replyingItemUid === item.uid) {
        this.replyingItemUid = '';
        this.replyDraft = '';
      }
    }
  }

  private isZhLocale(): boolean {
    return getHarmonyLocale().toLowerCase().startsWith('zh');
  }

  @Builder
  private reassignItemMenu(item: BotItemEntry) {
    Menu() {
      MenuItem({ content: this.isZhLocale() ? '转派给我（负责人）' : 'Me (Owner)' })
        .enabled(!this.actionBusy && this.reassignBusyUid.length === 0)
        .onClick(() => {
          const target: BotItemReassignAssignee = { kind: 'owner' };
          void this.handleReassignItem(item, target, this.isZhLocale() ? '我' : 'Owner');
        })
      ForEach(this.peerBotsForReassign(), (peer: HomeRow) => {
        MenuItem({ content: peer.title || peer.botId || 'Bot' })
          .enabled(!this.actionBusy && this.reassignBusyUid.length === 0)
          .onClick(() => {
            const target: BotItemReassignAssignee = { kind: 'bot', botId: peer.botId ?? '' };
            void this.handleReassignItem(item, target, peer.title || peer.botId || 'Bot');
          })
      }, (peer: HomeRow) => peer.botId || peer.title)
    }
  }

  @Builder
  private snoozePresetsMenu(item: BotItemEntry) {
    Menu() {
      MenuItem({ content: t('bots.harmony.status.snooze1h') })
        .enabled(!this.actionBusy)
        .onClick(() => {
          void this.triggerAction(item, 'snooze', undefined, computeBotSnoozeUntil('1h'));
        })
      MenuItem({ content: this.isZhLocale() ? '明天上午 9:00' : 'Tomorrow 9:00 AM' })
        .enabled(!this.actionBusy)
        .onClick(() => {
          void this.triggerAction(item, 'snooze', undefined, computeBotSnoozeUntil('tomorrow'));
        })
      MenuItem({ content: this.isZhLocale() ? '下周一 9:00' : 'Next Monday 9:00 AM' })
        .enabled(!this.actionBusy)
        .onClick(() => {
          void this.triggerAction(item, 'snooze', undefined, computeBotSnoozeUntil('next-week'));
        })
    }
  }

  build() {
    Scroll() {
      Column({ space: OrcaSpacing.MD }) {
        OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
          Row({ space: OrcaSpacing.MD }) {
            BotAvatarView({
              avatarUri: this.botRow?.avatarUri ?? '',
              mascot: this.botMascot || this.botRow?.mascot || '',
              avatarColor: this.botAvatarColor || this.botRow?.avatarColor || '',
              avatarText: this.botRow?.avatarText ?? '',
              avatarSize: 36
            })
            Column({ space: OrcaSpacing.XXS }) {
              Text(t('bots.harmony.detailScreen.openBotChat'))
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
              Text(t('bots.harmony.detailScreen.openBotChatSub'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityGroup(true)
          .accessibilityText(t('bots.harmony.detailScreen.openBotChat'))
          .onClick(() => this.onOpenHomeChat())
        }

        if (!this.itemsSupported) {
          EmptyStateView({
            title: t('bots.harmony.itemsSheet.unsupportedTitle'),
            subtitle: t('bots.harmony.detailScreen.itemsUnsupportedSub')
          })
        } else if (this.displayedItems.length === 0) {
          EmptyStateView({
            title: t('bots.harmony.detailScreen.noOpenItemsTitle'),
            subtitle: t('bots.harmony.detailScreen.noOpenItemsSub')
          })
          if (this.closedItems.length > 0) {
            OrcaFilterChip({
              label: this.showClosedLabel(),
              selected: false,
              chipHeight: 36,
              onTap: () => {
                this.showClosedItems = true;
                void this.probeClosedCursorIfNeeded();
              }
            })
          }
        } else {
          if (this.closedItems.length > 0) {
            Row() {
              OrcaFilterChip({
                label: this.showClosedItems
                  ? t('bots.harmony.detailScreen.activeOnly')
                  : this.showClosedLabel(),
                selected: this.showClosedItems,
                chipHeight: 34,
                onTap: () => {
                  const next = !this.showClosedItems;
                  this.showClosedItems = next;
                  if (next) {
                    void this.probeClosedCursorIfNeeded();
                  }
                }
              })
            }
            .width('100%')
          }

          ForEach(this.displayedItems, (item: BotItemEntry) => {
            Column({ space: 10 }) {
              Row({ space: OrcaSpacing.SM }) {
                BotItemStatusPill({ item: item })
                if (item.assigneeName && item.assigneeName.trim().length > 0) {
                  Text(item.assigneeName)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 2, bottom: 2 })
                    .backgroundColor($r('app.color.orca_accent'))
                    .borderRadius(OrcaRadius.PILL)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 110 })
                }
                Blank()
                if (item.age) {
                  Text(item.age)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                if (!isClosedBotItemStatus(item.status) && this.hostSupportsReassign()) {
                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.person_2'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_muted')])
                  }
                  .width(28)
                  .height(28)
                  .padding(0)
                  .backgroundColor($r('app.color.orca_accent'))
                  .enabled(!this.actionBusy && this.reassignBusyUid.length === 0)
                  .opacity(this.reassignBusyUid === item.uid ? 0.5 : 1)
                  .responseRegion({ x: -8, y: -8, width: 44, height: 44 })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                  .accessibilityText(this.isZhLocale() ? '转派任务' : 'Reassign item')
                  .bindMenu(this.reassignItemMenu(item))
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(item.title || t('bots.harmony.detailScreen.pendingItemFallback'))
                .width('100%')
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))

              if ((item.needsYou || item.status === 'needs_you') && botItemQuestionSummary(item).length > 0) {
                Text(botItemQuestionSummary(item))
                  .width('100%')
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight($r('app.float.orca_rowsubtitle_line'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_question_text'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (item.wait && item.wait.trim().length > 0) {
                Text(this.waitingOnText(item.wait))
                  .width('100%')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (item.description) {
                Text(item.description)
                  .width('100%')
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight($r('app.float.orca_rowsubtitle_line'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (!isClosedBotItemStatus(item.status)) {
                Row({ space: OrcaSpacing.SM }) {
                  Button(t('bots.harmony.status.done'), { type: ButtonType.Capsule })
                    .layoutWeight(1)
                    .height(OrcaTouch.COMPACT_CHIP)
                    .padding({ left: 10, right: 10 })
                    .fontSize($r('app.float.orca_buttoncompact_size'))
                    .fontWeight(FontWeight.Medium)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .fontColor($r('app.color.orca_button_primary_fg'))
                    .backgroundColor($r('app.color.orca_merge_green'))
                    .enabled(!this.actionBusy)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                    .onClick(() => {
                      void this.triggerAction(item, 'done');
                    })

                  Column() {
                    if (isSnoozedBotItem(item)) {
                      OrcaSecondaryButton({
                        label: t('bots.harmony.status.unsnooze'),
                        buttonHeight: OrcaTouch.COMPACT_CHIP,
                        horizontalPadding: 10,
                        isEnabled: !this.actionBusy,
                        onTap: () => {
                          void this.triggerAction(item, 'unsnooze');
                        }
                      })
                    } else {
                      Button(t('bots.harmony.status.snooze1h'), { type: ButtonType.Capsule })
                        .width('100%')
                        .height(OrcaTouch.COMPACT_CHIP)
                        .padding({ left: 10, right: 10 })
                        .fontSize($r('app.float.orca_buttoncompact_size'))
                        .fontWeight(FontWeight.Medium)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                        .fontColor($r('app.color.orca_button_secondary_fg'))
                        .backgroundColor($r('app.color.orca_button_secondary_bg'))
                        .enabled(!this.actionBusy)
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                        .bindMenu(this.snoozePresetsMenu(item))
                    }
                  }
                  .layoutWeight(1)

                  Column() {
                    OrcaSecondaryButton({
                      label: t('bots.harmony.detailScreen.reply'),
                      buttonHeight: OrcaTouch.COMPACT_CHIP,
                      horizontalPadding: 10,
                      isEnabled: !this.actionBusy,
                      onTap: () => {
                        this.stopDictationIfActive();
                        this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                          if (this.replyingItemUid === item.uid) {
                            this.replyingItemUid = '';
                          } else {
                            this.replyingItemUid = item.uid;
                            this.replyDraft = '';
                            this.pendingRequestKey = '';
                            this.pendingRequestId = '';
                          }
                        });
                      }
                    })
                  }
                  .layoutWeight(1)
                }
                .width('100%')
              }

              if (!isClosedBotItemStatus(item.status) && this.replyingItemUid === item.uid) {
                Row({ space: OrcaSpacing.SM }) {
                  Column() {
                    OrcaTextField({
                      value: this.replyDraft,
                      placeholder: this.isDictating
                        ? t('bots.harmony.itemDetail.listeningPlaceholder')
                        : t('bots.harmony.detailScreen.typeReply'),
                      fieldHeight: OrcaTouch.ICON_BUTTON,
                      fieldRadius: OrcaRadius.SURFACE,
                      fieldBg: $r('app.color.orca_accent'),
                      onChange: (val: string) => {
                        this.replyDraft = val;
                      },
                      onSubmit: () => {
                        if (this.replyDraft.trim().length > 0 && !this.actionBusy) {
                          void this.triggerAction(item, 'reply', this.replyDraft.trim());
                        }
                      }
                    })
                  }
                  .layoutWeight(1)

                  if (this.supportsDictation()) {
                    Button({ type: ButtonType.Circle }) {
                      Stack({ alignContent: Alignment.Center }) {
                        SymbolGlyph(this.isDictating ? OrcaIcons.VOICE_STOP : OrcaIcons.VOICE)
                          .fontSize(this.isDictating ? OrcaIconSize.SM : OrcaIconSize.LG)
                          .fontColor([
                            this.isDictating
                              ? $r('app.color.orca_on_destructive')
                              : $r('app.color.orca_foreground')
                          ])
                          .symbolEffect(new PulseSymbolEffect(), this.isDictating)
                      }
                      .width('100%')
                      .height('100%')
                    }
                    .width(OrcaTouch.ICON_BUTTON)
                    .height(OrcaTouch.ICON_BUTTON)
                    .padding(0)
                    .backgroundColor(
                      this.isDictating
                        ? $r('app.color.orca_destructive')
                        : $r('app.color.orca_accent')
                    )
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .enabled(!this.actionBusy)
                    .opacity(!this.actionBusy ? 1 : OrcaFeedback.DISABLED_OPACITY)
                    .accessibilityText(
                      this.isDictating
                        ? t('bots.harmony.itemDetail.stopVoiceInput')
                        : t('bots.harmony.itemDetail.voiceInput')
                    )
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                    .onClick(() => {
                      this.handleToggleDictation();
                    })
                  }

                  OrcaPrimaryButton({
                    label: t('bots.harmony.itemDetail.send'),
                    fullWidth: false,
                    buttonHeight: OrcaTouch.ICON_BUTTON,
                    isEnabled: this.replyDraft.trim().length > 0 && !this.actionBusy,
                    onTap: () => {
                      void this.triggerAction(item, 'reply', this.replyDraft.trim());
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }

              if (item.chatId) {
                OrcaSecondaryButton({
                  label: t('bots.harmony.detailScreen.openLinkedChat'),
                  buttonHeight: OrcaTouch.COMPACT_CHIP,
                  onTap: () => {
                    systemKits.haptics.impact('selection');
                    this.onOpenLinkedChat(item.chatId);
                  }
                })
              }
            }
            .width('100%')
            .padding(OrcaSpacing.LG)
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({
              width: item.needsYou ? 1 : 0.5,
              color: item.needsYou ? $r('app.color.orca_question') : $r('app.color.orca_border')
            })
            .attributeModifier(orcaPointLight('card', item.needsYou ? 'needs_you' : 'none'))
          }, (item: BotItemEntry) => `${item.uid}:${item.updatedAt}:${item.status}:${item.assigneeName ?? ''}`)

          if (this.showClosedItems && this.nextClosedCursor.length > 0) {
            Row() {
              OrcaSecondaryButton({
                label: this.loadingMoreClosed
                  ? (this.isZhLocale() ? '正在加载更多已关闭项…' : 'Loading more closed…')
                  : (this.isZhLocale() ? '加载更多已关闭项' : 'Load more closed'),
                buttonHeight: 38,
                isEnabled: !this.loadingMoreClosed,
                onTap: () => {
                  void this.loadMoreClosedItems();
                }
              })
            }
            .width('100%')
            .padding({ top: OrcaSpacing.XS })
          }
        }
      }
      .width('100%')
      .padding({
        left: horizontalInset(this.metrics.windowBreakpoint),
        right: horizontalInset(this.metrics.windowBreakpoint),
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XL)
      })
    }
    .align(Alignment.TopStart)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
    .edgeEffect(EdgeEffect.Spring)
  }
}
