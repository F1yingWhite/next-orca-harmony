import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { ConfigurationConstant } from '@kit.AbilityKit';
import {
  checkGitIgnoredPaths,
  classifyFilePreviewKind,
  createWorkspaceDir,
  createWorkspaceFile,
  deleteWorkspaceFile,
  FileContentSearchHit,
  FileDirCursor,
  FileNodeEntry,
  FileSearchMatchEntry,
  formatByteSize,
  readWorkspaceDirectoryPage,
  renameWorkspaceFile,
  searchWorkspaceFiles
} from '../../application/workspace-tools-service';
import { t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { showConfirmDialog, showHarmonySnackBar } from '../../ui/Feedback';
import { orcaImmersiveSurface, orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { FilePreviewSheet } from './FilePreviewSheet';
import { OrcaInlineBanner, OrcaLoadingBanner } from '../../ui/OrcaFormRows';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaSkeletonCard,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  chunkGridRows,
  contentMaxWidth,
  emptyGridSlotIndices,
  gridLanes,
  horizontalInset,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { EmptyStateView, PageHeaderBar, SectionHeaderView } from '../../ui/StatusViews';
import { OrcaSwipeActionButton } from '../../ui/SwipeRows';

type FileMutationKind = 'create-file' | 'create-dir' | 'rename';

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
  @Local private ignoredPaths: string[] = [];
  @Local private hasMore: boolean = false;
  @Local private nextCursor: FileDirCursor | undefined = undefined;
  @Local private loadingMore: boolean = false;
  @Local private query: string = '';
  @Local private remoteSearchPaths: string[] = [];
  @Local private remoteContentHits: FileContentSearchHit[] = [];
  @Local private remoteSearching: boolean = false;
  @Local private loading: boolean = false;
  @Local private refreshing: boolean = false;
  @Local private errorText: string = '';
  @Local private previewOpen: boolean = false;
  @Local private previewName: string = '';
  @Local private previewPath: string = '';
  @Local private mutationSheetOpen: boolean = false;
  @Local private mutationKind: FileMutationKind = 'create-file';
  @Local private mutationTarget: FileNodeEntry | null = null;
  @Local private mutationInput: string = '';
  @Local private mutationBusy: boolean = false;
  @Local private mutationError: string = '';
  @Local private localWidthVp: number = 0;

  private searchTimer: number = -1;
  private searchRevision: number = 0;
  private dirLoadRevision: number = 0;

  aboutToAppear(): void {
    this.currentDir = '';
    void this.loadDirectory(false);
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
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

  private async loadDirectory(append: boolean = false): Promise<void> {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    if (!hId || !this.store.service) {
      return;
    }
    if (!selector) {
      this.errorText = t('files.harmony.missingWorkspace');
      this.loading = false;
      this.loadingMore = false;
      this.refreshing = false;
      return;
    }
    if (append) {
      if (!this.hasMore || !this.nextCursor || this.loadingMore) {
        return;
      }
      this.loadingMore = true;
    } else {
      this.loading = true;
      this.nextCursor = undefined;
      this.hasMore = false;
      this.ignoredPaths = [];
    }
    const loadRev = append ? this.dirLoadRevision : ++this.dirLoadRevision;
    this.errorText = '';
    const rawWorkspaceId = selector.startsWith('id:') ? selector.slice(3) : selector;
    const execHost = this.store.catalogStore.effectiveExecutionHostForWorkspace(hId, rawWorkspaceId);
    const client = this.store.service.scopedClient(hId, execHost);
    try {
      const page = await readWorkspaceDirectoryPage(
        client,
        selector,
        this.currentDir,
        append ? this.nextCursor : undefined,
        200
      );
      if (loadRev !== this.dirLoadRevision) {
        return;
      }
      if (append) {
        const seen = new Set<string>(this.entries.map((e: FileNodeEntry) => e.path));
        const merged: FileNodeEntry[] = this.entries.slice();
        for (const item of page.entries) {
          if (!seen.has(item.path)) {
            seen.add(item.path);
            merged.push(item);
          }
        }
        this.entries = merged;
      } else {
        this.entries = page.entries;
      }
      this.hasMore = page.hasMore;
      this.nextCursor = page.nextCursor;
      const newPaths = page.entries.map((e: FileNodeEntry) => e.path);
      if (newPaths.length > 0) {
        void checkGitIgnoredPaths(client, selector, newPaths).then((ignoredSet: Set<string>) => {
          if (loadRev !== this.dirLoadRevision || ignoredSet.size === 0) {
            return;
          }
          const combined = new Set<string>(this.ignoredPaths);
          ignoredSet.forEach((p: string) => {
            combined.add(p);
          });
          this.ignoredPaths = Array.from(combined);
        });
      }
    } catch (err) {
      if (loadRev === this.dirLoadRevision) {
        this.errorText = (err as Error).message;
      }
    } finally {
      if (loadRev === this.dirLoadRevision) {
        this.loading = false;
        this.loadingMore = false;
        this.refreshing = false;
      }
    }
  }

  private isIgnoredPath(path: string): boolean {
    return this.ignoredPaths.indexOf(path) >= 0;
  }

  private onQueryChanged(value: string): void {
    this.query = value;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    const trimmed = value.trim();
    if (trimmed.length < 2) {
      this.searchRevision++;
      this.remoteSearchPaths = [];
      this.remoteContentHits = [];
      this.remoteSearching = false;
      return;
    }
    const rev = ++this.searchRevision;
    this.remoteSearching = true;
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      void this.runRemoteSearch(trimmed, rev);
    }, 260);
  }

  private async runRemoteSearch(q: string, rev: number): Promise<void> {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    if (!hId || !selector || !this.store.service) {
      if (rev === this.searchRevision) {
        this.remoteSearching = false;
      }
      return;
    }
    try {
      const client = this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost);
      const res = await searchWorkspaceFiles(client, selector, q);
      if (rev !== this.searchRevision) {
        return;
      }
      this.remoteSearchPaths = res.paths;
      this.remoteContentHits = res.contentHits;
    } catch {
      if (rev === this.searchRevision) {
        this.remoteSearchPaths = [];
        this.remoteContentHits = [];
      }
    } finally {
      if (rev === this.searchRevision) {
        this.remoteSearching = false;
      }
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

  private isRemoteSearchActive(): boolean {
    return this.query.trim().length >= 2 && (
      this.remoteSearching ||
      this.remoteSearchPaths.length > 0 ||
      this.remoteContentHits.length > 0
    );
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
    void this.loadDirectory(false);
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
      this.onQueryChanged('');
      void this.loadDirectory(false);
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

  private openMutationSheet(kind: FileMutationKind, target: FileNodeEntry | null = null): void {
    this.mutationKind = kind;
    this.mutationTarget = target;
    this.mutationInput = kind === 'rename' && target ? target.name : '';
    this.mutationError = '';
    this.mutationBusy = false;
    this.mutationSheetOpen = true;
  }

  private async submitMutation(): Promise<void> {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    const trimmed = this.mutationInput.trim();
    if (!hId || !selector || !this.store.service || !trimmed || this.mutationBusy) {
      return;
    }
    this.mutationBusy = true;
    this.mutationError = '';
    const client = this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost);
    const prefix = this.currentDir ? `${this.currentDir}/` : '';
    try {
      if (this.mutationKind === 'create-file') {
        const targetPath = trimmed.includes('/') ? trimmed : `${prefix}${trimmed}`;
        await createWorkspaceFile(client, selector, targetPath);
      } else if (this.mutationKind === 'create-dir') {
        const targetPath = trimmed.includes('/') ? trimmed : `${prefix}${trimmed}`;
        await createWorkspaceDir(client, selector, targetPath);
      } else if (this.mutationKind === 'rename' && this.mutationTarget) {
        const oldPath = this.mutationTarget.path;
        const slash = oldPath.lastIndexOf('/');
        const parentPrefix = slash >= 0 ? oldPath.slice(0, slash + 1) : '';
        const newPath = trimmed.includes('/') ? trimmed : `${parentPrefix}${trimmed}`;
        await renameWorkspaceFile(client, selector, oldPath, newPath);
      }
      this.mutationSheetOpen = false;
      this.store.kits?.haptics.notify('success');
      await this.loadDirectory(false);
    } catch (err) {
      this.mutationError = (err as Error).message;
    } finally {
      this.mutationBusy = false;
    }
  }

  private confirmDeleteEntry(entry: FileNodeEntry): void {
    const uiContext = this.getUIContext();
    showConfirmDialog({
      title: `Delete ${entry.name}?`,
      message: entry.isDir ? 'This permanently deletes the folder and its contents.' : entry.path,
      confirmLabel: t('common.delete'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.runDeleteEntry(entry);
      }
    }, uiContext);
  }

  private async runDeleteEntry(entry: FileNodeEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const selector = this.effectiveWorktreeSelector();
    if (!hId || !selector || !this.store.service) {
      return;
    }
    try {
      await deleteWorkspaceFile(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        selector,
        entry.path,
        entry.isDir
      );
      this.store.kits?.haptics.notify('success');
      await this.loadDirectory(false);
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    }
  }

  @Builder
  private createMenu() {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.doc_text'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: 'New file'
      })
        .onClick(() => this.openMutationSheet('create-file'))

      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.folder_fill'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: 'New folder'
      })
        .onClick(() => this.openMutationSheet('create-dir'))
    }
  }

  @Builder
  private rowSwipeEnd(entry: FileNodeEntry) {
    Row({ space: OrcaSpacing.XS }) {
      OrcaSwipeActionButton({
        symbol: $r('sys.symbol.square_and_pencil'),
        label: 'Rename',
        bgColor: $r('app.color.orca_blue'),
        fgColor: $r('app.color.orca_button_primary_fg'),
        a11yLabel: `Rename ${entry.name}`,
        onTap: () => this.openMutationSheet('rename', entry)
      })
      OrcaSwipeActionButton({
        symbol: $r('sys.symbol.trash'),
        label: t('common.delete'),
        destructive: true,
        a11yLabel: `Delete ${entry.name}`,
        onTap: () => this.confirmDeleteEntry(entry)
      })
    }
    .height('100%')
    .padding({ left: OrcaSpacing.XS })
    .alignItems(VerticalAlign.Center)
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
    .opacity(this.isIgnoredPath(entry.path) ? 0.52 : 1)

    Text(entry.name)
      .fontSize($r('app.float.orca_rowtitle_size'))
      .fontWeight(entry.isDir ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.isIgnoredPath(entry.path) ? $r('app.color.orca_muted') : $r('app.color.orca_foreground'))
      .opacity(this.isIgnoredPath(entry.path) ? 0.68 : 1)
      .layoutWeight(1)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })

    if (this.isIgnoredPath(entry.path)) {
      Text('ignored')
        .fontSize($r('app.float.orca_badge_size'))
        .fontColor($r('app.color.orca_text_tertiary'))
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(OrcaRadius.PILL)
        .backgroundColor($r('app.color.orca_composer_control'))
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
    }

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
  private mutationSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.mutationKind === 'create-file'
          ? 'New file'
          : (this.mutationKind === 'create-dir' ? 'New folder' : 'Rename'),
        cancelLabel: t('common.cancel'),
        onCancel: () => {
          this.mutationSheetOpen = false;
        }
      })

      Column({ space: OrcaSpacing.MD }) {
        if (this.mutationError.length > 0) {
          OrcaInlineBanner({ message: this.mutationError, tone: 'error' })
        }

        OrcaTextField({
          value: this.mutationInput,
          placeholder: this.mutationKind === 'create-dir' ? 'folder-name' : 'file-name.ts',
          fieldHeight: OrcaTouch.ICON_BUTTON,
          showClearButton: true,
          onChange: (value: string) => {
            this.mutationInput = value;
          },
          onSubmit: () => {
            void this.submitMutation();
          }
        })

        OrcaPrimaryButton({
          label: this.mutationKind === 'rename' ? 'Rename' : 'Create',
          loading: this.mutationBusy,
          isEnabled: !this.mutationBusy && this.mutationInput.trim().length > 0,
          onTap: () => void this.submitMutation()
        })
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
      })
    }
    .width('100%')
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

          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_blue')])
          }
          .width(38)
          .height(38)
          .attributeModifier(orcaImmersiveSurface('control', true, 'pill'))
          .accessibilityText('New file or folder')
          .bindMenu(this.createMenu())
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })

        Search({
          value: this.query,
          placeholder: t('files.harmony.filterPlaceholder')
        })
          .cancelButton({ style: CancelButtonStyle.INPUT })
          .attributeModifier(orcaPointLight('pill'))
          .margin({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
          .onChange((v: string) => {
            this.onQueryChanged(v);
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

        if (this.isRemoteSearchActive()) {
          List({ space: OrcaSpacing.SM }) {
            if (this.remoteSearching) {
              ListItem() {
                OrcaLoadingBanner({ compact: true, inline: true })
              }
            }
            if (this.remoteSearchPaths.length > 0) {
              ListItem() {
                SectionHeaderView({ title: 'Files', countText: String(this.remoteSearchPaths.length) })
              }
              ForEach(this.remoteSearchPaths, (relPath: string) => {
                ListItem() {
                  OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE }) {
                    Row({ space: OrcaSpacing.MD }) {
                      SymbolGlyph($r('sys.symbol.doc_text'))
                        .fontSize(OrcaIconSize.MD)
                        .fontColor([$r('app.color.orca_muted')])
                      Text(relPath)
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .fontFamily(OrcaTypography.MONO_FAMILY)
                        .fontColor($r('app.color.orca_foreground'))
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .width('100%')
                    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 12, bottom: 12 })
                    .attributeModifier(orcaPointLight('row'))
                    .onClick(() => {
                      const parts = relPath.split('/');
                      void this.openPreviewByPath(relPath, parts[parts.length - 1] || relPath);
                    })
                  }
                }
              }, (relPath: string) => `path:${relPath}`)
            }
            if (this.remoteContentHits.length > 0) {
              ListItem() {
                SectionHeaderView({ title: 'Matches', countText: String(this.remoteContentHits.length) })
              }
              ForEach(this.remoteContentHits, (hit: FileContentSearchHit) => {
                ListItem() {
                  OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardPadding: OrcaSpacing.MD }) {
                    Column({ space: OrcaSpacing.XS }) {
                      Text(hit.relativePath)
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      ForEach(hit.matches.slice(0, 3), (m: FileSearchMatchEntry, idx: number) => {
                        Text(`L${m.line}: ${m.lineContent.trim()}`)
                          .fontSize($r('app.float.orca_codedense_size'))
                          .fontFamily(OrcaTypography.MONO_FAMILY)
                          .fontColor($r('app.color.orca_muted'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }, (m: FileSearchMatchEntry, idx: number) => `${hit.relativePath}:${m.line}:${idx}`)
                    }
                    .width('100%')
                    .alignItems(HorizontalAlign.Start)
                    .onClick(() => {
                      const parts = hit.relativePath.split('/');
                      void this.openPreviewByPath(hit.relativePath, parts[parts.length - 1] || hit.relativePath);
                    })
                  }
                }
              }, (hit: FileContentSearchHit) => `hit:${hit.relativePath}`)
            }
          }
          .layoutWeight(1)
          .width('100%')
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
          })
          .edgeEffect(EdgeEffect.Spring)
        } else {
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
                        .attributeModifier(orcaPointLight('row'))
                        .accessibilityGroup(true)
                        .onClick(() => {
                          systemKits.haptics.impact('selection');
                          void this.openPreview(entry);
                        })
                      }
                    }
                    .swipeAction({
                      end: {
                        builder: () => {
                          this.rowSwipeEnd(entry);
                        }
                      },
                      edgeEffect: SwipeEdgeEffect.Spring
                    })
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
                            .attributeModifier(orcaPointLight('row'))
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

                if (this.hasMore && !this.query.trim()) {
                  ListItem() {
                    Row() {
                      if (this.loadingMore) {
                        OrcaLoadingBanner({ compact: true, inline: true })
                      } else {
                        OrcaSecondaryButton({
                          label: 'Load more',
                          fullWidth: false,
                          buttonHeight: OrcaTouch.COMPACT_CHIP,
                          onTap: () => void this.loadDirectory(true)
                        })
                      }
                    }
                    .width('100%')
                    .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.MD })
                    .justifyContent(FlexAlign.Center)
                  }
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
            void this.loadDirectory(false);
          })
        }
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

      Column().width(0).height(0)
        .bindSheet(
          this.mutationSheetOpen!!,
          this.mutationSheet(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.FIT_CONTENT)
        )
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
