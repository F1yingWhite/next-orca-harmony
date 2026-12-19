import { FeedItemModel } from '../../application/feed-action-service';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { FeedCardActionStrip, FeedQuickActionOption } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { isDemoModeEffective, maskDemoHostName, maskDemoText } from '../../state/demo-mode-mask';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard, OrcaSkeletonCard, OrcaTextArea } from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  OrcaRadius,
  OrcaSpacing,
  contentMaxWidth,
  floatingTabBottomClearance,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import {
  EmptyStateView,
  OfflineBanner,
  OrcaPullRefreshIndicator,
  OrcaPullRefreshState,
  SectionHeaderView,
  orcaEmptyRefreshBuilder
} from '../../ui/StatusViews';
import { FeedActionCard, FEED_SUBMIT_MULTI_OPTION_ID, stripMarkdownPreview } from './FeedActionCard';

function feedItemRenderKey(item: FeedItemModel, idx: number): string {
  const stripBusy = item.actionStrip?.busy ? 1 : 0;
  const stripOpts = item.actionStrip?.options.length ?? 0;
  const stripKind = item.actionStrip?.kind ?? '';
  const promptLen = (item.actionStrip?.promptText ?? '').length;
  const contextLen = (item.actionStrip?.contextText ?? '').length;
  return `${item.id}:${idx}:${item.offline ? 1 : 0}:${item.paused ? 1 : 0}:${item.state}:${item.needsYou}:${item.unread ? 1 : 0}:${item.mascot}:${item.avatarUri ? 1 : 0}:${item.row.avatarVersion ?? ''}:${stripKind}:${stripBusy}:${stripOpts}:${promptLen}:${contextLen}:${item.title}`;
}

function feedSectionTitle(section: string): string {
  if (section === 'needs-you') {
    return t('home.feed.needsYourAction');
  }
  if (section === 'running') {
    return t('home.feed.running');
  }
  return t('home.feed.completedUnread');
}

@ComponentV2
struct FeedSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param section: string = 'needs-you';
  @Param fallbackBreakpoint: BreakpointType = 'sm';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get itemCount(): number {
    return this.store.feedItems.filter((item: FeedItemModel) => item.category === this.section).length;
  }

  build() {
    Column() {
      Column() {
        SectionHeaderView({
          title: feedSectionTitle(this.section),
          countText: String(this.itemCount)
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

@ComponentV2
export struct FeedTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param topHeaderInsetVp: number = 0;

  @Local private refreshing: boolean = false;
  private readonly pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  private refreshInFlight: boolean = false;
  @Local private customReplyOpen: boolean = false;
  @Local private customReplyItem: FeedItemModel | null = null;
  @Local private customReplyText: string = '';
  @Local private customReplyBusy: boolean = false;
  @Local private customReplyError: string = '';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  @Computed
  get needsYouItems(): FeedItemModel[] {
    return this.store.feedItems.filter((item: FeedItemModel) => item.category === 'needs-you');
  }

  @Computed
  get runningItems(): FeedItemModel[] {
    return this.store.feedItems.filter((item: FeedItemModel) => item.category === 'running');
  }

  @Computed
  get unreadItems(): FeedItemModel[] {
    return this.store.feedItems.filter((item: FeedItemModel) => item.category === 'unread');
  }

  @Computed
  get hasFeedItems(): boolean {
    return this.needsYouItems.length > 0 || this.runningItems.length > 0 || this.unreadItems.length > 0;
  }

  @Computed
  get hasActiveFilterOrSearch(): boolean {
    return this.store.activeFeedFilterCount() > 0
      || this.store.feedFilterState.searchQuery.trim().length > 0;
  }

  private horizontalPadding(): number {
    return horizontalInset(this.effectiveBreakpoint(), this.inSplitPane);
  }

  private maskFeedTextField(text: string, rawHostName: string, maskedHostName: string): string {
    if (!text) {
      return text;
    }
    let out = text;
    if (rawHostName && maskedHostName && rawHostName !== maskedHostName && out.includes(rawHostName)) {
      out = out.split(rawHostName).join(maskedHostName);
    }
    return maskDemoText(out, this.store.hosts, this.store.demoModeEnabled);
  }

  private maskedActionStrip(
    strip: FeedCardActionStrip | null,
    rawHostName: string,
    maskedHostName: string
  ): FeedCardActionStrip | null {
    if (!strip) {
      return null;
    }
    const maskedPrompt = this.maskFeedTextField(strip.promptText, rawHostName, maskedHostName);
    const maskedContext = this.maskFeedTextField(strip.contextText ?? '', rawHostName, maskedHostName);
    if (maskedPrompt === strip.promptText && maskedContext === (strip.contextText ?? '')) {
      return strip;
    }
    return {
      kind: strip.kind,
      hostId: strip.hostId,
      sessionId: strip.sessionId,
      fence: strip.fence,
      itemId: strip.itemId,
      revision: strip.revision,
      questionId: strip.questionId,
      botId: strip.botId,
      botItemUid: strip.botItemUid,
      askEventId: strip.askEventId,
      othersLastEventId: strip.othersLastEventId,
      decisionIndex: strip.decisionIndex,
      accessRequestId: strip.accessRequestId,
      promptText: maskedPrompt,
      contextText: maskedContext,
      options: strip.options,
      supportsOtherInput: strip.supportsOtherInput,
      supportsFeedback: strip.supportsFeedback,
      supportsOpenChat: strip.supportsOpenChat,
      busy: strip.busy,
      errorText: strip.errorText
    };
  }

  private maskedFeedItem(item: FeedItemModel): FeedItemModel {
    if (!isDemoModeEffective(this.store.demoModeEnabled)) {
      return item;
    }
    const maskedHost = maskDemoHostName(item.hostId, item.hostName, this.store.hosts, this.store.demoModeEnabled);
    const maskedTitle = this.maskFeedTextField(item.title, item.hostName, maskedHost);
    const maskedSubtitle = this.maskFeedTextField(item.subtitle, item.hostName, maskedHost);
    const maskedDetail = this.maskFeedTextField(item.detail, item.hostName, maskedHost);
    const maskedStrip = this.maskedActionStrip(item.actionStrip, item.hostName, maskedHost);
    if (
      maskedHost === item.hostName &&
      maskedTitle === item.title &&
      maskedSubtitle === item.subtitle &&
      maskedDetail === item.detail &&
      maskedStrip === item.actionStrip
    ) {
      return item;
    }
    return {
      id: item.id,
      sourceKind: item.sourceKind,
      category: item.category,
      hostId: item.hostId,
      hostName: maskedHost,
      title: maskedTitle,
      subtitle: maskedSubtitle,
      detail: maskedDetail,
      state: item.state,
      stateWord: item.stateWord,
      age: item.age,
      activityAt: item.activityAt,
      needsYou: item.needsYou,
      unread: item.unread,
      offline: item.offline,
      paused: item.paused,
      workspace: item.workspace,
      pane: item.pane,
      botId: item.botId,
      botSession: item.botSession,
      botAgent: item.botAgent,
      agentType: item.agentType,
      avatarUri: item.avatarUri,
      mascot: item.mascot,
      avatarColor: item.avatarColor,
      avatarText: item.avatarText,
      questionMultiSelect: item.questionMultiSelect,
      row: item.row,
      accessRequest: item.accessRequest,
      actionStrip: maskedStrip
    };
  }

  private async handleRefresh(): Promise<void> {
    if (this.refreshInFlight) {
      return;
    }
    this.refreshInFlight = true;
    this.refreshing = true;
    try {
      await this.store.refreshFeed(true);
    } finally {
      this.refreshInFlight = false;
      this.refreshing = false;
      this.pullState.reset();
    }
  }

  private openCustomReplyForItem(item: FeedItemModel): void {
    this.customReplyItem = item;
    this.customReplyText = '';
    this.customReplyError = '';
    this.customReplyBusy = false;
    this.customReplyOpen = true;
  }

  private async runQuickAction(item: FeedItemModel, option: FeedQuickActionOption): Promise<void> {
    let ok = false;
    if (option.id === FEED_SUBMIT_MULTI_OPTION_ID && item.actionStrip?.kind === 'bot-item-options') {
      const selectedLabels = item.actionStrip.options
        .filter((opt: FeedQuickActionOption) => opt.selected)
        .map((opt: FeedQuickActionOption) => opt.label);
      if (selectedLabels.length === 0) {
        return;
      }
      ok = await this.store.replyFeedCustomText(item, selectedLabels.join(', '));
    } else {
      ok = await this.store.executeFeedQuickAction(item, option);
    }
    if (!ok) {
      const errMsg = this.store.bannerMessage
        || item.actionStrip?.errorText
        || t('home.feed.actionFailed');
      showHarmonySnackBar(this.getUIContext(), errMsg, true);
    }
  }

  private async submitCustomReply(): Promise<void> {
    const target = this.customReplyItem;
    const trimmed = this.customReplyText.trim();
    if (!target || !trimmed || this.customReplyBusy) {
      return;
    }
    this.customReplyBusy = true;
    this.customReplyError = '';
    systemKits.haptics.impact('medium');
    try {
      const ok = await this.store.replyFeedCustomText(target, trimmed);
      if (ok) {
        this.customReplyOpen = false;
        this.customReplyItem = null;
        this.customReplyText = '';
        showToastMessage(t('home.feed.replySent'), 1800, this.getUIContext());
      } else {
        const errMsg = this.store.bannerMessage || t('home.feed.replyFailed');
        this.customReplyError = errMsg;
        showHarmonySnackBar(this.getUIContext(), errMsg, true);
      }
    } finally {
      this.customReplyBusy = false;
    }
  }

  @Builder
  private customReplySheetBuilder() {
    Column() {
      OrcaSheetHeader({
        title: t('home.feed.customReply'),
        cancelLabel: t('common.cancel'),
        actionLabel: this.customReplyBusy ? t('home.feed.sending') : t('home.feed.send'),
        actionEnabled: !this.customReplyBusy && this.customReplyText.trim().length > 0,
        onCancel: () => {
          this.customReplyOpen = false;
        },
        onAction: () => {
          void this.submitCustomReply();
        }
      })

      Column({ space: OrcaSpacing.MD }) {
        if (this.customReplyItem !== null) {
          Column({ space: OrcaSpacing.XS }) {
            Text(this.store.maskText(this.customReplyItem?.title ?? ''))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')

            if (((this.customReplyItem?.actionStrip?.promptText || this.customReplyItem?.detail) ?? '').trim().length > 0) {
              Text(stripMarkdownPreview(this.store.maskText((this.customReplyItem?.actionStrip?.promptText || this.customReplyItem?.detail) ?? '')))
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }

            if ((this.customReplyItem?.actionStrip?.contextText ?? '').trim().length > 0) {
              Text(this.store.maskText((this.customReplyItem?.actionStrip?.contextText ?? '').trim()))
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(8)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
          }
          .width('100%')
          .padding(OrcaSpacing.MD)
          .backgroundColor($r('app.color.orca_sheet_group'))
          .borderRadius(OrcaRadius.SURFACE)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
        }

        if (this.customReplyError.length > 0) {
          OrcaInlineBanner({
            message: this.customReplyError,
            tone: 'error',
            cardRadius: OrcaRadius.SURFACE
          })
        }

        OrcaTextArea({
          value: this.customReplyText,
          placeholder: t('home.feed.customReplyPlaceholder'),
          areaHeight: 112,
          fieldRadius: OrcaRadius.SURFACE,
          fieldBg: $r('app.color.orca_sheet_group'),
          onChange: (val: string) => {
            this.customReplyText = val;
          }
        })
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LGX,
        right: OrcaSpacing.LGX,
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
      })
    }
    .width('100%')
  }

  private sectionItems(section: string): FeedItemModel[] {
    if (section === 'needs-you') {
      return this.needsYouItems;
    }
    if (section === 'running') {
      return this.runningItems;
    }
    return this.unreadItems;
  }

  @Builder
  private feedSectionHeader(section: string) {
    FeedSectionHeader({
      store: this.store,
      section: section,
      fallbackBreakpoint: this.breakpoint
    })
  }

  @Builder
  private feedSectionCard(section: string) {
    ListItem() {
      Column() {
        OrcaGroupedCard() {
          ForEach(
            this.sectionItems(section),
            (item: FeedItemModel, idx: number) => {
              Column() {
                if (idx > 0) {
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: 66 })
                }
                FeedActionCard({
                  item: this.maskedFeedItem(item),
                  embedded: true,
                  onOpenBody: () => {
                    void this.store.openFeedItem(item);
                  },
                  onSelectOption: (option: FeedQuickActionOption) => {
                    void this.runQuickAction(item, option);
                  },
                  onToggleOption: (optionId: string) => {
                    this.store.toggleFeedQuestionOption(item, optionId);
                  },
                  onOpenCustomReply: (_option: FeedQuickActionOption) => {
                    this.openCustomReplyForItem(item);
                  }
                })
              }
              .width('100%')
            },
            (item: FeedItemModel, idx: number) => feedItemRenderKey(item, idx)
          )
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
    }
    .width('100%')
  }

  build() {
    Column() {
      OfflineBanner({
        visible: !this.store.demoModeEnabled && this.store.hosts.length > 0 && this.store.connectedIds.length === 0,
        message: t('home.feed.allDevicesOffline'),
        retryLabel: t('home.harmony.retry'),
        inset: true,
        onRetry: () => {
          void this.store.refreshAllHosts();
        }
      })

      if (this.store.hosts.length === 0) {
        Column() {
          EmptyStateView({
            icon: $r('app.media.orca_laptop'),
            title: t('home.emptyState.connectComputer'),
            subtitle: t('home.emptyState.openSettingsMobile'),
            actionLabel: t('home.computers.pairComputer'),
            actionSymbol: $r('sys.symbol.qrcode'),
            dockActionsBottom: true,
            onAction: () => {
              this.store.openPairingSheet();
            }
          })
        }
        .layoutWeight(1)
        .width('100%')
        .padding({
          left: this.horizontalPadding(),
          right: this.horizontalPadding(),
          top: this.topHeaderInsetVp,
          bottom: floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp)
        })
      } else {
        Stack({ alignContent: Alignment.Top }) {
          Refresh({ refreshing: this.refreshing!!, builder: orcaEmptyRefreshBuilder }) {
          List({ space: OrcaSpacing.MD, scroller: this.listScroller }) {
            if (!this.hasFeedItems) {
              if (this.store.feedLoading) {
                ListItem() {
                  Column({ space: OrcaSpacing.MD }) {
                    OrcaSkeletonCard({ rowCount: 3 })
                    OrcaSkeletonCard({ rowCount: 2 })
                  }
                  .width('100%')
                  .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                  .padding({ top: OrcaSpacing.LG })
                }
                .width('100%')
              } else {
                ListItem() {
                  Column() {
                    if (this.hasActiveFilterOrSearch) {
                      EmptyStateView({
                        icon: $r('app.media.orca_bell'),
                        title: t('home.feed.noMatchingTitle'),
                        subtitle: t('home.feed.noMatchingSubtitle'),
                        actionLabel: t('home.feed.resetFilters'),
                        onAction: () => {
                          this.store.resetFeedFilters();
                          this.store.setFeedSearchQuery('');
                        }
                      })
                    } else {
                      EmptyStateView({
                        icon: $r('app.media.orca_bell'),
                        title: t('home.feed.allCaughtUpTitle'),
                        subtitle: t('home.feed.allCaughtUpSubtitle')
                      })
                    }
                  }
                  .width('100%')
                  .height('100%')
                  .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                  .justifyContent(FlexAlign.Center)
                  .alignItems(HorizontalAlign.Center)
                  .padding({ bottom: floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) })
                }
                .width('100%')
                .height('100%')
              }
            } else {
              if (this.needsYouItems.length > 0) {
                ListItemGroup({
                  header: this.feedSectionHeader('needs-you')
                }) {
                  this.feedSectionCard('needs-you')
                }
              }

              if (this.unreadItems.length > 0) {
                ListItemGroup({
                  header: this.feedSectionHeader('unread')
                }) {
                  this.feedSectionCard('unread')
                }
              }

              if (this.runningItems.length > 0) {
                ListItemGroup({
                  header: this.feedSectionHeader('running')
                }) {
                  this.feedSectionCard('running')
                }
              }
            }
          }
          .cachedCount(6)
          .contentStartOffset(this.topHeaderInsetVp + OrcaSpacing.XS)
          .contentEndOffset(this.hasFeedItems ? floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) : 0)
          .alignListItem(ListItemAlign.Center)
          .chainAnimation(true)
          .width('100%')
          .height('100%')
          .padding({ left: this.horizontalPadding(), right: this.horizontalPadding() })
          .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .fadingEdge(false)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        }
        .width('100%')
        .height('100%')
        .refreshOffset(64)
        .onOffsetChange((offset: number) => {
          this.pullState.update(offset, this.refreshing);
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onRefreshing(() => {
          void this.handleRefresh();
        })

          OrcaPullRefreshIndicator({
            topInsetVp: this.topHeaderInsetVp,
            pullState: this.pullState,
            refreshing: this.refreshing
          })
        }
        .layoutWeight(1)
        .width('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet(
      this.customReplyOpen!!,
      this.customReplySheetBuilder(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.FIT_CONTENT)
    )
  }
}
