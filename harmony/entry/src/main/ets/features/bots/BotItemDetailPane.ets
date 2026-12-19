import { SymbolGlyphModifier } from '@kit.ArkUI';
import {
  BOTS_ITEM_REASSIGN_CAPABILITY,
  BotItemActivityEvent,
  BotItemActivityFoldSplit,
  BotItemReassignAssignee,
  formatBotCountBadge,
  isClosedBotItemStatus,
  isResolvedBotItemAskEvent,
  isSnoozedBotItem,
  reassignBotItem,
  splitBotItemActivityBeforeLiveAsk
} from '../../application/bot-management-service';
import { formatShortDateTime } from '../../i18n/harmony-date-format';
import { getHarmonyLocale, I18nParams, t } from '../../i18n/harmony-i18n';
import {
  BotItemDecision,
  BotItemEntry,
  BotItemOpenAsk,
  BotItemReply,
  HomeRow
} from '../../mobile/orca-mobile';
import { SystemKitsFacade } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { getActiveAppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaImmersiveSurface, orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSkeletonCard,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import {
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
import { BotAvatarView } from '../../ui/StatusViews';
import { BotItemStatusPill, EMPTY_BOT_ITEM } from './BotItemStatusPill';
import { BotVoiceDictationController } from './bot-voice-dictation';

@ComponentV2
export struct BotItemDetailPane {
  @Param item: BotItemEntry = EMPTY_BOT_ITEM;
  @Param itemIndex: number = -1;
  @Param totalItems: number = 0;
  @Param botName: string = '';
  @Param activeBot: HomeRow | null = null;
  @Param detailEvents: BotItemActivityEvent[] = [];
  @Param detailLoading: boolean = false;
  @Param decision: BotItemDecision | null = null;
  @Param openAsk: BotItemOpenAsk | null = null;
  @Param askQuestionId: string = '';
  @Param canSkipAsk: boolean = false;
  @Param busy: boolean = false;
  @Param replyDraft: string = '';
  @Param kits: SystemKitsFacade | null = null;
  @Param keepScreenOn: boolean = false;

  @Event onBack: () => void = () => {};
  @Event onStepItem: (delta: number) => void = () => {};
  @Event onClose: () => void = () => {};
  @Event onOpenChat: (chatId: string) => void = () => {};
  @Event onRunAction: (action: string, replyText?: string, questionId?: string, skipped?: number[]) => void = () => {};
  @Event onReplyDraftChange: (value: string) => void = () => {};
  @Event onDictationError: (message: string) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private readonly scrollController: Scroller = new Scroller();
  private readonly dictation: BotVoiceDictationController = new BotVoiceDictationController();
  @Local private descriptionExpanded: boolean = false;
  @Local private lastUid: string = '';
  @Local private lastAskId: string = '';
  @Local private multiPicks: Record<string, string> = {};
  @Local private multiSkipped: number[] = [];
  @Local private multiReopened: number = -1;
  @Local private multiTick: number = 0;
  @Local private isDictating: boolean = false;
  @Local private titleScrolledAway: boolean = false;
  @Local private askCardFolded: boolean = false;
  @Local private earlierExpanded: boolean = false;
  @Local private expandedAskIds: string[] = [];
  @Local private reassignBusy: boolean = false;
  @Local private reassignedNameOverride: string = '';
  private autoScrolledTailUid: string = '';

  aboutToAppear(): void {
    this.lastUid = this.item.uid;
    this.lastAskId = this.askQuestionId;
    this.scheduleNeedsYouTailScroll();
  }

  aboutToDisappear(): void {
    void this.dictation.stop(this.kits, this.keepScreenOn);
  }

  @Monitor('item', 'askQuestionId')
  private onItemChanged(): void {
    if (this.item.uid !== this.lastUid || this.askQuestionId !== this.lastAskId) {
      const uidChanged = this.item.uid !== this.lastUid;
      if (!uidChanged && this.replyDraft.trim().length === 0) {
        const pickedValues: string[] = [];
        for (const key of Object.keys(this.multiPicks)) {
          const val = (this.multiPicks[key] ?? '').trim();
          if (val) {
            pickedValues.push(val);
          }
        }
        if (pickedValues.length > 0) {
          this.onReplyDraftChange(pickedValues.join('\n'));
        }
      }
      this.lastUid = this.item.uid;
      this.lastAskId = this.askQuestionId;
      this.descriptionExpanded = false;
      this.multiPicks = {};
      this.multiSkipped = [];
      this.multiReopened = -1;
      this.multiTick++;
      this.askCardFolded = false;
      this.earlierExpanded = false;
      this.expandedAskIds = [];
      this.reassignedNameOverride = '';
      void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
        this.isDictating = listening;
      });
      if (uidChanged) {
        this.titleScrolledAway = false;
        this.autoScrolledTailUid = '';
        this.scheduleNeedsYouTailScroll();
      }
    }
  }

  @Monitor('detailEvents', 'detailLoading')
  private onActivityLoaded(): void {
    this.scheduleNeedsYouTailScroll();
  }

  private hasActiveOpenAsk(): boolean {
    return !isClosedBotItemStatus(this.item.status) &&
      (this.multiAskDecisions().length > 1 || this.decision !== null || this.item.needsYou || this.item.status === 'needs_you');
  }

  private scheduleNeedsYouTailScroll(): void {
    if (!this.item.uid || this.autoScrolledTailUid === this.item.uid) {
      return;
    }
    if (!this.hasActiveOpenAsk() || this.detailLoading || this.detailEvents.length === 0) {
      return;
    }
    this.autoScrolledTailUid = this.item.uid;
    setTimeout(() => {
      try {
        this.scrollController.scrollEdge(Edge.Bottom);
      } catch {
        // Ignore if scroll view unmounted before timer fired
      }
    }, 60);
  }

  private scrollToTop(): void {
    systemKits.haptics.impact('selection');
    try {
      this.scrollController.scrollEdge(Edge.Top);
    } catch {
      // Ignore scroll edge error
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
        this.onReplyDraftChange(nextText);
      },
      onListeningChange: (listening: boolean) => {
        this.isDictating = listening;
      },
      onError: (message: string) => {
        this.onDictationError(message);
      }
    });
  }

  private handleStartOtherDictation(): void {
    systemKits.haptics.impact('selection');
    try {
      this.getUIContext().getFocusController().requestFocus('botItemReplyInput');
    } catch {
      // Ignore focus controller fallback
    }
    if (!this.isDictating) {
      void this.dictation.start(this.kits, this.keepScreenOn, {
        getBaseDraft: () => this.replyDraft,
        onDraftChange: (nextText: string) => {
          this.onReplyDraftChange(nextText);
        },
        onListeningChange: (listening: boolean) => {
          this.isDictating = listening;
        },
        onError: (message: string) => {
          this.onDictationError(message);
        }
      });
    }
  }

  private activityFoldSplit(): BotItemActivityFoldSplit {
    return splitBotItemActivityBeforeLiveAsk(
      this.detailEvents,
      this.askQuestionId,
      this.hasActiveOpenAsk()
    );
  }

  private visibleActivityEvents(): BotItemActivityEvent[] {
    const split = this.activityFoldSplit();
    if (this.earlierExpanded || split.earlier.length === 0) {
      return this.detailEvents;
    }
    return split.recent;
  }

  private isAskEventFolded(ev: BotItemActivityEvent): boolean {
    if (!isResolvedBotItemAskEvent(ev, this.askQuestionId)) {
      return false;
    }
    return !this.expandedAskIds.includes(ev.id);
  }

  private expandFoldedAsk(evId: string): void {
    if (!evId || this.expandedAskIds.includes(evId)) {
      return;
    }
    systemKits.haptics.impact('selection');
    this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
      this.expandedAskIds = this.expandedAskIds.concat(evId);
    });
  }

  private showEarlierLabel(count: number): string {
    const p: I18nParams = { 'count': count };
    return t('bots.harmony.itemDetail.showEarlierCount', p);
  }

  private placeOfLabel(): string {
    const p: I18nParams = { 'index': this.itemIndex + 1, 'total': this.totalItems };
    return t('bots.harmony.itemDetail.placeOf', p);
  }

  private multiAskDecisions(): BotItemDecision[] {
    if (this.openAsk && this.openAsk.decisions.length > 1) {
      return this.openAsk.decisions;
    }
    if (this.item.question && this.item.question.decisions.length > 1) {
      return this.item.question.decisions;
    }
    return [];
  }

  private multiAskOpenIndices(): number[] {
    const decisions = this.multiAskDecisions();
    if (this.openAsk && this.openAsk.openIndices.length === decisions.length) {
      return this.openAsk.openIndices;
    }
    const indices: number[] = [];
    for (let i = 0; i < decisions.length; i++) {
      indices.push(i);
    }
    return indices;
  }

  private isMultiStepPicked(idx: number): boolean {
    const val = this.multiPicks[String(idx)];
    return typeof val === 'string' && val.trim().length > 0;
  }

  private isMultiStepSkipped(idx: number): boolean {
    return this.multiSkipped.includes(idx) && !this.isMultiStepPicked(idx);
  }

  private activeMultiStepIndex(): number {
    const decisions = this.multiAskDecisions();
    if (this.multiReopened >= 0 && this.multiReopened < decisions.length) {
      return this.multiReopened;
    }
    for (let i = 0; i < decisions.length; i++) {
      if (!this.isMultiStepPicked(i) && !this.isMultiStepSkipped(i)) {
        return i;
      }
    }
    return -1;
  }

  private pickMultiStep(idx: number, answer: string): void {
    systemKits.haptics.impact('selection');
    const nextPicks: Record<string, string> = {};
    for (const key of Object.keys(this.multiPicks)) {
      nextPicks[key] = this.multiPicks[key];
    }
    nextPicks[String(idx)] = answer;
    this.multiPicks = nextPicks;
    this.multiSkipped = this.multiSkipped.filter((line: number) => line !== idx);
    if (this.multiReopened === idx) {
      this.multiReopened = -1;
    }
    this.multiTick++;
  }

  private skipMultiStep(idx: number, skipOn: boolean): void {
    systemKits.haptics.impact('selection');
    if (skipOn) {
      const nextPicks: Record<string, string> = {};
      for (const key of Object.keys(this.multiPicks)) {
        if (key !== String(idx)) {
          nextPicks[key] = this.multiPicks[key];
        }
      }
      this.multiPicks = nextPicks;
      if (!this.multiSkipped.includes(idx)) {
        this.multiSkipped = this.multiSkipped.concat(idx);
      }
      if (this.multiReopened === idx) {
        this.multiReopened = -1;
      }
    } else {
      this.multiSkipped = this.multiSkipped.filter((line: number) => line !== idx);
      this.multiReopened = idx;
    }
    this.multiTick++;
  }

  private multiAskAnsweredCount(): number {
    const decisions = this.multiAskDecisions();
    let count = 0;
    for (let i = 0; i < decisions.length; i++) {
      if (this.isMultiStepPicked(i)) {
        count++;
      }
    }
    return count;
  }

  private multiAskSkippedCount(): number {
    const decisions = this.multiAskDecisions();
    let count = 0;
    for (let i = 0; i < decisions.length; i++) {
      if (this.isMultiStepSkipped(i)) {
        count++;
      }
    }
    return count;
  }

  private multiAskCounterText(): string {
    const total = this.multiAskDecisions().length;
    const answered = this.multiAskAnsweredCount();
    const skipped = this.multiAskSkippedCount();
    if (skipped > 0) {
      const p: I18nParams = { 'count': answered, 'skipped': skipped };
      return t('bots.harmony.itemDetail.answeredSkippedCount', p);
    }
    const p: I18nParams = { 'count': answered, 'total': total };
    return t('bots.harmony.itemDetail.answeredCount', p);
  }

  private canSendMultiAsk(): boolean {
    if (this.busy) {
      return false;
    }
    return this.multiAskAnsweredCount() > 0 || this.multiAskSkippedCount() > 0;
  }

  private submitMultiAsk(): void {
    const decisions = this.multiAskDecisions();
    const openIndices = this.multiAskOpenIndices();
    const answerLines: string[] = [];
    const skippedIndices: number[] = [];
    for (let i = 0; i < decisions.length; i++) {
      const picked = (this.multiPicks[String(i)] ?? '').trim();
      if (picked) {
        const label = decisions[i].question.trim();
        answerLines.push(label ? `${label}: ${picked}` : picked);
      } else if (this.multiSkipped.length > 0) {
        // Any skip closes the ask, so every unanswered line is named in skipped.
        const openIdx = openIndices[i] ?? i;
        skippedIndices.push(openIdx);
      }
    }
    const combinedText = answerLines.join('\n');
    if (!combinedText && skippedIndices.length === 0) {
      return;
    }
    void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
      this.isDictating = listening;
    });
    this.onRunAction(
      'reply',
      combinedText || t('bots.harmony.itemDetail.skipped'),
      this.askQuestionId,
      skippedIndices.length > 0 ? skippedIndices : undefined
    );
  }

  private formatCreatedAt(ts?: number): string {
    if (!ts || ts <= 0) {
      return '';
    }
    return formatShortDateTime(ts);
  }

  private submitReply(): void {
    void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
      this.isDictating = listening;
    });
    const trimmed = this.replyDraft.trim();
    if (!trimmed || this.busy) {
      return;
    }
    const multiDecisions = this.multiAskDecisions();
    const activeIdx = this.activeMultiStepIndex();
    if (multiDecisions.length > 1 && activeIdx >= 0) {
      this.pickMultiStep(activeIdx, trimmed);
      this.onReplyDraftChange('');
      return;
    }
    this.onRunAction('reply', trimmed, this.askQuestionId);
  }

  private isZh(): boolean {
    return getHarmonyLocale().toLowerCase().startsWith('zh');
  }

  private resolvedHostId(): string {
    const store = getActiveAppStore();
    return this.activeBot?.hostId || store?.activeBotHostId || store?.currentHost?.id || '';
  }

  private resolvedBotId(): string {
    const store = getActiveAppStore();
    return this.activeBot?.botId || store?.activeBotId || '';
  }

  private resolveBotClient(): DirectTransport | null {
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    if (!store || !store.service || !hostId || !store.connectedIds.includes(hostId)) {
      return null;
    }
    const execHost = this.activeBot?.executionHostId || store.botDetailStore.activeBotExecutionHost || '';
    return store.service.clientForExecutionHost(hostId, execHost);
  }

  private canReassignCurrentItem(): boolean {
    if (isClosedBotItemStatus(this.item.status) || !this.item.uid) {
      return false;
    }
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    if (!store || !store.service || !hostId || !store.connectedIds.includes(hostId)) {
      return false;
    }
    const caps = store.service.capabilities.get(hostId) ?? [];
    return caps.length === 0 || caps.includes(BOTS_ITEM_REASSIGN_CAPABILITY);
  }

  private reassignPeerBots(): HomeRow[] {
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

  private async runReassign(assignee: BotItemReassignAssignee, targetLabel: string): Promise<void> {
    const client = this.resolveBotClient();
    const store = getActiveAppStore();
    const hostId = this.resolvedHostId();
    const botId = this.resolvedBotId();
    if (!client || !botId || !this.item.uid || this.reassignBusy || this.busy) {
      return;
    }
    this.reassignBusy = true;
    systemKits.haptics.impact('light');
    try {
      await reassignBotItem(client, botId, this.item.uid, assignee);
      this.reassignedNameOverride = targetLabel;
      store?.kits?.haptics.notify('success');
      store?.setBanner(
        this.isZh() ? `已转派给 ${targetLabel}` : `Reassigned to ${targetLabel}`,
        false
      );
      if (store && hostId) {
        void store.loadBotDetail(hostId, botId, true);
      }
    } catch (err) {
      store?.setBanner((err as Error)?.message || (this.isZh() ? '转派失败' : 'Reassign failed'), true);
    } finally {
      this.reassignBusy = false;
    }
  }

  @Builder
  private assigneeReassignMenu() {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.person_crop_circle_fill')),
        content: this.isZh() ? '转派给我（负责人）' : 'Me (Owner)'
      })
        .enabled(!this.busy && !this.reassignBusy)
        .onClick(() => {
          const target: BotItemReassignAssignee = { kind: 'owner' };
          void this.runReassign(target, this.isZh() ? '我' : 'Owner');
        })
      ForEach(this.reassignPeerBots(), (peer: HomeRow) => {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.BOT),
          content: peer.title || peer.botId || 'Bot'
        })
          .enabled(!this.busy && !this.reassignBusy)
          .onClick(() => {
            const target: BotItemReassignAssignee = { kind: 'bot', botId: peer.botId ?? '' };
            void this.runReassign(target, peer.title || peer.botId || 'Bot');
          })
      }, (peer: HomeRow) => peer.botId || peer.title)
    }
  }

  @Builder
  private activitySectionHeader() {
    Row({ space: OrcaSpacing.XSM }) {
      Text(t('bots.harmony.itemDetail.activity'))
        .fontSize($r('app.float.orca_sectionheader_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .layoutWeight(1)
      OrcaStatusPill({
        label: formatBotCountBadge(this.detailEvents.length),
        tone: 'muted'
      })
    }
    .width('100%')
    .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XXS })
  }

  @Builder
  private statusActionMenu() {
    Menu() {
      MenuItemGroup() {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.circle_righthalf_inset_filled')),
          content: t('bots.harmony.status.inProgress')
        })
          .onClick(() => this.onRunAction('working'))
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.minus_circle_fill')),
          content: t('bots.harmony.status.waiting')
        })
          .onClick(() => {
            const note = this.replyDraft.trim();
            if (!note) {
              try {
                this.getUIContext().getFocusController().requestFocus('botItemReplyInput');
              } catch {
                // Ignore focus controller fallback
              }
            }
            this.onRunAction('waiting', note);
          })
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.circle_dashed')),
          content: t('bots.harmony.status.planned')
        })
          .onClick(() => this.onRunAction('planned'))
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.checkmark_circle')),
          content: t('bots.harmony.status.done')
        })
          .onClick(() => this.onRunAction('done'))
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.nosign')),
          content: t('bots.harmony.status.canceled')
        })
          .onClick(() => this.onRunAction('canceled'))
      }

      if (!isClosedBotItemStatus(this.item.status)) {
        MenuItemGroup() {
          if (isSnoozedBotItem(this.item)) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.moon')),
              content: t('bots.harmony.status.unsnooze')
            })
              .onClick(() => this.onRunAction('unsnooze'))
          } else {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.moon')),
              content: t('bots.harmony.status.snooze1h')
            })
              .onClick(() => this.onRunAction('snooze'))
          }
        }
      }
    }
  }

  @Builder
  private clickableStatusPill() {
    Row({ space: OrcaSpacing.XS }) {
      BotItemStatusPill({ item: this.item })
      SymbolGlyph(OrcaIcons.CHEVRON_DOWN)
        .fontSize(OrcaIconSize.XS)
        .fontColor([$r('app.color.orca_muted')])
    }
    .alignItems(VerticalAlign.Center)
    .padding({ right: OrcaSpacing.XS, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
    .borderRadius(OrcaRadius.PILL)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .bindMenu(this.statusActionMenu())
  }

  private calloutSymbol(kind: string): Resource {
    if (kind === 'doneMeans') {
      return $r('sys.symbol.checkmark_circle');
    }
    if (kind === 'closeNote') {
      return this.item.status === 'done' ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.nosign');
    }
    return $r('sys.symbol.minus_circle_fill');
  }

  private calloutColor(kind: string): Resource {
    if (kind === 'doneMeans' || (kind === 'closeNote' && this.item.status === 'done')) {
      return $r('app.color.orca_merge_green');
    }
    return $r('app.color.orca_muted');
  }

  private calloutTitle(kind: string): string {
    if (kind === 'doneMeans') {
      return t('bots.harmony.itemDetail.doneMeans');
    }
    if (kind === 'closeNote') {
      return t('bots.harmony.itemDetail.closeNote');
    }
    return t('bots.harmony.itemDetail.waitingOn');
  }

  private calloutBody(kind: string): string {
    if (kind === 'doneMeans') {
      return this.item.doneMeans ?? '';
    }
    if (kind === 'closeNote') {
      return this.item.closeNote ?? '';
    }
    return this.item.wait ?? '';
  }

  @Builder
  private infoCallout(kind: string) {
    Column({ space: OrcaSpacing.XS }) {
      Row({ space: OrcaSpacing.XSM }) {
        SymbolGlyph(this.calloutSymbol(kind))
          .fontSize(OrcaIconSize.SM)
          .fontColor([this.calloutColor(kind)])
        Text(this.calloutTitle(kind))
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
      }
      .alignItems(VerticalAlign.Center)
      Text(this.calloutBody(kind))
        .width('100%')
        .fontSize($r('app.float.orca_footnote_size'))
        .lineHeight($r('app.float.orca_footnote_line'))
        .fontColor($r('app.color.orca_foreground'))
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .padding(10)
    .borderRadius(OrcaRadius.CONTROL)
    .backgroundColor($r('app.color.orca_accent'))
    .attributeModifier(orcaPointLight('card'))
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.XS }) {
        OrcaIconButton({
          symbol: $r('sys.symbol.chevron_backward'),
          iconSize: OrcaIconSize.LG,
          a11yLabel: t('bots.harmony.itemDetail.backToItems'),
          onTap: () => {
            void this.dictation.stop(this.kits, this.keepScreenOn);
            this.onBack();
          }
        })

        Row({ space: OrcaSpacing.XSM }) {
          if (this.titleScrolledAway) {
            Text(this.item.title || t('bots.harmony.itemsSheet.defaultItemTitle'))
              .layoutWeight(1)
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            BotItemStatusPill({ item: this.item })
          } else {
            if (this.item.number > 0) {
              Text(`#${this.item.number}`)
                .fontFamily(OrcaTypography.MONO_FAMILY)
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            } else {
              Text(t('bots.harmony.itemDetail.title'))
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
            }
            BotItemStatusPill({ item: this.item })
          }
        }
        .layoutWeight(1)
        .justifyContent(this.titleScrolledAway ? FlexAlign.Start : FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
        .accessibilityText(
          this.titleScrolledAway
            ? `${this.item.title}, ${t('bots.harmony.itemDetail.scrollToTop')}`
            : (this.item.number > 0 ? `#${this.item.number}` : t('bots.harmony.itemDetail.title'))
        )
        .onClick(() => {
          if (this.titleScrolledAway) {
            this.scrollToTop();
          }
        })

        OrcaIconButton({
          symbol: OrcaIcons.CLOSE,
          iconSize: OrcaIconSize.MD,
          a11yLabel: t('common.close'),
          onTap: () => {
            void this.dictation.stop(this.kits, this.keepScreenOn);
            this.onClose();
          }
        })
      }
      .width('100%')
      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .alignItems(VerticalAlign.Center)

      Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)

      Scroll(this.scrollController) {
        Column({ space: OrcaSpacing.MD }) {
          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
            Column({ space: 10 }) {
              Row({ space: OrcaSpacing.SM }) {
                this.clickableStatusPill()
                if (this.item.number > 0) {
                  Text(`#${this.item.number}`)
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                Blank()
                if (this.item.age) {
                  Text(this.item.age)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(this.item.title || t('bots.harmony.itemsSheet.defaultItemTitle'))
                .width('100%')
                .fontSize($r('app.float.orca_navtitle_size'))
                .lineHeight(24)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
                .copyOption(CopyOptions.LocalDevice)

              if (this.item.description && this.item.description.trim().length > 0) {
                Text(this.item.description)
                  .width('100%')
                  .fontSize($r('app.float.orca_body_size'))
                  .lineHeight($r('app.float.orca_body_line'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(this.descriptionExpanded ? 50 : 3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .copyOption(CopyOptions.LocalDevice)

                if (this.item.description.length > 110 || this.item.description.includes('\n')) {
                  Text(
                    this.descriptionExpanded
                      ? t('bots.harmony.itemDetail.showLess')
                      : t('bots.harmony.itemDetail.showMore')
                  )
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_blue'))
                    .padding({ top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                    .onClick(() => {
                      systemKits.haptics.impact('selection');
                      this.descriptionExpanded = !this.descriptionExpanded;
                    })
                }
              }

              if (this.item.wait && this.item.wait.trim().length > 0) {
                this.infoCallout('wait')
              }

              if (this.item.doneMeans && this.item.doneMeans.trim().length > 0) {
                this.infoCallout('doneMeans')
              }

              if (this.item.closeNote && this.item.closeNote.trim().length > 0) {
                this.infoCallout('closeNote')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (!isClosedBotItemStatus(this.item.status) && this.multiAskDecisions().length > 1) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  if (this.activeBot) {
                    BotAvatarView({
                      avatarUri: this.activeBot.avatarUri ?? '',
                      mascot: this.activeBot.mascot ?? '',
                      avatarColor: this.activeBot.avatarColor ?? '',
                      avatarText: this.activeBot.avatarText ?? '',
                      avatarSize: 20
                    })
                  }
                  Row({ space: 5 }) {
                    Row()
                      .width(7)
                      .height(7)
                      .borderRadius(99)
                      .backgroundColor($r('app.color.orca_question'))
                    Text(t('bots.harmony.itemDetail.needsYourDecision'))
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_question_text'))
                      .flexShrink(1)
                      .constraintSize({ minWidth: 0 })
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .flexShrink(1)
                  .constraintSize({ minWidth: 0 })
                  .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                  .borderRadius(OrcaRadius.PILL)
                  .backgroundColor($r('app.color.orca_accent'))
                  .alignItems(VerticalAlign.Center)
                  Blank()
                  if (this.multiTick >= 0) {
                    Text(this.multiAskCounterText())
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .maxLines(1)
                      .flexShrink(0)
                  }
                  OrcaIconButton({
                    symbol: this.askCardFolded ? OrcaIcons.CHEVRON_DOWN : $r('sys.symbol.chevron_up'),
                    iconSize: OrcaIconSize.SM,
                    buttonSize: 32,
                    a11yLabel: this.askCardFolded
                      ? t('bots.harmony.itemDetail.expandAsk')
                      : t('bots.harmony.itemDetail.collapseAsk'),
                    onTap: () => {
                      systemKits.haptics.impact('selection');
                      this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
                        this.askCardFolded = !this.askCardFolded;
                      });
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (!this.askCardFolded) {
                  ForEach(this.multiAskDecisions(), (stepDecision: BotItemDecision, stepIdx: number) => {
                  if (this.isMultiStepPicked(stepIdx) && this.activeMultiStepIndex() !== stepIdx) {
                    Row({ space: OrcaSpacing.SM }) {
                      SymbolGlyph($r('sys.symbol.checkmark'))
                        .fontSize(OrcaIconSize.SM)
                        .fontColor([$r('app.color.orca_blue')])
                      Text(`${stepDecision.question}: ${this.multiPicks[String(stepIdx)] ?? ''}`)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_footnote_size'))
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(t('bots.harmony.itemDetail.change'))
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_blue'))
                        .onClick(() => {
                          systemKits.haptics.impact('selection');
                          this.multiReopened = stepIdx;
                          this.multiTick++;
                        })
                    }
                    .width('100%')
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                    .backgroundColor($r('app.color.orca_panel'))
                    .borderRadius(OrcaRadius.SURFACE)
                    .alignItems(VerticalAlign.Center)
                  } else if (this.isMultiStepSkipped(stepIdx) && this.activeMultiStepIndex() !== stepIdx) {
                    Row({ space: OrcaSpacing.SM }) {
                      SymbolGlyph($r('sys.symbol.minus'))
                        .fontSize(OrcaIconSize.SM)
                        .fontColor([$r('app.color.orca_muted')])
                      Text(`${stepDecision.question}: ${t('bots.harmony.itemDetail.skipped')}`)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_footnote_size'))
                        .fontColor($r('app.color.orca_muted'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(t('bots.harmony.itemDetail.change'))
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_blue'))
                        .onClick(() => this.skipMultiStep(stepIdx, false))
                    }
                    .width('100%')
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                    .backgroundColor($r('app.color.orca_panel'))
                    .borderRadius(OrcaRadius.SURFACE)
                    .alignItems(VerticalAlign.Center)
                  } else if (this.activeMultiStepIndex() === stepIdx) {
                    Column({ space: OrcaSpacing.SM }) {
                      Row({ space: OrcaSpacing.SM }) {
                        Text(stepDecision.question)
                          .layoutWeight(1)
                          .fontSize($r('app.float.orca_rowtitle_size'))
                          .lineHeight($r('app.float.orca_body_line'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_foreground'))
                          .copyOption(CopyOptions.LocalDevice)
                        if (this.canSkipAsk) {
                          Text(t('bots.harmony.itemDetail.skip'))
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_muted'))
                            .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                            .borderRadius(OrcaRadius.PILL)
                            .backgroundColor($r('app.color.orca_accent'))
                            .accessibilityText(t('bots.harmony.itemDetail.skipQuestion'))
                            .onClick(() => this.skipMultiStep(stepIdx, true))
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      ForEach(stepDecision.replies, (reply: BotItemReply, idx: number) => {
                        Row({ space: 10 }) {
                          Text(String(idx + 1))
                            .width(22)
                            .height(22)
                            .textAlign(TextAlign.Center)
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontWeight(FontWeight.Bold)
                            .fontColor(
                              reply.recommended
                                ? $r('app.color.orca_button_primary_fg')
                                : $r('app.color.orca_muted')
                            )
                            .backgroundColor(
                              reply.recommended
                                ? $r('app.color.orca_blue')
                                : $r('app.color.orca_accent')
                            )
                            .borderRadius(OrcaRadius.PILL)

                          Column({ space: OrcaSpacing.XXS }) {
                            Text(reply.label)
                              .width('100%')
                              .fontSize($r('app.float.orca_footnote_size'))
                              .lineHeight($r('app.float.orca_footnote_line'))
                              .fontWeight(reply.recommended ? FontWeight.Medium : FontWeight.Normal)
                              .fontColor($r('app.color.orca_foreground'))
                            if (reply.detail && reply.detail.trim().length > 0) {
                              Text(reply.detail)
                                .width('100%')
                                .fontSize($r('app.float.orca_meta_size'))
                                .lineHeight($r('app.float.orca_meta_line'))
                                .fontColor($r('app.color.orca_muted'))
                            }
                          }
                          .layoutWeight(1)
                          .alignItems(HorizontalAlign.Start)

                          if (reply.recommended) {
                            OrcaStatusPill({
                              label: t('bots.harmony.itemDetail.recommended'),
                              tone: 'accent'
                            })
                          }
                        }
                        .width('100%')
                        .constraintSize({ minHeight: 46 })
                        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                        .borderRadius(OrcaRadius.CONTROL)
                        .backgroundColor($r('app.color.orca_button_secondary_bg'))
                        .border({
                          width: reply.recommended ? 1 : 0.5,
                          color: reply.recommended ? $r('app.color.orca_blue') : $r('app.color.orca_border')
                        })
                        .alignItems(VerticalAlign.Center)
                        .enabled(!this.busy)
                        .stateStyles({
                          normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
                          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                        })
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                        .onClick(() => this.pickMultiStep(stepIdx, reply.label))
                      }, (reply: BotItemReply, idx: number) => `${this.item.uid}:m:${stepIdx}:${idx}:${reply.label}`)
                    }
                    .width('100%')
                    .alignItems(HorizontalAlign.Start)
                  }
                  }, (stepDecision: BotItemDecision, stepIdx: number) => `${this.item.uid}:step:${stepIdx}:${this.multiTick}`)

                  OrcaPrimaryButton({
                    label: t('bots.harmony.itemDetail.send'),
                    buttonHeight: 42,
                    isEnabled: this.canSendMultiAsk(),
                    loading: this.busy,
                    onTap: () => this.submitMultiAsk()
                  })
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          } else if (!isClosedBotItemStatus(this.item.status) && this.decision !== null) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.MD }) {
              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  if (this.activeBot) {
                    BotAvatarView({
                      avatarUri: this.activeBot.avatarUri ?? '',
                      mascot: this.activeBot.mascot ?? '',
                      avatarColor: this.activeBot.avatarColor ?? '',
                      avatarText: this.activeBot.avatarText ?? '',
                      avatarSize: 20
                    })
                  }
                  Row({ space: 5 }) {
                    Row()
                      .width(7)
                      .height(7)
                      .borderRadius(99)
                      .backgroundColor($r('app.color.orca_question'))
                    Text(t('bots.harmony.itemDetail.needsYourDecision'))
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_question_text'))
                      .flexShrink(1)
                      .constraintSize({ minWidth: 0 })
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .flexShrink(1)
                  .constraintSize({ minWidth: 0 })
                  .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                  .borderRadius(OrcaRadius.PILL)
                  .backgroundColor($r('app.color.orca_accent'))
                  .alignItems(VerticalAlign.Center)
                  Blank()
                  if (this.item.age) {
                    Text(this.item.age)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .maxLines(1)
                      .flexShrink(0)
                  }
                  OrcaIconButton({
                    symbol: this.askCardFolded ? OrcaIcons.CHEVRON_DOWN : $r('sys.symbol.chevron_up'),
                    iconSize: OrcaIconSize.SM,
                    buttonSize: 32,
                    a11yLabel: this.askCardFolded
                      ? t('bots.harmony.itemDetail.expandAsk')
                      : t('bots.harmony.itemDetail.collapseAsk'),
                    onTap: () => {
                      systemKits.haptics.impact('selection');
                      this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
                        this.askCardFolded = !this.askCardFolded;
                      });
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (!this.askCardFolded) {
                  if (this.decision!.question) {
                    Text(this.decision!.question)
                      .width('100%')
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .lineHeight($r('app.float.orca_body_line'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_foreground'))
                      .copyOption(CopyOptions.LocalDevice)
                  }

                  Column({ space: OrcaSpacing.SM }) {
                    ForEach(this.decision!.replies, (reply: BotItemReply, idx: number) => {
                      Row({ space: 10 }) {
                        Text(String(idx + 1))
                          .width(22)
                          .height(22)
                          .textAlign(TextAlign.Center)
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontWeight(FontWeight.Bold)
                          .fontColor(
                            reply.recommended
                              ? $r('app.color.orca_button_primary_fg')
                              : $r('app.color.orca_muted')
                          )
                          .backgroundColor(
                            reply.recommended
                              ? $r('app.color.orca_blue')
                              : $r('app.color.orca_accent')
                          )
                          .borderRadius(OrcaRadius.PILL)

                        Column({ space: OrcaSpacing.XXS }) {
                          Text(reply.label)
                            .width('100%')
                            .fontSize($r('app.float.orca_footnote_size'))
                            .lineHeight($r('app.float.orca_footnote_line'))
                            .fontWeight(reply.recommended ? FontWeight.Medium : FontWeight.Normal)
                            .fontColor($r('app.color.orca_foreground'))
                          if (reply.detail && reply.detail.trim().length > 0) {
                            Text(reply.detail)
                              .width('100%')
                              .fontSize($r('app.float.orca_meta_size'))
                              .lineHeight($r('app.float.orca_meta_line'))
                              .fontColor($r('app.color.orca_muted'))
                          }
                        }
                        .layoutWeight(1)
                        .alignItems(HorizontalAlign.Start)

                        if (reply.recommended) {
                          OrcaStatusPill({
                            label: t('bots.harmony.itemDetail.recommended'),
                            tone: 'accent'
                          })
                        }
                      }
                      .width('100%')
                      .constraintSize({ minHeight: 46 })
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                      .borderRadius(OrcaRadius.CONTROL)
                      .backgroundColor($r('app.color.orca_button_secondary_bg'))
                      .border({
                        width: reply.recommended ? 1 : 0.5,
                        color: reply.recommended ? $r('app.color.orca_blue') : $r('app.color.orca_border')
                      })
                      .alignItems(VerticalAlign.Center)
                      .enabled(!this.busy)
                      .stateStyles({
                        normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
                        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                      })
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                      .onClick(() => {
                        void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
                          this.isDictating = listening;
                        });
                        this.onRunAction('reply', reply.label, this.askQuestionId);
                      })
                    }, (reply: BotItemReply, idx: number) => `${this.item.uid}:${idx}:${reply.label}:${reply.recommended}`)

                    Row({ space: 10 }) {
                      Text(String(this.decision!.replies.length + 1))
                        .width(22)
                        .height(22)
                        .textAlign(TextAlign.Center)
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.orca_muted'))
                        .backgroundColor($r('app.color.orca_accent'))
                        .borderRadius(OrcaRadius.PILL)

                      Text(t('bots.harmony.itemDetail.other'))
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_footnote_size'))
                        .fontColor($r('app.color.orca_muted'))

                      if (this.supportsDictation()) {
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph(OrcaIcons.VOICE)
                            .fontSize(OrcaIconSize.MD)
                            .fontColor([$r('app.color.orca_muted')])
                        }
                        .width(32)
                        .height(32)
                        .padding(0)
                        .backgroundColor($r('app.color.orca_accent'))
                        .accessibilityText(t('bots.harmony.itemDetail.voiceInput'))
                        .enabled(!this.busy)
                        .onClick(() => {
                          this.handleStartOtherDictation();
                        })
                      }
                    }
                    .width('100%')
                    .constraintSize({ minHeight: 46 })
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                    .borderRadius(OrcaRadius.CONTROL)
                    .backgroundColor(Color.Transparent)
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({
                      normal: { .backgroundColor(Color.Transparent) },
                      pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                    })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                    .onClick(() => {
                      systemKits.haptics.impact('selection');
                      try {
                        this.getUIContext().getFocusController().requestFocus('botItemReplyInput');
                      } catch {
                        // Ignore focus controller fallback
                      }
                    })
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }

          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
            Row({ space: OrcaSpacing.MD }) {
              Text(t('bots.harmony.itemDetail.statusLabel'))
                .width(88)
                .fontSize($r('app.float.orca_footnote_size'))
                .fontColor($r('app.color.orca_muted'))
              this.clickableStatusPill()
            }
            .width('100%')
            .constraintSize({ minHeight: 46 })
            .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
            .alignItems(VerticalAlign.Center)

            Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG })
            if (this.canReassignCurrentItem()) {
              Row({ space: OrcaSpacing.MD }) {
                Text(t('bots.harmony.itemDetail.assigneeLabel'))
                  .width(88)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
                Row({ space: OrcaSpacing.XSM }) {
                  if (this.activeBot && !this.reassignedNameOverride) {
                    BotAvatarView({
                      avatarUri: this.activeBot.avatarUri ?? '',
                      mascot: this.activeBot.mascot ?? '',
                      avatarColor: this.activeBot.avatarColor ?? '',
                      avatarText: this.activeBot.avatarText ?? '',
                      avatarSize: 20
                    })
                  }
                  Text(this.reassignedNameOverride || this.item.assigneeName || this.botName || 'Bot')
                    .layoutWeight(1)
                    .constraintSize({ minWidth: 0 })
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.reassignBusy ? (this.isZh() ? '转派中…' : 'Updating…') : (this.isZh() ? '转派' : 'Reassign'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_blue'))
                  SymbolGlyph(OrcaIcons.CHEVRON_DOWN)
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_blue')])
                }
                .layoutWeight(1)
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
              .bindMenu(this.assigneeReassignMenu())
            } else {
              Row({ space: OrcaSpacing.MD }) {
                Text(t('bots.harmony.itemDetail.assigneeLabel'))
                  .width(88)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
                Row({ space: OrcaSpacing.XSM }) {
                  if (this.activeBot) {
                    BotAvatarView({
                      avatarUri: this.activeBot.avatarUri ?? '',
                      mascot: this.activeBot.mascot ?? '',
                      avatarColor: this.activeBot.avatarColor ?? '',
                      avatarText: this.activeBot.avatarText ?? '',
                      avatarSize: 20
                    })
                  }
                  Text(this.item.assigneeName || this.botName || 'Bot')
                    .layoutWeight(1)
                    .constraintSize({ minWidth: 0 })
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
            }

            if (this.item.chatId || this.item.chatTitle) {
              Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG })
              Row({ space: OrcaSpacing.MD }) {
                Text(t('bots.harmony.itemDetail.chatLabel'))
                  .width(88)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
                Row({ space: OrcaSpacing.XSM }) {
                  SymbolGlyph(OrcaIcons.CHAT)
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_blue')])
                  Text(this.item.chatTitle || t('bots.harmony.chatsSheet.home'))
                    .layoutWeight(1)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.item.chatId ? $r('app.color.orca_blue') : $r('app.color.orca_foreground'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.item.chatId) {
                    SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_muted')])
                  }
                }
                .layoutWeight(1)
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor(this.item.chatId ? $r('app.color.orca_pressed') : Color.Transparent) }
              })
              .onClick(() => {
                if (this.item.chatId) {
                  systemKits.haptics.impact('selection');
                  const chatId = this.item.chatId;
                  this.onClose();
                  this.onOpenChat(chatId);
                }
              })
            }

            if ((this.item.createdAt ?? 0) > 0 || this.item.age) {
              Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG })
              Row({ space: OrcaSpacing.MD }) {
                Text(t('bots.harmony.itemDetail.createdLabel'))
                  .width(88)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
                Text(this.formatCreatedAt(this.item.createdAt) || this.item.age)
                  .layoutWeight(1)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
            }
          }

          if (this.detailLoading && this.detailEvents.length === 0) {
            OrcaSkeletonCard({ rowCount: 2 })
          } else if (this.detailEvents.length > 0) {
            this.activitySectionHeader()
            if (!this.earlierExpanded && this.activityFoldSplit().earlier.length > 0) {
              Row({ space: OrcaSpacing.XSM }) {
                SymbolGlyph($r('sys.symbol.clock'))
                  .fontSize(OrcaIconSize.SM)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.showEarlierLabel(this.activityFoldSplit().earlier.length))
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_blue'))
              }
              .width('100%')
              .constraintSize({ minHeight: 40 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(OrcaRadius.CONTROL)
              .backgroundColor($r('app.color.orca_card'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .stateStyles({
                normal: { .backgroundColor($r('app.color.orca_card')) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                  this.earlierExpanded = true;
                });
              })
            }
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              ForEach(this.visibleActivityEvents(), (ev: BotItemActivityEvent, idx: number) => {
                if (idx > 0) {
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: 42 })
                }
                if (this.isAskEventFolded(ev)) {
                  Row({ space: OrcaSpacing.SM }) {
                    SymbolGlyph($r('sys.symbol.checkmark'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_muted')])
                    Text(ev.summary || ev.text || t('bots.harmony.itemDetail.answeredAsk'))
                      .layoutWeight(1)
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (ev.age) {
                      Text(ev.age)
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                    SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                      .fontSize(OrcaIconSize.XS)
                      .fontColor([$r('app.color.orca_muted')])
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 44 })
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.LG, top: 8, bottom: 8 })
                  .alignItems(VerticalAlign.Center)
                  .stateStyles({
                    normal: { .backgroundColor(Color.Transparent) },
                    pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                  })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
                  .onClick(() => this.expandFoldedAsk(ev.id))
                } else {
                  Row({ space: 10 }) {
                    Column({ space: OrcaSpacing.XS }) {
                      if (this.activeBot) {
                        BotAvatarView({
                          avatarUri: this.activeBot.avatarUri ?? '',
                          mascot: this.activeBot.mascot ?? '',
                          avatarColor: this.activeBot.avatarColor ?? '',
                          avatarText: this.activeBot.avatarText ?? '',
                          avatarSize: 20
                        })
                      } else {
                        Row()
                          .width(8)
                          .height(8)
                          .borderRadius(99)
                          .backgroundColor($r('app.color.orca_border'))
                      }
                      if (idx < this.visibleActivityEvents().length - 1) {
                        Column()
                          .width(1.5)
                          .height(14)
                          .backgroundColor($r('app.color.orca_separator'))
                      }
                    }
                    .width(20)
                    .alignItems(HorizontalAlign.Center)

                    Column({ space: OrcaSpacing.XS }) {
                      Row({ space: OrcaSpacing.SM }) {
                        Text(ev.actorName || this.botName || 'Bot')
                          .fontSize($r('app.float.orca_footnote_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_foreground'))
                        if (ev.summary) {
                          Text(ev.summary)
                            .layoutWeight(1)
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontColor($r('app.color.orca_muted'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        } else {
                          Blank()
                        }
                        if (ev.age) {
                          Text(ev.age)
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontColor($r('app.color.orca_muted'))
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      if (ev.text && ev.text.trim().length > 0) {
                        Text(ev.text)
                          .width('100%')
                          .fontSize($r('app.float.orca_footnote_size'))
                          .lineHeight($r('app.float.orca_footnote_line'))
                          .fontColor($r('app.color.orca_foreground'))
                          .copyOption(CopyOptions.LocalDevice)
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                  }
                  .width('100%')
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.LG, top: 10, bottom: 10 })
                  .alignItems(VerticalAlign.Top)
                }
              }, (ev: BotItemActivityEvent, idx: number) => `ev:${this.item.uid}:${idx}:${ev.id}:${this.expandedAskIds.includes(ev.id) ? 1 : 0}`)
            }
          }
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.XL })
        .alignItems(HorizontalAlign.Start)
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
      .onDidScroll(() => {
        const yOffset = this.scrollController.currentOffset().yOffset;
        const nextAway = yOffset > 64;
        if (nextAway !== this.titleScrolledAway) {
          this.titleScrolledAway = nextAway;
        }
      })

      if (!isClosedBotItemStatus(this.item.status) || this.totalItems > 1) {
        Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)
        Column({ space: OrcaSpacing.XS }) {
          if (!isClosedBotItemStatus(this.item.status)) {
            Row({ space: OrcaSpacing.SM }) {
              Column() {
                OrcaTextField({
                  value: this.replyDraft,
                  placeholder: this.isDictating
                    ? t('bots.harmony.itemDetail.listeningPlaceholder')
                    : t('bots.harmony.itemDetail.replyPlaceholder'),
                  fieldHeight: OrcaTouch.ICON_BUTTON,
                  fieldRadius: OrcaRadius.SURFACE,
                  fieldBg: $r('app.color.orca_sheet_group'),
                  onChange: (val: string) => {
                    this.onReplyDraftChange(val);
                  },
                  onSubmit: () => {
                    this.submitReply();
                  }
                })
              }
              .id('botItemReplyInput')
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
                    : $r('app.color.orca_sheet_group')
                )
                .border({ width: 0.5, color: $r('app.color.orca_border') })
                .enabled(!this.busy)
                .opacity(!this.busy ? 1 : OrcaFeedback.DISABLED_OPACITY)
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
                isEnabled: this.replyDraft.trim().length > 0 && !this.busy,
                onTap: () => {
                  this.submitReply();
                }
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }

          if (this.totalItems > 1) {
            Row({ space: OrcaSpacing.MD }) {
              OrcaIconButton({
                symbol: $r('sys.symbol.chevron_up'),
                iconSize: OrcaIconSize.MD,
                buttonSize: 36,
                isEnabled: this.itemIndex > 0,
                a11yLabel: t('bots.harmony.itemDetail.prevItem'),
                onTap: () => {
                  void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
                    this.isDictating = listening;
                  });
                  this.onStepItem(-1);
                }
              })
              Text(this.placeOfLabel())
                .fontSize($r('app.float.orca_footnote_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              OrcaIconButton({
                symbol: OrcaIcons.CHEVRON_DOWN,
                iconSize: OrcaIconSize.MD,
                buttonSize: 36,
                isEnabled: this.itemIndex >= 0 && this.itemIndex < this.totalItems - 1,
                a11yLabel: t('bots.harmony.itemDetail.nextItem'),
                onTap: () => {
                  void this.dictation.stop(this.kits, this.keepScreenOn, (listening: boolean) => {
                    this.isDictating = listening;
                  });
                  this.onStepItem(1);
                }
              })
            }
            .width('100%')
            .constraintSize({ minHeight: 38 })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: 10,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.MD)
        })
        .attributeModifier(orcaImmersiveSurface('bar', false))
      }
    }
    .width('100%')
    .height('100%')
  }
}
