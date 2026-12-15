import { ConfigurationConstant } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import { HarmonyI18nKey, I18nParams, t } from '../../i18n/harmony-i18n';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';
import {
  ChatAgent,
  RepoCatalogOption,
  TaskItemEntry
} from '../../mobile/orca-mobile';
import {
  SetupDecisionMode,
  TaskCommentModel,
  TaskDetailModel
} from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import {
  ActionSheetOption,
  showHarmonySnackBar,
  showNativeActionSheet,
  showToastMessage
} from '../../ui/Feedback';
import { OrcaInlineBanner, OrcaLoadingBanner } from '../../ui/OrcaFormRows';
import { orcaImmersiveSurface } from '../../ui/OrcaImmersiveLight';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSkeletonCard,
  OrcaTextArea,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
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
import { StatusDot } from '../../ui/StatusViews';
import { taskProviderLabel } from './TaskRowCard';

interface SetupOptionItem {
  id: SetupDecisionMode;
  labelKey: HarmonyI18nKey;
}

const SETUP_OPTIONS: SetupOptionItem[] = [
  { id: 'inherit', labelKey: 'tasks.harmony.detail.setupAuto' },
  { id: 'run', labelKey: 'tasks.harmony.detail.setupRun' },
  { id: 'skip', labelKey: 'tasks.harmony.detail.setupSkip' }
];

@ComponentV2
export struct TaskDetailSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param item: TaskItemEntry | null = null;
  @Event onClose: () => void = () => {};
  @Event onOpenSession: () => void = () => {};

  @Local private commentDraft: string = '';
  @Local private showWorkspaceOptions: boolean = false;
  @Local private fetchedRepos: RepoCatalogOption[] = [];
  @Local private selectedRepoId: string = '';
  @Local private selectedAgent: string = 'claude';
  @Local private setupDecision: SetupDecisionMode = 'inherit';
  @Local private workspaceName: string = '';
  @Local private workspaceError: string = '';
  @Local private lastItemKey: string = '';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  aboutToAppear(): void {
    this.resetForItem();
  }

  @Monitor('item')
  onItemChanged(): void {
    this.resetForItem();
  }

  @Computed
  get detail(): TaskDetailModel | null {
    return this.store.taskDetail;
  }

  @Computed
  get detailLoading(): boolean {
    return this.store.taskDetailLoading;
  }

  @Computed
  get commentBusy(): boolean {
    return this.store.taskCommentBusy;
  }

  @Computed
  get createBusy(): boolean {
    return this.store.taskCreateWorkspaceBusy;
  }

  @Computed
  get repoOptions(): RepoCatalogOption[] {
    const hostId = this.targetHostId();
    const hostRepos = (this.store.hostReposMap.get(hostId) ?? []).filter((r: RepoCatalogOption) => r.isGit);
    const catalogRepos = this.store.taskRepoCatalog.filter((r: RepoCatalogOption) => r.isGit);
    if (catalogRepos.length > 0) {
      return catalogRepos;
    }
    if (hostRepos.length > 0) {
      return hostRepos;
    }
    return this.fetchedRepos;
  }

  private resetForItem(): void {
    const curKey = this.item?.key ?? '';
    if (curKey !== this.lastItemKey) {
      this.lastItemKey = curKey;
      this.commentDraft = '';
      this.workspaceName = '';
      this.setupDecision = 'inherit';
      this.workspaceError = '';
      const hostIdForAgent = this.targetHostId();
      const enabled = this.store.enabledAgentsForHost(hostIdForAgent);
      const hydrationDefault = this.store.taskHydration?.defaultTuiAgent ?? '';
      if (hydrationDefault && enabled.some((a: ChatAgent) => a.id === hydrationDefault)) {
        this.selectedAgent = hydrationDefault;
      } else {
        this.selectedAgent = this.store.defaultAgentForHost(hostIdForAgent);
      }
      this.resolveDefaultRepo();
      this.showWorkspaceOptions = this.needsRepoPickerByDefault();
    }
    const hostId = this.targetHostId();
    if (hostId && this.repoOptions.length === 0) {
      void this.store.loadReposForHost(hostId).then((repos: RepoCatalogOption[]) => {
        const gitRepos = repos.filter((r: RepoCatalogOption) => r.isGit);
        if (gitRepos.length > 0) {
          this.fetchedRepos = gitRepos;
          if (!this.selectedRepoId) {
            this.resolveDefaultRepo();
          }
        }
      });
    }
  }

  private targetHostId(): string {
    return this.store.taskHost || this.store.catalogHost || this.store.connectedIds[0] || '';
  }

  private needsRepoPickerByDefault(): boolean {
    if (!this.item) {
      return false;
    }
    if (this.item.provider === 'linear' || this.item.provider === 'jira' || this.item.provider === 'gitlabTodo') {
      return true;
    }
    return !this.item.repoId;
  }

  private resolveDefaultRepo(): void {
    const it = this.item;
    if (!it) {
      this.selectedRepoId = this.repoOptions[0]?.id ?? '';
      return;
    }
    if ((it.provider === 'github' || it.provider === 'gitlab') && it.repoId) {
      this.selectedRepoId = it.repoId;
      return;
    }
    this.selectedRepoId = this.repoOptions[0]?.id ?? '';
  }

  private effectiveRepoId(): string {
    if (this.selectedRepoId) {
      return this.selectedRepoId;
    }
    if (this.item && (this.item.provider === 'github' || this.item.provider === 'gitlab') && this.item.repoId) {
      return this.item.repoId;
    }
    return this.repoOptions[0]?.id ?? '';
  }

  private selectedRepoName(): string {
    const id = this.effectiveRepoId();
    const match = this.repoOptions.find((r: RepoCatalogOption) => r.id === id);
    if (match) {
      return match.value;
    }
    if (this.item && (this.item.provider === 'github' || this.item.provider === 'gitlab') && this.item.repoName) {
      return this.item.repoName;
    }
    return t('tasks.harmony.detail.selectRepo');
  }

  private providerLabel(): string {
    return taskProviderLabel(this.item?.provider ?? 'github');
  }

  private displayKey(): string {
    if (!this.item) {
      return '';
    }
    if (this.item.identifier) {
      return this.item.identifier;
    }
    if (this.item.number > 0) {
      return `#${this.item.number}`;
    }
    return this.item.key;
  }

  private displayState(): string {
    if (this.detail?.state) {
      return this.detail.state;
    }
    return this.item?.status || this.item?.state || '';
  }

  private displayUrl(): string {
    return this.detail?.url || this.item?.url || '';
  }

  private displayLabels(): string[] {
    if (this.detail && this.detail.labels.length > 0) {
      return this.detail.labels;
    }
    return this.item?.labels ?? [];
  }

  private displayAssignees(): string {
    if (this.detail && this.detail.assignees.length > 0) {
      return this.detail.assignees.join(', ');
    }
    return this.item?.assigneeName ?? '';
  }

  private displayComments(): TaskCommentModel[] {
    return this.detail?.comments ?? [];
  }

  private statusDotState(): string {
    const st = (this.item?.state || this.displayState()).toLowerCase();
    if (st === 'closed' || st === 'done' || st === 'completed' || st === 'canceled' || st === 'cancelled') {
      return 'inactive';
    }
    if (st === 'merged' || st === 'started' || st === 'indeterminate') {
      return 'working';
    }
    return 'active';
  }

  private statusBadgeColor(): Resource {
    const st = (this.item?.state || this.displayState()).toLowerCase();
    if (st === 'closed' || st === 'canceled' || st === 'cancelled') {
      return $r('app.color.orca_muted');
    }
    if (st === 'merged') {
      return $r('app.color.orca_blue');
    }
    if (st === 'draft' || st === 'started' || st === 'indeterminate') {
      return $r('app.color.orca_working');
    }
    return $r('app.color.orca_done');
  }

  private isDarkTheme(): boolean {
    if (this.store.themeIndex === 2) {
      return true;
    }
    if (this.store.themeIndex === 1) {
      return false;
    }
    return this.store.context?.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  private openExternalUrl(url: string): void {
    if (!url) {
      return;
    }
    if (this.store.context) {
      try {
        void this.store.context.openLink(url, { appLinkingOnly: false }).catch(() => {
          void this.store.kits?.pasteboard.copyText(url);
          showToastMessage(t('tasks.harmony.detail.linkCopiedToast'), 2200, this.getUIContext());
        });
        return;
      } catch {
        // Fall through to copy
      }
    }
    void this.store.kits?.pasteboard.copyText(url);
    showToastMessage(t('tasks.harmony.detail.linkCopiedToast'), 2200, this.getUIContext());
  }

  private showMoreActions(): void {
    const it = this.item;
    if (!it) {
      return;
    }
    systemKits.haptics.impact('selection');
    const url = this.displayUrl();
    const options: ActionSheetOption[] = [];
    if (url) {
      options.push({
        title: t('tasks.harmony.detail.openInBrowser'),
        action: () => this.openExternalUrl(url)
      });
      options.push({
        title: t('tasks.harmony.detail.copyLink'),
        action: () => {
          void this.store.kits?.pasteboard.copyText(url);
          showToastMessage(t('tasks.harmony.detail.linkCopied'), 2200, this.getUIContext());
        }
      });
    }
    options.push({
      title: t('tasks.harmony.detail.copyTitle'),
      action: () => {
        void this.store.kits?.pasteboard.copyText(`${this.displayKey()} ${it.title}`.trim());
        showToastMessage(t('tasks.harmony.detail.titleCopied'), 2200, this.getUIContext());
      }
    });
    if (this.store.kits) {
      options.push({
        title: t('tasks.harmony.detail.shareTask'),
        action: () => {
          const text = [
            `${this.displayKey()} ${it.title}`.trim(),
            this.detail?.body || it.subtitle || '',
            url
          ].filter((s: string) => s.trim().length > 0).join('\n');
          void this.store.kits?.share.shareText({ title: it.title, text: text });
        }
      });
    }
    showNativeActionSheet(
      this.displayKey() || it.title,
      it.repoName || this.providerLabel(),
      options,
      t('common.cancel'),
      this.getUIContext()
    );
  }

  private async submitComment(): Promise<void> {
    if (!this.item || this.commentBusy) {
      return;
    }
    const text = this.commentDraft.trim();
    if (!text) {
      return;
    }
    systemKits.haptics.impact('light');
    const ok = await this.store.addTaskComment(this.item, text);
    if (ok) {
      this.commentDraft = '';
      showToastMessage(t('tasks.harmony.detail.commentPosted'), 2200, this.getUIContext());
    } else {
      const errMsg = this.store.bannerMessage || t('tasks.harmony.detail.commentFailed');
      showHarmonySnackBar(this.getUIContext(), errMsg, true);
    }
  }

  private agentChoices(): ChatAgent[] {
    return this.store.enabledAgentsForHost(this.targetHostId());
  }

  private async submitStartWorkspace(): Promise<void> {
    const it = this.item;
    if (!it || this.createBusy) {
      return;
    }
    const hostId = this.targetHostId();
    if (!hostId) {
      this.workspaceError = t('tasks.harmony.detail.connectDesktopFirst');
      showHarmonySnackBar(this.getUIContext(), this.workspaceError, true);
      return;
    }
    if (this.repoOptions.length === 0) {
      const repos = await this.store.loadReposForHost(hostId, true);
      this.fetchedRepos = repos.filter((r: RepoCatalogOption) => r.isGit);
      if (!this.selectedRepoId && this.repoOptions.length > 0) {
        this.resolveDefaultRepo();
      }
    }
    const repoId = this.effectiveRepoId();
    if (!repoId) {
      this.showWorkspaceOptions = true;
      this.workspaceError = t('tasks.harmony.detail.selectTargetRepo');
      showHarmonySnackBar(this.getUIContext(), this.workspaceError, true);
      return;
    }

    this.workspaceError = '';
    systemKits.haptics.impact('medium');
    const outcome = await this.store.createWorkspaceFromTask(
      it,
      hostId,
      repoId,
      this.setupDecision,
      this.selectedAgent,
      this.workspaceName.trim()
    );
    if (!outcome) {
      this.workspaceError = this.store.bannerMessage || t('tasks.harmony.detail.workspaceCreateFailed');
      showHarmonySnackBar(this.getUIContext(), this.workspaceError, true);
      return;
    }

    const opened = await this.store.openCardPane(outcome.worktreeId, '');
    this.onClose();
    if (opened) {
      this.store.onOpenRouteCallback('session');
      this.onOpenSession();
    } else {
      this.store.clearBanner();
      const wp: I18nParams = {};
      wp['name'] = outcome.name;
      showToastMessage(
        t('tasks.harmony.detail.workspaceCreated', wp),
        2400,
        this.getUIContext()
      );
      this.store.onOpenRouteCallback('host');
    }
  }

  @Builder
  private factRow(label: string, value: string, accent: boolean = false, onTap?: () => void) {
    Row({ space: OrcaSpacing.MD }) {
      Text(label)
        .fontSize($r('app.float.orca_footnote_size'))
        .fontColor($r('app.color.orca_muted'))
        .width(84)
      Text(value)
        .fontSize($r('app.float.orca_rowsubtitle_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor(accent ? $r('app.color.orca_blue') : $r('app.color.orca_foreground'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.LocalDevice)
      if (onTap) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_muted')])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 42 })
    .padding({ left: 14, right: 14, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .onClick(() => {
      if (onTap) {
        onTap();
      }
    })
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.SM }) {
        OrcaIconButton({
          symbol: $r('sys.symbol.xmark'),
          iconSize: OrcaIconSize.MD,
          glass: true,
          a11yLabel: t('common.close'),
          onTap: () => this.onClose()
        })

        Column({ space: OrcaSpacing.XXS }) {
          Text(this.displayKey() || t('tasks.harmony.detail.title'))
            .fontSize($r('app.float.orca_navtitle_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.item) {
            Text([this.providerLabel(), this.item.repoName].filter((s: string) => s.length > 0).join(' · '))
              .fontSize($r('app.float.orca_navsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)

        Row({ space: OrcaSpacing.XS }) {
          OrcaIconButton({
            symbol: $r('sys.symbol.arrow_clockwise'),
            iconSize: OrcaIconSize.LG,
            a11yLabel: t('common.refresh'),
            onTap: () => {
              if (this.item) {
                void this.store.loadTaskDetail(this.item);
              }
            }
          })

          OrcaIconButton({
            symbol: $r('sys.symbol.share'),
            iconSize: OrcaIconSize.LG,
            a11yLabel: t('tasks.harmony.detail.moreActions'),
            onTap: () => this.showMoreActions()
          })
        }
      }
      .width('100%')
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .attributeModifier(orcaImmersiveSurface('bar', false))

      Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)

      if (!this.item) {
        Column() {
          Text(t('tasks.harmony.detail.noTaskSelected'))
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontColor($r('app.color.orca_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 14 }) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Flex({
                  wrap: FlexWrap.Wrap,
                  alignItems: ItemAlign.Center,
                  space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.XS) }
                }) {
                  Text(this.providerLabel())
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                    .backgroundColor($r('app.color.orca_accent'))
                    .borderRadius(OrcaRadius.PILL)

                  if (this.displayState()) {
                    Row({ space: 5 }) {
                      StatusDot({ state: this.statusDotState(), dotSize: 7 })
                      Text(this.displayState())
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.statusBadgeColor())
                        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    }
                    .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                    .backgroundColor($r('app.color.orca_accent'))
                    .borderRadius(OrcaRadius.PILL)
                  }

                  if (this.detail?.mergeable) {
                    Text(this.detail.mergeable)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.detail.mergeable.toUpperCase() === 'MERGEABLE'
                        ? $r('app.color.orca_done')
                        : $r('app.color.orca_question'))
                      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                      .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                      .backgroundColor($r('app.color.orca_accent'))
                      .borderRadius(OrcaRadius.PILL)
                  }

                  if (this.item.age) {
                    Text(this.item.age)
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                }
                .width('100%')

                Text(this.item.title)
                  .fontSize($r('app.float.orca_detailtitle_size'))
                  .lineHeight($r('app.float.orca_detailtitle_line'))
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.orca_foreground'))
                  .width('100%')
                  .copyOption(CopyOptions.LocalDevice)

                if (this.displayLabels().length > 0) {
                  Flex({
                    wrap: FlexWrap.Wrap,
                    space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) }
                  }) {
                    ForEach(this.displayLabels(), (lbl: string) => {
                      Text(lbl)
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_foreground'))
                        .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                        .backgroundColor($r('app.color.orca_accent'))
                        .borderRadius(OrcaRadius.PILL)
                        .border({ width: 0.5, color: $r('app.color.orca_border') })
                    }, (lbl: string, i: number) => `lbl:${i}:${lbl}`)
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            if (this.item.repoName || this.displayAssignees() || this.item.branchName || this.displayUrl()) {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                if (this.item.repoName) {
                  this.factRow(t('tasks.harmony.detail.repository'), this.item.repoName)
                }
                if (this.displayAssignees()) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 14 })
                  this.factRow(t('tasks.harmony.detail.assignees'), this.displayAssignees())
                }
                if (this.item.branchName) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 14 })
                  this.factRow(t('tasks.harmony.detail.branch'), this.item.branchName)
                }
                if (this.displayUrl()) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 14 })
                  this.factRow(
                    t('tasks.harmony.detail.link'),
                    t('tasks.harmony.detail.openInBrowser'),
                    true,
                    () => this.openExternalUrl(this.displayUrl())
                  )
                }
              }
            }

            if (this.detailLoading && !this.detail) {
              OrcaSkeletonCard({ rowCount: 3, showAvatar: false })
            } else {
              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
                Column({ space: OrcaSpacing.SM }) {
                  Text(t('tasks.harmony.detail.description'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')

                  if (this.detail?.body && this.detail.body.trim().length > 0) {
                    MarkdownMessageView({
                      content: this.detail.body,
                      isDark: this.isDarkTheme(),
                      fontSize: 15,
                      role: 'assistant',
                      showBubble: false,
                      onCopyCode: (code: string) => {
                        void this.store.kits?.pasteboard.copyText(code);
                        showToastMessage(t('files.harmony.copiedContent'), 1600, this.getUIContext());
                      },
                      onOpenLink: (url: string) => this.openExternalUrl(url)
                    })
                  } else {
                    Text(t('tasks.harmony.detail.noDescription'))
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }

              OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
                Column({ space: 10 }) {
                  Row({ space: OrcaSpacing.XSM }) {
                    Text(t('tasks.comments.title'))
                      .fontSize($r('app.float.orca_sectionheader_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_muted'))
                    Text(`${this.displayComments().length}`)
                      .fontSize($r('app.float.orca_sectionheader_size'))
                      .fontColor($r('app.color.orca_muted'))
                    if (this.detailLoading) {
                      OrcaLoadingBanner({ compact: true, inline: true })
                    }
                  }
                  .width('100%')

                  if (this.displayComments().length === 0) {
                    Text(t('tasks.comments.empty'))
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                      .padding({ top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                  } else {
                    Column({ space: OrcaSpacing.SM }) {
                      ForEach(this.displayComments(), (c: TaskCommentModel, idx: number) => {
                        Column({ space: OrcaSpacing.XS }) {
                          Row({ space: OrcaSpacing.SM }) {
                            Text(c.author || t('tasks.comments.member'))
                              .fontSize($r('app.float.orca_footnote_size'))
                              .fontWeight(FontWeight.Medium)
                              .fontColor($r('app.color.orca_foreground'))
                              .layoutWeight(1)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                            if (c.age) {
                              Text(c.age)
                                .fontSize($r('app.float.orca_badge_size'))
                                .fontColor($r('app.color.orca_muted'))
                            }
                          }
                          .width('100%')

                          MarkdownMessageView({
                            content: c.body,
                            isDark: this.isDarkTheme(),
                            fontSize: 14,
                            role: 'assistant',
                            showBubble: false,
                            onCopyCode: (code: string) => {
                              void this.store.kits?.pasteboard.copyText(code);
                              showToastMessage(t('files.harmony.copiedContent'), 1600, this.getUIContext());
                            },
                            onOpenLink: (url: string) => this.openExternalUrl(url)
                          })
                        }
                        .width('100%')
                        .padding(OrcaSpacing.MD)
                        .backgroundColor($r('app.color.orca_panel'))
                        .borderRadius(OrcaRadius.SURFACE)
                        .border({ width: 0.5, color: $r('app.color.orca_border') })
                      }, (c: TaskCommentModel, idx: number) => `comment:${c.id || idx}:${c.createdAt}`)
                    }
                    .width('100%')
                  }

                  if (this.item.provider !== 'jira') {
                    Column({ space: OrcaSpacing.SM }) {
                      OrcaTextArea({
                        value: this.commentDraft,
                        placeholder: t('tasks.comments.writePlaceholder'),
                        areaHeight: 88,
                        fieldRadius: OrcaRadius.SURFACE,
                        fieldBg: $r('app.color.orca_panel'),
                        onChange: (val: string) => {
                          this.commentDraft = val;
                        }
                      })

                      Row() {
                        Blank()
                        OrcaPrimaryButton({
                          label: this.commentBusy ? t('tasks.comments.sending') : t('tasks.comments.post'),
                          fullWidth: false,
                          buttonHeight: 38,
                          loading: this.commentBusy,
                          isEnabled: this.commentDraft.trim().length > 0 && !this.commentBusy,
                          onTap: () => void this.submitComment()
                        })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding({ top: OrcaSpacing.XS })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
            }

            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD, cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('tasks.workspaceOptions.title'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                  Text(this.showWorkspaceOptions
                    ? t('tasks.workspaceOptions.hide')
                    : t('tasks.workspaceOptions.customize'))
                    .fontSize($r('app.float.orca_footnote_size'))
                    .fontColor($r('app.color.orca_blue'))
                }
                .width('100%')
                .padding({ top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  this.showWorkspaceOptions = !this.showWorkspaceOptions;
                })

                if (!this.showWorkspaceOptions) {
                  Row({ space: OrcaSpacing.SM }) {
                    Image($r('app.media.orca_folder'))
                      .width(OrcaIconSize.MD)
                      .height(OrcaIconSize.MD)
                      .opacity(0.75)
                    Text(`${this.selectedRepoName()} · ${this.selectedAgent}`)
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                } else {
                  Column({ space: OrcaSpacing.XSM }) {
                    Text(t('tasks.workspaceOptions.targetRepo'))
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                    if (this.repoOptions.length > 0) {
                      Select(this.repoOptions.map((r: RepoCatalogOption): SelectOption => ({ value: r.value })))
                        .selected(Math.max(0, this.repoOptions.findIndex((r: RepoCatalogOption) => r.id === this.effectiveRepoId())))
                        .value(this.selectedRepoName())
                        .width('100%')
                        .onSelect((idx: number) => {
                          const chosen = this.repoOptions[idx];
                          if (chosen) {
                            this.selectedRepoId = chosen.id;
                            this.workspaceError = '';
                          }
                        })
                    } else {
                      Text(t('tasks.workspaceOptions.noReposOnHost'))
                        .fontSize($r('app.float.orca_footnote_size'))
                        .fontColor($r('app.color.orca_question'))
                        .width('100%')
                    }
                  }
                  .width('100%')

                  Column({ space: OrcaSpacing.XSM }) {
                    Text(t('tasks.workspaceOptions.startupAgent'))
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                    Flex({
                      wrap: FlexWrap.Wrap,
                      space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) }
                    }) {
                      ForEach(this.agentChoices(), (agent: ChatAgent) => {
                        OrcaFilterChip({
                          label: agent.label,
                          selected: this.selectedAgent === agent.id,
                          chipHeight: 36,
                          onTap: () => {
                            this.selectedAgent = agent.id;
                          }
                        })
                      }, (agent: ChatAgent) => `task-agent:${agent.id}`)
                    }
                    .width('100%')
                  }
                  .width('100%')

                  Column({ space: OrcaSpacing.XSM }) {
                    Text(t('tasks.workspaceOptions.setupHook'))
                      .fontSize($r('app.float.orca_footnote_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')
                    Row({ space: OrcaSpacing.XSM }) {
                      ForEach(SETUP_OPTIONS, (opt: SetupOptionItem) => {
                        Column() {
                          OrcaFilterChip({
                            label: t(opt.labelKey),
                            selected: this.setupDecision === opt.id,
                            fullWidth: true,
                            chipHeight: 36,
                            onTap: () => {
                              this.setupDecision = opt.id;
                            }
                          })
                        }
                        .layoutWeight(1)
                      }, (opt: SetupOptionItem) => `setup:${opt.id}`)
                    }
                    .width('100%')
                  }
                  .width('100%')

                  OrcaTextField({
                    value: this.workspaceName,
                    label: t('tasks.workspaceOptions.workspaceName'),
                    placeholder: t('tasks.workspaceOptions.workspaceNamePlaceholder'),
                    fieldHeight: OrcaTouch.ICON_BUTTON,
                    fieldRadius: OrcaRadius.SURFACE,
                    fieldBg: $r('app.color.orca_panel'),
                    onChange: (val: string) => {
                      this.workspaceName = val;
                    }
                  })
                }

                if (this.workspaceError) {
                  OrcaInlineBanner({
                    message: this.workspaceError,
                    tone: 'error',
                    cardRadius: OrcaRadius.SURFACE
                  })
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 14, bottom: OrcaSpacing.LGX })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(orcaScrollBarState(this.windowMetrics.windowBreakpoint, this.windowMetrics.is2in1))
        .scrollBarWidth(orcaScrollBarWidth(this.windowMetrics.windowBreakpoint, this.windowMetrics.is2in1))
        .edgeEffect(EdgeEffect.Spring)

        Column() {
          Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)
          Row({ space: 10 }) {
            OrcaPrimaryButton({
              label: this.createBusy
                ? t('tasks.harmony.detail.startingWorkspace')
                : t('tasks.harmony.detail.startInWorkspace'),
              leadingSymbol: $r('sys.symbol.plus'),
              loading: this.createBusy,
              isEnabled: !this.createBusy,
              onTap: () => {
                void this.submitStartWorkspace();
              }
            })
          }
          .width('100%')
          .padding({
            left: OrcaSpacing.LG,
            right: OrcaSpacing.LG,
            top: 10,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
          })
        }
        .width('100%')
        .attributeModifier(orcaImmersiveSurface('bar', false))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
