import { LengthMetrics } from '@kit.ArkUI';
import { ConfigurationConstant } from '@kit.AbilityKit';
import {
  classifyFilePreviewKind,
  FileNodeEntry,
  formatByteSize,
  readWorkspaceDirectory
} from '../../application/workspace-tools-service';
import { t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { FilePreviewSheet } from './FilePreviewSheet';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaSkeletonCard
} from '../../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  chunkGridRows,
  contentMaxWidth,
  emptyGridSlotIndices,
  gridLanes,
  horizontalInset,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { EmptyStateView, PageHeaderBar } from '../../ui/StatusViews';

@ComponentV2
export struct FilesScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Param workspaceId: string = '';
  @Param workspaceName: string = '';
  @Param rootPath: string = '';
  @Event onBack: () => void = () => {};

  private readonly listScroller: Scroller = new Scroller();

  @Local private currentDir: string = '';
  @Local private entries: FileNodeEntry[] = [];
  @Local private query: string = '';
  @Local private loading: boolean = false;
  @Local private refreshing: boolean = false;
  @Local private errorText: string = '';
  @Local private previewOpen: boolean = false;
  @Local private previewName: string = '';
  @Local private previewPath: string = '';
  @Local private localWidthVp: number = 0;

  aboutToAppear(): void {
    this.currentDir = '';
    void this.loadDirectory();
  }

  private effectiveHostId(): string {
    return this.hostId || this.store.currentHost?.id || '';
  }

  private effectiveWorktreeSelector(): string {
    const hId = this.effectiveHostId();
    let raw = this.workspaceId || this.store.selectedWorkspace || '';
    if (raw.startsWith('bot:')) {
      const targetBotId = raw.slice(4);
      const bots = hId ? (this.store.hostBotsByHost.get(hId) ?? this.store.feedBots) : this.store.feedBots;
      const matched = this.store.activeBotRow?.botId === targetBotId
        ? this.store.activeBotRow
        : bots.find((b: HomeRow) => b.botId === targetBotId);
      if (matched?.workspace) {
        raw = matched.workspace;
      } else {
        raw = '';
      }
    }
    if (!raw && this.store.activeBotRow && (!hId || !this.store.activeBotRow.hostId || this.store.activeBotRow.hostId === hId)) {
      raw = this.store.activeBotRow.workspace || '';
    }
    if (!raw) {
      raw = this.store.workspaces[0]?.id || '';
    }
    if (!raw) {
      return '';
    }
    return raw.startsWith('id:') ? raw : `id:${raw}`;
  }

  private async loadDirectory(): Promise<void> {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    if (!hId || !this.store.service) {
      return;
    }
    if (!selector) {
      this.errorText = t('files.harmony.missingWorkspace');
      this.loading = false;
      this.refreshing = false;
      return;
    }
    this.loading = true;
    this.errorText = '';
    const rawWorkspaceId = selector.startsWith('id:') ? selector.slice(3) : selector;
    const execHost = this.store.selectedExecutionHost ||
      this.store.catalogStore.resolveExecutionHostForWorkspace(hId, rawWorkspaceId);
    const client = this.store.service.scopedClient(hId, execHost);
    try {
      this.entries = await readWorkspaceDirectory(client, selector, this.currentDir);
    } catch (err) {
      this.errorText = (err as Error).message;
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  @Computed
  private get visibleEntriesList(): FileNodeEntry[] {
    const q = this.query.trim().toLowerCase();
    if (!q) {
      return this.entries;
    }
    return this.entries.filter((e: FileNodeEntry) => e.name.toLowerCase().includes(q));
  }

  private effectiveBreakpoint(): BreakpointType {
    return getWindowMetrics().windowBreakpoint;
  }

  private effectiveLanes(): number {
    return gridLanes(this.effectiveBreakpoint(), false, this.localWidthVp);
  }

  private navigateUp(): void {
    if (!this.currentDir) {
      return;
    }
    const idx = this.currentDir.lastIndexOf('/');
    this.currentDir = idx > 0 ? this.currentDir.slice(0, idx) : '';
    void this.loadDirectory();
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

  private openPreviewByPath(relativePath: string, displayName: string): void {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    if (!hId || !selector || !this.store.service) {
      return;
    }
    this.previewName = displayName;
    this.previewPath = relativePath;
    this.previewOpen = true;
  }

  private openPreview(entry: FileNodeEntry): void {
    if (entry.isDir) {
      this.currentDir = entry.path;
      this.query = '';
      void this.loadDirectory();
      return;
    }
    this.openPreviewByPath(entry.path, entry.name);
  }

  private entryIconResource(entry: FileNodeEntry): Resource {
    if (entry.isDir) {
      return $r('sys.symbol.folder_fill');
    }
    const kind = classifyFilePreviewKind(entry.path);
    if (kind === 'image' || kind === 'svg') {
      return $r('sys.symbol.picture');
    }
    if (kind === 'html') {
      return $r('sys.symbol.discover');
    }
    return $r('sys.symbol.doc_text');
  }

  private entryIconColor(entry: FileNodeEntry): Resource {
    if (entry.isDir) {
      return $r('app.color.orca_blue');
    }
    const kind = classifyFilePreviewKind(entry.path);
    if (kind === 'image' || kind === 'svg' || kind === 'html') {
      return $r('app.color.orca_blue');
    }
    if (kind === 'pdf') {
      return $r('app.color.orca_destructive');
    }
    return $r('app.color.orca_muted');
  }

  private entryIconBg(entry: FileNodeEntry): Resource {
    if (entry.isDir) {
      return $r('app.color.orca_skill_token_bg');
    }
    const kind = classifyFilePreviewKind(entry.path);
    if (kind === 'image' || kind === 'svg' || kind === 'html') {
      return $r('app.color.orca_accent');
    }
    if (kind === 'pdf') {
      return $r('app.color.orca_diff_deleted_bg');
    }
    return $r('app.color.orca_composer_control');
  }

  @Builder
  private fileEntryRowContent(entry: FileNodeEntry) {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.entryIconResource(entry))
        .fontSize(OrcaIconSize.LG)
        .fontColor([this.entryIconColor(entry)])
    }
    .width(28)
    .height(28)
    .borderRadius(OrcaRadius.TILE)
    .backgroundColor(this.entryIconBg(entry))

    Text(entry.name)
      .fontSize($r('app.float.orca_rowtitle_size'))
      .fontWeight(entry.isDir ? FontWeight.Medium : FontWeight.Normal)
      .fontColor($r('app.color.orca_foreground'))
      .layoutWeight(1)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })

    if (entry.isDir) {
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(OrcaIconSize.SM)
        .fontColor([$r('app.color.orca_text_tertiary')])
    } else if (entry.size > 0) {
      Text(formatByteSize(entry.size))
        .fontSize($r('app.float.orca_badge_size'))
        .fontColor($r('app.color.orca_text_tertiary'))
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
    }
  }

  @Builder
  filePreviewSheet() {
    FilePreviewSheet({
      store: this.store,
      hostId: this.effectiveHostId(),
      worktreeSelector: this.effectiveWorktreeSelector(),
      filePath: this.previewPath,
      fileName: this.previewName,
      isDark: this.isDarkTheme(),
      onClose: () => {
        this.previewOpen = false;
      },
      onNavigateFile: (relativePath: string, displayName: string) => {
        this.openPreviewByPath(relativePath, displayName);
      }
    })
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      PageHeaderBar({
        title: t('files.harmony.screenTitle'),
        subtitle: this.workspaceName || this.rootPath || '/',
        onBack: () => this.onBack()
      })

      Column({ space: OrcaSpacing.SM }) {
        Row({ space: OrcaSpacing.SM }) {
          if (this.currentDir) {
            OrcaIconButton({
              symbol: $r('sys.symbol.arrow_up'),
              iconSize: OrcaIconSize.LG,
              buttonSize: 40,
              glass: true,
              a11yLabel: t('files.harmony.parentDirectory'),
              onTap: () => this.navigateUp()
            })
          }
          Text(this.currentDir ? `/${this.currentDir}` : (this.rootPath || '/'))
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontColor($r('app.color.orca_text_tertiary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })

        Search({
          value: this.query,
          placeholder: t('files.harmony.filterPlaceholder')
        })
          .cancelButton({ style: CancelButtonStyle.INPUT })
          .margin({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
          .onChange((v: string) => {
            this.query = v;
          })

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
          if (this.loading && this.entries.length === 0) {
            Scroll() {
              Column() {
                OrcaSkeletonCard({ rowCount: 6, showAvatar: true })
              }
              .width('100%')
              .padding({
                left: horizontalInset(this.effectiveBreakpoint()),
                right: horizontalInset(this.effectiveBreakpoint()),
                top: OrcaSpacing.SM,
                bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
              })
            }
            .width('100%')
            .height('100%')
          } else if (this.visibleEntriesList.length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  symbolIcon: $r('sys.symbol.folder'),
                  title: t('files.harmony.emptyTitle'),
                  subtitle: t('files.harmony.emptySubtitle')
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            List({ space: OrcaSpacing.SM, scroller: this.listScroller }) {
              if (this.effectiveLanes() <= 1) {
                ForEach(this.visibleEntriesList, (entry: FileNodeEntry) => {
                  ListItem() {
                    OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE }) {
                      Row({ space: OrcaSpacing.MD }) {
                        this.fileEntryRowContent(entry)
                      }
                      .width('100%')
                      .constraintSize({ minHeight: 52 })
                      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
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
                        void this.openPreview(entry);
                      })
                    }
                  }
                }, (entry: FileNodeEntry) => entry.path)
              } else {
                ForEach(
                  chunkGridRows(this.visibleEntriesList, this.effectiveLanes()),
                  (row: FileNodeEntry[]) => {
                    ListItem() {
                      Flex({
                        direction: FlexDirection.Row,
                        alignItems: ItemAlign.Stretch,
                        space: { main: LengthMetrics.vp(OrcaSpacing.MD) }
                      }) {
                        ForEach(row, (entry: FileNodeEntry) => {
                          Row({ space: OrcaSpacing.MD }) {
                            this.fileEntryRowContent(entry)
                          }
                          .layoutWeight(1)
                          .alignItems(VerticalAlign.Center)
                          .constraintSize({ minHeight: 52 })
                          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
                          .backgroundColor($r('app.color.orca_card'))
                          .borderRadius(OrcaRadius.SURFACE)
                          .border({ width: 0.5, color: $r('app.color.orca_border') })
                          .clip(true)
                          .stateStyles({
                            normal: { .backgroundColor($r('app.color.orca_card')) },
                            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                          })
                          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
                          .hoverEffect(HoverEffect.Highlight)
                          .accessibilityGroup(true)
                          .onClick(() => {
                            systemKits.haptics.impact('selection');
                            void this.openPreview(entry);
                          })
                        }, (entry: FileNodeEntry) => entry.path)

                        if (row.length < this.effectiveLanes()) {
                          ForEach(
                            emptyGridSlotIndices(this.effectiveLanes() - row.length),
                            (slotIdx: number) => {
                              Column()
                                .layoutWeight(1)
                            },
                            (slotIdx: number) => `empty:${slotIdx}`
                          )
                        }
                      }
                      .width('100%')
                    }
                    .width('100%')
                  },
                  (row: FileNodeEntry[]) => `${row.map((entry: FileNodeEntry) => entry.path).join('|')}:${this.effectiveLanes()}`
                )
              }
            }
            .cachedCount(6)
            .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
            .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
            .chainAnimation(true)
            .fadingEdge(true)
            .width('100%')
            .height('100%')
            .edgeEffect(EdgeEffect.Spring)
            .padding({
              left: horizontalInset(this.effectiveBreakpoint()),
              right: horizontalInset(this.effectiveBreakpoint()),
              top: OrcaSpacing.XS,
              bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
            })
          }
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          void this.loadDirectory();
        })
      }
      .layoutWeight(1)
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
      .onAreaChange((_old: Area, area: Area) => {
        const nextWidth = Number(area.width);
        if (nextWidth > 0 && nextWidth !== this.localWidthVp) {
          this.localWidthVp = nextWidth;
        }
      })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet(
      this.previewOpen!!,
      this.filePreviewSheet(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
    )
  }
}
