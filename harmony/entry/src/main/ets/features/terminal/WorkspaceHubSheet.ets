import { SessionTab, Workspace } from '../../application/agent-catalog-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { AGENT_ICONS } from '../../mobile/agent-icons';
import { BotChatEntry, ChatAgent, chatAgents, HomeRow } from '../../mobile/orca-mobile';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { SPRING_SNAPPY } from '../../ui/OrcaMotion';
import { OrcaGroupedCard, OrcaIconButton, OrcaStatusPill } from '../../ui/OrcaPrimitives';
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
import { BotAvatarView, StatusDot } from '../../ui/StatusViews';

@ComponentV2
export struct WorkspaceHubSheet {
  @Param currentWorkspaceId: string = '';
  @Param currentSessionId: string = '';
  @Param currentProviderId: string = '';
  @Param sessions: SessionTab[] = [];
  @Param workspaces: Workspace[] = [];
  @Param hostName: string = '';

  @Param isBotSession: boolean = false;
  @Param activeBot: HomeRow | null = null;
  @Param botChats: BotChatEntry[] = [];
  @Param availableBots: HomeRow[] = [];
  @Param availableAgents: ChatAgent[] = chatAgents;
  @Param creatingTerminal: boolean = false;
  @Param embedded: boolean = false;

  @Event onSelectBotChat: (chat: BotChatEntry) => void = () => {};
  @Event onNewBotChat: () => void = () => {};
  @Param onNewBotHomeChat: (() => void) | undefined = undefined;
  @Event onNewBotSideChat: (botId: string) => void = () => {};
  @Event onNewAgentChat: (agentId?: string) => void = () => {};
  @Event onNewTerminal: () => void = () => {};
  @Event onNewBrowser: () => void = () => {};
  @Event onNewMarkdownNote: () => void = () => {};
  @Event onSelectSession: (tab: SessionTab) => void = () => {};
  @Param onCloseSession: ((tab: SessionTab) => void) | undefined = undefined;
  @Param onCloseBotChat: ((chat: BotChatEntry) => void) | undefined = undefined;
  @Event onClose: () => void = () => {};
  @Event onHapticTap: () => void = () => {};

  @Local private newTabExpanded: boolean = false;
  @Local private botPickerExpanded: boolean = false;
  @Local private newTabBounceTrigger: number = 0;

  private currentWorkspace(): Workspace | undefined {
    return this.workspaces.find((ws: Workspace) => ws.id === this.currentWorkspaceId);
  }

  private workspaceBranch(ws: Workspace | undefined): string {
    if (!ws) {
      return '';
    }
    const branch = ws.raw['branch'];
    if (typeof branch === 'string' && (branch as string).trim().length > 0) {
      return (branch as string).trim();
    }
    const gitBranch = ws.raw['gitBranch'];
    if (typeof gitBranch === 'string' && (gitBranch as string).trim().length > 0) {
      return (gitBranch as string).trim();
    }
    return ws.repo || '';
  }

  private openSessions(): SessionTab[] {
    return this.sessions.filter((tab: SessionTab) => {
      if (tab.raw['closed'] === true || tab.raw['isClosed'] === true) {
        return false;
      }
      if (tab.status === 'closed' || tab.status === 'archived') {
        return false;
      }
      return true;
    });
  }

  private botTabEntries(): BotChatEntry[] {
    const result: BotChatEntry[] = [];
    const seenIds: string[] = [];
    const openTabs = this.openSessions();
    const openSessionIds: string[] = [];
    for (const tab of openTabs) {
      const sid = tab.providerId || tab.id;
      if (sid && !openSessionIds.includes(sid)) {
        openSessionIds.push(sid);
      }
    }
    for (const chat of this.botChats) {
      if (chat.closed && !this.isBotChatActive(chat)) {
        continue;
      }
      if (openSessionIds.length > 0 && !openSessionIds.includes(chat.id) && !this.isBotChatActive(chat) && !chat.home) {
        continue;
      }
      if (chat.id && !seenIds.includes(chat.id)) {
        seenIds.push(chat.id);
        result.push(chat);
      }
    }
    for (const tab of openTabs) {
      const sid = tab.providerId || tab.id;
      if (sid && !seenIds.includes(sid)) {
        seenIds.push(sid);
        result.push({
          id: sid,
          title: tab.title || t('terminal.hub.chat'),
          lastActivityAt: Date.now(),
          age: '',
          lastAsked: '',
          lastSaid: '',
          home: sid === this.activeBot?.botSession,
          closed: false
        });
      }
    }
    if (result.length === 0 && this.currentProviderId) {
      result.push({
        id: this.currentProviderId,
        title: this.activeBot?.title || t('terminal.hub.homeChat'),
        lastActivityAt: Date.now(),
        age: '',
        lastAsked: '',
        lastSaid: '',
        home: true,
        closed: false
      });
    }
    return result;
  }

  private isBotChatActive(chat: BotChatEntry): boolean {
    if (this.currentProviderId && chat.id === this.currentProviderId) {
      return true;
    }
    if (this.currentSessionId && chat.id === this.currentSessionId) {
      return true;
    }
    return false;
  }

  private sessionModeLabel(tab: SessionTab): string {
    if (tab.agent && tab.terminal) {
      return 'TUI';
    }
    if (tab.providerId && !tab.terminal) {
      return t('home.createSession.modeChat');
    }
    return '';
  }

  private sessionFallbackTitle(tab: SessionTab): string {
    if (tab.agent && tab.terminal) {
      return 'TUI';
    }
    if (tab.providerId && !tab.terminal) {
      return t('home.createSession.modeChat');
    }
    return t('terminal.hub.terminal');
  }

  private selectableAgents(): ChatAgent[] {
    return this.availableAgents.length > 0 ? this.availableAgents : chatAgents;
  }

  private selectableBots(): HomeRow[] {
    if (this.availableBots.length > 0) {
      return this.availableBots;
    }
    if (this.activeBot) {
      return [this.activeBot];
    }
    return [];
  }

  private sideChatsTitle(): string {
    const params: I18nParams = {};
    params['name'] = this.activeBot?.title || 'Bot';
    return t('terminal.hub.sideChatsWith', params);
  }

  private triggerBotHomeChat(): void {
    this.onHapticTap();
    if (this.onNewBotHomeChat) {
      this.onNewBotHomeChat();
    } else {
      this.onNewBotChat();
    }
  }

  private toggleNewTabPicker(): void {
    this.onHapticTap();
    this.newTabBounceTrigger++;
    this.getUIContext().animateTo({ curve: SPRING_SNAPPY }, () => {
      this.newTabExpanded = !this.newTabExpanded;
      if (!this.newTabExpanded) {
        this.botPickerExpanded = false;
      }
    });
  }

  @Builder
  private newTabActionRow(
    label: string,
    symbol: Resource,
    disabled: boolean,
    trailingChevron: boolean,
    onTap: () => void
  ) {
    Row({ space: OrcaSpacing.MD }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(symbol)
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_blue')])
      }
      .width(30)
      .height(30)
      .borderRadius(8)
      .backgroundColor($r('app.color.orca_composer_control'))

      Text(label)
        .fontSize($r('app.float.orca_rowtitle_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_foreground'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      if (trailingChevron) {
        SymbolGlyph(this.botPickerExpanded ? OrcaIcons.CHEVRON_DOWN : OrcaIcons.CHEVRON_RIGHT)
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_muted')])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .alignItems(VerticalAlign.Center)
    .enabled(!disabled)
    .opacity(disabled ? 0.45 : 1)
    .stateStyles({
      normal: { .backgroundColor(Color.Transparent) },
      pressed: { .backgroundColor($r('app.color.orca_pressed')) }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityGroup(true)
    .onClick(() => {
      if (disabled) {
        return;
      }
      this.onHapticTap();
      onTap();
    })
  }

  @Builder
  private newTabToggleButton() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 4 }) {
        SymbolGlyph(this.newTabExpanded ? OrcaIcons.CLOSE : $r('sys.symbol.plus'))
          .fontSize(OrcaIconSize.XS)
          .fontColor([
            this.newTabExpanded
              ? $r('app.color.orca_foreground')
              : $r('app.color.orca_button_primary_fg')
          ])
          .symbolEffect(
            new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP),
            this.newTabBounceTrigger
          )
        Text(this.newTabExpanded ? t('terminal.hub.closePicker') : t('terminal.hub.newTab'))
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor(
            this.newTabExpanded
              ? $r('app.color.orca_foreground')
              : $r('app.color.orca_button_primary_fg')
          )
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      }
      .alignItems(VerticalAlign.Center)
    }
    .height(34)
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
    .responseRegion({ x: 0, y: -5, width: '100%', height: OrcaTouch.ICON_BUTTON })
    .backgroundColor(
      this.newTabExpanded
        ? $r('app.color.orca_composer_control')
        : $r('app.color.orca_button_primary_bg')
    )
    .border(this.newTabExpanded ? { width: 0.5, color: $r('app.color.orca_border') } : { width: 0 })
    .stateEffect(false)
    .stateStyles({
      normal: { .opacity(1) },
      pressed: { .opacity(0.85) }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .hoverEffect(HoverEffect.Scale)
    .onClick(() => this.toggleNewTabPicker())
  }

  @Builder
  private agentNewTabLauncher() {
    OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
      // Agent picker chips
      Column({ space: OrcaSpacing.SM }) {
        Text(t('terminal.hub.chooseAgent'))
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)

        Scroll() {
          Row({ space: OrcaSpacing.SM }) {
            ForEach(this.selectableAgents(), (agent: ChatAgent) => {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: OrcaSpacing.XSM }) {
                  if (AGENT_ICONS[agent.id]) {
                    Image(AGENT_ICONS[agent.id])
                      .width(OrcaIconSize.MD)
                      .height(OrcaIconSize.MD)
                      .borderRadius(OrcaRadius.MARK)
                  }
                  Text(agent.label)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(38)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .backgroundColor($r('app.color.orca_composer_control'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .hoverEffect(HoverEffect.Scale)
              .onClick(() => {
                this.onHapticTap();
                this.newTabExpanded = false;
                this.onNewAgentChat(agent.id);
              })
            }, (agent: ChatAgent) => `new-agent-${agent.id}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
      }
      .width('100%')
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
      .alignItems(HorizontalAlign.Start)

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.terminal'),
        OrcaIcons.TERMINAL,
        this.creatingTerminal,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewTerminal();
        }
      )

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.browser'),
        OrcaIcons.BROWSER,
        false,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewBrowser();
        }
      )

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.mdNote'),
        OrcaIcons.MD_NOTE,
        false,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewMarkdownNote();
        }
      )
    }
  }

  @Builder
  private botNewTabLauncher() {
    OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
      // Home Chat: starts fresh while keeping soul & memory
      Row({ space: OrcaSpacing.MD }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(OrcaIcons.CHAT)
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_blue')])
        }
        .width(30)
        .height(30)
        .borderRadius(8)
        .backgroundColor($r('app.color.orca_composer_control'))

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(t('terminal.hub.newHomeChat'))
              .fontSize($r('app.float.orca_footnote_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .flexShrink(1)
              .constraintSize({ minWidth: 0 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            OrcaStatusPill({
              label: t('terminal.hub.startsFresh'),
              tone: 'accent'
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(t('terminal.hub.freshKeepMemory'))
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .alignItems(VerticalAlign.Center)
      .stateStyles({
        normal: { .backgroundColor(Color.Transparent) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .onClick(() => {
        this.newTabExpanded = false;
        this.triggerBotHomeChat();
      })

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      Column({ space: OrcaSpacing.SM }) {
        Text(this.sideChatsTitle())
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)

        Scroll() {
          Row({ space: OrcaSpacing.SM }) {
            ForEach(this.selectableAgents(), (agent: ChatAgent) => {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: OrcaSpacing.XSM }) {
                  if (AGENT_ICONS[agent.id]) {
                    Image(AGENT_ICONS[agent.id])
                      .width(OrcaIconSize.MD)
                      .height(OrcaIconSize.MD)
                      .borderRadius(OrcaRadius.MARK)
                  }
                  Text(agent.label)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(38)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .backgroundColor($r('app.color.orca_composer_control'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .hoverEffect(HoverEffect.Scale)
              .onClick(() => {
                this.onHapticTap();
                this.newTabExpanded = false;
                this.onNewAgentChat(agent.id);
              })
            }, (agent: ChatAgent) => `bot-side-agent-${agent.id}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
      }
      .width('100%')
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
      .alignItems(HorizontalAlign.Start)

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.terminal'),
        OrcaIcons.TERMINAL,
        this.creatingTerminal,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewTerminal();
        }
      )

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.browser'),
        OrcaIcons.BROWSER,
        false,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewBrowser();
        }
      )

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
        .margin({ left: 54 })

      this.newTabActionRow(
        t('terminal.hub.mdNote'),
        OrcaIcons.MD_NOTE,
        false,
        false,
        () => {
          this.newTabExpanded = false;
          this.onNewMarkdownNote();
        }
      )
    }
  }

  @Builder
  private botTabsSection() {
    Column({ space: OrcaSpacing.SM }) {
      Row({ space: OrcaSpacing.SM }) {
        Text(`${t('terminal.hub.openTabs')} (${this.botTabEntries().length})`)
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .layoutWeight(1)

        this.newTabToggleButton()
      }
      .width('100%')
      .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XXS, top: OrcaSpacing.XS, bottom: OrcaSpacing.XXS })

      if (this.newTabExpanded) {
        this.botNewTabLauncher()
      }

      OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
        ForEach(this.botTabEntries(), (chat: BotChatEntry, idx: number) => {
          Column() {
            if (idx > 0) {
              Divider()
                .color($r('app.color.orca_separator'))
                .strokeWidth(0.5)
                .margin({ left: 44 })
            }
            Row({ space: 10 }) {
              SymbolGlyph(OrcaIcons.CHAT)
                .fontSize(OrcaIconSize.MD)
                .fontColor([
                  this.isBotChatActive(chat) ? $r('app.color.orca_blue') : $r('app.color.orca_muted')
                ])

              Row({ space: OrcaSpacing.XSM }) {
                Text(chat.title || (chat.home ? t('terminal.hub.homeChat') : t('terminal.hub.chat')))
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontWeight(this.isBotChatActive(chat) ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.isBotChatActive(chat) ? $r('app.color.orca_blue') : $r('app.color.orca_foreground'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (chat.home) {
                  OrcaStatusPill({
                    label: t('terminal.hub.homeBadge'),
                    tone: 'accent'
                  })
                }
                if (chat.age) {
                  Text(chat.age)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1)
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                }
              }
              .layoutWeight(1)
              .alignItems(VerticalAlign.Center)

              if (this.isBotChatActive(chat)) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([$r('app.color.orca_blue')])
              }

              if (!chat.home && this.onCloseBotChat) {
                OrcaIconButton({
                  symbol: OrcaIcons.CLOSE,
                  iconSize: OrcaIconSize.SM,
                  buttonSize: 32,
                  iconColor: $r('app.color.orca_muted'),
                  a11yLabel: t('terminal.hub.closeTab'),
                  onTap: () => {
                    this.onHapticTap();
                    if (this.onCloseBotChat) {
                      this.onCloseBotChat(chat);
                    }
                  }
                })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: 52 })
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
            .stateStyles({
              normal: {
                .backgroundColor(this.isBotChatActive(chat) ? $r('app.color.orca_selected') : Color.Transparent)
              },
              pressed: {
                .backgroundColor($r('app.color.orca_pressed'))
              }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
            .hoverEffect(HoverEffect.Highlight)
            .accessibilityGroup(true)
            .gesture(
              LongPressGesture({ repeat: false, duration: 450 })
                .onAction(() => {
                  if (!chat.home && this.onCloseBotChat) {
                    this.onHapticTap();
                    this.onCloseBotChat(chat);
                  }
                })
            )
            .onClick(() => {
              this.onHapticTap();
              this.onSelectBotChat(chat);
            })
          }
          .width('100%')
        }, (chat: BotChatEntry) => `${chat.id}:${chat.lastActivityAt}:${chat.title}`)
      }
    }
    .width('100%')
  }

  @Builder
  private agentTabsSection() {
    Column({ space: OrcaSpacing.SM }) {
      Row({ space: 6 }) {
        Text(`${t('terminal.hub.openTabs')} (${this.openSessions().length})`)
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .layoutWeight(1)

        if (this.currentWorkspaceId) {
          this.newTabToggleButton()
        }
      }
      .width('100%')
      .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XXS, top: OrcaSpacing.XS, bottom: OrcaSpacing.XXS })

      if (this.newTabExpanded && this.currentWorkspaceId) {
        this.agentNewTabLauncher()
      }

      if (this.openSessions().length === 0) {
        OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
          Row() {
            Text(t('terminal.hub.noActiveTabs'))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        }
      } else {
        OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
          ForEach(this.openSessions(), (tab: SessionTab, idx: number) => {
            Column() {
              if (idx > 0) {
                Divider()
                  .color($r('app.color.orca_separator'))
                  .strokeWidth(0.5)
                  .margin({ left: 52 })
              }
              Row({ space: 10 }) {
                StatusDot({
                  state: tab.status || (tab.terminal ? 'active' : 'ready'),
                  dotSize: 8
                })

                if (tab.agent && AGENT_ICONS[tab.agent]) {
                  Image(AGENT_ICONS[tab.agent])
                    .width(OrcaIconSize.XL)
                    .height(OrcaIconSize.XL)
                    .borderRadius(OrcaRadius.MARK)
                } else {
                  SymbolGlyph(tab.terminal ? OrcaIcons.TUI : OrcaIcons.CHAT)
                    .fontSize(OrcaIconSize.LG)
                    .fontColor([
                      tab.id === this.currentSessionId
                        ? $r('app.color.orca_blue')
                        : $r('app.color.orca_muted')
                    ])
                }

                Row({ space: OrcaSpacing.XSM }) {
                  Text(tab.title || this.sessionFallbackTitle(tab))
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontWeight(tab.id === this.currentSessionId ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(
                      tab.id === this.currentSessionId
                        ? $r('app.color.orca_blue')
                        : $r('app.color.orca_foreground')
                    )
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  if (this.sessionModeLabel(tab)) {
                    OrcaStatusPill({
                      label: this.sessionModeLabel(tab),
                      tone: tab.terminal ? 'muted' : 'accent'
                    })
                  }
                }
                .layoutWeight(1)
                .alignItems(VerticalAlign.Center)

                if (tab.id === this.currentSessionId) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_blue')])
                }

                if (this.onCloseSession) {
                  OrcaIconButton({
                    symbol: OrcaIcons.CLOSE,
                    iconSize: OrcaIconSize.SM,
                    buttonSize: 32,
                    iconColor: $r('app.color.orca_muted'),
                    a11yLabel: t('terminal.hub.closeTab'),
                    onTap: () => {
                      this.onHapticTap();
                      if (this.onCloseSession) {
                        this.onCloseSession(tab);
                      }
                    }
                  })
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 52 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .stateStyles({
                normal: {
                  .backgroundColor(tab.id === this.currentSessionId ? $r('app.color.orca_selected') : Color.Transparent)
                },
                pressed: {
                  .backgroundColor($r('app.color.orca_pressed'))
                }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .hoverEffect(HoverEffect.Highlight)
              .accessibilityGroup(true)
              .gesture(
                LongPressGesture({ repeat: false, duration: 450 })
                  .onAction(() => {
                    if (this.onCloseSession) {
                      this.onHapticTap();
                      this.onCloseSession(tab);
                    }
                  })
              )
              .onClick(() => {
                this.onHapticTap();
                this.onSelectSession(tab);
              })
            }
            .width('100%')
          }, (tab: SessionTab) => `${tab.id}:${tab.terminal}:${tab.status}:${tab.title}`)
        }
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      if (!this.embedded) {
        // Sheet header
        Row({ space: 10 }) {
          if (this.isBotSession && this.activeBot) {
            BotAvatarView({
              avatarUri: this.activeBot.avatarUri ?? '',
              mascot: this.activeBot.mascot ?? '',
              avatarColor: this.activeBot.avatarColor ?? '',
              avatarText: this.activeBot.avatarText ?? '',
              avatarSize: 32
            })
          }
          Column({ space: OrcaSpacing.XXS }) {
            Text(
              this.isBotSession
                ? (this.activeBot?.title || t('terminal.hub.botTabs'))
                : (this.currentWorkspace()?.name ?? t('terminal.hub.openTabs'))
            )
              .fontSize($r('app.float.orca_navtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(
              this.isBotSession
                ? (this.hostName ? `${this.hostName} · Bot` : 'Bot')
                : (this.workspaceBranch(this.currentWorkspace())
                  ? `${this.hostName ? this.hostName + ' · ' : ''}${this.workspaceBranch(this.currentWorkspace())}`
                  : (this.hostName || t('terminal.hub.currentWorkspace')))
            )
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          OrcaIconButton({
            symbol: OrcaIcons.CLOSE,
            iconSize: OrcaIconSize.MD,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('terminal.hub.close'),
            onTap: () => {
              this.onHapticTap();
              this.onClose();
            }
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 14, bottom: OrcaSpacing.SM })

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
      }

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.isBotSession) {
            this.botTabsSection()
          } else {
            this.agentTabsSection()
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.MD,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
        .alignItems(HorizontalAlign.Start)
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
      .scrollBarWidth(orcaScrollBarWidth(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.embedded ? Color.Transparent : $r('app.color.orca_sheet_surface'))
    .backgroundBlurStyle(this.embedded ? BlurStyle.NONE : BlurStyle.COMPONENT_ULTRA_THICK)
    .border(this.embedded ? { width: 0 } : { width: { top: 0.5 }, color: $r('app.color.orca_floating_border') })
  }
}
