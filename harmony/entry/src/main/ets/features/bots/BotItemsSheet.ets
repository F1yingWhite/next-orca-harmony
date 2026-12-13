import { util } from '@kit.ArkTS';
import {
  BotItemActivityEvent,
  BotItemDetailResult,
  botItemGroupOf,
  botItemQuestionSummary,
  filterOpenBotItems,
  formatBotCountBadge,
  isClosedBotItemStatus,
  readBotItemDetail,
  readBotItemOpenAsk,
  respondToBotItem
} from '../../application/bot-management-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import {
  BotItemDecision,
  BotItemEntry,
  BotItemOpenAsk,
  BOTS_ITEM_COMMENT_SKIPPED_RUNTIME_CAPABILITY,
  HomeRow
} from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaSkeletonCard,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { BotAvatarView, EmptyStateView } from '../../ui/StatusViews';
import { BotItemDetailPane } from './BotItemDetailPane';

@ComponentV2
export struct BotItemsSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param botId: string = '';
  @Param botName: string = '';
  @Param activeBot: HomeRow | null = null;

  @Event onOpenChat: (chatId: string) => void = () => {};
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private selectedItemUid: string = '';
  @Local private selectedItemDetail: BotItemEntry | null = null;
  @Local private detailEvents: BotItemActivityEvent[] = [];
  @Local private detailLoading: boolean = false;
  private detailLoadSeq: number = 0;
  @Local private replyDraft: string = '';
  @Local private hydratedAsks: Record<string, BotItemOpenAsk> = {};
  @Local private hydratingUids: string[] = [];
  @Local private busyItemUid: string = '';

  @Computed
  private get trackedBotItems(): BotItemEntry[] {
    return this.store.botDetailItems;
  }

  aboutToAppear(): void {
    this.hydrateOpenNeedsYouAsks();
  }

  @Monitor('trackedBotItems', 'rev')
  private onItemsChanged(): void {
    if (this.selectedItemUid) {
      const refreshed = this.allOrderedItems.find((it: BotItemEntry) => it.uid === this.selectedItemUid) ?? null;
      this.selectedItemDetail = refreshed;
      if (!refreshed) {
        this.selectedItemUid = '';
      }
    }
  }

  @Computed
  private get activeItems(): BotItemEntry[] {
    const open = filterOpenBotItems(this.store.botDetailItems);
    open.sort((a: BotItemEntry, b: BotItemEntry) => {
      const aNeed = botItemGroupOf(a) === 'needs_you' ? 1 : 0;
      const bNeed = botItemGroupOf(b) === 'needs_you' ? 1 : 0;
      if (bNeed !== aNeed) {
        return bNeed - aNeed;
      }
      const aWorking = botItemGroupOf(a) === 'working' ? 1 : 0;
      const bWorking = botItemGroupOf(b) === 'working' ? 1 : 0;
      if (bWorking !== aWorking) {
        return bWorking - aWorking;
      }
      return b.updatedAt - a.updatedAt;
    });
    return open;
  }

  @Computed
  private get needsYouItems(): BotItemEntry[] {
    return this.activeItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'needs_you');
  }

  @Computed
  private get inProgressItems(): BotItemEntry[] {
    return this.activeItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'working');
  }

  @Computed
  private get waitingItems(): BotItemEntry[] {
    return this.activeItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'waiting');
  }

  @Computed
  private get plannedItems(): BotItemEntry[] {
    return this.activeItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'planned');
  }

  @Computed
  private get snoozedItems(): BotItemEntry[] {
    return this.activeItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'snoozed');
  }

  @Computed
  private get closedItems(): BotItemEntry[] {
    const closed = this.store.botDetailItems.filter((item: BotItemEntry) => botItemGroupOf(item) === 'closed');
    closed.sort((a: BotItemEntry, b: BotItemEntry) => b.updatedAt - a.updatedAt);
    return closed;
  }

  @Computed
  private get allOrderedItems(): BotItemEntry[] {
    return this.needsYouItems
      .concat(this.inProgressItems)
      .concat(this.waitingItems)
      .concat(this.plannedItems)
      .concat(this.snoozedItems)
      .concat(this.closedItems);
  }

  private selectedItemIndex(): number {
    if (!this.selectedItemUid) {
      return -1;
    }
    return this.allOrderedItems.findIndex((it: BotItemEntry) => it.uid === this.selectedItemUid);
  }

  private async loadSelectedItemDetail(uid: string): Promise<void> {
    if (!uid || !this.store.service || !this.hostId) {
      return;
    }
    const seq = ++this.detailLoadSeq;
    this.detailLoading = true;
    try {
      const client = this.store.service.client(this.hostId);
      const detail: BotItemDetailResult | null = await readBotItemDetail(client, uid);
      if (seq !== this.detailLoadSeq || this.selectedItemUid !== uid) {
        return;
      }
      if (detail) {
        this.selectedItemDetail = detail.item;
        this.detailEvents = detail.events;
        if (detail.openAsk) {
          const nextMap: Record<string, BotItemOpenAsk> = {};
          for (const key of Object.keys(this.hydratedAsks)) {
            nextMap[key] = this.hydratedAsks[key];
          }
          nextMap[uid] = detail.openAsk;
          this.hydratedAsks = nextMap;
        }
      }
    } finally {
      if (seq === this.detailLoadSeq) {
        this.detailLoading = false;
      }
    }
  }

  private openItemDetail(item: BotItemEntry): void {
    systemKits.haptics.impact('selection');
    this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
      this.selectedItemUid = item.uid;
      this.selectedItemDetail = item;
      this.detailEvents = [];
      this.replyDraft = '';
    });
    void this.loadSelectedItemDetail(item.uid);
    if (item.needsYou || item.status === 'needs_you') {
      this.hydrateOpenNeedsYouAsks();
    }
  }

  private stepSelectedItem(delta: number): void {
    const ordered = this.allOrderedItems;
    const idx = this.selectedItemIndex();
    if (idx < 0 || ordered.length <= 1) {
      return;
    }
    const nextIdx = idx + delta;
    if (nextIdx < 0 || nextIdx >= ordered.length) {
      return;
    }
    const nextItem = ordered[nextIdx];
    systemKits.haptics.impact('selection');
    this.selectedItemUid = nextItem.uid;
    this.selectedItemDetail = nextItem;
    this.detailEvents = [];
    this.replyDraft = '';
    void this.loadSelectedItemDetail(nextItem.uid);
    if (nextItem.needsYou || nextItem.status === 'needs_you') {
      this.hydrateOpenNeedsYouAsks();
    }
  }

  private hydrateOpenNeedsYouAsks(): void {
    if (!this.store.service || !this.hostId) {
      return;
    }
    const client = this.store.service.client(this.hostId);
    for (const item of this.needsYouItems) {
      if (item.question && item.question.decisions.length > 0) {
        continue;
      }
      if (this.hydratedAsks[item.uid] || this.hydratingUids.includes(item.uid)) {
        continue;
      }
      this.hydratingUids = this.hydratingUids.concat(item.uid);
      void readBotItemOpenAsk(client, item.uid, this.botId || undefined)
        .then((ask: BotItemOpenAsk | null) => {
          if (ask) {
            const nextMap: Record<string, BotItemOpenAsk> = {};
            for (const key of Object.keys(this.hydratedAsks)) {
              nextMap[key] = this.hydratedAsks[key];
            }
            nextMap[item.uid] = ask;
            this.hydratedAsks = nextMap;
          }
        })
        .catch(() => {
          // Non-fatal ask hydration failure
        });
    }
  }

  private itemDecision(item: BotItemEntry): BotItemDecision | null {
    const hydrated = this.hydratedAsks[item.uid];
    if (hydrated && hydrated.decisions.length > 0) {
      return hydrated.decisions[0];
    }
    if (item.question && item.question.decisions.length > 0) {
      return item.question.decisions[0];
    }
    return null;
  }

  private itemAskQuestionId(item: BotItemEntry): string {
    const hydrated = this.hydratedAsks[item.uid];
    if (hydrated?.askId) {
      return hydrated.askId;
    }
    return item.question?.eventId ?? '';
  }

  private openItemsCountText(): string {
    const p: I18nParams = {};
    p['count'] = this.activeItems.length;
    const countLabel = t('bots.harmony.itemsSheet.openCount', p);
    return this.botName ? `${this.botName} · ${countLabel}` : countLabel;
  }

  private itemOpenAsk(item: BotItemEntry): BotItemOpenAsk | null {
    return this.hydratedAsks[item.uid] ?? null;
  }

  private hostCanSkipAsk(): boolean {
    if (!this.hostId || !this.store.service) {
      return false;
    }
    const caps = this.store.service.capabilities.get(this.hostId) ?? [];
    return caps.includes(BOTS_ITEM_COMMENT_SKIPPED_RUNTIME_CAPABILITY);
  }

  private async runItemAction(
    item: BotItemEntry,
    action: string,
    replyText?: string,
    questionId?: string,
    skipped?: number[]
  ): Promise<void> {
    if (this.busyItemUid || this.store.botActionBusy || !this.hostId) {
      return;
    }
    systemKits.haptics.impact('medium');
    this.busyItemUid = item.uid;
    try {
      if (action === 'reply' && questionId && this.store.service) {
        const client = this.store.service.client(this.hostId);
        const freshAsk = await readBotItemOpenAsk(client, item.uid, this.botId || undefined).catch(() => null);
        if (freshAsk && freshAsk.askId && freshAsk.askId !== questionId) {
          this.store.setBanner(t('bots.harmony.itemsSheet.questionUpdated'), true);
          await this.store.loadBotDetail(this.hostId, this.botId);
          return;
        }
        await respondToBotItem(client, item.uid, 'reply', replyText, {
          questionId: questionId,
          requestId: util.generateRandomUUID(),
          othersLastEventId: item.othersLastEventId || undefined,
          skipped: skipped && skipped.length > 0 && this.hostCanSkipAsk() ? skipped : undefined
        });
        systemKits.haptics.notify('success');
        await this.store.loadBotDetail(this.hostId, this.botId);
        void this.store.loadFeedBots(this.hostId);
      } else {
        await this.store.respondBotItem(
          this.hostId,
          this.botId,
          item.uid,
          action,
          replyText,
          action === 'snooze' ? { othersLastEventId: item.othersLastEventId || undefined } : undefined
        );
      }
      this.replyDraft = '';
      this.hydrateOpenNeedsYouAsks();
      if (this.selectedItemUid === item.uid) {
        void this.loadSelectedItemDetail(item.uid);
      }
    } catch (error) {
      this.store.setBanner((error as Error).message, true);
    } finally {
      this.busyItemUid = '';
    }
  }

  private sectionTitleForKey(sectionKey: string): string {
    if (sectionKey === 'need') {
      return t('bots.harmony.itemsSheet.sectionNeedsYou');
    }
    if (sectionKey === 'progress') {
      return t('bots.harmony.itemsSheet.sectionInProgress');
    }
    if (sectionKey === 'waiting') {
      return t('bots.harmony.itemsSheet.sectionWaiting');
    }
    if (sectionKey === 'planned') {
      return t('bots.harmony.itemsSheet.sectionPlanned');
    }
    if (sectionKey === 'snoozed') {
      return t('bots.harmony.itemsSheet.sectionSnoozed');
    }
    return t('bots.harmony.itemsSheet.sectionClosed');
  }

  private sectionItemsForKey(sectionKey: string): BotItemEntry[] {
    if (sectionKey === 'need') {
      return this.needsYouItems;
    }
    if (sectionKey === 'progress') {
      return this.inProgressItems;
    }
    if (sectionKey === 'waiting') {
      return this.waitingItems;
    }
    if (sectionKey === 'planned') {
      return this.plannedItems;
    }
    if (sectionKey === 'snoozed') {
      return this.snoozedItems;
    }
    return this.closedItems;
  }

  private isSectionHighlighted(sectionKey: string): boolean {
    return sectionKey === 'need' && this.needsYouItems.length > 0;
  }

  @Builder
  private sectionHeader(sectionKey: string) {
    Row({ space: OrcaSpacing.XSM }) {
      Text(this.sectionTitleForKey(sectionKey))
        .fontSize($r('app.float.orca_sectionheader_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.isSectionHighlighted(sectionKey) ? $r('app.color.orca_question_text') : $r('app.color.orca_muted'))
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .layoutWeight(1)
      OrcaStatusPill({
        label: formatBotCountBadge(this.sectionItemsForKey(sectionKey).length),
        tone: this.isSectionHighlighted(sectionKey) ? 'question' : 'muted',
        solid: this.isSectionHighlighted(sectionKey)
      })
    }
    .width('100%')
    .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XXS })
  }

  @Builder
  private itemLeadingStatusGlyph(item: BotItemEntry) {
    if (item.status === 'done') {
      SymbolGlyph($r('sys.symbol.checkmark_circle'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_merge_green')])
    } else if (isClosedBotItemStatus(item.status)) {
      SymbolGlyph($r('sys.symbol.nosign'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_muted')])
    } else if (botItemGroupOf(item) === 'snoozed') {
      SymbolGlyph($r('sys.symbol.moon'))
        .fontSize(OrcaIconSize.SM)
        .fontColor([$r('app.color.orca_muted')])
    } else if (botItemGroupOf(item) === 'needs_you') {
      Row()
        .width(10)
        .height(10)
        .borderRadius(99)
        .backgroundColor($r('app.color.orca_question'))
    } else if (botItemGroupOf(item) === 'working') {
      SymbolGlyph($r('sys.symbol.circle_righthalf_inset_filled'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_working')])
    } else if (botItemGroupOf(item) === 'waiting') {
      SymbolGlyph($r('sys.symbol.minus_circle_fill'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_muted')])
    } else {
      SymbolGlyph($r('sys.symbol.circle_dashed'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_muted')])
    }
  }

  private rowSubtitleText(sectionKey: string, item: BotItemEntry): string {
    if (sectionKey === 'need') {
      return botItemQuestionSummary(item, this.itemOpenAsk(item));
    }
    if (sectionKey === 'waiting') {
      return (item.wait ?? '').trim();
    }
    return '';
  }

  @Builder
  private titleOnlySectionCard(sectionKey: string) {
    OrcaGroupedCard() {
      ForEach(this.sectionItemsForKey(sectionKey), (item: BotItemEntry, idx: number) => {
        if (idx > 0) {
          Divider()
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)
            .margin({ left: 44 })
        }
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            this.itemLeadingStatusGlyph(item)
          }
          .width(20)
          .height(20)
          .margin({ top: this.rowSubtitleText(sectionKey, item).length > 0 ? 2 : 0 })

          Column({ space: OrcaSpacing.XXS }) {
            Row({ space: OrcaSpacing.XSM }) {
              if (item.number > 0) {
                Text(`#${item.number}`)
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              }

              Text(item.title || t('bots.harmony.itemsSheet.defaultItemTitle'))
                .layoutWeight(1)
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(item.needsYou ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(isClosedBotItemStatus(item.status) ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.rowSubtitleText(sectionKey, item).length > 0) {
              Text(this.rowSubtitleText(sectionKey, item))
                .width('100%')
                .fontSize($r('app.float.orca_rowsubtitle_size'))
                .lineHeight($r('app.float.orca_rowsubtitle_line'))
                .fontColor(sectionKey === 'need' ? $r('app.color.orca_question_text') : $r('app.color.orca_muted'))
                .maxLines(sectionKey === 'need' ? 2 : 1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (item.age) {
            Text(item.age)
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
          }

          SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .constraintSize({ minHeight: 52 })
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 10, bottom: 10 })
        .alignItems(this.rowSubtitleText(sectionKey, item).length > 0 ? VerticalAlign.Top : VerticalAlign.Center)
        .stateStyles({
          normal: { .backgroundColor(Color.Transparent) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityGroup(true)
        .accessibilityText(`${item.number > 0 ? `#${item.number} ` : ''}${item.title}${this.rowSubtitleText(sectionKey, item) ? `, ${this.rowSubtitleText(sectionKey, item)}` : ''}`)
        .onClick(() => this.openItemDetail(item))
      }, (item: BotItemEntry) => `${sectionKey}:${item.uid}:${item.updatedAt}:${item.status}:${item.needsYou ? 1 : 0}:${this.hydratedAsks[item.uid]?.askId ?? ''}`)
    }
  }

  build() {
    Column() {
      if (this.selectedItemDetail !== null) {
        BotItemDetailPane({
          item: this.selectedItemDetail,
          itemIndex: this.selectedItemIndex(),
          totalItems: this.allOrderedItems.length,
          botName: this.botName,
          activeBot: this.activeBot,
          detailEvents: this.detailEvents,
          detailLoading: this.detailLoading,
          decision: this.itemDecision(this.selectedItemDetail),
          openAsk: this.itemOpenAsk(this.selectedItemDetail),
          askQuestionId: this.itemAskQuestionId(this.selectedItemDetail),
          canSkipAsk: this.hostCanSkipAsk(),
          busy: !!this.busyItemUid || this.store.botActionBusy,
          replyDraft: this.replyDraft,
          kits: this.store.kits,
          keepScreenOn: this.store.keepScreenOn,
          onBack: () => {
            this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
              this.selectedItemUid = '';
              this.selectedItemDetail = null;
              this.replyDraft = '';
            });
          },
          onStepItem: (delta: number) => this.stepSelectedItem(delta),
          onClose: () => this.onClose(),
          onOpenChat: (chatId: string) => this.onOpenChat(chatId),
          onRunAction: (action: string, replyText?: string, questionId?: string, skipped?: number[]) => {
            if (this.selectedItemDetail !== null) {
              void this.runItemAction(this.selectedItemDetail, action, replyText, questionId, skipped);
            }
          },
          onReplyDraftChange: (value: string) => {
            this.replyDraft = value;
          },
          onDictationError: (message: string) => {
            this.store.setBanner(message, true);
          }
        })
      } else {
        Row({ space: 10 }) {
          if (this.activeBot) {
            BotAvatarView({
              avatarUri: this.activeBot.avatarUri ?? '',
              mascot: this.activeBot.mascot ?? '',
              avatarColor: this.activeBot.avatarColor ?? '',
              avatarText: this.activeBot.avatarText ?? '',
              avatarSize: 34
            })
          } else {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph(OrcaIcons.ITEMS)
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_blue')])
            }
            .width(34)
            .height(34)
            .borderRadius(OrcaRadius.PILL)
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
          }

          Column({ space: OrcaSpacing.XXS }) {
            Row({ space: OrcaSpacing.XSM }) {
              Text(t('bots.harmony.itemsSheet.title'))
                .fontSize($r('app.float.orca_detailtitle_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
              if (this.needsYouItems.length > 0) {
                OrcaStatusPill({
                  label: formatBotCountBadge(this.needsYouItems.length),
                  tone: 'question',
                  solid: true
                })
              }
            }
            .alignItems(VerticalAlign.Center)

            Text(this.openItemsCountText())
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          OrcaIconButton({
            symbol: $r('sys.symbol.arrow_clockwise'),
            iconSize: OrcaIconSize.LG,
            a11yLabel: t('common.refresh'),
            onTap: () => {
              if (this.hostId && this.botId) {
                void this.store.loadBotDetail(this.hostId, this.botId).then(() => {
                  this.hydrateOpenNeedsYouAsks();
                });
              }
            }
          })

          OrcaIconButton({
            symbol: OrcaIcons.CLOSE,
            iconSize: OrcaIconSize.MD,
            a11yLabel: t('common.close'),
            onTap: () => this.onClose()
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 14, bottom: 10 })

        Scroll() {
          Column({ space: OrcaSpacing.MD }) {
            if (!this.store.botDetailItemsSupported) {
              EmptyStateView({
                title: t('bots.harmony.itemsSheet.unsupportedTitle'),
                subtitle: t('bots.harmony.itemsSheet.unsupportedSubtitle')
              })
            } else if (this.store.botDetailLoading && this.store.botDetailItems.length === 0) {
              OrcaSkeletonCard({ rowCount: 3 })
            } else {
              this.sectionHeader('need')
              if (this.needsYouItems.length === 0) {
                OrcaGroupedCard() {
                  Row({ space: 10 }) {
                    SymbolGlyph($r('sys.symbol.checkmark_circle'))
                      .fontSize(OrcaIconSize.LG)
                      .fontColor([$r('app.color.orca_green')])
                    Text(t('bots.harmony.itemsSheet.nothingNeedsYou'))
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 52 })
                  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                  .alignItems(VerticalAlign.Center)
                }
              } else {
                this.titleOnlySectionCard('need')
              }

              if (this.inProgressItems.length > 0) {
                this.sectionHeader('progress')
                this.titleOnlySectionCard('progress')
              }

              if (this.waitingItems.length > 0) {
                this.sectionHeader('waiting')
                this.titleOnlySectionCard('waiting')
              }

              if (this.plannedItems.length > 0) {
                this.sectionHeader('planned')
                this.titleOnlySectionCard('planned')
              }

              if (this.snoozedItems.length > 0) {
                this.sectionHeader('snoozed')
                this.titleOnlySectionCard('snoozed')
              }

              this.sectionHeader('closed')
              if (this.closedItems.length === 0) {
                OrcaGroupedCard() {
                  Row() {
                    Text(t('bots.harmony.itemsSheet.noClosed'))
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 48 })
                  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
                  .alignItems(VerticalAlign.Center)
                }
              } else {
                this.titleOnlySectionCard('closed')
              }
            }
          }
          .width('100%')
          .padding({
            left: OrcaSpacing.LG,
            right: OrcaSpacing.LG,
            top: OrcaSpacing.XS,
            bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XL)
          })
          .alignItems(HorizontalAlign.Start)
        }
        .align(Alignment.TopStart)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
        .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
  }
}
