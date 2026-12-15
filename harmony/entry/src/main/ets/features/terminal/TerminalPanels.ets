import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  DEFAULT_PREDICTIVE_ECHO_MODE,
  DEFAULT_PREDICTIVE_ECHO_STYLE,
  PredictiveEchoMode,
  PredictiveEchoStyle,
  TerminalPredictiveEchoSettings,
  terminalPredictiveEchoStore
} from '../../application/terminal-predictive-echo-store';
import { I18nParams, t, tDynamic } from '../../i18n/harmony-i18n';
import { getQuickCommandDisplayPreview, searchTerminalQuickCommands, windowFitsSideBySide } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { normalizeSplitLayout } from '../../persistence/settings-store';
import { systemKits } from '../../platform/system-kits-facade';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaInlineBanner, OrcaLoadingBanner, OrcaSelectRow } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import { OrcaSwipeActionButton } from '../../ui/SwipeRows';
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
import { QuickCommandDraft, QuickCommandEditor } from './QuickCommandEditor';
import { HistoryScope, HistorySortOrder, TerminalHistoryPanel } from './TerminalHistoryPanel';

export type TerminalPanelKind = 'rename' | 'quick' | 'editQuick' | 'history' | 'layout';
export { HistoryScope, HistorySortOrder, QuickCommandDraft };

export function terminalPanelSheetOptions(
  breakpoint: BreakpointType,
  height: SheetSize | Length = SheetSize.LARGE,
  onDisappear?: () => void
): SheetOptions {
  return orcaSheetOptions(breakpoint, height, onDisappear);
}

@ComponentV2
export struct TerminalPanels {
  @Param panelKind: TerminalPanelKind = 'quick';
  @Param busy: boolean = false;
  @Param errorMessage: string = '';
  @Param initialName: string = '';
  @Param rows: Record<string, Object>[] = [];
  @Param paneWidth: number = 360;
  @Param currentSplitLayout: string = 'auto';
  @Param currentWorkspacePath: string = '';
  @Param currentProjectPath: string = '';
  @Param historyScopePaths: string[] = [];
  @Param embedded: boolean = false;
  @Param agentPromptMaxLength: number | null = null;

  @Event onRenameCancel: () => void = () => {};
  @Event onRenameSave: (newName: string) => void = () => {};
  @Event onSelectLayout: (layout: string) => void = () => {};
  @Event onClearSplit: () => void = () => {};
  @Event onLaunchQuickCommand: (row: Record<string, Object>) => void = () => {};
  @Event onSaveQuickCommand: (draft: QuickCommandDraft) => void = () => {};
  @Event onDeleteQuickCommand: (row: Record<string, Object>) => void = () => {};
  @Event onResumeHistory: (row: Record<string, Object>) => void = () => {};
  @Event onHistoryScopeChange: (scope: HistoryScope) => void = () => {};
  @Event onSwitchPanel: (kind: TerminalPanelKind) => void = () => {};
  @Event onError: (message: string) => void = () => {};

  private readonly listScroller: Scroller = new Scroller();

  @Local private renameText: string = '';
  @Local private query: string = '';
  @Local private cmdId: string = '';
  @Local private cmdLabel: string = '';
  @Local private cmdAgent: string = '';
  @Local private cmdBody: string = '';
  @Local private cmdEnter: boolean = true;
  @Local private cmdProject: boolean = false;
  @Local private predictiveEchoMode: PredictiveEchoMode = DEFAULT_PREDICTIVE_ECHO_MODE;
  @Local private predictiveEchoStyle: PredictiveEchoStyle = DEFAULT_PREDICTIVE_ECHO_STYLE;
  private unsubPredictiveEcho: (() => void) | null = null;

  private resolveHostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      return undefined;
    }
  }

  aboutToAppear(): void {
    this.renameText = this.initialName;
    const settings = terminalPredictiveEchoStore.ensureLoaded(this.resolveHostContext());
    this.predictiveEchoMode = settings.mode;
    this.predictiveEchoStyle = settings.style;
    this.unsubPredictiveEcho = terminalPredictiveEchoStore.subscribe(
      (next: TerminalPredictiveEchoSettings) => {
        this.predictiveEchoMode = next.mode;
        this.predictiveEchoStyle = next.style;
      }
    );
  }

  aboutToDisappear(): void {
    if (this.unsubPredictiveEcho) {
      this.unsubPredictiveEcho();
      this.unsubPredictiveEcho = null;
    }
  }

  private normalizedSplitLayout(): string {
    return normalizeSplitLayout(this.currentSplitLayout);
  }

  private selectPredictiveEchoMode(mode: PredictiveEchoMode): void {
    systemKits.haptics.impact('light');
    this.predictiveEchoMode = mode;
    terminalPredictiveEchoStore.setMode(mode, this.resolveHostContext());
  }

  private selectPredictiveEchoStyle(style: PredictiveEchoStyle): void {
    systemKits.haptics.impact('light');
    this.predictiveEchoStyle = style;
    terminalPredictiveEchoStore.setStyle(style, this.resolveHostContext());
  }

  private titleText(): string {
    if (this.panelKind === 'rename') {
      return t('terminal.panels.renameTitle');
    }
    if (this.panelKind === 'history') {
      return t('terminal.panels.historyTitle');
    }
    if (this.panelKind === 'layout') {
      return t('terminal.panels.layoutTitle');
    }
    if (this.panelKind === 'editQuick') {
      return this.cmdId ? t('terminal.panels.editQuickTitle') : t('terminal.panels.newQuickTitle');
    }
    return t('terminal.panels.quickTitle');
  }

  private openQuickEditor(row?: Record<string, Object>): void {
    this.cmdId = String(row?.['id'] ?? '');
    this.cmdLabel = String(row?.['label'] ?? '');
    this.cmdAgent = String(row?.['agent'] ?? '');
    this.cmdBody = String(row?.['command'] ?? row?.['prompt'] ?? '');
    this.cmdEnter = row?.['appendEnter'] !== false;
    const scope = row?.['scope'] as Record<string, Object> | undefined;
    this.cmdProject = scope?.['type'] === 'repo';
    this.onSwitchPanel('editQuick');
  }

  private filteredRows(): Record<string, Object>[] {
    const q = this.query.trim();
    if (!q) {
      return this.rows;
    }
    try {
      return searchTerminalQuickCommands(this.rows as Record<string, object>[], q) as Record<string, Object>[];
    } catch {
      const lower = q.toLowerCase();
      return this.rows.filter((item: Record<string, Object>) => {
        const label = String(item['label'] ?? item['title'] ?? item['agent'] ?? '').toLowerCase();
        return label.includes(lower);
      });
    }
  }

  private isRepoScopedCommand(row: Record<string, Object>): boolean {
    const scope = row['scope'] as Record<string, Object> | undefined;
    return scope?.['type'] === 'repo';
  }

  private repoQuickCommands(): Record<string, Object>[] {
    return this.filteredRows().filter((row: Record<string, Object>) => this.isRepoScopedCommand(row));
  }

  private globalQuickCommands(): Record<string, Object>[] {
    return this.filteredRows().filter((row: Record<string, Object>) => !this.isRepoScopedCommand(row));
  }

  private quickCommandBadgeLabel(row: Record<string, Object>): string {
    const agent = typeof row['agent'] === 'string' ? (row['agent'] as string).trim() : '';
    if (agent) {
      return agent;
    }
    return this.isRepoScopedCommand(row)
      ? tDynamic('terminal.panels.projectScopeBadge', undefined, 'Project')
      : tDynamic('terminal.panels.globalScopeBadge', undefined, 'Global');
  }

  @Builder
  private quickCommandSectionHeader(title: string) {
    Text(title)
      .fontSize($r('app.float.orca_sectionheader_size'))
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.orca_muted'))
      .width('100%')
      .padding({ left: OrcaSpacing.XS, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
  }

  @Builder
  private quickCommandRow(row: Record<string, Object>) {
    ListItem() {
      Row({ space: OrcaSpacing.SM }) {
        Column({ space: OrcaSpacing.XS }) {
          Row({ space: OrcaSpacing.XS }) {
            Text(String(row['label'] ?? ''))
              .fontSize($r('app.float.orca_footnote_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            Text(this.quickCommandBadgeLabel(row))
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor(row['agent'] ? $r('app.color.orca_blue') : $r('app.color.orca_muted'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(OrcaRadius.PILL)
              .backgroundColor(row['agent'] ? $r('app.color.orca_selected') : $r('app.color.orca_composer_control'))
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.safeQuickCommandPreview(row))
            .fontSize($r('app.float.orca_meta_size'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor($r('app.color.orca_muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle'))
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width(OrcaTouch.ICON_BUTTON)
        .height(OrcaTouch.ICON_BUTTON)
        .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
        .backgroundColor($r('app.color.orca_composer_control'))
        .accessibilityText(t('terminal.panels.quickActions'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .hoverEffect(HoverEffect.Scale)
        .bindMenu([
          {
            value: t('terminal.panels.edit'),
            action: () => this.openQuickEditor(row)
          },
          {
            value: t('terminal.panels.copy'),
            action: () => {
              const text = String(row['command'] ?? row['prompt'] ?? '');
              pasteboard.getSystemPasteboard()
                .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
                .catch((err: Error) => this.onError(err.message));
            }
          },
          {
            value: t('terminal.panels.delete'),
            action: () => this.onDeleteQuickCommand(row)
          }
        ])
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding(OrcaSpacing.MD)
      .backgroundColor($r('app.color.orca_sheet_group'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .attributeModifier(orcaPointLight('row'))
      .stateStyles({
        normal: { .backgroundColor($r('app.color.orca_sheet_group')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
    }
    .enabled(!this.busy)
    .swipeAction({
      end: {
        builder: () => {
          this.quickCommandSwipeEnd(row);
        }
      },
      edgeEffect: SwipeEdgeEffect.Spring
    })
    .onClick(() => {
      systemKits.haptics.impact('light');
      this.onLaunchQuickCommand(row);
    })
  }

  private safeQuickCommandPreview(row: Record<string, Object>): string {
    try {
      const preview = getQuickCommandDisplayPreview(row);
      return typeof preview === 'string' ? preview : '';
    } catch {
      return String(row['command'] ?? row['prompt'] ?? '');
    }
  }

  private deleteQuickCommandA11y(row: Record<string, Object>): string {
    const params: I18nParams = {};
    params['label'] = String(row['label'] ?? '');
    return t('terminal.panels.deleteQuickCommand', params);
  }

  @Builder
  private quickCommandSwipeEnd(row: Record<string, Object>) {
    OrcaSwipeActionButton({
      symbol: $r('sys.symbol.trash'),
      label: t('terminal.panels.delete'),
      destructive: true,
      a11yLabel: this.deleteQuickCommandA11y(row),
      onTap: () => {
        this.onDeleteQuickCommand(row);
      }
    })
  }

  build() {
    Column() {
      if (!this.embedded || this.panelKind === 'editQuick') {
        OrcaSheetHeader({
          title: this.titleText(),
          cancelLabel: this.panelKind === 'rename'
            ? t('common.cancel')
            : (this.panelKind === 'editQuick' ? t('terminal.panels.back') : ''),
          onCancel: () => {
            if (this.panelKind === 'rename') {
              this.onRenameCancel();
            } else if (this.panelKind === 'editQuick') {
              this.onSwitchPanel('quick');
            }
          }
        })
      }

      Column({ space: OrcaSpacing.MD }) {
        if (this.panelKind === 'rename') {
          OrcaTextField({
            value: this.renameText,
            placeholder: t('terminal.panels.terminalNamePlaceholder'),
            fieldHeight: OrcaTouch.ICON_BUTTON,
            showClearButton: true,
            onChange: (value: string) => {
              this.renameText = value;
            },
            onSubmit: () => {
              if (!this.busy && this.renameText.trim().length > 0) {
                this.onRenameSave(this.renameText.trim());
              }
            }
          })

          OrcaPrimaryButton({
            label: t('terminal.panels.save'),
            isEnabled: !this.busy && this.renameText.trim().length > 0,
            loading: this.busy,
            onTap: () => this.onRenameSave(this.renameText.trim())
          })
        } else if (this.panelKind === 'editQuick') {
          QuickCommandEditor({
            busy: this.busy,
            cmdId: this.cmdId,
            initialLabel: this.cmdLabel,
            initialAgent: this.cmdAgent,
            initialBody: this.cmdBody,
            initialAppendEnter: this.cmdEnter,
            initialProjectScope: this.cmdProject,
            agentPromptMaxLength: this.agentPromptMaxLength,
            onSave: (draft: QuickCommandDraft) => this.onSaveQuickCommand(draft)
          })
        } else if (this.panelKind === 'layout') {
          OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group') }) {
            OrcaSelectRow({
              title: t('terminal.panels.layoutOneTerminal'),
              selected: false,
              grouped: true,
              showDivider: true,
              leadingSymbol: $r('sys.symbol.square_fill'),
              leadingSymbolColor: $r('app.color.orca_muted'),
              onTap: () => this.onClearSplit()
            })
            if (windowFitsSideBySide(this.paneWidth)) {
              OrcaSelectRow({
                title: t('terminal.panels.layoutAuto'),
                selected: this.normalizedSplitLayout() === 'auto',
                grouped: true,
                showDivider: true,
                leadingSymbol: OrcaIcons.WORKSPACE,
                leadingSymbolColor: this.normalizedSplitLayout() === 'auto'
                  ? $r('app.color.orca_blue')
                  : $r('app.color.orca_muted'),
                onTap: () => this.onSelectLayout('auto')
              })
              OrcaSelectRow({
                title: t('terminal.panels.layoutSideBySide'),
                selected: this.normalizedSplitLayout() === 'side-by-side',
                grouped: true,
                showDivider: true,
                leadingSymbol: $r('sys.symbol.open_sidebar'),
                leadingSymbolColor: this.normalizedSplitLayout() === 'side-by-side'
                  ? $r('app.color.orca_blue')
                  : $r('app.color.orca_muted'),
                onTap: () => this.onSelectLayout('side-by-side')
              })
            }
            OrcaSelectRow({
              title: t('terminal.panels.layoutStacked'),
              selected: this.normalizedSplitLayout() === 'stacked',
              grouped: true,
              showDivider: false,
              leadingSymbol: $r('sys.symbol.square_stack_3d'),
              leadingSymbolColor: this.normalizedSplitLayout() === 'stacked'
                ? $r('app.color.orca_blue')
                : $r('app.color.orca_muted'),
              onTap: () => this.onSelectLayout('stacked')
            })
          }

          Text(tDynamic('app.terminalSettings.predictiveEcho', undefined, 'Predictive local echo'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
            .padding({ left: OrcaSpacing.XS, top: OrcaSpacing.XS })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)

          OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group') }) {
            OrcaSelectRow({
              title: tDynamic('app.terminalSettings.predictiveEchoOff', undefined, 'Off'),
              selected: this.predictiveEchoMode === 'off',
              grouped: true,
              showDivider: true,
              onTap: () => this.selectPredictiveEchoMode('off')
            })
            OrcaSelectRow({
              title: tDynamic('app.terminalSettings.predictiveEchoAuto', undefined, 'Auto'),
              selected: this.predictiveEchoMode === 'auto',
              grouped: true,
              showDivider: true,
              onTap: () => this.selectPredictiveEchoMode('auto')
            })
            OrcaSelectRow({
              title: tDynamic('app.terminalSettings.predictiveEchoAlways', undefined, 'Always'),
              selected: this.predictiveEchoMode === 'always',
              grouped: true,
              showDivider: false,
              onTap: () => this.selectPredictiveEchoMode('always')
            })
          }

          if (this.predictiveEchoMode !== 'off') {
            Text(tDynamic('app.terminalSettings.predictiveEchoStyle', undefined, 'Predicted text style'))
              .fontSize($r('app.float.orca_sectionheader_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .width('100%')
              .padding({ left: OrcaSpacing.XS, top: OrcaSpacing.XS })
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)

            OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardColor: $r('app.color.orca_sheet_group') }) {
              OrcaSelectRow({
                title: tDynamic('app.terminalSettings.predictiveEchoStyleUnderline', undefined, 'Underline'),
                selected: this.predictiveEchoStyle === 'underline',
                grouped: true,
                showDivider: true,
                onTap: () => this.selectPredictiveEchoStyle('underline')
              })
              OrcaSelectRow({
                title: tDynamic('app.terminalSettings.predictiveEchoStyleDim', undefined, 'Dim'),
                selected: this.predictiveEchoStyle === 'dim',
                grouped: true,
                showDivider: true,
                onTap: () => this.selectPredictiveEchoStyle('dim')
              })
              OrcaSelectRow({
                title: tDynamic('app.terminalSettings.predictiveEchoStyleNone', undefined, 'None'),
                selected: this.predictiveEchoStyle === 'none',
                grouped: true,
                showDivider: false,
                onTap: () => this.selectPredictiveEchoStyle('none')
              })
            }
          }
        } else if (this.panelKind === 'history') {
          TerminalHistoryPanel({
            busy: this.busy,
            errorMessage: this.errorMessage,
            rows: this.rows,
            currentWorkspacePath: this.currentWorkspacePath,
            currentProjectPath: this.currentProjectPath,
            historyScopePaths: this.historyScopePaths,
            onResumeHistory: (row: Record<string, Object>) => this.onResumeHistory(row),
            onHistoryScopeChange: (scope: HistoryScope) => this.onHistoryScopeChange(scope)
          })
        } else {
          Row({ space: OrcaSpacing.SM }) {
            Search({
              value: this.query,
              placeholder: t('terminal.panels.searchPlaceholder')
            })
              .height(OrcaTouch.ICON_BUTTON)
              .borderRadius(OrcaRadius.CONTROL)
              .backgroundColor($r('app.color.orca_composer_control'))
              .border({ width: 0.5, color: $r('app.color.orca_input_border') })
              .fontColor($r('app.color.orca_foreground'))
              .placeholderColor($r('app.color.orca_muted'))
              .cancelButton({ style: CancelButtonStyle.INPUT })
              .enableKeyboardOnFocus(false)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .layoutWeight(1)
              .onChange((value: string) => {
                this.query = value;
              })

            if (this.panelKind === 'quick') {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.plus'))
                  .fontSize(OrcaIconSize.LG)
                  .fontWeight(FontWeight.Medium)
                  .fontColor([$r('app.color.orca_button_primary_fg')])
              }
              .width(OrcaTouch.ICON_BUTTON)
              .height(OrcaTouch.ICON_BUTTON)
              .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
              .accessibilityText(t('terminal.panels.newQuickAction'))
              .backgroundColor($r('app.color.orca_button_primary_bg'))
              .attributeModifier(orcaPointLight('pill'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .hoverEffect(HoverEffect.Scale)
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.openQuickEditor();
              })
            }
          }
          .width('100%')

          if (this.busy) {
            OrcaLoadingBanner({
              message: t('terminal.panels.loadingQuickCommands'),
              cardRadius: OrcaRadius.SURFACE
            })
          } else if (this.filteredRows().length === 0 && !this.errorMessage) {
            Column({ space: OrcaSpacing.SM }) {
              SymbolGlyph(OrcaIcons.QUICK_COMMANDS)
                .fontSize(26)
                .fontColor([$r('app.color.orca_text_tertiary')])
              Text(t('terminal.panels.noQuickCommands'))
                .fontSize($r('app.float.orca_footnote_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            .width('100%')
            .padding({ top: OrcaSpacing.XL })
            .alignItems(HorizontalAlign.Center)
          }

          List({ space: OrcaSpacing.XSM, scroller: this.listScroller }) {
            if (this.repoQuickCommands().length > 0 && this.globalQuickCommands().length > 0) {
              ListItemGroup({
                header: this.quickCommandSectionHeader(
                  tDynamic('terminal.panels.projectSection', undefined, 'Project')
                ),
                space: OrcaSpacing.XSM
              }) {
                ForEach(this.repoQuickCommands(), (row: Record<string, Object>) => {
                  this.quickCommandRow(row);
                }, (row: Record<string, Object>, idx: number) => `qc:repo:${idx}:${String(row['id'] ?? row['label'] ?? '')}`)
              }

              ListItemGroup({
                header: this.quickCommandSectionHeader(
                  tDynamic('terminal.panels.globalSection', undefined, 'Global')
                ),
                space: OrcaSpacing.XSM
              }) {
                ForEach(this.globalQuickCommands(), (row: Record<string, Object>) => {
                  this.quickCommandRow(row);
                }, (row: Record<string, Object>, idx: number) => `qc:global:${idx}:${String(row['id'] ?? row['label'] ?? '')}`)
              }
            } else {
              ForEach(this.filteredRows(), (row: Record<string, Object>) => {
                this.quickCommandRow(row);
              }, (row: Record<string, Object>, idx: number) => `qc:${idx}:${String(row['id'] ?? row['label'] ?? '')}`)
            }
          }
          .cachedCount(6)
          .scrollBar(orcaScrollBarState(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
          .scrollBarWidth(orcaScrollBarWidth(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
          .chainAnimation(true)
          .fadingEdge(true)
          .layoutWeight(1)
          .width('100%')
          .edgeEffect(EdgeEffect.Spring)
        }

        if (this.errorMessage) {
          OrcaInlineBanner({
            message: this.errorMessage,
            tone: 'error',
            cardRadius: OrcaRadius.CONTROL
          })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: OrcaSpacing.MD,
        bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
