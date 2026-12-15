import { common } from '@kit.AbilityKit';
import { LengthMetrics, window } from '@kit.ArkUI';
import { unifiedDataChannel, uniformTypeDescriptor } from '@kit.ArkData';
import {
  CollaborationServiceStateDialog,
  createCollaborationServiceMenuItems
} from '@kit.ServiceCollaborationKit';
import { getHarmonyLocale, I18nParams, t } from '../../i18n/harmony-i18n';
import { PickedAttachment } from '../../platform/contracts';
import {
  defaultCollaborationReceiveLimit,
  defaultCollaborationServiceFilters
} from '../../platform/service-collaboration-service';
import { systemKits } from '../../platform/system-kits-facade';
import { SessionOptionItem, SessionOptionsState } from '../../state/AppStore';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  CARD_APPEAR_TRANSITION,
  CONTROL_SWAP_TRANSITION,
  SPRING_SMOOTH
} from '../../ui/OrcaMotion';
import { OrcaTextField } from '../../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import { OrcaActivityGlyph } from '../../ui/OrcaStatusIndicator';
import {
  OrcaFeedback,
  OrcaIconSize,
  OrcaRadius,
  OrcaShadow,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';
import { AttachmentStrip } from './AttachmentStrip';
import {
  AddToMessageSheet,
  ContextUsageSheet,
  ModelEffortSheet,
  PermissionModeSheet
} from './ComposerOptionSheets';
import { ComposerQuote } from './quote-state';

export interface QuickSlashCommand {
  id: string;
  command: string;
  label: string;
  description?: string;
}

function defaultSlashCommands(): QuickSlashCommand[] {
  return [
    {
      id: 'help',
      command: '/help',
      label: t('session.slashCommands.helpLabel'),
      description: t('session.slashCommands.helpDescription')
    },
    {
      id: 'clear',
      command: '/clear',
      label: t('session.slashCommands.clearLabel'),
      description: t('session.slashCommands.clearDescription')
    },
    {
      id: 'compact',
      command: '/compact',
      label: t('session.slashCommands.compactLabel'),
      description: t('session.slashCommands.compactDescription')
    },
    {
      id: 'status',
      command: '/status',
      label: t('session.slashCommands.statusLabel'),
      description: t('session.slashCommands.statusDescription')
    },
    {
      id: 'diff',
      command: '/diff',
      label: t('session.slashCommands.diffLabel'),
      description: t('session.slashCommands.diffDescription')
    }
  ];
}

@ComponentV2
export struct RichComposer {
  @Param value: string = '';
  @Param placeholder: string = '';
  @Param attachments: PickedAttachment[] = [];
  @Param sending: boolean = false;
  @Param canStop: boolean = false;
  @Param stopping: boolean = false;
  @Param composerEnabled: boolean = true;
  @Param isDictating: boolean = false;
  @Param supportsDictation: boolean = true;
  @Param dictationEngine: 'local' | 'desktop' = 'local';
  @Param desktopDictationAvailable: boolean = false;
  @Param isDictationTranscribing: boolean = false;
  @Param supportsAttachments: boolean = true;
  @Param showRawSend: boolean = false;
  @Param quickCommands: QuickSlashCommand[] = [];
  @Param composerId: string = 'orca-composer';
  @Param sessionOptions: SessionOptionsState | null = null;
  @Param optionsLoading: boolean = false;
  @Param mentionCandidates: string[] = [];
  @Param planFirst: boolean = false;
  @Param supportsInteractionMode: boolean = false;
  @Param resolvedThumbnails: Record<string, string> = {};
  @Param loadingThumbnailKeys: string[] = [];
  @Param paneCompact: boolean = false;
  @Param pendingQuote: ComposerQuote | null = null;

  @Event onChange: (text: string) => void = () => {};
  @Event onSend: (text: string, attachments: PickedAttachment[], enter: boolean) => void = () => {};
  @Event onStop: () => void = () => {};
  @Event onPickFile: () => void = () => {};
  @Event onPickImage: () => void = () => {};
  @Event onCollaborationAttachment: (item: PickedAttachment) => void = () => {};
  @Event onCollaborationError: (message: string) => void = () => {};
  @Event onRemoveAttachment: (uri: string) => void = () => {};
  @Event onRequestThumbnailRestore: (item: PickedAttachment) => void = () => {};
  @Event onToggleDictation: () => void = () => {};
  @Event onToggleDictationEngine: () => void = () => {};
  @Event onTriggerQuickCommand: (command: QuickSlashCommand) => void = () => {};
  @Event onOpenQuickCommandsSheet: () => void = () => {};
  @Event onSelectionChange: (start: number, end: number) => void = () => {};
  @Event onSelectModel: (modelId: string, effort?: string) => void = () => {};
  @Event onSelectPermission: (modeId: string) => void = () => {};
  @Event onTogglePlanFirst: (next: boolean) => void = () => {};
  @Event onCompact: () => void = () => {};
  @Event onRequestMentions: () => void = () => {};
  @Event onRefreshOptions: () => void = () => {};
  @Event onClearQuote: () => void = () => {};

  @Local private slashMenuForced: boolean = false;
  @Local private mentionTrayOpen: boolean = false;
  @Local private mentionFilter: string = '';
  @Local private optionSheetOpen: boolean = false;
  @Local private optionSheetKind: 'model' | 'permission' | 'context' | 'add' = 'model';
  @Local private dragOver: boolean = false;
  @Local private sendBounceTrigger: number = 0;
  @Local private keyboardHeightVp: number = 0;
  private readonly textController: TextAreaController = new TextAreaController();
  private trackedWindow: window.Window | null = null;
  private readonly onKeyboardHeightChange = (heightPx: number): void => {
    if (heightPx <= 0) {
      this.keyboardHeightVp = 0;
      return;
    }
    try {
      this.keyboardHeightVp = this.getUIContext().px2vp(heightPx);
    } catch {
      this.keyboardHeightVp = heightPx;
    }
  };

  aboutToAppear(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void window.getLastWindow(ctx).then((win: window.Window) => {
        this.trackedWindow = win;
        win.on('keyboardHeightChange', this.onKeyboardHeightChange);
      }).catch(() => {});
    } catch {
      // Ignore if host context is unavailable
    }
  }

  aboutToDisappear(): void {
    if (this.trackedWindow) {
      try {
        this.trackedWindow.off('keyboardHeightChange', this.onKeyboardHeightChange);
      } catch {
        // Ignore if window is already destroyed
      }
      this.trackedWindow = null;
    }
  }

  private effectivePlaceholder(): string {
    if (this.placeholder) {
      return this.placeholder;
    }
    if (this.isDictationTranscribing) {
      return t('session.composer.transcribingPlaceholder');
    }
    if (this.isDictating) {
      return this.dictationEngine === 'desktop'
        ? t('session.composer.listeningDesktopPlaceholder')
        : t('session.composer.listeningPlaceholder');
    }
    return t('session.composer.askPlaceholder');
  }

  private activeSlashCommands(): QuickSlashCommand[] {
    const defaults = defaultSlashCommands();
    let source: QuickSlashCommand[];
    if (this.quickCommands.length > 0) {
      source = this.quickCommands;
    } else if (this.supportsInteractionMode) {
      const planCmd: QuickSlashCommand = {
        id: 'mode:/plan',
        command: '/plan',
        label: 'Plan',
        description: 'Plan before making changes'
      };
      source = [planCmd].concat(defaults);
    } else {
      source = defaults;
    }
    const trimmed = this.value.trimStart();
    if (!this.slashMenuForced && !trimmed.startsWith('/')) {
      return [];
    }
    if (!trimmed.startsWith('/')) {
      return source;
    }
    const query = trimmed.toLowerCase();
    return source.filter((cmd: QuickSlashCommand) =>
      cmd.command.toLowerCase().startsWith(query) ||
      cmd.label.toLowerCase().includes(query.slice(1))
    );
  }

  private canSend(): boolean {
    return this.composerEnabled && !this.sending && (this.value.trim().length > 0 || this.attachments.length > 0);
  }

  private replyingToLabel(source: string): string {
    const p: I18nParams = {};
    p['source'] = source;
    return t('session.composer.replyingToSource', p);
  }

  private showsStopButton(): boolean {
    return this.canStop && !this.sending && !this.canSend();
  }

  private setSlashMenu(open: boolean): void {
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.slashMenuForced = open;
      });
    } catch {
      this.slashMenuForced = open;
    }
  }

  private selectSlashCommand(cmd: QuickSlashCommand): void {
    systemKits.haptics.impact('selection');
    this.setSlashMenu(false);
    this.onTriggerQuickCommand(cmd);
    if (!this.value.trim() || this.value.trimStart().startsWith('/')) {
      this.onChange(cmd.command + ' ');
    }
  }

  private setMentionTray(open: boolean): void {
    if (open) {
      this.onRequestMentions();
    }
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.mentionTrayOpen = open;
        if (!open) {
          this.mentionFilter = '';
        }
      });
    } catch {
      this.mentionTrayOpen = open;
      if (!open) {
        this.mentionFilter = '';
      }
    }
  }

  private filteredMentions(): string[] {
    const q = this.mentionFilter.trim().toLowerCase();
    const list = this.mentionCandidates;
    if (!q) {
      return list.slice(0, 24);
    }
    return list.filter((item: string) => item.toLowerCase().includes(q)).slice(0, 24);
  }

  private insertMention(token: string): void {
    systemKits.haptics.impact('selection');
    const current = this.value;
    const needsSpace = current.length > 0 && !current.endsWith(' ') && !current.endsWith('\n');
    this.onChange(`${current}${needsSpace ? ' ' : ''}${token} `);
    this.setMentionTray(false);
  }

  private currentModelLabel(): string {
    const opts = this.sessionOptions;
    if (!opts) {
      return '';
    }
    const found = opts.models.find((m: SessionOptionItem) => m.id === opts.currentModel);
    const base = found?.label || opts.currentModel || '';
    if (!base) {
      return '';
    }
    return opts.currentEffort ? `${base} · ${opts.currentEffort}` : base;
  }

  private currentPermissionLabel(): string {
    const opts = this.sessionOptions;
    if (!opts) {
      return '';
    }
    const found = opts.permissionModes.find((m: SessionOptionItem) => m.id === opts.currentPermissionMode);
    return found?.label || opts.currentPermissionMode || '';
  }

  private activeModelEfforts(): string[] {
    const opts = this.sessionOptions;
    if (!opts) {
      return [];
    }
    const found = opts.models.find((m: SessionOptionItem) => m.id === opts.currentModel);
    if (found?.efforts && found.efforts.length > 0) {
      return found.efforts;
    }
    return opts.efforts;
  }

  private hasOptionsPill(): boolean {
    const opts = this.sessionOptions;
    if (!opts) {
      return false;
    }
    return (
      opts.models.length > 0 ||
      opts.currentModel.length > 0 ||
      opts.permissionModes.length > 0 ||
      opts.currentPermissionMode.length > 0
    );
  }

  private optionsPillLabel(): string {
    const model = this.currentModelLabel();
    if (model) {
      return model;
    }
    const perm = this.currentPermissionLabel();
    if (perm) {
      return perm;
    }
    return t('session.composer.options');
  }

  private contextUsageLabel(percent: number): string {
    const params: I18nParams = {};
    params['percent'] = Math.round(percent);
    return t('session.composer.contextUsage', params);
  }

  private canUseServiceCollaboration(): boolean {
    return this.supportsAttachments && systemKits.serviceCollaboration.isSupported();
  }

  private collaborationCaptureAccessibilityLabel(): string {
    return getHarmonyLocale().toLowerCase().startsWith('zh')
      ? '跨设备拍照或扫描文档'
      : 'Capture photo or scan from nearby device';
  }

  private handleCollaborationState(stateCode: number, bufferType: string, buffer: ArrayBuffer): void {
    const result = systemKits.serviceCollaboration.handleStateCallback(stateCode, bufferType, buffer);
    if (result.kind === 'attachment' && result.attachment) {
      systemKits.haptics.impact('selection');
      this.onCollaborationAttachment(result.attachment);
    } else if (result.kind === 'error' && result.message) {
      this.onCollaborationError(result.message);
    }
  }

  @Builder
  private collaborationCaptureMenu() {
    Menu() {
      createCollaborationServiceMenuItems(
        defaultCollaborationServiceFilters(),
        defaultCollaborationReceiveLimit()
      )
    }
  }

  @Builder
  private optionPickerSheet() {
    if (this.optionSheetKind === 'add') {
      AddToMessageSheet({
        supportsAttachments: this.supportsAttachments,
        planFirst: this.planFirst,
        onClose: () => {
          this.optionSheetOpen = false;
        },
        onPickImage: () => this.onPickImage(),
        onPickFile: () => this.onPickFile(),
        onOpenMentions: () => this.setMentionTray(true),
        onOpenSlashMenu: () => this.setSlashMenu(true),
        onTogglePlanFirst: (next: boolean) => this.onTogglePlanFirst(next)
      })
    } else if (this.optionSheetKind === 'permission') {
      PermissionModeSheet({
        sessionOptions: this.sessionOptions,
        optionsLoading: this.optionsLoading,
        onClose: () => {
          this.optionSheetOpen = false;
        },
        onSelectPermission: (modeId: string) => this.onSelectPermission(modeId)
      })
    } else if (this.optionSheetKind === 'context') {
      ContextUsageSheet({
        sessionOptions: this.sessionOptions,
        onClose: () => {
          this.optionSheetOpen = false;
        },
        onCompact: () => this.onCompact()
      })
    } else {
      ModelEffortSheet({
        sessionOptions: this.sessionOptions,
        optionsLoading: this.optionsLoading,
        currentModelLabel: this.currentModelLabel(),
        activeEfforts: this.activeModelEfforts(),
        onClose: () => {
          this.optionSheetOpen = false;
        },
        onSelectModel: (modelId: string, effort?: string) => this.onSelectModel(modelId, effort)
      })
    }
  }

  private handleDropText(event: DragEvent): void {
    this.dragOver = false;
    if (!this.composerEnabled || this.sending) {
      return;
    }
    try {
      const data = event.getData();
      if (!data) {
        return;
      }
      const records = data.getRecords();
      const chunks: string[] = [];
      for (const record of records) {
        if (record.getType() === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT) {
          const plain = record as unifiedDataChannel.PlainText;
          const text = plain.textContent;
          if (typeof text === 'string' && text.length > 0) {
            chunks.push(text);
          }
        }
      }
      if (chunks.length > 0) {
        const dropped = chunks.join('\n');
        const nextValue = this.value.length > 0 && !this.value.endsWith('\n') && !this.value.endsWith(' ')
          ? `${this.value} ${dropped}`
          : `${this.value}${dropped}`;
        this.onChange(nextValue);
        systemKits.haptics.impact('light');
        event.setResult(DragResult.DRAG_SUCCESSFUL);
      }
    } catch {
      // Ignore malformed drop payload
    }
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      if (this.activeSlashCommands().length > 0) {
        Column({ space: OrcaSpacing.XSM }) {
          Row() {
            Text(t('session.composer.quickCommands'))
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_text_tertiary'))
            Blank()
            Button(t('session.composer.close'), { type: ButtonType.Capsule })
              .height(28)
              .padding({ left: 10, right: 10 })
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .backgroundColor($r('app.color.orca_composer_control'))
              .fontColor($r('app.color.orca_muted'))
              .responseRegion({ x: -4, y: -8, width: '115%', height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .stateStyles({
                normal: { .backgroundColor($r('app.color.orca_composer_control')) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.setSlashMenu(false);
              })
          }
          .width('100%')

          Scroll() {
            Row({ space: OrcaSpacing.SM }) {
              ForEach(this.activeSlashCommands(), (cmd: QuickSlashCommand) => {
                Column({ space: OrcaSpacing.XXS }) {
                  Text(cmd.command)
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_skill_token'))
                  Text(cmd.label)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .alignItems(HorizontalAlign.Start)
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                .borderRadius(OrcaRadius.SURFACE)
                .backgroundColor($r('app.color.orca_composer_control'))
                .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
                .stateStyles({
                  normal: { .backgroundColor($r('app.color.orca_composer_control')) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .hoverEffect(HoverEffect.Highlight)
                .accessibilityGroup(true)
                .onClick(() => this.selectSlashCommand(cmd))
              }, (cmd: QuickSlashCommand) => cmd.id + ':' + cmd.command)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .fadingEdge(true)
          .width('100%')
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
        .borderRadius(OrcaRadius.CARD)
        .backgroundColor($r('app.color.orca_composer_surface'))
        .border({ width: 0.5, color: $r('app.color.orca_floating_border') })
        .shadow(OrcaShadow.RAISED)
        .transition(CARD_APPEAR_TRANSITION)
      }

      if (this.mentionTrayOpen) {
        Column({ space: OrcaSpacing.XSM }) {
          Row({ space: OrcaSpacing.SM }) {
            Text(t('session.composer.mentionTrayTitle'))
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_text_tertiary'))
            Blank()
            Button(t('session.composer.close'), { type: ButtonType.Capsule })
              .height(28)
              .padding({ left: 10, right: 10 })
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .backgroundColor($r('app.color.orca_composer_control'))
              .fontColor($r('app.color.orca_muted'))
              .responseRegion({ x: -4, y: -8, width: '115%', height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                this.setMentionTray(false);
              })
          }
          .width('100%')

          OrcaTextField({
            value: this.mentionFilter,
            placeholder: t('session.composer.filterMentions'),
            fieldHeight: 38,
            fieldRadius: OrcaRadius.CONTROL,
            showClearButton: true,
            onChange: (val: string) => {
              this.mentionFilter = val;
            }
          })

          Scroll() {
            Row({ space: OrcaSpacing.SM }) {
              ForEach(this.filteredMentions(), (token: string) => {
                Button(token, { type: ButtonType.Capsule })
                  .height(32)
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_skill_token'))
                  .backgroundColor($r('app.color.orca_composer_control'))
                  .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
                  .responseRegion({ x: 0, y: -6, width: '100%', height: OrcaTouch.ICON_BUTTON })
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .stateEffect(false)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .hoverEffect(HoverEffect.Highlight)
                  .onClick(() => this.insertMention(token))
              }, (token: string) => token)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .fadingEdge(true)
          .width('100%')
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
        .borderRadius(OrcaRadius.CARD)
        .backgroundColor($r('app.color.orca_composer_surface'))
        .border({ width: 0.5, color: $r('app.color.orca_floating_border') })
        .shadow(OrcaShadow.RAISED)
        .transition(CARD_APPEAR_TRANSITION)
      }

      Column({ space: OrcaSpacing.SM }) {
        if (this.sessionOptions?.contextUsage && this.sessionOptions.contextUsage.percent >= 80) {
          Row({ space: OrcaSpacing.XSM }) {
            SymbolGlyph(OrcaIcons.COMPACT)
              .fontSize(OrcaIconSize.XS)
              .fontColor([
                this.sessionOptions.contextUsage.percent >= 80
                  ? $r('app.color.orca_question_text')
                  : $r('app.color.orca_text_tertiary')
              ])
            Text(this.contextUsageLabel(this.sessionOptions.contextUsage.percent))
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor(
                this.sessionOptions.contextUsage.percent >= 80
                  ? $r('app.color.orca_question_text')
                  : $r('app.color.orca_text_tertiary')
              )
              .flexShrink(1)
              .constraintSize({ minWidth: 0 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            Blank()
            Button(t('session.composer.compact'), { type: ButtonType.Capsule })
              .height(24)
              .padding({ left: 10, right: 10 })
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_blue'))
              .backgroundColor($r('app.color.orca_composer_control'))
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .responseRegion({ x: -4, y: -10, width: '115%', height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.onCompact();
              })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.XSM, top: OrcaSpacing.XXS })
          .alignItems(VerticalAlign.Center)
        }

        if (this.pendingQuote !== null) {
          Row({ space: OrcaSpacing.SM }) {
            Column()
              .width(3)
              .constraintSize({ minHeight: 32 })
              .borderRadius(2)
              .backgroundColor($r('app.color.orca_blue'))
            Column({ space: 2 }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.arrowshape_turn_up_left'))
                  .fontSize(11)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.replyingToLabel(this.pendingQuote.sourceLabel))
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_blue'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(this.pendingQuote.text)
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight(17)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })
            .alignItems(HorizontalAlign.Start)

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph(OrcaIcons.CLOSE)
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_muted')])
            }
            .width(26)
            .height(26)
            .padding(0)
            .backgroundColor(Color.Transparent)
            .responseRegion({ x: -6, y: -6, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
            .accessibilityText(t('session.composer.clearQuote'))
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.onClearQuote();
            })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.XSM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
          .margin({ bottom: OrcaSpacing.XS })
          .backgroundColor($r('app.color.orca_chat_panel'))
          .borderRadius(OrcaRadius.SURFACE)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .alignItems(VerticalAlign.Center)
          .transition(CARD_APPEAR_TRANSITION)
        }

        AttachmentStrip({
          attachments: this.attachments,
          disabled: this.sending || !this.composerEnabled,
          resolvedThumbnails: this.resolvedThumbnails,
          loadingThumbnailKeys: this.loadingThumbnailKeys,
          onRemove: this.onRemoveAttachment,
          onRequestThumbnailRestore: this.onRequestThumbnailRestore
        })

        TextArea({
          text: this.value,
          placeholder: this.effectivePlaceholder(),
          controller: this.textController
        })
          .id(this.composerId)
          .width('100%')
          .constraintSize({
            minHeight: OrcaTouch.ICON_BUTTON,
            maxHeight: this.paneCompact && this.keyboardHeightVp > 0 ? 96 : 140
          })
          .fontSize($r('app.float.orca_field_size'))
          .fontColor($r('app.color.orca_foreground'))
          .placeholderColor($r('app.color.orca_text_tertiary'))
          .backgroundColor(Color.Transparent)
          .borderRadius(OrcaRadius.SURFACE)
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XS })
          .enabled(this.composerEnabled)
          .onTextSelectionChange((selectionStart: number, selectionEnd: number) => {
            this.onSelectionChange(selectionStart, selectionEnd);
          })
          .onChange((text: string) => {
            this.onChange(text);
            if (!text.startsWith('/') && this.slashMenuForced) {
              this.setSlashMenu(false);
            }
          })

        if (this.paneCompact && (this.planFirst || this.showRawSend)) {
          Flex({
            wrap: FlexWrap.Wrap,
            space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
          }) {
            if (this.planFirst) {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: OrcaSpacing.XS }) {
                  SymbolGlyph(OrcaIcons.PLAN)
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_skill_token')])
                  Text(t('session.composer.plan'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_skill_token'))
                    .maxLines(1)
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  SymbolGlyph(OrcaIcons.CLOSE)
                    .fontSize(10)
                    .fontColor([$r('app.color.orca_skill_token')])
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(30)
              .padding({ left: 10, right: 10 })
              .backgroundColor($r('app.color.orca_skill_token_bg'))
              .border({ width: 0.5, color: $r('app.color.orca_blue') })
              .responseRegion({ x: -2, y: -7, width: '108%', height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.onTogglePlanFirst(false);
              })
            }
            if (this.showRawSend) {
              Button(t('session.composer.rawSend'), { type: ButtonType.Capsule })
                .height(30)
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .backgroundColor($r('app.color.orca_composer_control'))
                .fontColor($r('app.color.orca_foreground'))
                .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
                .responseRegion({ x: 0, y: -7, width: '100%', height: OrcaTouch.ICON_BUTTON })
                .enabled(this.canSend())
                .opacity(this.canSend() ? 1 : OrcaFeedback.DISABLED_OPACITY)
                .stateEffect(false)
                .stateStyles({
                  normal: { .backgroundColor($r('app.color.orca_composer_control')) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .onClick(() => {
                  systemKits.haptics.impact('light');
                  this.onSend(this.value, this.attachments, false);
                })
            }
          }
          .width('100%')
          .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
        }

        Row({ space: this.paneCompact ? OrcaSpacing.XS : OrcaSpacing.XSM }) {
          Button({ type: ButtonType.Circle }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(OrcaIconSize.LG)
                .fontWeight(FontWeight.Medium)
                .fontColor([$r('app.color.orca_foreground')])
            }
            .width('100%')
            .height('100%')
          }
          .width(38)
          .height(38)
          .padding(0)
          .flexShrink(0)
          .backgroundColor($r('app.color.orca_composer_control'))
          .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
          .enabled(this.composerEnabled && !this.sending)
          .opacity(this.composerEnabled && !this.sending ? 1 : OrcaFeedback.DISABLED_OPACITY)
          .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_composer_control')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .hoverEffect(HoverEffect.Scale)
          .accessibilityText(t('session.composer.addToMessage'))
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.optionSheetKind = 'add';
            this.optionSheetOpen = true;
          })

          if (this.canUseServiceCollaboration()) {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.camera'))
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([$r('app.color.orca_foreground')])
              }
              .width('100%')
              .height('100%')
            }
            .width(34)
            .height(34)
            .padding(0)
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_composer_control'))
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
            .enabled(this.composerEnabled && !this.sending)
            .opacity(this.composerEnabled && !this.sending ? 1 : OrcaFeedback.DISABLED_OPACITY)
            .responseRegion({ x: -5, y: -5, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_composer_control')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(this.collaborationCaptureAccessibilityLabel())
            .bindMenu(this.collaborationCaptureMenu())
          }

          if (this.sessionOptions && (this.sessionOptions.permissionModes.length > 0 || this.sessionOptions.currentPermissionMode.length > 0)) {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph(OrcaIcons.PERMISSION)
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([
                    this.sessionOptions.currentPermissionMode &&
                    this.sessionOptions.currentPermissionMode !== 'default'
                      ? $r('app.color.orca_blue')
                      : $r('app.color.orca_muted')
                  ])
              }
              .width('100%')
              .height('100%')
            }
            .width(34)
            .height(34)
            .padding(0)
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_composer_control'))
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
            .responseRegion({ x: -5, y: -5, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_composer_control')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(t('session.composer.permissionMode'))
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onRefreshOptions();
              this.optionSheetKind = 'permission';
              this.optionSheetOpen = true;
            })
          }

          if (this.hasOptionsPill()) {
            Button({ type: ButtonType.Capsule }) {
              Flex({
                direction: FlexDirection.Row,
                alignItems: ItemAlign.Center,
                space: { main: LengthMetrics.vp(OrcaSpacing.XS) }
              }) {
                SymbolGlyph(OrcaIcons.MODEL)
                  .fontSize(OrcaIconSize.SM)
                  .fontColor([$r('app.color.orca_muted')])
                  .flexShrink(0)
                Text(this.optionsPillLabel())
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ minWidth: 0, maxWidth: this.paneCompact ? 96 : 150 })
                  .flexShrink(1)
              }
              .width('auto')
              .clip(true)
            }
            .height(34)
            .padding({ left: 10, right: 10 })
            .constraintSize({ minWidth: 0 })
            .flexShrink(1)
            .backgroundColor($r('app.color.orca_composer_control'))
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
            .responseRegion({ x: 0, y: -5, width: '100%', height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_composer_control')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onRefreshOptions();
              this.optionSheetKind = 'model';
              this.optionSheetOpen = true;
            })
          }

          if (this.sessionOptions?.contextUsage) {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                Progress({
                  value: Math.max(2, Math.min(100, Math.round(this.sessionOptions.contextUsage.percent))),
                  total: 100,
                  type: ProgressType.Ring
                })
                  .width(OrcaIconSize.LG)
                  .height(OrcaIconSize.LG)
                  .color(
                    this.sessionOptions.contextUsage.percent >= 80
                      ? $r('app.color.orca_question')
                      : $r('app.color.orca_blue')
                  )
                  .backgroundColor($r('app.color.orca_separator'))
                  .style({ strokeWidth: 2.5 })
              }
              .width('100%')
              .height('100%')
            }
            .width(34)
            .height(34)
            .padding(0)
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_composer_control'))
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
            .responseRegion({ x: -5, y: -5, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_composer_control')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(this.contextUsageLabel(this.sessionOptions.contextUsage.percent))
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onRefreshOptions();
              this.optionSheetKind = 'context';
              this.optionSheetOpen = true;
            })
          }

          if (this.planFirst && !this.paneCompact) {
            Button({ type: ButtonType.Capsule }) {
              Row({ space: OrcaSpacing.XS }) {
                SymbolGlyph(OrcaIcons.PLAN)
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_skill_token')])
                Text(t('session.composer.plan'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_skill_token'))
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                SymbolGlyph(OrcaIcons.CLOSE)
                  .fontSize(10)
                  .fontColor([$r('app.color.orca_skill_token')])
              }
              .alignItems(VerticalAlign.Center)
            }
            .height(34)
            .padding({ left: 10, right: 10 })
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_skill_token_bg'))
            .border({ width: 0.5, color: $r('app.color.orca_blue') })
            .responseRegion({ x: -2, y: -5, width: '108%', height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.onTogglePlanFirst(false);
            })
          }

          Blank()

          if (this.showRawSend && !this.paneCompact) {
            Button(t('session.composer.rawSend'), { type: ButtonType.Capsule })
              .height(36)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .flexShrink(0)
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_composer_control'))
              .fontColor($r('app.color.orca_foreground'))
              .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
              .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.ICON_BUTTON })
              .enabled(this.canSend())
              .opacity(this.canSend() ? 1 : OrcaFeedback.DISABLED_OPACITY)
              .stateEffect(false)
              .stateStyles({
                normal: { .backgroundColor($r('app.color.orca_composer_control')) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .hoverEffect(HoverEffect.Highlight)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.onSend(this.value, this.attachments, false);
              })
          }

          if (this.supportsDictation) {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                if (this.isDictationTranscribing) {
                  OrcaActivityGlyph({
                    state: 'working',
                    glyphSize: OrcaIconSize.SM,
                    accentColor: $r('app.color.orca_foreground')
                  })
                } else {
                  SymbolGlyph(this.isDictating ? OrcaIcons.VOICE_STOP : OrcaIcons.VOICE)
                    .fontSize(this.isDictating ? OrcaIconSize.SM : OrcaIconSize.LG)
                    .fontColor([
                      this.isDictating
                        ? $r('app.color.orca_on_destructive')
                        : $r('app.color.orca_foreground')
                    ])
                    .symbolEffect(new PulseSymbolEffect(), this.isDictating)
                }
              }
              .width('100%')
              .height('100%')
            }
            .width(38)
            .height(38)
            .padding(0)
            .flexShrink(0)
            .backgroundColor(
              this.isDictating
                ? $r('app.color.orca_destructive')
                : $r('app.color.orca_composer_control')
            )
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
            .enabled(this.composerEnabled && !this.sending && !this.isDictationTranscribing)
            .opacity(this.composerEnabled && !this.sending && !this.isDictationTranscribing ? 1 : OrcaFeedback.DISABLED_OPACITY)
            .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: {
                .backgroundColor(
                  this.isDictating
                    ? $r('app.color.orca_destructive')
                    : $r('app.color.orca_composer_control')
                )
              },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(
              this.isDictationTranscribing
                ? t('session.composer.transcribingPlaceholder')
                : (this.isDictating
                  ? t('session.composer.stopDictation')
                  : (this.dictationEngine === 'desktop'
                    ? t('session.composer.startDesktopDictation')
                    : t('session.composer.startDictation')))
            )
            .gesture(
              LongPressGesture({ repeat: false }).onAction(() => {
                if (!this.isDictating && !this.isDictationTranscribing) {
                  systemKits.haptics.impact('selection');
                  this.onToggleDictationEngine();
                }
              })
            )
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onToggleDictation();
            })
          }

          if (this.showsStopButton()) {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                if (this.stopping) {
                  OrcaActivityGlyph({
                    state: 'working',
                    glyphSize: OrcaIconSize.MD,
                    accentColor: $r('app.color.orca_button_primary_fg')
                  })
                    .transition(CONTROL_SWAP_TRANSITION)
                } else {
                  SymbolGlyph(OrcaIcons.VOICE_STOP)
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_button_primary_fg')])
                    .transition(CONTROL_SWAP_TRANSITION)
                }
              }
              .width('100%')
              .height('100%')
            }
            .width(38)
            .height(38)
            .padding(0)
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_button_primary_bg'))
            .enabled(!this.stopping)
            .opacity(this.stopping ? OrcaFeedback.DISABLED_OPACITY : 1)
            .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(this.stopping ? OrcaFeedback.DISABLED_OPACITY : 1) },
              pressed: { .opacity(0.84) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(
              this.stopping ? t('chat.stopButton.stoppingState') : t('chat.stopButton.stopAgent')
            )
            .onClick(() => {
              if (!this.stopping) {
                systemKits.haptics.impact('light');
                this.onStop();
              }
            })
          } else {
            Button({ type: ButtonType.Circle }) {
              Stack({ alignContent: Alignment.Center }) {
                if (this.sending) {
                  OrcaActivityGlyph({
                    state: 'working',
                    glyphSize: OrcaIconSize.MD,
                    accentColor: $r('app.color.orca_button_primary_fg')
                  })
                    .transition(CONTROL_SWAP_TRANSITION)
                } else {
                  SymbolGlyph($r('sys.symbol.arrow_up'))
                    .fontSize(OrcaIconSize.LG)
                    .fontWeight(FontWeight.Bold)
                    .fontColor([$r('app.color.orca_button_primary_fg')])
                    .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP), this.sendBounceTrigger)
                    .transition(CONTROL_SWAP_TRANSITION)
                }
              }
              .width('100%')
              .height('100%')
            }
            .width(38)
            .height(38)
            .padding(0)
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_button_primary_bg'))
            .enabled(this.canSend())
            .opacity(this.canSend() ? 1 : OrcaFeedback.DISABLED_OPACITY)
            .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(this.canSend() ? 1 : OrcaFeedback.DISABLED_OPACITY) },
              pressed: { .opacity(0.84) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .accessibilityText(this.sending ? t('session.composer.sending') : t('session.composer.sendMessage'))
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.sendBounceTrigger++;
              this.setSlashMenu(false);
              this.onSend(this.value, this.attachments, true);
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({
        left: this.paneCompact ? OrcaSpacing.XSM : 10,
        right: this.paneCompact ? OrcaSpacing.XSM : 10,
        top: OrcaSpacing.XSM,
        bottom: OrcaSpacing.SM
      })
      .borderRadius(OrcaRadius.FLOATING)
      .backgroundColor($r('app.color.orca_composer_surface'))
      .border({
        width: this.dragOver ? 1.5 : 0.5,
        color: this.dragOver ? $r('app.color.orca_blue') : $r('app.color.orca_composer_border')
      })
      .shadow(OrcaShadow.HAIRLINE)
      .allowDrop([uniformTypeDescriptor.UniformDataType.PLAIN_TEXT])
      .onDragEnter(() => {
        this.dragOver = true;
      })
      .onDragLeave(() => {
        this.dragOver = false;
      })
      .onDrop((event: DragEvent) => {
        this.handleDropText(event);
      })

      if (this.canUseServiceCollaboration()) {
        CollaborationServiceStateDialog({
          onState: (stateCode: number, bufferType: string, buffer: ArrayBuffer) => {
            this.handleCollaborationState(stateCode, bufferType, buffer);
          }
        })
      }
    }
    .width('100%')
    .padding({
      left: 10,
      right: 10,
      top: OrcaSpacing.XS,
      bottom: this.keyboardHeightVp > 0 ? OrcaSpacing.XS : OrcaSpacing.SM
    })
    .backgroundColor($r('app.color.orca_chat_canvas'))
    .keyboardShortcut('\n', [ModifierKey.CTRL], () => {
      if (this.canSend()) {
        systemKits.haptics.impact('light');
        this.setSlashMenu(false);
        this.onSend(this.value, this.attachments, true);
      }
    })
    .bindSheet(
      this.optionSheetOpen!!,
      this.optionPickerSheet(),
      orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.MEDIUM)
    )
  }
}
