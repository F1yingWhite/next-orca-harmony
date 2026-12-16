import { BotAutomationEntry, formatBotCountBadge } from '../../application/bot-management-service';
import { formatShortDateTime } from '../../i18n/harmony-date-format';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { BotChatEntry, HomeRow } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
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

@ComponentV2
export struct BotChatsHistorySheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param botId: string = '';
  @Param botName: string = '';
  @Param activeBot: HomeRow | null = null;
  @Param currentSessionId: string = '';
  @Param embedded: boolean = false;

  @Event onSelectChat: (chat: BotChatEntry) => void = () => {};
  @Event onNewChat: () => void = () => {};
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Computed
  private get openChats(): BotChatEntry[] {
    const list = this.store.botDetailChats.filter((chat: BotChatEntry) => !chat.closed && !!chat.id);
    list.sort((a: BotChatEntry, b: BotChatEntry) => {
      if (a.home !== b.home) {
        return a.home ? -1 : 1;
      }
      return b.lastActivityAt - a.lastActivityAt;
    });
    return list;
  }

  @Computed
  private get closedChats(): BotChatEntry[] {
    const list = this.store.botDetailChats.filter((chat: BotChatEntry) => chat.closed && !!chat.id);
    list.sort((a: BotChatEntry, b: BotChatEntry) => b.lastActivityAt - a.lastActivityAt);
    return list;
  }

  private isChatCurrent(chat: BotChatEntry): boolean {
    return !!this.currentSessionId && chat.id === this.currentSessionId;
  }

  private chatsCountSubtitle(): string {
    const p: I18nParams = {};
    p['count'] = this.store.botDetailChats.length;
    const countText = t('bots.harmony.chatsSheet.countSubtitle', p);
    return this.botName ? `${this.botName} · ${countText}` : countText;
  }

  private chatsForGroup(group: string): BotChatEntry[] {
    return group === 'open' ? this.openChats : this.closedChats;
  }

  @Builder
  private chatSectionHeader(group: string) {
    Row({ space: OrcaSpacing.XSM }) {
      Text(group === 'open'
        ? t('bots.harmony.chatsSheet.openChats')
        : t('bots.harmony.chatsSheet.closedHistory'))
        .fontSize($r('app.float.orca_sectionheader_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
        .layoutWeight(1)
      OrcaStatusPill({
        label: formatBotCountBadge(this.chatsForGroup(group).length),
        tone: 'muted'
      })
    }
    .width('100%')
    .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XXS })
  }

  @Builder
  private chatGroupList(group: string) {
    OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
      ForEach(this.chatsForGroup(group), (chat: BotChatEntry, idx: number) => {
        Column() {
          if (idx > 0) {
            Divider()
              .color($r('app.color.orca_border'))
              .margin({ left: 44 })
          }
          Row({ space: 10 }) {
            if (chat.home && this.activeBot) {
              BotAvatarView({
                avatarUri: this.activeBot.avatarUri ?? '',
                mascot: this.activeBot.mascot ?? '',
                avatarColor: this.activeBot.avatarColor ?? '',
                avatarText: this.activeBot.avatarText ?? '',
                avatarSize: 22
              })
            } else {
              SymbolGlyph(OrcaIcons.CHAT)
                .fontSize(OrcaIconSize.MD)
                .fontColor([
                  this.isChatCurrent(chat)
                    ? $r('app.color.orca_blue')
                    : (chat.lastAsked ? $r('app.color.orca_question') : $r('app.color.orca_muted'))
                ])
            }

            Column({ space: 3 }) {
              Row({ space: OrcaSpacing.XSM }) {
                Text(
                  chat.title || (chat.home
                    ? t('bots.chat.home')
                    : t('bots.harmony.chatsSheet.chat'))
                )
                  .layoutWeight(1)
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .fontWeight(this.isChatCurrent(chat) || chat.lastAsked ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(
                    this.isChatCurrent(chat)
                      ? $r('app.color.orca_blue')
                      : (chat.closed ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
                  )
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (chat.home) {
                  OrcaStatusPill({
                    label: t('bots.harmony.chatsSheet.home'),
                    tone: 'accent'
                  })
                }

                if (chat.age) {
                  Text(chat.age)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (this.isChatCurrent(chat)) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(OrcaIconSize.MD)
                .fontColor([$r('app.color.orca_blue')])
            } else {
              SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_muted')])
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 58 })
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .stateStyles({
            normal: {
              .backgroundColor(this.isChatCurrent(chat) ? $r('app.color.orca_selected') : Color.Transparent)
            },
            pressed: {
              .backgroundColor($r('app.color.orca_pressed'))
            }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onClose();
            this.onSelectChat(chat);
          })
        }
        .width('100%')
      }, (chat: BotChatEntry) => `${group}:${chat.id}:${chat.lastActivityAt}:${chat.closed}:${chat.title}`)
    }
  }

  build() {
    Column() {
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
            SymbolGlyph(OrcaIcons.HISTORY)
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_blue')])
          }
          .width(34)
          .height(34)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
        }

        Column({ space: OrcaSpacing.XXS }) {
          Text(t('bots.harmony.chatsSheet.title'))
            .fontSize($r('app.float.orca_detailtitle_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.chatsCountSubtitle())
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0 })
        .alignItems(HorizontalAlign.Start)

        if (this.metrics.windowBreakpoint === 'sm') {
          Button({ type: ButtonType.Circle }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_button_primary_fg')])
            }
            .width('100%')
            .height('100%')
          }
          .width(36)
          .height(36)
          .padding(0)
          .backgroundColor($r('app.color.orca_button_primary_bg'))
          .accessibilityText(t('bots.harmony.chatsSheet.newChat'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.onClose();
            this.onNewChat();
          })
        } else {
          OrcaPrimaryButton({
            label: t('bots.harmony.chatsSheet.newChat'),
            leadingSymbol: $r('sys.symbol.plus'),
            fullWidth: false,
            buttonHeight: 34,
            onTap: () => {
              this.onClose();
              this.onNewChat();
            }
          })
        }

        OrcaIconButton({
          symbol: $r('sys.symbol.arrow_clockwise'),
          iconSize: OrcaIconSize.MD,
          buttonSize: 38,
          glass: true,
          a11yLabel: t('common.refresh'),
          onTap: () => {
            if (this.hostId && this.botId) {
              void this.store.loadBotDetail(this.hostId, this.botId);
            }
          }
        })

        if (!this.embedded) {
          OrcaIconButton({
            symbol: OrcaIcons.CLOSE,
            iconSize: OrcaIconSize.MD,
            a11yLabel: t('common.close'),
            onTap: () => this.onClose()
          })
        }
      }
      .width('100%')
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 14, bottom: 10 })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (!this.store.botDetailChatsSupported) {
            EmptyStateView({
              title: t('bots.harmony.chatsSheet.unsupportedTitle'),
              subtitle: t('bots.harmony.chatsSheet.unsupportedSubtitle')
            })
          } else if (this.store.botDetailLoading && this.store.botDetailChats.length === 0) {
            OrcaSkeletonCard({ rowCount: 3, showAvatar: false })
          } else if (this.store.botDetailChats.length === 0) {
            EmptyStateView({
              title: t('bots.harmony.chatsSheet.emptyTitle'),
              subtitle: t('bots.harmony.chatsSheet.emptySubtitle')
            })
          } else {
            if (this.openChats.length > 0) {
              this.chatSectionHeader('open')
              this.chatGroupList('open')
            }
            if (this.closedChats.length > 0) {
              this.chatSectionHeader('closed')
              this.chatGroupList('closed')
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
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct BotAutomationsSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param botId: string = '';
  @Param botName: string = '';
  @Param activeBot: HomeRow | null = null;
  @Param embedded: boolean = false;

  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private busyAutomationId: string = '';

  aboutToAppear(): void {
    if (this.hostId && this.botId && !this.store.botDetailAutomationsLoading) {
      void this.store.loadBotAutomations(this.hostId, this.botId);
    }
  }

  private formatTimestamp(ts: number): string {
    if (!ts || ts <= 0) {
      return '';
    }
    return formatShortDateTime(ts);
  }

  private automationsCountSubtitle(): string {
    const p: I18nParams = {};
    p['count'] = this.store.botDetailAutomations.length;
    const countText = t('bots.harmony.automationsSheet.countSubtitle', p);
    return this.botName ? `${this.botName} · ${countText}` : countText;
  }

  private async handleToggle(item: BotAutomationEntry, nextEnabled: boolean): Promise<void> {
    if (!this.hostId || !this.botId || this.busyAutomationId) {
      return;
    }
    systemKits.haptics.impact('selection');
    this.busyAutomationId = item.id;
    try {
      await this.store.toggleBotAutomation(this.hostId, this.botId, item.id, nextEnabled);
    } finally {
      this.busyAutomationId = '';
    }
  }

  private async handleRunNow(item: BotAutomationEntry): Promise<void> {
    if (!this.hostId || this.busyAutomationId) {
      return;
    }
    systemKits.haptics.impact('medium');
    this.busyAutomationId = item.id;
    try {
      const ok = await this.store.runBotAutomationNow(this.hostId, item.id);
      if (ok && this.botId) {
        void this.store.loadBotAutomations(this.hostId, this.botId);
      }
    } finally {
      this.busyAutomationId = '';
    }
  }

  private resolvedTriggerKind(item: BotAutomationEntry): 'scheduled' | 'event' | 'wait' | 'tidy' {
    if (item.triggerKind) {
      return item.triggerKind;
    }
    if (item.id === '__tidy_up__') {
      return 'tidy';
    }
    if (item.isWait) {
      return 'wait';
    }
    if (item.rrule && item.rrule.trim().length > 0) {
      return 'scheduled';
    }
    return 'event';
  }

  private automationLeadingSymbol(item: BotAutomationEntry): Resource {
    const kind = this.resolvedTriggerKind(item);
    if (kind === 'scheduled') {
      return $r('sys.symbol.calendar_badge_clock');
    }
    if (kind === 'tidy') {
      return $r('sys.symbol.moon');
    }
    if (kind === 'wait') {
      return $r('sys.symbol.hourglass');
    }
    return OrcaIcons.QUICK_COMMANDS;
  }

  private automationLeadingColor(item: BotAutomationEntry): Resource {
    if (item.failing) {
      return $r('app.color.orca_destructive');
    }
    if (!item.enabled) {
      return $r('app.color.orca_muted');
    }
    const kind = this.resolvedTriggerKind(item);
    if (kind === 'event') {
      return $r('app.color.orca_working');
    }
    if (kind === 'wait') {
      return $r('app.color.orca_muted');
    }
    return $r('app.color.orca_blue');
  }

  private compactNextRunLabel(item: BotAutomationEntry): string {
    if (!item.enabled) {
      return '';
    }
    if (item.nextRunLabel && item.nextRunLabel.trim().length > 0) {
      return item.nextRunLabel.trim();
    }
    if (this.resolvedTriggerKind(item) === 'scheduled' && item.nextRunAt > 0) {
      return this.formatTimestamp(item.nextRunAt);
    }
    return '';
  }

  @Builder
  private automationCardView(item: BotAutomationEntry) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.automationLeadingSymbol(item))
            .fontSize(OrcaIconSize.LG)
            .fontColor([this.automationLeadingColor(item)])
        }
        .width(28)
        .height(28)
        .borderRadius(OrcaRadius.TILE)
        .backgroundColor($r('app.color.orca_accent'))

        Column({ space: OrcaSpacing.XXS }) {
          Row({ space: OrcaSpacing.XSM }) {
            Text(item.name || t('bots.harmony.automationsSheet.defaultName'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor(item.enabled ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.resolvedTriggerKind(item) === 'wait') {
              OrcaStatusPill({
                label: t('bots.harmony.automationsSheet.waitBadge'),
                tone: 'accent'
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (item.triggersSummary || item.rrule) {
            Text(item.triggersSummary || item.rrule)
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          if (this.metrics.windowBreakpoint === 'sm' && this.compactNextRunLabel(item).length > 0) {
            Text(this.compactNextRunLabel(item))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0 })
        .alignItems(HorizontalAlign.Start)

        if (this.metrics.windowBreakpoint !== 'sm' && this.compactNextRunLabel(item).length > 0) {
          Text(this.compactNextRunLabel(item))
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .flexShrink(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        if (!item.isWait && this.resolvedTriggerKind(item) !== 'tidy') {
          Toggle({ type: ToggleType.Switch, isOn: item.enabled })
            .selectedColor($r('app.color.orca_blue'))
            .enabled(!this.busyAutomationId)
            .onChange((isOn: boolean) => {
              if (isOn !== item.enabled) {
                void this.handleToggle(item, isOn);
              }
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (item.failing || item.lastRunStatus || (!item.isWait && this.resolvedTriggerKind(item) !== 'tidy')) {
        Row({ space: OrcaSpacing.SM }) {
          Row() {
            if (item.failing || item.lastRunStatus) {
              Text(
                item.failing
                  ? t('bots.harmony.automationsSheet.lastRunFailed')
                  : (item.lastRunAt > 0
                    ? `${item.lastRunStatus} · ${this.formatTimestamp(item.lastRunAt)}`
                    : item.lastRunStatus)
              )
                .fontSize($r('app.float.orca_badge_size'))
                .fontColor(item.failing ? $r('app.color.orca_destructive') : $r('app.color.orca_muted'))
                .backgroundColor($r('app.color.orca_button_secondary_bg'))
                .borderRadius(OrcaRadius.PILL)
                .flexShrink(1)
                .constraintSize({ minWidth: 0 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
            }
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .alignItems(VerticalAlign.Center)

          if (!item.isWait && this.resolvedTriggerKind(item) !== 'tidy') {
            OrcaSecondaryButton({
              label: t('bots.harmony.automationsSheet.runNow'),
              leadingSymbol: OrcaIcons.QUICK_COMMANDS,
              fullWidth: false,
              buttonHeight: 32,
              horizontalPadding: 12,
              isEnabled: !this.busyAutomationId,
              onTap: () => {
                void this.handleRunNow(item);
              }
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .padding(OrcaSpacing.LG)
    .backgroundColor($r('app.color.orca_card'))
    .borderRadius(OrcaRadius.CARD)
    .border({
      width: item.failing ? 1 : 0.5,
      color: item.failing ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
    })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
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
            SymbolGlyph(OrcaIcons.AUTOMATIONS)
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_blue')])
          }
          .width(34)
          .height(34)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
        }

        Column({ space: OrcaSpacing.XXS }) {
          Text(t('bots.harmony.automationsSheet.title'))
            .fontSize($r('app.float.orca_detailtitle_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
          Text(this.automationsCountSubtitle())
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        OrcaIconButton({
          symbol: $r('sys.symbol.arrow_clockwise'),
          iconSize: OrcaIconSize.MD,
          buttonSize: 40,
          glass: true,
          a11yLabel: t('common.refresh'),
          onTap: () => {
            if (this.hostId && this.botId) {
              void this.store.loadBotAutomations(this.hostId, this.botId);
            }
          }
        })

        if (!this.embedded) {
          OrcaIconButton({
            symbol: OrcaIcons.CLOSE,
            iconSize: OrcaIconSize.MD,
            a11yLabel: t('common.close'),
            onTap: () => this.onClose()
          })
        }
      }
      .width('100%')
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 14, bottom: 10 })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.store.botDetailAutomationsLoading && this.store.botDetailAutomations.length === 0) {
            OrcaSkeletonCard({ rowCount: 3, showAvatar: false })
          } else if (this.store.botDetailAutomations.length === 0) {
            EmptyStateView({
              title: t('bots.harmony.automationsSheet.emptyTitle'),
              subtitle: t('bots.harmony.automationsSheet.emptySubtitle')
            })
          } else {
            ForEach(
              this.store.botDetailAutomations,
              (item: BotAutomationEntry) => {
                this.automationCardView(item)
              },
              (item: BotAutomationEntry) => `${item.id}:${item.enabled}:${item.updatedAt}:${item.lastRunAt}`
            )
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
    .width('100%')
    .height('100%')
  }
}
