import { SessionTab, Workspace } from '../../application/agent-catalog-service';
import { t } from '../../i18n/harmony-i18n';
import { AGENT_ICONS } from '../../mobile/agent-icons';
import { BotChatEntry, ChatAgent, HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaGroupedCard, OrcaIconButton } from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';
import { BotItemsSheet } from '../bots/BotItemsSheet';
import { BotAutomationsSheet, BotChatsHistorySheet } from '../bots/BotSessionSheets';
import { HistoryScope, QuickCommandDraft, TerminalPanelKind, TerminalPanels } from '../terminal/TerminalPanels';
import { WorkspaceHubSheet } from '../terminal/WorkspaceHubSheet';

@ComponentV2
export struct UnifiedPanelSheetView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param panelIndex: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param activeBot: HomeRow | null = null;
  @Param terminalPanelKind: TerminalPanelKind = 'quick';
  @Param historyBusy: boolean = false;
  @Param historyError: string = '';
  @Param historyRows: Record<string, Object>[] = [];
  @Param quickCommandBusy: boolean = false;
  @Param quickCommandError: string = '';
  @Param quickCommandRows: Record<string, Object>[] = [];
  @Param paneWidth: number = 360;
  @Param historyScopePaths: string[] = [];
  @Param creatingTerminal: boolean = false;
  @Param availableBots: HomeRow[] = [];

  @Param panelSwiper: SwiperController = new SwiperController();

  @Event onSelectTab: (idx: number) => void = () => {};
  @Event onStepPanel: (delta: number) => void = () => {};
  @Event onPanelSwiped: (idx: number) => void = () => {};
  @Event onClose: () => void = () => {};

  @Event onOpenBotLinkedChat: (chatId: string) => void = () => {};
  @Event onStartNewBotHomeChat: () => void = () => {};
  @Event onStartNewBotSideChat: () => void = () => {};
  @Event onStartNewBotSideChatFor: (peerBotId: string) => void = () => {};
  @Event onCreateNewAgentChatById: (agentId: string) => void = () => {};
  @Event onOpenNewAgentSheet: () => void = () => {};
  @Event onCreateNewTerminal: () => void = () => {};
  @Event onCreateNewBrowserTab: () => void = () => {};
  @Event onCreateNewMarkdownNote: () => void = () => {};
  @Event onSelectSession: (tab: SessionTab) => void = () => {};
  @Event onCloseSessionTab: (tab: SessionTab) => void = () => {};
  @Event onCloseBotChat: (chat: BotChatEntry) => void = () => {};

  @Event onHistoryScopeChange: (scope: HistoryScope) => void = () => {};
  @Event onRenameSave: (newName: string) => void = () => {};
  @Event onSelectLayout: (layout: string) => void = () => {};
  @Event onClearSplit: () => void = () => {};
  @Event onLaunchQuickCommand: (row: Record<string, Object>) => void = () => {};
  @Event onSaveQuickCommand: (draft: QuickCommandDraft) => void = () => {};
  @Event onDeleteQuickCommand: (row: Record<string, Object>) => void = () => {};
  @Event onResumeHistory: (row: Record<string, Object>) => void = () => {};
  @Event onSwitchTerminalPanelKind: (kind: TerminalPanelKind) => void = () => {};
  @Event onTerminalPanelError: (kind: TerminalPanelKind, msg: string) => void = () => {};

  private panelLabels(): string[] {
    if (this.activeBot) {
      return [
        t('session.screen.panelItems'),
        t('session.screen.panelHistory'),
        t('session.screen.panelAuto'),
        t('session.screen.panelTabs')
      ];
    }
    return [
      t('session.screen.panelHistory'),
      t('session.screen.panelTabs'),
      t('session.screen.panelQuick')
    ];
  }

  private panelCount(): number {
    return this.activeBot ? 4 : 3;
  }

  @Builder
  private embeddedWorkspaceHubView() {
    WorkspaceHubSheet({
      embedded: true,
      currentWorkspaceId: this.store.selectedWorkspace,
      currentSessionId: this.store.currentSession?.id ?? '',
      currentProviderId: this.store.currentSession?.providerId ?? '',
      sessions: this.store.openSessionTabs(),
      workspaces: this.store.filterWorkspacesForDemo(this.store.workspaces),
      hostName: this.store.displayHostName(this.store.currentHost?.id ?? '', this.store.currentHost?.name ?? ''),
      isBotSession: this.activeBot !== null,
      activeBot: this.activeBot,
      botChats: this.store.activeBotChats(),
      availableBots: this.availableBots,
      availableAgents: this.store.enabledAgentsForHost(this.store.currentHost?.id ?? ''),
      creatingTerminal: this.creatingTerminal,
      onSelectBotChat: (chat: BotChatEntry) => {
        this.onClose();
        if (chat.id) {
          this.onOpenBotLinkedChat(chat.id);
        }
      },
      onNewBotChat: () => {
        this.onClose();
        this.onStartNewBotSideChat();
      },
      onNewBotHomeChat: () => {
        this.onClose();
        this.onStartNewBotHomeChat();
      },
      onNewBotSideChat: (peerBotId: string) => {
        this.onClose();
        this.onStartNewBotSideChatFor(peerBotId);
      },
      onNewAgentChat: (agentId?: string) => {
        this.onClose();
        if (agentId) {
          this.onCreateNewAgentChatById(agentId);
        } else {
          this.onOpenNewAgentSheet();
        }
      },
      onNewTerminal: () => {
        this.onClose();
        this.onCreateNewTerminal();
      },
      onNewBrowser: () => {
        this.onClose();
        this.onCreateNewBrowserTab();
      },
      onNewMarkdownNote: () => {
        this.onClose();
        this.onCreateNewMarkdownNote();
      },
      onSelectSession: (tab: SessionTab) => {
        this.onClose();
        this.onSelectSession(tab);
      },
      onCloseSession: (tab: SessionTab) => this.onCloseSessionTab(tab),
      onCloseBotChat: (chat: BotChatEntry) => this.onCloseBotChat(chat),
      onClose: () => this.onClose(),
      onHapticTap: () => {
        this.store.kits?.haptics.impact('selection');
      }
    })
  }

  @Builder
  private embeddedTerminalPanelView(kind: TerminalPanelKind) {
    TerminalPanels({
      embedded: true,
      panelKind: this.terminalPanelKind === 'editQuick' && kind === 'quick' ? 'editQuick' : kind,
      busy: kind === 'history' ? this.historyBusy : this.quickCommandBusy,
      errorMessage: kind === 'history' ? this.historyError : this.quickCommandError,
      initialName: this.store.currentSession?.title ?? '',
      rows: kind === 'history' ? this.historyRows : this.quickCommandRows,
      paneWidth: this.paneWidth,
      currentSplitLayout: this.store.splitLayout,
      currentWorkspacePath: this.store.workspaces.find((w: Workspace) => w.id === this.store.selectedWorkspace)?.path ?? '',
      historyScopePaths: this.historyScopePaths,
      onHistoryScopeChange: (scope: HistoryScope) => this.onHistoryScopeChange(scope),
      onRenameSave: (newName: string) => this.onRenameSave(newName),
      onSelectLayout: (layout: string) => {
        this.onSelectLayout(layout);
        this.onClose();
      },
      onClearSplit: () => {
        this.onClearSplit();
        this.onClose();
      },
      onLaunchQuickCommand: (row: Record<string, Object>) => {
        this.onClose();
        this.onLaunchQuickCommand(row);
      },
      onSaveQuickCommand: (draft: QuickCommandDraft) => this.onSaveQuickCommand(draft),
      onDeleteQuickCommand: (row: Record<string, Object>) => this.onDeleteQuickCommand(row),
      onResumeHistory: (row: Record<string, Object>) => {
        this.onClose();
        this.onResumeHistory(row);
      },
      onSwitchPanel: (nextKind: TerminalPanelKind) => this.onSwitchTerminalPanelKind(nextKind),
      onError: (msg: string) => this.onTerminalPanelError(kind, msg)
    })
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.SM }) {
        Scroll() {
          Row({ space: OrcaSpacing.XSM }) {
            ForEach(this.panelLabels(), (label: string, idx: number) => {
              Button(label, { type: ButtonType.Capsule })
                .height(34)
                .padding({ left: 14, right: 14 })
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(this.panelIndex === idx ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(
                  this.panelIndex === idx
                    ? $r('app.color.orca_button_primary_fg')
                    : $r('app.color.orca_muted')
                )
                .backgroundColor(
                  this.panelIndex === idx
                    ? $r('app.color.orca_button_primary_bg')
                    : $r('app.color.orca_composer_control')
                )
                .responseRegion({ x: 0, y: -5, width: '100%', height: OrcaTouch.ICON_BUTTON })
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .stateEffect(false)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.onSelectTab(idx))
            }, (label: string, idx: number) => `${idx}:${label}`)
          }
          .alignItems(VerticalAlign.Center)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .layoutWeight(1)

        OrcaIconButton({
          symbol: OrcaIcons.CLOSE,
          iconSize: OrcaIconSize.MD,
          buttonSize: 38,
          glass: true,
          a11yLabel: t('session.screen.close'),
          onTap: () => this.onClose()
        })
          .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
      }
      .width('100%')
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)

      Row() {
        if (this.breakpoint !== 'sm') {
          Column() {
            if (this.panelCount() > 1) {
              OrcaIconButton({
                symbol: $r('sys.symbol.chevron_backward'),
                iconSize: OrcaIconSize.MD,
                buttonSize: 38,
                glass: true,
                a11yLabel: t('session.screen.previousPanel'),
                onTap: () => this.onStepPanel(-1)
              })
            }
          }
          .width(42)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }

        Swiper(this.panelSwiper) {
          if (this.activeBot) {
            Column() {
              BotItemsSheet({
                store: this.store,
                rev: this.rev,
                hostId: this.store.currentHost?.id ?? '',
                botId: this.activeBot?.botId || this.store.activeBotId,
                botName: this.activeBot?.title || this.store.currentSession?.title || 'Bot',
                activeBot: this.activeBot,
                embedded: true,
                onOpenChat: (chatId: string) => {
                  this.onClose();
                  this.onOpenBotLinkedChat(chatId);
                },
                onClose: () => this.onClose()
              })
            }
            .width('100%')
            .height('100%')

            Column() {
              BotChatsHistorySheet({
                store: this.store,
                rev: this.rev,
                hostId: this.store.currentHost?.id ?? '',
                botId: this.activeBot?.botId || this.store.activeBotId,
                botName: this.activeBot?.title || this.store.currentSession?.title || 'Bot',
                activeBot: this.activeBot,
                currentSessionId: this.store.currentSession?.providerId || this.store.currentSession?.id || '',
                embedded: true,
                onSelectChat: (chat: BotChatEntry) => {
                  this.onClose();
                  this.onOpenBotLinkedChat(chat.id);
                },
                onNewChat: () => {
                  this.onClose();
                  this.onStartNewBotSideChat();
                },
                onClose: () => this.onClose()
              })
            }
            .width('100%')
            .height('100%')

            Column() {
              BotAutomationsSheet({
                store: this.store,
                rev: this.rev,
                hostId: this.store.currentHost?.id ?? '',
                botId: this.activeBot?.botId || this.store.activeBotId,
                botName: this.activeBot?.title || this.store.currentSession?.title || 'Bot',
                activeBot: this.activeBot,
                embedded: true,
                onClose: () => this.onClose()
              })
            }
            .width('100%')
            .height('100%')

            Column() {
              this.embeddedWorkspaceHubView()
            }
            .width('100%')
            .height('100%')
          } else {
            Column() {
              this.embeddedTerminalPanelView('history')
            }
            .width('100%')
            .height('100%')

            Column() {
              this.embeddedWorkspaceHubView()
            }
            .width('100%')
            .height('100%')

            Column() {
              this.embeddedTerminalPanelView('quick')
            }
            .width('100%')
            .height('100%')
          }
        }
        .index(this.panelIndex)
        .loop(true)
        .indicator(false)
        .layoutWeight(1)
        .height('100%')
        .onChange((idx: number) => this.onPanelSwiped(idx))

        if (this.breakpoint !== 'sm') {
          Column() {
            if (this.panelCount() > 1) {
              OrcaIconButton({
                symbol: $r('sys.symbol.chevron_forward'),
                iconSize: OrcaIconSize.MD,
                buttonSize: 38,
                glass: true,
                a11yLabel: t('session.screen.nextPanel'),
                onTap: () => this.onStepPanel(1)
              })
            }
          }
          .width(42)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
      }
      .layoutWeight(1)
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct NewAgentChatSheetView {
  @Param agents: ChatAgent[] = [];
  @Param defaultAgentId: string = '';

  @Event onSelectAgent: (agentId: string) => void = () => {};
  @Event onClose: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      Column() {
        Row({ space: OrcaSpacing.SM }) {
          Text(t('session.screen.chooseNewAgentTitle'))
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })
            .fontSize($r('app.float.orca_navtitle_size'))
            .lineHeight($r('app.float.orca_navtitle_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          OrcaIconButton({
            symbol: OrcaIcons.CLOSE,
            iconSize: OrcaIconSize.MD,
            buttonSize: 38,
            glass: true,
            a11yLabel: t('session.screen.close'),
            onTap: () => this.onClose()
          })
            .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.MD, top: 10, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
      }
      .width('100%')

      Scroll() {
        OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE }) {
          ForEach(this.agents, (agent: ChatAgent, idx: number) => {
            Column() {
              if (idx > 0) {
                Divider()
                  .color($r('app.color.orca_separator'))
                  .strokeWidth(0.5)
                  .margin({ left: 52 })
              }
              Row({ space: OrcaSpacing.MD }) {
                if (AGENT_ICONS[agent.id]) {
                  Image(AGENT_ICONS[agent.id])
                    .width(OrcaIconSize.XXL)
                    .height(OrcaIconSize.XXL)
                    .borderRadius(OrcaRadius.MARK)
                } else {
                  Image($r('app.media.orca_chat'))
                    .width(OrcaIconSize.XL)
                    .height(OrcaIconSize.XL)
                }
                Text(agent.label)
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontWeight(agent.id === this.defaultAgentId ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                if (agent.id === this.defaultAgentId) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_blue')])
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 50 })
              .padding({ left: 14, right: 14, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .backgroundColor(Color.Transparent)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                this.onClose();
                this.onSelectAgent(agent.id);
              })
            }
            .width('100%')
          }, (agent: ChatAgent) => agent.id)
        }
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, bottom: OrcaSpacing.XL })
      .scrollBar(orcaScrollBarState(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
      .scrollBarWidth(orcaScrollBarWidth(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}
