import { SessionTab } from '../../application/agent-catalog-service';
import {
  BotItemRespondExtra,
  BotNotificationsPatchBase,
  BotSettingsData,
  BotSettingsPatch,
  filterOpenBotChats,
  filterOpenBotItems,
  formatBotCountBadge,
  markBotChatsSeen,
  markBotItemsOpened,
  startBotSession
} from '../../application/bot-management-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { BotChatEntry, BotItemEntry, ChatAgent, chatAgents, HomeRow } from '../../mobile/orca-mobile';
import { PairedHost } from '../../persistence/host-store';
import { PdfExportSection } from '../../platform/contracts';
import {
  buildBotKnockSharePayload,
  KnockSharePayload
} from '../../platform/knock-share-context-service';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showConfirmDialog, showHarmonySnackBar } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaSkeletonCard
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  horizontalInset,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar } from '../../ui/StatusViews';
import { BotDetailChatsTab } from './BotDetailChatsTab';
import { BotDetailItemsTab } from './BotDetailItemsTab';
import { BotDetailSettingsTab } from './BotDetailSettingsTab';

@ComponentV2
struct BotDetailSegmentedTabs {
  @Param labels: string[] = [];
  @Param selectedIndex: number = 0;
  @Event onSelect: (index: number) => void = () => {};

  build() {
    Row({ space: OrcaSpacing.XS }) {
      ForEach(this.labels, (label: string, idx: number) => {
        Button({ type: ButtonType.Capsule }) {
          Text(label)
            .fontSize($r('app.float.orca_buttoncompact_size'))
            .fontWeight(this.selectedIndex === idx ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(
              this.selectedIndex === idx
                ? $r('app.color.orca_button_primary_fg')
                : $r('app.color.orca_foreground')
            )
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        }
        .layoutWeight(1)
        .height(36)
        .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
        .backgroundColor(
          this.selectedIndex === idx
            ? $r('app.color.orca_button_primary_bg')
            : Color.Transparent
        )
        .stateEffect(false)
        .hoverEffect(HoverEffect.Highlight)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
        .animation({ curve: OrcaMotion.SPRING_SNAPPY })
        .onClick(() => this.onSelect(idx))
      }, (label: string, idx: number) => `${idx}:${label}`)
    }
    .width('100%')
    .padding(OrcaSpacing.XS)
    .borderRadius(OrcaRadius.PILL)
    .backgroundColor($r('app.color.orca_panel'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
  }
}

@ComponentV2
export struct BotDetailScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param botId: string = '';
  @Event onBack: () => void = () => {};
  @Event onOpenSession: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private unregisterKnockShare: (() => void) | null = null;
  @Local private activeTab: number = 0;
  @Local private editName: string = '';
  @Local private editAgent: string = '';
  @Local private editModel: string = '';
  @Local private syncedSettingsKey: string = '';
  @Local private showExportSheet: boolean = false;
  @Local private exporting: boolean = false;

  @Computed
  private get trackedBotSettings(): BotSettingsData | null {
    return this.store.botDetailSettings;
  }

  @Computed
  private get tabLabels(): string[] {
    const itemsCount = this.pendingItemsCount();
    const chatsCount = filterOpenBotChats(this.store.botDetailChats).length;
    return [
      t('bots.detail.tabItems') + (itemsCount > 0 ? ` (${formatBotCountBadge(itemsCount)})` : ''),
      t('bots.detail.tabChats') + (chatsCount > 0 ? ` (${formatBotCountBadge(chatsCount)})` : ''),
      t('bots.detail.tabSettings')
    ];
  }

  aboutToAppear(): void {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    if (hId && bId) {
      if (this.store.activeBotHostId !== hId || this.store.activeBotId !== bId) {
        void this.store.openBotDetail(hId, bId);
      } else if (!this.store.botDetailLoading && !this.store.botDetailSettings) {
        void this.store.loadBotDetail(hId, bId);
      }
      if (this.activeTab === 0) {
        this.markItemsTabOpened(hId, bId);
      }
    }
    this.syncSettingsDraftIfNeeded();
    this.unregisterKnockShare = systemKits.knockShare.registerContext('bot-detail-screen', 'bot', () => {
      return this.buildKnockShareContext();
    });
  }

  aboutToDisappear(): void {
    if (this.unregisterKnockShare) {
      this.unregisterKnockShare();
      this.unregisterKnockShare = null;
    }
  }

  private buildKnockShareContext(): KnockSharePayload | null {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    if (!hId || !bId) {
      return null;
    }
    const row = this.resolvedBotRow();
    const settings = this.store.botDetailSettings;
    const homeChat = this.store.botDetailChats.find((c: BotChatEntry) => c.home) ?? this.store.botDetailChats[0];
    return buildBotKnockSharePayload({
      hostId: hId,
      hostName: this.resolvedHostName(),
      botId: bId,
      botName: this.resolvedBotName(),
      agentLabel: settings?.agent || row?.botAgent || '',
      modelLabel: settings?.model || '',
      pendingItemsCount: this.pendingItemsCount(),
      openChatsCount: filterOpenBotChats(this.store.botDetailChats).length,
      paused: this.isBotPaused(),
      worktreeId: row?.workspace || '',
      homeSessionKey: row?.botSession || homeChat?.id || ''
    });
  }

  private markItemsTabOpened(hostId: string, botId: string): void {
    if (!hostId || !botId || !this.store.service) {
      return;
    }
    const client = this.store.service.clientForExecutionHost(
      hostId,
      this.store.botDetailStore.activeBotExecutionHost
    );
    void markBotItemsOpened(client, botId);
  }

  @Monitor('trackedBotSettings')
  private onBotSettingsChanged(): void {
    if (this.activeTab === 2 || !this.syncedSettingsKey) {
      this.syncSettingsDraftIfNeeded();
    }
  }

  private effectiveHostId(): string {
    return this.hostId || this.store.activeBotHostId;
  }

  private effectiveBotId(): string {
    return this.botId || this.store.activeBotId;
  }

  private resolvedBotRow(): HomeRow | null {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    const list = this.store.hostBotsByHost.get(hId) ?? this.store.feedBots;
    const live = list.find((r: HomeRow) => r.botId === bId && r.hostId === hId)
      ?? list.find((r: HomeRow) => r.botId === bId)
      ?? null;
    if (live) {
      return live;
    }
    if (this.store.activeBotRow && this.store.activeBotRow.botId === bId) {
      return this.store.activeBotRow;
    }
    return null;
  }

  private resolvedHostName(): string {
    const hId = this.effectiveHostId();
    const host = this.store.hosts.find((h: PairedHost) => h.id === hId);
    const rawName = host?.name ?? this.resolvedBotRow()?.desktopName ?? '';
    return this.store.displayHostName(hId, rawName);
  }

  private resolvedBotName(): string {
    const settings = this.store.botDetailSettings;
    if (settings && settings.name) {
      return settings.name;
    }
    return this.resolvedBotRow()?.title ?? 'Bot';
  }

  private isBotPaused(): boolean {
    if (this.store.botDetailSettings) {
      return this.store.botDetailSettings.paused;
    }
    return this.resolvedBotRow()?.paused === true;
  }

  private pendingItemsCount(): number {
    let count = 0;
    for (const item of filterOpenBotItems(this.store.botDetailItems)) {
      if (item.needsYou || item.status === 'needs_you') {
        count++;
      }
    }
    return count;
  }

  private editableAgents(): ChatAgent[] {
    const enabled = this.store.enabledAgentsForHost(this.effectiveHostId());
    if (this.editAgent && !enabled.some((a: ChatAgent) => a.id === this.editAgent)) {
      const current = chatAgents.find((a: ChatAgent) => a.id === this.editAgent);
      if (current) {
        return enabled.concat([current]);
      }
    }
    return enabled;
  }

  private syncSettingsDraftIfNeeded(): void {
    const settings = this.store.botDetailSettings;
    const key = settings
      ? `${settings.hostId}:${settings.botId}:${settings.name}:${settings.agent}:${settings.model}`
      : '';
    if (key && key !== this.syncedSettingsKey) {
      this.syncedSettingsKey = key;
      this.editName = settings!.name;
      this.editAgent = settings!.agent || (chatAgents.length > 0 ? chatAgents[0].id : 'claude');
      this.editModel = settings!.model;
    }
  }

  private async openResolvedBotSession(row: HomeRow): Promise<void> {
    const hId = row.hostId || this.effectiveHostId();
    const bId = row.botId || this.effectiveBotId();
    if (hId) {
      this.store.activeBotHostId = hId;
    }
    if (bId) {
      this.store.activeBotId = bId;
    }
    if (!this.store.activeBotRow && row.botId) {
      this.store.activeBotRow = row;
    }

    let sessionId = row.botSession ?? '';
    if (!sessionId) {
      const homeChat = this.store.botDetailChats.find((c: BotChatEntry) => c.home) ?? this.store.botDetailChats[0];
      if (homeChat?.id) {
        sessionId = homeChat.id;
      }
    }
    if (!sessionId && bId && hId && this.store.service) {
      try {
        const host = this.store.hosts.find((item: PairedHost) => item.id === hId);
        if (host && !this.store.connectedIds.includes(hId)) {
          await this.store.service.openHost(host);
        }
        const botExecHost = row.executionHostId || this.store.botDetailStore.activeBotExecutionHost;
        const startedId = await startBotSession(
          this.store.service.clientForExecutionHost(hId, botExecHost),
          bId
        );
        if (startedId) {
          sessionId = startedId;
          void this.store.loadBotDetail(hId, bId);
        }
      } catch {
        // Fall through to openCatalogRow / error banner below
      }
    }

    const targetRow: HomeRow = {
      key: row.key,
      title: row.title || this.resolvedBotName(),
      detail: row.detail,
      workspace: row.workspace || (bId ? `bot:${bId}` : ''),
      pane: sessionId || row.pane || '',
      hostId: hId,
      executionHost: row.executionHost,
      executionHostId: row.executionHostId || this.store.botDetailStore.activeBotExecutionHost,
      botId: bId,
      botSession: sessionId,
      botAgent: row.botAgent || this.store.botDetailSettings?.agent || '',
      avatarUri: row.avatarUri ?? '',
      mascot: row.mascot ?? '',
      avatarColor: row.avatarColor ?? '',
      avatarText: row.avatarText ?? ''
    };

    if (sessionId) {
      if (hId && this.store.service) {
        const seenClient = this.store.service.clientForExecutionHost(
          hId,
          targetRow.executionHostId ?? ''
        );
        void markBotChatsSeen(seenClient, [sessionId]);
      }
      void this.store.openCatalogRow(targetRow);
      this.onOpenSession();
      return;
    }

    const opened = await this.store.openCatalogRow(targetRow);
    if (opened) {
      this.onOpenSession();
      return;
    }
    if (sessionId && hId && this.store.service) {
      const host = this.store.hosts.find((item: PairedHost) => item.id === hId);
      if (host) {
        this.store.currentHost = host;
        this.store.workspaces = this.store.catalogStore.mergedHostWorkspaces(host.id);
        this.store.selectedWorkspace = targetRow.workspace;
        this.store.selectedExecutionHost = targetRow.executionHostId ||
          this.store.catalogStore.resolveExecutionHostForWorkspace(host.id, targetRow.workspace);
        this.store.sessions = [];
        const paneKey = targetRow.pane || sessionId;
        const botTab = new SessionTab(
          paneKey,
          targetRow.title,
          '',
          '',
          targetRow.botAgent ?? '',
          sessionId,
          '',
          paneKey
        );
        this.store.prepareSession(botTab);
        this.onOpenSession();
        return;
      }
    }
    showHarmonySnackBar(
      this.getUIContext(),
      this.store.bannerMessage || t('bots.harmony.detailScreen.couldNotOpenChat'),
      true
    );
  }

  private async openHomeBotChat(): Promise<void> {
    const base = this.resolvedBotRow();
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    const settings = this.store.botDetailSettings;
    if (!base && !settings && !bId) {
      showHarmonySnackBar(
        this.getUIContext(),
        t('bots.harmony.detailScreen.sessionUnavailable'),
        true
      );
      return;
    }
    const row: HomeRow = base ?? {
      title: this.resolvedBotName(),
      detail: '',
      workspace: bId ? `bot:${bId}` : '',
      pane: '',
      hostId: hId,
      executionHost: this.store.botDetailStore.activeBotRow?.executionHost,
      executionHostId: this.store.botDetailStore.activeBotExecutionHost,
      botId: bId,
      botSession: '',
      botAgent: settings?.agent ?? '',
      mascot: settings?.mascot ?? '',
      avatarColor: settings?.avatarColor ?? ''
    };
    systemKits.haptics.impact('selection');
    await this.openResolvedBotSession(row);
  }

  private async openChatThread(chat: BotChatEntry): Promise<void> {
    const base = this.resolvedBotRow();
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    const threadRow: HomeRow = {
      title: chat.title || this.resolvedBotName(),
      detail: chat.lastAsked || chat.lastSaid || '',
      workspace: base?.workspace || (bId ? `bot:${bId}` : ''),
      pane: chat.id || base?.pane || '',
      hostId: hId,
      executionHost: base?.executionHost,
      executionHostId: base?.executionHostId || this.store.botDetailStore.activeBotExecutionHost,
      botId: bId,
      botSession: chat.id || base?.botSession || '',
      botAgent: this.store.botDetailSettings?.agent || base?.botAgent || '',
      avatarUri: base?.avatarUri ?? '',
      mascot: (this.store.botDetailSettings?.mascot || base?.mascot) ?? '',
      avatarColor: (this.store.botDetailSettings?.avatarColor || base?.avatarColor) ?? ''
    };
    systemKits.haptics.impact('selection');
    await this.openResolvedBotSession(threadRow);
  }

  private async openItemChat(chatId: string): Promise<void> {
    const matched = this.store.botDetailChats.find((c: BotChatEntry) => c.id === chatId);
    if (matched) {
      await this.openChatThread(matched);
      return;
    }
    await this.openChatThread({
      id: chatId,
      title: this.resolvedBotName(),
      lastActivityAt: Date.now(),
      age: '',
      lastAsked: '',
      lastSaid: '',
      home: false,
      closed: false
    });
  }

  private async handleItemAction(
    item: BotItemEntry,
    action: string,
    reply?: string,
    requestId?: string,
    until?: number
  ): Promise<boolean> {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    systemKits.haptics.impact('medium');
    let extra: BotItemRespondExtra | undefined = undefined;
    if (action === 'snooze' || action === 'unsnooze') {
      extra = {
        othersLastEventId: item.othersLastEventId || undefined,
        until: until
      };
    } else if (action === 'reply') {
      extra = {
        questionId: item.question?.eventId || undefined,
        requestId: requestId || undefined,
        hostCapabilities: this.store.service?.capabilities.get(hId) ?? []
      };
    }
    const ok = await this.store.respondBotItem(
      hId,
      bId,
      item.uid,
      action,
      reply,
      extra
    );
    if (ok) {
      systemKits.haptics.notify('success');
    }
    return ok;
  }

  private async saveProfileSettings(): Promise<void> {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    const trimmedName = this.editName.trim();
    if (!trimmedName) {
      showHarmonySnackBar(this.getUIContext(), t('bots.harmony.detailScreen.nameEmpty'), true);
      return;
    }
    systemKits.haptics.impact('medium');
    const prevAgent = this.store.botDetailSettings?.agent ?? '';
    const prevModel = this.store.botDetailSettings?.model ?? '';
    const trimmedModel = this.editModel.trim();
    const patch: BotSettingsPatch = {
      name: trimmedName,
      agent: this.editAgent
    };
    if (this.editAgent !== prevAgent && prevAgent.length > 0 && trimmedModel.length === 0) {
      patch.clearLaunch = true;
    } else if (trimmedModel !== prevModel) {
      if (trimmedModel.length > 0) {
        patch.model = trimmedModel;
      } else if (prevModel.length > 0) {
        patch.clearLaunch = true;
      }
    }
    const ok = await this.store.updateBotSettings(hId, bId, patch);
    if (ok) {
      showHarmonySnackBar(this.getUIContext(), t('bots.harmony.detailScreen.settingsSaved'), false);
    } else if (this.store.bannerMessage) {
      showHarmonySnackBar(this.getUIContext(), this.store.bannerMessage, true);
    }
  }

  private async updateNotifications(
    needsPermission: boolean,
    taskComplete: boolean,
    couldNotFinish: boolean,
    base: BotNotificationsPatchBase
  ): Promise<void> {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    await this.store.updateBotSettings(hId, bId, {
      notifyNeedsPermission: needsPermission,
      notifyTaskComplete: taskComplete,
      notifyCouldNotFinish: couldNotFinish,
      currentNotifications: base
    });
  }

  private async triggerDeleteBot(): Promise<void> {
    const hId = this.effectiveHostId();
    const bId = this.effectiveBotId();
    const name = this.resolvedBotName();
    systemKits.haptics.notify('warning');

    const nameParams: I18nParams = {};
    nameParams['name'] = name;

    const availability = await systemKits.auth.isAvailable();
    if (availability.available) {
      const auth = await systemKits.auth.authenticate({
        title: t('bots.harmony.detailScreen.deleteAuthTitle', nameParams),
        reason: t('bots.harmony.detailScreen.deleteAuthReason'),
        allowPinFallback: true
      });
      if (!auth.authenticated) {
        if (!auth.cancelled) {
          showHarmonySnackBar(this.getUIContext(), auth.message, true);
        }
        return;
      }
      const deleted = await this.store.deleteBot(hId, bId);
      if (deleted) {
        this.onBack();
      }
      return;
    }

    showConfirmDialog({
      title: t('bots.harmony.detailScreen.deleteTitle'),
      message: t('bots.harmony.detailScreen.deleteMessage', nameParams),
      confirmLabel: t('common.delete'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.store.deleteBot(hId, bId).then((deleted: boolean) => {
          if (deleted) {
            this.onBack();
          }
        });
      }
    }, this.getUIContext());
  }

  private buildSummaryText(): string {
    const name = this.resolvedBotName();
    const host = this.resolvedHostName();
    const settings = this.store.botDetailSettings;
    const lines: string[] = [
      `Bot: ${name}`,
      host ? `Host: ${host}` : '',
      `Status: ${this.isBotPaused() ? 'Paused' : 'Active'}`,
      settings?.agent ? `Agent: ${settings.agent}` : '',
      settings?.model ? `Model: ${settings.model}` : '',
      `Pending Items: ${this.pendingItemsCount()} / ${this.store.botDetailItems.length}`,
      `Chats: ${this.store.botDetailChats.length}`
    ];
    return lines.filter((line: string) => line.length > 0).join('\n');
  }

  private async shareBotSummary(): Promise<void> {
    this.showExportSheet = false;
    systemKits.haptics.impact('selection');
    const result = await systemKits.share.shareText({
      title: this.resolvedBotName(),
      text: this.buildSummaryText(),
      description: this.resolvedHostName()
    });
    if (!result.ok) {
      showHarmonySnackBar(this.getUIContext(), result.message, true);
    }
  }

  private async exportBotPdf(): Promise<void> {
    if (this.exporting) {
      return;
    }
    this.showExportSheet = false;
    this.exporting = true;
    systemKits.haptics.impact('medium');
    try {
      const sections: PdfExportSection[] = [
        {
          heading: t('bots.harmony.detailScreen.overview'),
          body: this.buildSummaryText()
        }
      ];
      if (this.store.botDetailItems.length > 0) {
        const itemsBody = this.store.botDetailItems
          .map((item: BotItemEntry) => `- [${item.needsYou ? 'NEEDS YOU' : item.status}] ${item.title}${item.description ? ': ' + item.description : ''}`)
          .join('\n');
        sections.push({
          heading: t('bots.harmony.detailScreen.exportItems'),
          body: itemsBody
        });
      }
      if (this.store.botDetailChats.length > 0) {
        const chatsBody = this.store.botDetailChats
          .map((chat: BotChatEntry) => `- ${chat.title || 'Chat'} (${chat.age || 'recent'}): ${chat.lastAsked || chat.lastSaid || ''}`)
          .join('\n');
        sections.push({
          heading: t('bots.harmony.detailScreen.exportChats'),
          body: chatsBody
        });
      }
      const res = await systemKits.pdf.exportAndSharePdf({
        title: `Orca Bot - ${this.resolvedBotName()}`,
        subtitle: this.resolvedHostName(),
        fileName: `orca-bot-${this.resolvedBotName()}`,
        sections: sections
      });
      if (!res.ok) {
        showHarmonySnackBar(this.getUIContext(), res.message, true);
      } else {
        systemKits.haptics.notify('success');
      }
    } finally {
      this.exporting = false;
    }
  }

  @Builder
  private headerTrailing() {
    Row({ space: OrcaSpacing.XS }) {
      OrcaIconButton({
        symbol: $r('sys.symbol.arrow_clockwise'),
        iconSize: OrcaIconSize.LG,
        a11yLabel: t('bots.harmony.detailScreen.refreshA11y'),
        onTap: () => {
          void this.store.loadBotDetail(this.effectiveHostId(), this.effectiveBotId());
        }
      })

      OrcaIconButton({
        symbol: $r('sys.symbol.share'),
        iconSize: OrcaIconSize.LG,
        a11yLabel: t('bots.harmony.detailScreen.shareExportA11y'),
        onTap: () => {
          this.showExportSheet = true;
        }
      })
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private exportSheetBuilder() {
    Column() {
      OrcaSheetHeader({
        title: t('bots.harmony.detailScreen.shareExportTitle'),
        actionLabel: t('common.done'),
        onAction: () => {
          this.showExportSheet = false;
        }
      })

      Column({ space: OrcaSpacing.MD }) {
        OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
          Row({ space: OrcaSpacing.MD }) {
            SymbolGlyph($r('sys.symbol.share'))
              .fontSize(OrcaIconSize.XL)
              .fontColor([$r('app.color.orca_foreground')])
            Text(t('bots.harmony.detailScreen.shareSummary'))
              .fontSize($r('app.float.orca_button_size'))
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')
          .constraintSize({ minHeight: 54 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
          .alignItems(VerticalAlign.Center)
          .stateStyles({
            normal: { .backgroundColor(Color.Transparent) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick(() => {
            systemKits.haptics.impact('light');
            void this.shareBotSummary();
          })

          Divider()
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)
            .margin({ left: OrcaSpacing.LG })

          Row({ space: OrcaSpacing.MD }) {
            SymbolGlyph(OrcaIcons.MD_NOTE)
              .fontSize(OrcaIconSize.XL)
              .fontColor([$r('app.color.orca_blue')])
            Text(t('bots.harmony.detailScreen.exportPdf'))
              .fontSize($r('app.float.orca_button_size'))
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')
          .constraintSize({ minHeight: 54 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
          .alignItems(VerticalAlign.Center)
          .stateStyles({
            normal: { .backgroundColor(Color.Transparent) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick(() => {
            systemKits.haptics.impact('light');
            void this.exportBotPdf();
          })
        }
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.XL)
      })
    }
    .width('100%')
  }

  build() {
    Column() {
      PageHeaderBar({
        title: this.resolvedBotName(),
        subtitle: this.resolvedHostName()
          + (this.isBotPaused() ? ` · ${t('bots.harmony.row.paused')}` : ''),
        showBack: true,
        onBack: () => {
          this.onBack();
        },
        trailing: () => {
          this.headerTrailing();
        }
      })

      Column() {
        BotDetailSegmentedTabs({
          labels: this.tabLabels,
          selectedIndex: this.activeTab,
          onSelect: (index: number) => {
            if (index >= 0 && index <= 2 && index !== this.activeTab) {
              systemKits.haptics.impact('selection');
              this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
                this.activeTab = index;
              });
              if (index === 0) {
                this.markItemsTabOpened(this.effectiveHostId(), this.effectiveBotId());
              } else if (index === 2) {
                this.syncSettingsDraftIfNeeded();
              }
            }
          }
        })
      }
      .width('100%')
      .padding({
        left: horizontalInset(this.metrics.windowBreakpoint),
        right: horizontalInset(this.metrics.windowBreakpoint),
        top: OrcaSpacing.SM,
        bottom: OrcaSpacing.XS
      })

      if (this.store.botDetailError.length > 0) {
        Column() {
          OrcaInlineBanner({
            message: this.store.botDetailError,
            tone: 'error',
            actionLabel: t('common.retry'),
            onAction: () => {
              void this.store.loadBotDetail(this.effectiveHostId(), this.effectiveBotId());
            }
          })
        }
        .width('100%')
        .padding({
          left: horizontalInset(this.metrics.windowBreakpoint),
          right: horizontalInset(this.metrics.windowBreakpoint),
          top: OrcaSpacing.XSM,
          bottom: OrcaSpacing.XS
        })
      }

      if (this.store.botDetailLoading && this.store.botDetailItems.length === 0 && this.store.botDetailChats.length === 0) {
        Column({ space: OrcaSpacing.MD }) {
          OrcaSkeletonCard({ rowCount: 4 })
        }
        .layoutWeight(1)
        .width('100%')
        .padding({
          left: horizontalInset(this.metrics.windowBreakpoint),
          right: horizontalInset(this.metrics.windowBreakpoint),
          top: OrcaSpacing.MD
        })
      } else if (this.activeTab === 0) {
        BotDetailItemsTab({
          items: this.store.botDetailItems,
          itemsSupported: this.store.botDetailItemsSupported,
          actionBusy: this.store.botActionBusy,
          botRow: this.resolvedBotRow(),
          botMascot: this.store.botDetailSettings?.mascot ?? '',
          botAvatarColor: this.store.botDetailSettings?.avatarColor ?? '',
          windowBreakpoint: this.metrics.windowBreakpoint,
          kits: this.store.kits,
          keepScreenOn: this.store.keepScreenOn,
          onOpenHomeChat: () => {
            void this.openHomeBotChat();
          },
          onOpenLinkedChat: (chatId: string) => {
            void this.openItemChat(chatId);
          },
          onItemAction: async (
            item: BotItemEntry,
            action: string,
            reply?: string,
            requestId?: string,
            until?: number
          ): Promise<boolean> => {
            return await this.handleItemAction(item, action, reply, requestId, until);
          },
          onDictationError: (message: string) => {
            this.store.setBanner(message, true);
          }
        })
      } else if (this.activeTab === 1) {
        BotDetailChatsTab({
          chats: this.store.botDetailChats,
          chatsSupported: this.store.botDetailChatsSupported,
          activeBot: this.resolvedBotRow(),
          botMascot: this.store.botDetailSettings?.mascot ?? '',
          botAvatarColor: this.store.botDetailSettings?.avatarColor ?? '',
          windowBreakpoint: this.metrics.windowBreakpoint,
          onOpenHomeChat: () => {
            void this.openHomeBotChat();
          },
          onOpenChatThread: (chat: BotChatEntry) => {
            void this.openChatThread(chat);
          }
        })
      } else {
        BotDetailSettingsTab({
          isPaused: this.isBotPaused(),
          actionBusy: this.store.botActionBusy,
          notifyNeedsPermission: this.store.botDetailSettings?.notifyNeedsPermission ?? true,
          notifyTaskComplete: this.store.botDetailSettings?.notifyTaskComplete ?? true,
          notifyCouldNotFinish: this.store.botDetailSettings?.notifyCouldNotFinish ?? true,
          editName: this.editName,
          editAgent: this.editAgent,
          editModel: this.editModel,
          agents: this.editableAgents(),
          windowBreakpoint: this.metrics.windowBreakpoint,
          onToggleActive: (active: boolean) => {
            void this.store.toggleBotActive(this.effectiveHostId(), this.effectiveBotId(), active);
          },
          onUpdateNotifications: (
            needsPermission: boolean,
            taskComplete: boolean,
            couldNotFinish: boolean,
            base: BotNotificationsPatchBase
          ) => {
            void this.updateNotifications(needsPermission, taskComplete, couldNotFinish, base);
          },
          onEditNameChange: (val: string) => {
            this.editName = val;
          },
          onEditAgentChange: (agentId: string) => {
            this.editAgent = agentId;
          },
          onEditModelChange: (val: string) => {
            this.editModel = val;
          },
          onSaveProfile: () => {
            void this.saveProfileSettings();
          },
          onDeleteBot: () => {
            void this.triggerDeleteBot();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet(
      this.showExportSheet!!,
      this.exportSheetBuilder(),
      orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.FIT_CONTENT)
    )
  }
}
