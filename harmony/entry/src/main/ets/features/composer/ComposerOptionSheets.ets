import { I18nParams, t } from '../../i18n/harmony-i18n';
import { ChatAgent } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { SessionOptionItem, SessionOptionsState } from '../../state/AppStore';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaLoadingBanner, OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaFilterChip, OrcaGroupedCard, OrcaTextField } from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTypography, safeBottomInset } from '../../ui/OrcaTheme';

function formatTokenCount(tokens: number): string {
  if (tokens >= 1000000) {
    return `${(tokens / 1000000).toFixed(1)}M`;
  }
  if (tokens >= 100000) {
    return `${Math.round(tokens / 1000)}k`;
  }
  if (tokens >= 1000) {
    return `${(tokens / 1000).toFixed(1)}k`;
  }
  return `${Math.max(0, Math.round(tokens))}`;
}

@Builder
function addActionRow(symbol: Resource, iconColor: Resource, label: string, onTap: () => void) {
  Row({ space: OrcaSpacing.MD }) {
    SymbolGlyph(symbol)
      .fontSize(OrcaIconSize.LG)
      .fontColor([iconColor])
    Text(label)
      .fontSize($r('app.float.orca_rowtitle_size'))
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.orca_foreground'))
      .layoutWeight(1)
    SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
      .fontSize(OrcaIconSize.SM)
      .fontColor([$r('app.color.orca_text_tertiary')])
  }
  .width('100%')
  .constraintSize({ minHeight: 50 })
  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
  .backgroundColor($r('app.color.orca_card'))
  .stateStyles({
    normal: { .backgroundColor($r('app.color.orca_card')) },
    pressed: { .backgroundColor($r('app.color.orca_pressed')) }
  })
  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
  .hoverEffect(HoverEffect.Highlight)
  .onClick(() => {
    systemKits.haptics.impact('selection');
    onTap();
  })
}

@ComponentV2
export struct AddToMessageSheet {
  @Param supportsAttachments: boolean = true;
  @Param planFirst: boolean = false;
  @Param showContextGoalEntry: boolean = false;
  @Param isZh: boolean = false;

  @Event onClose: () => void = () => {};
  @Event onPickImage: () => void = () => {};
  @Event onPickFile: () => void = () => {};
  @Event onOpenMentions: () => void = () => {};
  @Event onOpenSlashMenu: () => void = () => {};
  @Event onTogglePlanFirst: (next: boolean) => void = () => {};
  @Event onOpenContextGoal: () => void = () => {};

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: t('session.composer.addToMessage'),
        cancelLabel: t('session.composer.close'),
        onCancel: () => this.onClose()
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.supportsAttachments) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              addActionRow(
                $r('sys.symbol.picture'),
                $r('app.color.orca_blue'),
                t('session.composer.photos'),
                () => {
                  this.onClose();
                  this.onPickImage();
                }
              )

              Divider()
                .color($r('app.color.orca_separator'))
                .strokeWidth(0.5)
                .margin({ left: 48 })

              addActionRow(
                OrcaIcons.FILES,
                $r('app.color.orca_blue'),
                t('session.composer.files'),
                () => {
                  this.onClose();
                  this.onPickFile();
                }
              )
            }
          }

          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
            addActionRow(
              OrcaIcons.MD_NOTE,
              $r('app.color.orca_skill_token'),
              t('session.composer.workspaceFile'),
              () => {
                this.onClose();
                this.onOpenMentions();
              }
            )

            Divider()
              .color($r('app.color.orca_separator'))
              .strokeWidth(0.5)
              .margin({ left: 48 })

            addActionRow(
              OrcaIcons.AGENT,
              $r('app.color.orca_skill_token'),
              t('session.composer.skillsAndCommands'),
              () => {
                this.onClose();
                this.onOpenSlashMenu();
              }
            )
          }

          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
            OrcaToggleRow({
              title: t('session.composer.planFirst'),
              subtitle: t('session.composer.planFirstDesc'),
              isOn: this.planFirst,
              grouped: true,
              leadingSymbol: OrcaIcons.PLAN,
              leadingSymbolColor: $r('app.color.orca_blue'),
              onChange: (isOn: boolean) => {
                this.onTogglePlanFirst(isOn);
              }
            })

            if (this.showContextGoalEntry) {
              Divider()
                .color($r('app.color.orca_separator'))
                .strokeWidth(0.5)
                .margin({ left: 48 })

              addActionRow(
                $r('sys.symbol.checkmark_circle_fill'),
                $r('app.color.orca_blue'),
                this.isZh ? '对话目标与上下文' : 'Goal & context',
                () => {
                  this.onOpenContextGoal();
                }
              )
            }
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct ModelEffortSheet {
  @Param sessionOptions: SessionOptionsState | null = null;
  @Param optionsLoading: boolean = false;
  @Param currentModelLabel: string = '';
  @Param activeEfforts: string[] = [];
  @Param supportsRelist: boolean = false;
  @Param canSwitchHarness: boolean = false;
  @Param currentAgent: string = '';
  @Param availableAgents: ChatAgent[] = [];
  @Param isZh: boolean = false;

  @Event onClose: () => void = () => {};
  @Event onSelectModel: (modelId: string, effort?: string) => void = () => {};
  @Event onRelistModels: () => void = () => {};
  @Event onToggleFastMode: (enabled: boolean) => void = () => {};
  @Event onSelectServiceTier: (tierId: string) => void = () => {};
  @Event onSelectSteering: (mode: string) => void = () => {};
  @Event onSelectHarness: (agentId: string) => void = () => {};

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: t('session.composer.modelAndEffort'),
        cancelLabel: t('session.composer.close'),
        onCancel: () => this.onClose()
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.sessionOptions && this.sessionOptions.models.length > 0) {
            Column({ space: OrcaSpacing.XS }) {
              Row({ space: OrcaSpacing.SM }) {
                Text(t('session.composer.model'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .layoutWeight(1)
                if (this.optionsLoading) {
                  OrcaLoadingBanner({
                    message: t('session.composer.loadingModels'),
                    compact: true,
                    inline: true
                  })
                } else if (this.supportsRelist) {
                  Button({ type: ButtonType.Capsule }) {
                    Row({ space: OrcaSpacing.XXS }) {
                      SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                        .fontSize(OrcaIconSize.XS)
                        .fontColor([$r('app.color.orca_blue')])
                      Text(this.isZh ? '刷新' : 'Refresh')
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_blue'))
                    }
                    .alignItems(VerticalAlign.Center)
                  }
                  .height(26)
                  .padding({ left: 10, right: 10 })
                  .backgroundColor($r('app.color.orca_composer_control'))
                  .stateEffect(false)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    this.onRelistModels();
                  })
                }
              }
              .width('100%')
              .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
              .alignItems(VerticalAlign.Center)

              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                ForEach(this.sessionOptions.models, (model: SessionOptionItem, idx: number) => {
                  OrcaSelectRow({
                    title: model.label,
                    selected: model.id === this.sessionOptions?.currentModel,
                    grouped: true,
                    showDivider: idx < (this.sessionOptions?.models.length ?? 0) - 1,
                    onTap: () => {
                      if (model.id !== this.sessionOptions?.currentModel) {
                        this.onSelectModel(model.id, this.sessionOptions?.currentEffort || undefined);
                      }
                      this.onClose();
                    }
                  })
                }, (model: SessionOptionItem) => model.id)

                if (this.optionsLoading && this.sessionOptions.models.length <= 1) {
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: OrcaSpacing.LG })
                  Column() {
                    OrcaLoadingBanner({
                      message: t('session.composer.fetchingCatalog'),
                      compact: true,
                      inline: true
                    })
                  }
                  .width('100%')
                  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                  .alignItems(HorizontalAlign.Start)
                }
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          } else if (this.optionsLoading) {
            OrcaLoadingBanner({
              message: t('session.composer.loadingModels'),
              cardRadius: OrcaRadius.CARD
            })
          } else if (this.currentModelLabel) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Row({ space: OrcaSpacing.MD }) {
                SymbolGlyph(OrcaIcons.MODEL)
                  .fontSize(OrcaIconSize.LG)
                  .fontColor([$r('app.color.orca_blue')])
                Column({ space: OrcaSpacing.XXS }) {
                  Text(this.currentModelLabel)
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                  Text(t('session.composer.defaultModelOnly'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
          }

          if (this.activeEfforts.length > 0) {
            Column({ space: OrcaSpacing.SM }) {
              Text(t('session.composer.reasoningEffort'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_text_tertiary'))
                .padding({ left: OrcaSpacing.XS })
              Scroll() {
                Row({ space: OrcaSpacing.SM }) {
                  ForEach(this.activeEfforts, (effort: string) => {
                    OrcaFilterChip({
                      label: effort,
                      selected: effort === this.sessionOptions?.currentEffort,
                      chipHeight: 36,
                      onTap: () => {
                        this.onSelectModel(this.sessionOptions?.currentModel || '', effort);
                        this.onClose();
                      }
                    })
                  }, (effort: string) => effort)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.sessionOptions?.supportsFastMode) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              OrcaToggleRow({
                title: this.isZh ? '快速模式' : 'Fast Mode',
                subtitle: this.isZh ? '优先低延迟响应' : 'Prefer faster responses when available',
                isOn: this.sessionOptions?.fastMode === true,
                grouped: true,
                leadingSymbol: OrcaIcons.QUICK_COMMANDS,
                leadingSymbolColor: this.sessionOptions?.fastMode === true
                  ? $r('app.color.orca_blue')
                  : $r('app.color.orca_muted'),
                onChange: (isOn: boolean) => {
                  this.onToggleFastMode(isOn);
                }
              })
            }
          }

          if ((this.sessionOptions?.serviceTiers?.length ?? 0) > 0) {
            Column({ space: OrcaSpacing.SM }) {
              Text(this.isZh ? '服务档位' : 'Service Tier')
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_text_tertiary'))
                .padding({ left: OrcaSpacing.XS })
              Scroll() {
                Row({ space: OrcaSpacing.SM }) {
                  ForEach(this.sessionOptions?.serviceTiers ?? [], (tier: SessionOptionItem) => {
                    OrcaFilterChip({
                      label: tier.label,
                      selected: tier.id === (this.sessionOptions?.currentServiceTier ?? ''),
                      chipHeight: 36,
                      onTap: () => {
                        this.onSelectServiceTier(tier.id);
                        this.onClose();
                      }
                    })
                  }, (tier: SessionOptionItem) => tier.id)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.sessionOptions?.steering) {
            Column({ space: OrcaSpacing.SM }) {
              Text(this.isZh ? '运行中消息投递' : 'Steering Mode')
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_text_tertiary'))
                .padding({ left: OrcaSpacing.XS })
              Row({ space: OrcaSpacing.SM }) {
                OrcaFilterChip({
                  label: this.isZh ? '实时注入' : 'Inject',
                  selected: this.sessionOptions.steering === 'inject',
                  chipHeight: 36,
                  onTap: () => {
                    this.onSelectSteering('inject');
                    this.onClose();
                  }
                })
                OrcaFilterChip({
                  label: this.isZh ? '排队等待' : 'Queue',
                  selected: this.sessionOptions.steering === 'queue',
                  chipHeight: 36,
                  onTap: () => {
                    this.onSelectSteering('queue');
                    this.onClose();
                  }
                })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.canSwitchHarness && this.availableAgents.length > 1) {
            Column({ space: OrcaSpacing.XS }) {
              Row({ space: OrcaSpacing.SM }) {
                Text(this.isZh ? '下轮切换 Agent' : 'Switch Agent (Next Turn)')
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .layoutWeight(1)
                if (this.sessionOptions?.stagedTargetAgent) {
                  Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                    Text(this.isZh ? '取消切换' : 'Cancel switch')
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_destructive'))
                      .maxLines(1)
                  }
                    .height(26)
                    .padding({ left: 10, right: 10 })
                    .flexShrink(0)
                    .backgroundColor($r('app.color.orca_composer_control'))
                    .stateEffect(false)
                    .onClick(() => {
                      systemKits.haptics.impact('selection');
                      this.onSelectHarness('');
                      this.onClose();
                    })
                }
              }
              .width('100%')
              .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
              .alignItems(VerticalAlign.Center)

              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                ForEach(this.availableAgents, (agent: ChatAgent, idx: number) => {
                  OrcaSelectRow({
                    title: agent.label,
                    subtitle: agent.id === this.currentAgent
                      ? (this.isZh ? '当前会话' : 'Current')
                      : (agent.id === (this.sessionOptions?.stagedTargetAgent ?? '')
                        ? (this.isZh ? '已预约下轮切换' : 'Staged for next turn')
                        : ''),
                    selected: (this.sessionOptions?.stagedTargetAgent || this.currentAgent) === agent.id,
                    grouped: true,
                    showDivider: idx < this.availableAgents.length - 1,
                    onTap: () => {
                      this.onSelectHarness(agent.id === this.currentAgent ? '' : agent.id);
                      this.onClose();
                    }
                  })
                }, (agent: ChatAgent) => agent.id)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct PermissionModeSheet {
  @Param sessionOptions: SessionOptionsState | null = null;
  @Param optionsLoading: boolean = false;

  @Event onClose: () => void = () => {};
  @Event onSelectPermission: (modeId: string) => void = () => {};

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: t('session.composer.permissionMode'),
        cancelLabel: t('session.composer.close'),
        onCancel: () => this.onClose()
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.sessionOptions && this.sessionOptions.permissionModes.length > 0) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              ForEach(this.sessionOptions.permissionModes, (mode: SessionOptionItem, idx: number) => {
                OrcaSelectRow({
                  title: mode.label,
                  selected: mode.id === this.sessionOptions?.currentPermissionMode,
                  grouped: true,
                  showDivider: idx < (this.sessionOptions?.permissionModes.length ?? 0) - 1,
                  leadingSymbol: OrcaIcons.PERMISSION,
                  leadingSymbolColor: mode.id === this.sessionOptions?.currentPermissionMode
                    ? $r('app.color.orca_blue')
                    : $r('app.color.orca_muted'),
                  onTap: () => {
                    if (mode.id !== this.sessionOptions?.currentPermissionMode) {
                      this.onSelectPermission(mode.id);
                    }
                    this.onClose();
                  }
                })
              }, (mode: SessionOptionItem) => mode.id)
            }
          } else if (this.optionsLoading) {
            OrcaLoadingBanner({
              message: t('session.composer.loadingPermissions'),
              cardRadius: OrcaRadius.CARD
            })
          } else {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Row({ space: OrcaSpacing.MD }) {
                SymbolGlyph(OrcaIcons.PERMISSION)
                  .fontSize(OrcaIconSize.LG)
                  .fontColor([$r('app.color.orca_muted')])
                Text(t('session.composer.noSwitchablePermissions'))
                  .fontSize($r('app.float.orca_footnote_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct ContextUsageSheet {
  @Param sessionOptions: SessionOptionsState | null = null;
  @Param supportsThreadGoal: boolean = false;
  @Param isZh: boolean = false;

  @Local private compactInstructions: string = '';
  @Local private goalDraft: string = '';

  @Event onClose: () => void = () => {};
  @Event onCompact: (instructions?: string) => void = () => {};
  @Event onUpdateThreadGoal: (
    kind: 'set' | 'status' | 'clear',
    objective?: string,
    status?: 'active' | 'paused'
  ) => void = () => {};

  aboutToAppear(): void {
    this.goalDraft = this.sessionOptions?.threadGoalObjective ?? '';
  }

  private contextUsedLabel(percent: number): string {
    const params: I18nParams = {};
    params['percent'] = Math.round(percent);
    return t('session.composer.contextUsedDetail', params);
  }

  private hasThreadGoalSupport(): boolean {
    return this.supportsThreadGoal || this.sessionOptions?.supportsThreadGoal === true;
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: t('session.composer.contextUsageTitle'),
        cancelLabel: t('session.composer.close'),
        onCancel: () => this.onClose()
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.sessionOptions?.contextUsage) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Column({ space: OrcaSpacing.MD }) {
                Row({ space: OrcaSpacing.MD }) {
                  Progress({
                    value: Math.max(2, Math.min(100, Math.round(this.sessionOptions.contextUsage.percent))),
                    total: 100,
                    type: ProgressType.Ring
                  })
                    .width(28)
                    .height(28)
                    .color(
                      this.sessionOptions.contextUsage.percent >= 80
                        ? $r('app.color.orca_question')
                        : $r('app.color.orca_blue')
                    )
                    .backgroundColor($r('app.color.orca_separator'))
                    .style({ strokeWidth: 3.5 })
                  Column({ space: OrcaSpacing.XXS }) {
                    Text(this.contextUsedLabel(this.sessionOptions.contextUsage.percent))
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_foreground'))
                    if (this.sessionOptions.contextUsage.maxTokens > 0) {
                      Text(`${formatTokenCount(this.sessionOptions.contextUsage.usedTokens)} / ${formatTokenCount(this.sessionOptions.contextUsage.maxTokens)} tokens`)
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontColor($r('app.color.orca_muted'))
                    } else {
                      Text(t('session.composer.compactHint'))
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button(t('session.composer.compact'), { type: ButtonType.Capsule })
                    .height(34)
                    .padding({ left: 14, right: 14 })
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_button_primary_fg'))
                    .backgroundColor($r('app.color.orca_button_primary_bg'))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .stateEffect(false)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                    .onClick(() => {
                      systemKits.haptics.impact('light');
                      const custom = this.compactInstructions.trim();
                      this.onClose();
                      this.onCompact(custom.length > 0 ? custom : undefined);
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (this.sessionOptions.compactInstructionsSupported) {
                  OrcaTextField({
                    value: this.compactInstructions,
                    placeholder: this.isZh ? '压缩指令（可选，例如：保留 API 契约）' : 'Compact instructions (optional)',
                    fieldHeight: 40,
                    fieldRadius: OrcaRadius.CONTROL,
                    showClearButton: true,
                    onChange: (val: string) => {
                      this.compactInstructions = val;
                    }
                  })
                }

                if (this.sessionOptions.contextUsage.maxTokens > 0) {
                  Text(t('session.composer.compactDetailHint'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                }
              }
              .width('100%')
            }
          }

          if (this.hasThreadGoalSupport()) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([
                      this.sessionOptions?.threadGoalObjective
                        ? (this.sessionOptions?.threadGoalStatus === 'paused'
                          ? $r('app.color.orca_question')
                          : $r('app.color.orca_blue'))
                        : $r('app.color.orca_muted')
                    ])
                  Text(this.isZh ? '会话目标 (Goal)' : 'Thread Goal')
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  if (this.sessionOptions?.threadGoalObjective) {
                    Text(
                      this.sessionOptions?.threadGoalStatus === 'paused'
                        ? (this.isZh ? '已暂停' : 'Paused')
                        : (this.isZh ? '进行中' : 'Active')
                    )
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(
                        this.sessionOptions?.threadGoalStatus === 'paused'
                          ? $r('app.color.orca_question')
                          : $r('app.color.orca_blue')
                      )
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                OrcaTextField({
                  value: this.goalDraft,
                  placeholder: this.isZh ? '输入本次对话的持续目标…' : 'Set an ongoing goal for this chat…',
                  fieldHeight: 42,
                  fieldRadius: OrcaRadius.CONTROL,
                  showClearButton: true,
                  onChange: (val: string) => {
                    this.goalDraft = val;
                  }
                })

                Row({ space: OrcaSpacing.SM }) {
                  Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                    Text(this.isZh ? '保存目标' : 'Set Goal')
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_button_primary_fg'))
                      .maxLines(1)
                  }
                    .height(34)
                    .padding({ left: 14, right: 14 })
                    .flexShrink(0)
                    .backgroundColor($r('app.color.orca_button_primary_bg'))
                    .enabled(this.goalDraft.trim().length > 0)
                    .opacity(this.goalDraft.trim().length > 0 ? 1 : 0.45)
                    .stateEffect(false)
                    .onClick(() => {
                      const obj = this.goalDraft.trim();
                      if (obj) {
                        this.onUpdateThreadGoal('set', obj);
                        this.onClose();
                      }
                    })

                  if (this.sessionOptions?.threadGoalObjective) {
                    Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                      Text(
                        this.sessionOptions?.threadGoalStatus === 'paused'
                          ? (this.isZh ? '继续' : 'Resume')
                          : (this.isZh ? '暂停' : 'Pause')
                      )
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(1)
                    }
                      .height(34)
                      .padding({ left: 12, right: 12 })
                      .flexShrink(0)
                      .backgroundColor($r('app.color.orca_composer_control'))
                      .stateEffect(false)
                      .onClick(() => {
                        const nextStatus: 'active' | 'paused' =
                          this.sessionOptions?.threadGoalStatus === 'paused' ? 'active' : 'paused';
                        this.onUpdateThreadGoal('status', undefined, nextStatus);
                        this.onClose();
                      })

                    Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                      Text(this.isZh ? '清除' : 'Clear')
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_destructive'))
                        .maxLines(1)
                    }
                      .height(34)
                      .padding({ left: 12, right: 12 })
                      .flexShrink(0)
                      .backgroundColor($r('app.color.orca_composer_control'))
                      .stateEffect(false)
                      .onClick(() => {
                        this.goalDraft = '';
                        this.onUpdateThreadGoal('clear');
                        this.onClose();
                      })
                  }
                }
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }
}
