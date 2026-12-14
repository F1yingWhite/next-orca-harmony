import { SymbolGlyphModifier } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaBadgeIconButton, OrcaIconButton } from '../../ui/OrcaPrimitives';
import { OrcaActivityGlyph, OrcaLiveState } from '../../ui/OrcaStatusIndicator';
import { OrcaIconSize, OrcaSpacing, OrcaTypography } from '../../ui/OrcaTheme';
import { BotAvatarView } from '../../ui/StatusViews';

@ComponentV2
export struct SessionHeaderBar {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param liveState: OrcaLiveState = 'idle';
  @Param chatMode: boolean = false;
  @Param activeBot: HomeRow | null = null;
  @Param agentId: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param botPendingCount: number = 0;
  @Param hasHost: boolean = false;
  @Param tabCount: number = 0;

  @Param showSessionMenu: boolean = false;
  @Param isTerminalSession: boolean = false;
  @Param hasProviderId: boolean = false;
  @Param chatAction: string = '';
  @Param terminalMode: string = 'auto';
  @Param workerKept: boolean = false;
  @Param canContinueInTerminal: boolean = false;
  @Param canRenameChatSession: boolean = false;
  @Param workspaceMenuAllowed: boolean = false;
  @Param supportsAiVault: boolean = false;
  @Param hasMultipleTerminalOrSplit: boolean = false;
  @Param canCloseCurrentTab: boolean = false;
  @Param hasOtherClosableTabs: boolean = false;
  @Param menuEnabled: boolean = true;
  @Param alwaysShowFullMessages: boolean = false;
  @Param canStop: boolean = false;
  @Param stoppingTurn: boolean = false;

  @Local private backBounceTrigger: number = 0;

  @Event onBackTap: () => void = () => {};
  @Event onCloseHub: () => void = () => {};
  @Event onOpenBotItems: () => void = () => {};
  @Event onOpenBotChats: () => void = () => {};
  @Event onOpenBotFiles: () => void = () => {};
  @Event onOpenBotAutomations: () => void = () => {};
  @Event onOpenHistory: () => void = () => {};
  @Event onOpenFiles: () => void = () => {};
  @Event onToggleHub: () => void = () => {};

  @Event onToggleChatMode: () => void = () => {};
  @Event onContinueInChat: () => void = () => {};
  @Event onContinueInTerminal: () => void = () => {};
  @Event onToggleDisplayMode: () => void = () => {};
  @Event onRename: () => void = () => {};
  @Event onClearTerminal: () => void = () => {};
  @Event onAllowWorkerAutoClose: () => void = () => {};
  @Event onOpenQuickCommands: () => void = () => {};
  @Event onOpenLayout: () => void = () => {};
  @Event onCloseCurrentTab: () => void = () => {};
  @Event onCloseOtherTabs: () => void = () => {};
  @Event onToggleAlwaysShowFullMessages: () => void = () => {};
  @Event onStopTurn: () => void = () => {};

  @Builder
  private sessionMenu() {
    Menu() {
      if (this.isTerminalSession) {
        MenuItemGroup() {
          if (this.chatAction === 'toggle' && this.hasProviderId) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(this.chatMode ? OrcaIcons.TUI : OrcaIcons.CHAT),
              content: this.chatMode ? t('session.screen.switchToTui') : t('session.screen.switchToChat')
            })
              .onClick(() => this.onToggleChatMode())
          }
          if (this.chatAction === 'continue') {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.CHAT),
              content: t('session.screen.continueInChat')
            })
              .onClick(() => this.onContinueInChat())
          }
          MenuItem({
            startIcon: this.terminalMode === 'desktop' ? $r('app.media.orca_phone') : $r('app.media.orca_desktop'),
            content: this.terminalMode === 'desktop'
              ? t('session.screen.switchToPhone')
              : t('session.screen.switchToDesktop')
          })
            .onClick(() => this.onToggleDisplayMode())
          MenuItem({
            startIcon: $r('app.media.orca_rename'),
            content: t('session.screen.rename')
          })
            .onClick(() => this.onRename())
          MenuItem({
            startIcon: $r('app.media.orca_erase'),
            content: t('session.screen.clearTerminal')
          })
            .onClick(() => this.onClearTerminal())
          if (this.workerKept) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.AUTOMATIONS),
              content: t('session.screen.allowAutoClose')
            })
              .onClick(() => this.onAllowWorkerAutoClose())
          }
        }
      } else if (this.hasProviderId && (this.canContinueInTerminal || this.canRenameChatSession)) {
        MenuItemGroup() {
          if (this.canContinueInTerminal) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.TUI),
              content: t('session.screen.continueInTui')
            })
              .onClick(() => this.onContinueInTerminal())
          }
          if (this.canRenameChatSession) {
            MenuItem({
              startIcon: $r('app.media.orca_rename'),
              content: t('session.screen.rename')
            })
              .onClick(() => this.onRename())
          }
        }
      }

      if (
        (this.workspaceMenuAllowed && this.supportsAiVault) ||
        this.workspaceMenuAllowed ||
        this.hasMultipleTerminalOrSplit
      ) {
        MenuItemGroup() {
          if (this.workspaceMenuAllowed && this.supportsAiVault) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.HISTORY),
              content: t('session.screen.agentHistory')
            })
              .onClick(() => this.onOpenHistory())
          }
          if (this.workspaceMenuAllowed) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.QUICK_COMMANDS),
              content: t('session.screen.quickCommands')
            })
              .onClick(() => this.onOpenQuickCommands())
          }
          if (this.hasMultipleTerminalOrSplit) {
            MenuItem({
              startIcon: $r('app.media.orca_columns'),
              content: t('session.screen.terminalLayout')
            })
              .onClick(() => this.onOpenLayout())
          }
        }
      }

      if (this.chatMode) {
        MenuItemGroup() {
          if (this.canStop) {
            MenuItem({
              symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.VOICE_STOP)
                .fontColor([$r('app.color.orca_destructive')]),
              content: this.stoppingTurn ? t('chat.stopButton.stoppingState') : t('session.screen.stopTurn')
            })
              .contentFontColor($r('app.color.orca_destructive'))
              .enabled(!this.stoppingTurn)
              .onClick(() => {
                if (!this.stoppingTurn) {
                  this.onStopTurn();
                }
              })
          }
          MenuItem({
            symbolStartIcon: new SymbolGlyphModifier(
              this.alwaysShowFullMessages ? $r('sys.symbol.checkmark_circle_fill') : OrcaIcons.PLAN
            ).fontColor([
              this.alwaysShowFullMessages ? $r('app.color.orca_blue') : $r('app.color.orca_foreground')
            ]),
            content: t('session.screen.alwaysShowFullMessages')
          })
            .onClick(() => this.onToggleAlwaysShowFullMessages())
        }
      }

      if (this.canCloseCurrentTab) {
        MenuItemGroup() {
          MenuItem({
            startIcon: $r('app.media.orca_close'),
            content: t('session.screen.closeTab')
          })
            .contentFontColor($r('app.color.orca_destructive'))
            .onClick(() => this.onCloseCurrentTab())
          if (this.hasOtherClosableTabs) {
            MenuItem({
              startIcon: $r('app.media.orca_copyx'),
              content: t('session.screen.closeOtherTabs')
            })
              .contentFontColor($r('app.color.orca_destructive'))
              .onClick(() => this.onCloseOtherTabs())
          }
        }
      }
    }
    .enabled(this.menuEnabled)
  }

  @Builder
  private botSecondaryMenu() {
    Menu() {
      if (this.canStop) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.VOICE_STOP)
            .fontColor([$r('app.color.orca_destructive')]),
          content: this.stoppingTurn ? t('chat.stopButton.stoppingState') : t('session.screen.stopTurn')
        })
          .contentFontColor($r('app.color.orca_destructive'))
          .enabled(!this.stoppingTurn)
          .onClick(() => {
            if (!this.stoppingTurn) {
              this.onStopTurn();
            }
          })
      }
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.HISTORY),
        content: t('session.screen.chatsHistory')
      })
        .onClick(() => this.onOpenBotChats())
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.FILES),
        content: t('session.screen.files')
      })
        .onClick(() => this.onOpenBotFiles())
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.AUTOMATIONS),
        content: t('session.screen.automations')
      })
        .onClick(() => this.onOpenBotAutomations())
      if (this.chatMode) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(
            this.alwaysShowFullMessages ? $r('sys.symbol.checkmark_circle_fill') : OrcaIcons.PLAN
          ).fontColor([
            this.alwaysShowFullMessages ? $r('app.color.orca_blue') : $r('app.color.orca_foreground')
          ]),
          content: t('session.screen.alwaysShowFullMessages')
        })
          .onClick(() => this.onToggleAlwaysShowFullMessages())
      }
    }
  }

  @Builder
  private agentSecondaryMenu() {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.HISTORY),
        content: t('session.screen.agentHistory')
      })
        .onClick(() => this.onOpenHistory())
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.FILES),
        content: t('session.screen.files')
      })
        .onClick(() => this.onOpenFiles())
    }
  }

  build() {
    Row({ space: this.breakpoint === 'sm' ? OrcaSpacing.XS : OrcaSpacing.SM }) {
      OrcaIconButton({
        symbol: $r('sys.symbol.chevron_backward'),
        iconSize: OrcaIconSize.XL,
        buttonSize: this.breakpoint === 'sm' ? 36 : 40,
        glass: true,
        bounceTrigger: this.backBounceTrigger,
        a11yLabel: t('session.screen.back'),
        onTap: () => {
          this.onCloseHub();
          this.backBounceTrigger++;
          this.onBackTap();
        }
      })

      if (this.activeBot) {
        BotAvatarView({
          avatarUri: this.activeBot.avatarUri ?? '',
          mascot: this.activeBot.mascot ?? '',
          avatarColor: this.activeBot.avatarColor ?? '',
          avatarText: this.activeBot.avatarText ?? '',
          avatarSize: 28
        })
      } else if (this.agentId && resolveAgentIcon(this.agentId) !== undefined) {
        Image(resolveAgentIcon(this.agentId) as Resource)
          .width(OrcaIconSize.LG)
          .height(OrcaIconSize.LG)
          .accessibilityText(this.agentId)
      }

      Column({ space: 1 }) {
        Text(this.title || t('session.screen.terminal'))
          .fontSize($r('app.float.orca_rowtitle_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!getWindowMetrics().windowHeightCompact) {
          Row({ space: 5 }) {
            if (this.liveState === 'working' || this.liveState === 'monitoring' || this.liveState === 'needs_you') {
              OrcaActivityGlyph({
                state: this.liveState,
                glyphSize: 11
              })
            }
            Text(this.subtitle)
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 0 })
      .alignItems(HorizontalAlign.Start)
      .onTouch(() => {
        this.onCloseHub();
      })
      .bindMenu(this.sessionMenu())

      if (this.activeBot) {
        OrcaBadgeIconButton({
          symbol: OrcaIcons.ITEMS,
          badgeCount: this.botPendingCount,
          badgeTone: 'question',
          iconSize: OrcaIconSize.LG,
          buttonSize: this.breakpoint === 'sm' ? 36 : 40,
          glass: true,
          iconColor: $r('app.color.orca_button_secondary_fg'),
          a11yLabel: t('session.screen.botItems'),
          onTap: () => this.onOpenBotItems()
        })

        if (this.breakpoint !== 'sm') {
          OrcaIconButton({
            symbol: OrcaIcons.HISTORY,
            iconSize: OrcaIconSize.LG,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('session.screen.chatsHistory'),
            onTap: () => this.onOpenBotChats()
          })

          OrcaIconButton({
            symbol: OrcaIcons.FILES,
            iconSize: OrcaIconSize.LG,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('session.screen.files'),
            onTap: () => this.onOpenBotFiles()
          })

          OrcaIconButton({
            symbol: OrcaIcons.AUTOMATIONS,
            iconSize: OrcaIconSize.LG,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('session.screen.automations'),
            onTap: () => this.onOpenBotAutomations()
          })
        } else {
          Button({ type: ButtonType.Circle }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.ellipsis_circle'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_button_secondary_fg')])
            }
            .width('100%')
            .height('100%')
          }
          .width(this.breakpoint === 'sm' ? 36 : 40)
          .height(this.breakpoint === 'sm' ? 36 : 40)
          .padding(0)
          .accessibilityText(t('session.screen.botTools'))
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onTouch(() => this.onCloseHub())
          .bindMenu(this.botSecondaryMenu())
        }
      } else {
        if (this.showSessionMenu) {
          Button({ type: ButtonType.Circle }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.ellipsis_circle'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_button_secondary_fg')])
            }
            .width('100%')
            .height('100%')
          }
          .width(this.breakpoint === 'sm' ? 36 : 40)
          .height(this.breakpoint === 'sm' ? 36 : 40)
          .padding(0)
          .accessibilityText(t('common.more'))
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onTouch(() => this.onCloseHub())
          .bindMenu(this.sessionMenu())
        }

        if (this.breakpoint !== 'sm') {
          OrcaIconButton({
            symbol: OrcaIcons.HISTORY,
            iconSize: OrcaIconSize.LG,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('session.screen.agentHistory'),
            onTap: () => {
              this.onCloseHub();
              this.onOpenHistory();
            }
          })

          OrcaIconButton({
            symbol: OrcaIcons.FILES,
            iconSize: OrcaIconSize.LG,
            buttonSize: 40,
            glass: true,
            a11yLabel: t('session.screen.files'),
            onTap: () => this.onOpenFiles()
          })
        } else {
          Button({ type: ButtonType.Circle }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.square_grid_2x2'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_button_secondary_fg')])
            }
            .width('100%')
            .height('100%')
          }
          .width(this.breakpoint === 'sm' ? 36 : 40)
          .height(this.breakpoint === 'sm' ? 36 : 40)
          .padding(0)
          .accessibilityText(t('session.screen.workspaceTools'))
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onTouch(() => this.onCloseHub())
          .bindMenu(this.agentSecondaryMenu())
        }
      }

      if (this.hasHost) {
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 5 }) {
            SymbolGlyph(OrcaIcons.TABS)
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_button_secondary_fg')])
            Text(String(this.tabCount))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_button_secondary_fg'))
          }
          .alignItems(VerticalAlign.Center)
          .justifyContent(FlexAlign.Center)
        }
        .constraintSize({ minWidth: this.breakpoint === 'sm' ? 46 : 52 })
        .height(this.breakpoint === 'sm' ? 36 : 40)
        .padding({ left: this.breakpoint === 'sm' ? 8 : 10, right: this.breakpoint === 'sm' ? 8 : 10 })
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .stateEffect(false)
        .stateStyles({
          normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .accessibilityText(t('session.screen.tabsAndWorkspaces'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .hoverEffect(HoverEffect.Scale)
        .onClick(() => this.onToggleHub())
      }
    }
    .width('100%')
    .height((getWindowMetrics().windowHeightCompact ? 46 : 56) + getWindowMetrics().statusBarHeightVp)
    .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: getWindowMetrics().statusBarHeightVp })
    .backgroundColor(this.chatMode ? $r('app.color.orca_chat_canvas') : $r('app.color.orca_background'))
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_separator') })
  }
}
