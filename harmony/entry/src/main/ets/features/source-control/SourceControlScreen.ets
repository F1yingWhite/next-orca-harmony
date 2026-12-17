import {
  commitGitChanges,
  GitChangeEntry,
  loadGitDiff,
  loadGitStatus,
  setGitFileStaged
} from '../../application/workspace-tools-service';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { DirectTransport } from '../../transport/direct-transport';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSkeletonCard,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { EmptyStateView, PageHeaderBar } from '../../ui/StatusViews';
import { OrcaSwipeActionButton } from '../../ui/SwipeRows';

@ComponentV2
export struct SourceControlScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param workspaceId: string = '';
  @Param workspaceName: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private branch: string = '';
  @Local private ahead: number = 0;
  @Local private behind: number = 0;
  @Local private changes: GitChangeEntry[] = [];
  @Local private loading: boolean = false;
  @Local private refreshing: boolean = false;
  @Local private errorText: string = '';
  @Local private commitMessage: string = '';
  @Local private committing: boolean = false;
  @Local private diffSheetOpen: boolean = false;
  @Local private diffPath: string = '';
  @Local private diffContent: string = '';
  @Local private diffLoading: boolean = false;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  aboutToAppear(): void {
    void this.loadStatus();
  }

  private effectiveHostId(): string {
    return this.hostId || this.store.currentHost?.id || '';
  }

  private effectiveWorkspaceId(): string {
    return this.workspaceId || this.store.selectedWorkspace || this.store.workspaces[0]?.id || '';
  }

  private gitClient(hId: string, wId: string): DirectTransport {
    const execHost = this.store.selectedExecutionHost ||
      this.store.catalogStore.resolveExecutionHostForWorkspace(hId, wId);
    return this.store.service!.scopedClient(hId, execHost);
  }

  private async loadStatus(): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const snapshot = await loadGitStatus(this.gitClient(hId, wId), wId);
      this.branch = snapshot.branch;
      this.ahead = snapshot.ahead;
      this.behind = snapshot.behind;
      this.changes = snapshot.changes;
    } catch (err) {
      this.errorText = (err as Error).message;
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private async openDiff(entry: GitChangeEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    this.diffPath = entry.path;
    this.diffContent = '';
    this.diffLoading = true;
    this.diffSheetOpen = true;
    try {
      const diff = await loadGitDiff(this.gitClient(hId, wId), wId, entry.path, entry.staged);
      this.diffContent = diff.trim().length > 0 ? diff : t('sourceControl.harmony.noDiff');
    } catch (err) {
      this.diffContent = (err as Error).message;
    } finally {
      this.diffLoading = false;
    }
  }

  private async toggleStage(entry: GitChangeEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    try {
      await setGitFileStaged(this.gitClient(hId, wId), wId, entry.path, !entry.staged);
      this.store.kits?.haptics.impact('light');
      await this.loadStatus();
    } catch (err) {
      this.store.setBanner((err as Error).message, true);
    }
  }

  private async runCommit(): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || !this.commitMessage.trim() || this.committing) {
      return;
    }
    this.committing = true;
    try {
      await commitGitChanges(this.gitClient(hId, wId), wId, this.commitMessage);
      this.commitMessage = '';
      this.store.kits?.haptics.notify('success');
      this.store.setBanner(t('sourceControl.harmony.committed'), false);
      await this.loadStatus();
    } catch (err) {
      this.store.setBanner((err as Error).message, true);
    } finally {
      this.committing = false;
    }
  }

  private gitStatusColor(status: string): Resource {
    const code = status.trim().toUpperCase();
    if (code.startsWith('A') || code === '?') {
      return $r('app.color.orca_git_added');
    }
    if (code.startsWith('D')) {
      return $r('app.color.orca_git_deleted');
    }
    return $r('app.color.orca_git_modified');
  }

  private diffLineColor(line: string): Resource {
    if (line.startsWith('+') && !line.startsWith('+++')) {
      return $r('app.color.orca_diff_added_sign');
    }
    if (line.startsWith('-') && !line.startsWith('---')) {
      return $r('app.color.orca_diff_deleted_sign');
    }
    if (line.startsWith('@@')) {
      return $r('app.color.orca_diff_fold_text');
    }
    return $r('app.color.orca_foreground');
  }

  private diffLineBackground(line: string): ResourceColor {
    if (line.startsWith('+') && !line.startsWith('+++')) {
      return $r('app.color.orca_diff_added_bg');
    }
    if (line.startsWith('-') && !line.startsWith('---')) {
      return $r('app.color.orca_diff_deleted_bg');
    }
    if (line.startsWith('@@')) {
      return $r('app.color.orca_diff_fold_bg');
    }
    return Color.Transparent;
  }

  @Builder
  diffViewerSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.diffPath,
        cancelLabel: t('common.close'),
        actionLabel: this.store.kits && this.diffContent ? t('common.share') : '',
        actionEnabled: !this.diffLoading && this.diffContent.length > 0,
        onCancel: () => {
          this.diffSheetOpen = false;
        },
        onAction: () => {
          void this.store.kits?.share.shareText({
            title: `Diff: ${this.diffPath}`,
            text: this.diffContent
          });
        }
      })

      if (this.diffLoading) {
        Column() {
          OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else {
        Scroll() {
          Column({ space: 1 }) {
            ForEach(this.diffContent.split('\n').slice(0, 400), (line: string, idx: number) => {
              Text(line || ' ')
                .fontSize($r('app.float.orca_codedense_size'))
                .lineHeight($r('app.float.orca_codedense_line'))
                .fontFamily(OrcaTypography.MONO_FAMILY)
                .fontColor(this.diffLineColor(line))
                .backgroundColor(this.diffLineBackground(line))
                .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 1, bottom: 1 })
                .width('100%')
                .copyOption(CopyOptions.LocalDevice)
            }, (_line: string, idx: number) => String(idx))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .align(Alignment.TopStart)
        .layoutWeight(1)
        .width('100%')
        .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .margin({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
        })
        .backgroundColor($r('app.color.orca_chat_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private stageSwipeBuilder(entry: GitChangeEntry) {
    Row() {
      OrcaSwipeActionButton({
        symbol: $r(entry.staged ? 'sys.symbol.minus' : 'sys.symbol.plus'),
        label: entry.staged
          ? t('sourceControl.harmony.unstage')
          : t('sourceControl.harmony.stage'),
        bgColor: entry.staged ? $r('app.color.orca_question') : $r('app.color.orca_blue'),
        fgColor: entry.staged ? $r('app.color.orca_on_question') : $r('app.color.orca_button_primary_fg'),
        a11yLabel: entry.staged
          ? t('sourceControl.harmony.unstageFile')
          : t('sourceControl.harmony.stageFile'),
        onTap: () => void this.toggleStage(entry)
      })
    }
    .height('100%')
    .padding({ right: OrcaSpacing.XS })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      PageHeaderBar({
        title: t('sourceControl.harmony.title'),
        subtitle: this.workspaceName || this.branch,
        onBack: () => this.onBack()
      })

      Column({ space: OrcaSpacing.SM }) {
        if (this.branch) {
          Column() {
            OrcaGroupedCard({
              cardRadius: OrcaRadius.SURFACE,
              cardPadding: OrcaSpacing.MD
            }) {
              Row({ space: OrcaSpacing.SM }) {
                SymbolGlyph($r('sys.symbol.arrow_triangle_merge'))
                  .fontSize(OrcaIconSize.LG)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.branch)
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.ahead > 0) {
                  OrcaStatusPill({ label: `↑${this.ahead}`, tone: 'done' })
                }
                if (this.behind > 0) {
                  OrcaStatusPill({ label: `↓${this.behind}`, tone: 'question' })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
          }
          .width('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        if (this.errorText) {
          Column() {
            OrcaInlineBanner({
              message: this.errorText,
              tone: 'error'
            })
          }
          .width('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        Refresh({ refreshing: this.refreshing!! }) {
          if (this.loading && this.changes.length === 0) {
            Scroll() {
              Column() {
                OrcaSkeletonCard({ rowCount: 5, showAvatar: true })
              }
              .width('100%')
              .padding({
                left: horizontalInset(this.effectiveBreakpoint()),
                right: horizontalInset(this.effectiveBreakpoint()),
                top: OrcaSpacing.SM,
                bottom: OrcaSpacing.LG
              })
            }
            .width('100%')
            .height('100%')
          } else if (this.changes.length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  symbolIcon: $r('sys.symbol.checkmark_circle'),
                  title: t('sourceControl.harmony.cleanTitle'),
                  subtitle: t('sourceControl.harmony.cleanSubtitle')
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            List({ space: OrcaSpacing.SM, scroller: this.listScroller }) {
              Repeat(this.changes)
                .each((entryWrap: RepeatItem<GitChangeEntry>) => {
                  ListItem() {
                    OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE }) {
                      Row({ space: OrcaSpacing.MD }) {
                        Text(entryWrap.item.status)
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontFamily(OrcaTypography.MONO_FAMILY)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(this.gitStatusColor(entryWrap.item.status))
                          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                          .width(26)
                          .height(26)
                          .textAlign(TextAlign.Center)
                          .borderRadius(OrcaRadius.TILE)
                          .backgroundColor($r('app.color.orca_composer_control'))

                        Column({ space: OrcaSpacing.XS }) {
                          Text(entryWrap.item.path)
                            .fontSize($r('app.float.orca_rowtitle_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_foreground'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          OrcaStatusPill({
                            label: entryWrap.item.staged
                              ? t('sourceControl.harmony.staged')
                              : t('sourceControl.harmony.unstaged'),
                            tone: entryWrap.item.staged ? 'done' : 'muted'
                          })
                        }
                        .layoutWeight(1)
                        .alignItems(HorizontalAlign.Start)

                        OrcaIconButton({
                          symbol: $r(entryWrap.item.staged ? 'sys.symbol.minus' : 'sys.symbol.plus'),
                          iconSize: OrcaIconSize.LG,
                          buttonSize: 40,
                          glass: true,
                          a11yLabel: entryWrap.item.staged
                            ? t('sourceControl.harmony.unstageFile')
                            : t('sourceControl.harmony.stageFile'),
                          onTap: () => void this.toggleStage(entryWrap.item)
                        })
                      }
                      .width('100%')
                      .padding({ left: 14, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                      .backgroundColor($r('app.color.orca_card'))
                      .stateStyles({
                        normal: { .backgroundColor($r('app.color.orca_card')) },
                        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                      })
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
                      .hoverEffect(HoverEffect.Highlight)
                      .accessibilityGroup(true)
                      .onClick(() => {
                        systemKits.haptics.impact('selection');
                        void this.openDiff(entryWrap.item);
                      })
                    }
                  }
                  .swipeAction({
                    start: {
                      builder: () => {
                        this.stageSwipeBuilder(entryWrap.item);
                      }
                    },
                    edgeEffect: SwipeEdgeEffect.Spring
                  })
                })
                .key((entry: GitChangeEntry) => entry.path)
            }
            .cachedCount(6)
            .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
            .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
            .width('100%')
            .height('100%')
            .edgeEffect(EdgeEffect.Spring)
            .padding({
              left: horizontalInset(this.effectiveBreakpoint()),
              right: horizontalInset(this.effectiveBreakpoint()),
              top: OrcaSpacing.XS,
              bottom: OrcaSpacing.LG
            })
          }
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          void this.loadStatus();
        })
      }
      .layoutWeight(1)
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })

      Column() {
        Row({ space: OrcaSpacing.SM }) {
          Column() {
            OrcaTextField({
              value: this.commitMessage,
              placeholder: t('sourceControl.harmony.commitPlaceholder'),
              fieldHeight: OrcaTouch.ICON_BUTTON,
              fieldRadius: OrcaRadius.SURFACE,
              onChange: (v: string) => {
                this.commitMessage = v;
              }
            })
          }
          .layoutWeight(1)

          OrcaPrimaryButton({
            label: this.committing ? t('sourceControl.harmony.committing') : t('sourceControl.harmony.commit'),
            fullWidth: false,
            buttonHeight: OrcaTouch.ICON_BUTTON,
            loading: this.committing,
            isEnabled: !this.committing && this.commitMessage.trim().length > 0 && this.changes.length > 0,
            onTap: () => void this.runCommit()
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({
        left: horizontalInset(this.effectiveBreakpoint()),
        right: horizontalInset(this.effectiveBreakpoint()),
        top: 10,
        bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.MD)
      })
      .backgroundColor($r('app.color.orca_composer_surface'))
      .border({ width: { top: 0.5 }, color: $r('app.color.orca_separator') })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet(
      this.diffSheetOpen!!,
      this.diffViewerSheet(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
    )
  }
}
