import {
  abortGitConflictOperation,
  bulkStageGitFiles,
  bulkUnstageGitFiles,
  checkoutGitBranch,
  commitGitChanges,
  discardGitFile,
  fetchGitBranch,
  generateGitCommitMessage,
  GitChangeEntry,
  GitCommitCompareEntry,
  GitDiffSnapshot,
  GitHistoryCommitItem,
  loadGitCommitCompare,
  loadGitCommitFileDiff,
  loadGitDiffSnapshot,
  loadGitHistory,
  loadGitLocalBranches,
  loadGitStatus,
  pullGitBranch,
  pushGitBranch,
  setGitFileStaged
} from '../../application/workspace-tools-service';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showConfirmDialog, showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { orcaImmersiveSurface, orcaPointLight, orcaStatusGlow } from '../../ui/OrcaImmersiveLight';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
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

function formatGitStatusCode(status: string): string {
  const lower = status.trim().toLowerCase();
  if (lower === 'added' || lower === 'a') {
    return 'A';
  }
  if (lower === 'deleted' || lower === 'd') {
    return 'D';
  }
  if (lower === 'renamed' || lower === 'r') {
    return 'R';
  }
  if (lower === 'copied' || lower === 'c') {
    return 'C';
  }
  if (lower === 'untracked' || lower === '?' || lower === '??') {
    return '?';
  }
  if (lower === 'modified' || lower === 'm') {
    return 'M';
  }
  return status.trim().slice(0, 1).toUpperCase() || 'M';
}

function formatByteSize(bytes: number): string {
  if (bytes <= 0) {
    return '';
  }
  if (bytes >= 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  }
  if (bytes >= 1024) {
    return `${Math.round(bytes / 1024)} KB`;
  }
  return `${bytes} B`;
}

function formatCommitTimestamp(ts: number): string {
  if (!ts || ts <= 0) {
    return '';
  }
  const ms = ts < 1_000_000_000_000 ? ts * 1000 : ts;
  const diffSec = Math.max(0, Math.floor((Date.now() - ms) / 1000));
  if (diffSec < 60) {
    return `${diffSec}s`;
  }
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) {
    return `${diffMin}m`;
  }
  const diffHr = Math.floor(diffMin / 60);
  if (diffHr < 24) {
    return `${diffHr}h`;
  }
  const diffDay = Math.floor(diffHr / 24);
  if (diffDay < 30) {
    return `${diffDay}d`;
  }
  const date = new Date(ms);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}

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
  @Local private hasUpstream: boolean = false;
  @Local private conflictOperation: string = '';
  @Local private conflictCount: number = 0;
  @Local private changes: GitChangeEntry[] = [];
  @Local private loading: boolean = false;
  @Local private refreshing: boolean = false;
  @Local private syncBusy: boolean = false;
  @Local private bulkBusy: boolean = false;
  @Local private abortBusy: boolean = false;
  @Local private generatingMessage: boolean = false;
  @Local private errorText: string = '';
  @Local private commitMessage: string = '';
  @Local private committing: boolean = false;
  @Local private diffSheetOpen: boolean = false;
  @Local private diffPath: string = '';
  @Local private diffSnapshot: GitDiffSnapshot | null = null;
  @Local private diffError: string = '';
  @Local private diffLoading: boolean = false;
  @Local private branchesSheetOpen: boolean = false;
  @Local private branchesLoading: boolean = false;
  @Local private switchingBranch: string = '';
  @Local private localBranches: string[] = [];
  @Local private activeTab: 'changes' | 'commits' = 'changes';
  @Local private commits: GitHistoryCommitItem[] = [];
  @Local private commitsLoading: boolean = false;
  @Local private commitsLoadingMore: boolean = false;
  @Local private commitsHasMore: boolean = false;
  @Local private commitsError: string = '';
  @Local private commitSheetOpen: boolean = false;
  @Local private selectedCommit: GitHistoryCommitItem | null = null;
  @Local private commitParentOid: string = '';
  @Local private commitFiles: GitCommitCompareEntry[] = [];
  @Local private commitFilesLoading: boolean = false;
  @Local private commitFilesError: string = '';
  @Local private commitDiffPath: string = '';
  @Local private commitDiffSnapshot: GitDiffSnapshot | null = null;
  @Local private commitDiffLoading: boolean = false;
  @Local private commitDiffError: string = '';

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

  private hasStagedChanges(): boolean {
    return this.changes.some((c: GitChangeEntry) => c.staged);
  }

  private hasUnstagedChanges(): boolean {
    return this.changes.some((c: GitChangeEntry) => !c.staged);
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
      const snapshot = await loadGitStatus(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId
      );
      this.branch = snapshot.branch;
      this.ahead = snapshot.ahead;
      this.behind = snapshot.behind;
      this.hasUpstream = snapshot.hasUpstream;
      this.conflictOperation = snapshot.conflictOperation;
      this.conflictCount = snapshot.conflictCount;
      this.changes = snapshot.changes;
    } catch (err) {
      this.errorText = (err as Error).message;
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private async openBranchesSheet(): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    this.branchesSheetOpen = true;
    this.branchesLoading = true;
    try {
      const snap = await loadGitLocalBranches(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId
      );
      if (snap.current) {
        this.branch = snap.current;
      }
      this.localBranches = snap.branches;
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.branchesLoading = false;
    }
  }

  private async runCheckoutBranch(targetBranch: string): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || !targetBranch || this.switchingBranch) {
      return;
    }
    if (targetBranch === this.branch) {
      this.branchesSheetOpen = false;
      return;
    }
    this.switchingBranch = targetBranch;
    try {
      await checkoutGitBranch(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        targetBranch
      );
      this.branchesSheetOpen = false;
      this.store.kits?.haptics.notify('success');
      showToastMessage(`Switched to ${targetBranch}`, 1800, this.getUIContext());
      await this.loadStatus();
      if (this.activeTab === 'commits') {
        await this.loadCommits(false);
      }
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.switchingBranch = '';
    }
  }

  private async loadCommits(append: boolean): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    if (append) {
      if (this.commitsLoadingMore || !this.commitsHasMore) {
        return;
      }
      this.commitsLoadingMore = true;
    } else {
      this.commitsLoading = true;
      this.commitsError = '';
    }
    try {
      const page = await loadGitHistory(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        30,
        append ? this.commits.length : 0
      );
      this.commits = append ? this.commits.concat(page.items) : page.items;
      this.commitsHasMore = page.hasMore;
    } catch (err) {
      this.commitsError = (err as Error).message;
    } finally {
      this.commitsLoading = false;
      this.commitsLoadingMore = false;
      this.refreshing = false;
    }
  }

  private async openCommitDetail(commit: GitHistoryCommitItem): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    this.selectedCommit = commit;
    this.commitParentOid = commit.parentId ?? '';
    this.commitFiles = [];
    this.commitFilesError = '';
    this.commitFilesLoading = true;
    this.commitDiffPath = '';
    this.commitDiffSnapshot = null;
    this.commitDiffError = '';
    this.commitDiffLoading = false;
    this.commitSheetOpen = true;
    try {
      const snap = await loadGitCommitCompare(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        commit.id
      );
      if (this.selectedCommit?.id !== commit.id) {
        return;
      }
      this.commitParentOid = snap.parentOid || commit.parentId || '';
      this.commitFiles = snap.entries;
      this.commitFilesError = snap.errorMessage;
    } catch (err) {
      if (this.selectedCommit?.id === commit.id) {
        this.commitFilesError = (err as Error).message;
      }
    } finally {
      if (this.selectedCommit?.id === commit.id) {
        this.commitFilesLoading = false;
      }
    }
  }

  private async openCommitFileDiff(entry: GitCommitCompareEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    const commit = this.selectedCommit;
    if (!hId || !wId || !this.store.service || !commit) {
      return;
    }
    this.commitDiffPath = entry.path;
    this.commitDiffSnapshot = null;
    this.commitDiffError = '';
    this.commitDiffLoading = true;
    try {
      const snap = await loadGitCommitFileDiff(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        commit.id,
        entry.path,
        this.commitParentOid || undefined,
        entry.oldPath
      );
      if (this.commitDiffPath !== entry.path) {
        return;
      }
      this.commitDiffSnapshot = snap;
    } catch (err) {
      if (this.commitDiffPath === entry.path) {
        this.commitDiffError = (err as Error).message;
      }
    } finally {
      if (this.commitDiffPath === entry.path) {
        this.commitDiffLoading = false;
      }
    }
  }

  private commitDiffShareableText(): string {
    if (!this.commitDiffSnapshot || this.commitDiffSnapshot.kind !== 'text') {
      return '';
    }
    return this.commitDiffSnapshot.rawText;
  }

  private confirmAbortConflict(): void {
    if (this.conflictOperation !== 'merge' && this.conflictOperation !== 'rebase') {
      return;
    }
    const op: 'merge' | 'rebase' = this.conflictOperation === 'rebase' ? 'rebase' : 'merge';
    const label = op === 'rebase' ? 'Abort Rebase' : 'Abort Merge';
    showConfirmDialog({
      title: `${label}?`,
      message: `This will cancel the in-progress ${op} and restore the working tree.`,
      confirmLabel: label,
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.runAbortConflict(op);
      }
    }, this.getUIContext());
  }

  private async runAbortConflict(op: 'merge' | 'rebase'): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || this.abortBusy) {
      return;
    }
    this.abortBusy = true;
    try {
      await abortGitConflictOperation(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        op
      );
      this.store.kits?.haptics.notify('success');
      showToastMessage(op === 'rebase' ? 'Rebase aborted' : 'Merge aborted', 1800, this.getUIContext());
      await this.loadStatus();
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.abortBusy = false;
    }
  }

  private async openDiff(entry: GitChangeEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    this.diffPath = entry.path;
    this.diffSnapshot = null;
    this.diffError = '';
    this.diffLoading = true;
    this.diffSheetOpen = true;
    try {
      this.diffSnapshot = await loadGitDiffSnapshot(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        entry.path,
        entry.staged,
        entry.oldPath
      );
    } catch (err) {
      this.diffError = (err as Error).message;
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
      await setGitFileStaged(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        entry.path,
        !entry.staged
      );
      this.store.kits?.haptics.impact('light');
      await this.loadStatus();
    } catch (err) {
      this.store.setBanner((err as Error).message, true);
    }
  }

  private async runBulkStage(stageAll: boolean): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || this.bulkBusy) {
      return;
    }
    const paths = this.changes
      .filter((c: GitChangeEntry) => (stageAll ? !c.staged : c.staged))
      .map((c: GitChangeEntry) => c.path);
    if (paths.length === 0) {
      return;
    }
    this.bulkBusy = true;
    try {
      const client = this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost);
      if (stageAll) {
        await bulkStageGitFiles(client, wId, paths, 'all');
      } else {
        await bulkUnstageGitFiles(client, wId, paths);
      }
      this.store.kits?.haptics.impact('light');
      await this.loadStatus();
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.bulkBusy = false;
    }
  }

  private confirmDiscard(entry: GitChangeEntry): void {
    const uiContext = this.getUIContext();
    showConfirmDialog({
      title: 'Discard changes?',
      message: entry.path,
      confirmLabel: 'Discard',
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.runDiscard(entry);
      }
    }, uiContext);
  }

  private async runDiscard(entry: GitChangeEntry): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service) {
      return;
    }
    try {
      await discardGitFile(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        entry.path
      );
      this.store.kits?.haptics.notify('success');
      await this.loadStatus();
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    }
  }

  private async runRemoteSync(action: 'fetch' | 'pull' | 'push'): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || this.syncBusy) {
      return;
    }
    this.syncBusy = true;
    try {
      const client = this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost);
      if (action === 'fetch') {
        await fetchGitBranch(client, wId);
        showToastMessage('Fetched', 1600, this.getUIContext());
      } else if (action === 'pull') {
        await pullGitBranch(client, wId);
        showToastMessage('Pulled', 1600, this.getUIContext());
      } else {
        await pushGitBranch(client, wId, !this.hasUpstream);
        showToastMessage(this.hasUpstream ? 'Pushed' : 'Published', 1600, this.getUIContext());
      }
      this.store.kits?.haptics.notify('success');
      await this.loadStatus();
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.syncBusy = false;
    }
  }

  private async runGenerateCommitMessage(): Promise<void> {
    const hId = this.effectiveHostId();
    const wId = this.effectiveWorkspaceId();
    if (!hId || !wId || !this.store.service || this.generatingMessage) {
      return;
    }
    this.generatingMessage = true;
    try {
      const msg = await generateGitCommitMessage(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId
      );
      this.commitMessage = msg;
      this.store.kits?.haptics.notify('success');
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.generatingMessage = false;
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
      await commitGitChanges(
        this.store.service.clientForExecutionHost(hId, this.store.selectedExecutionHost),
        wId,
        this.commitMessage
      );
      this.commitMessage = '';
      this.store.kits?.haptics.notify('success');
      this.store.setBanner(t('sourceControl.harmony.committed'), false);
      await this.loadStatus();
    } catch (err) {
      const msg = (err as Error).message;
      this.store.setBanner(msg, true);
      showHarmonySnackBar(this.getUIContext(), msg, true);
    } finally {
      this.committing = false;
    }
  }

  private gitStatusColor(status: string): Resource {
    const code = formatGitStatusCode(status);
    if (code === 'A' || code === '?') {
      return $r('app.color.orca_git_added');
    }
    if (code === 'D') {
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

  private diffShareableText(): string {
    if (!this.diffSnapshot || this.diffSnapshot.kind !== 'text') {
      return '';
    }
    return this.diffSnapshot.rawText;
  }

  @Builder
  diffViewerSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.diffPath,
        cancelLabel: t('common.close'),
        actionLabel: this.store.kits && this.diffShareableText().length > 0 ? t('common.share') : '',
        actionEnabled: !this.diffLoading && this.diffShareableText().length > 0,
        onCancel: () => {
          this.diffSheetOpen = false;
        },
        onAction: () => {
          void this.store.kits?.share.shareText({
            title: `Diff: ${this.diffPath}`,
            text: this.diffShareableText()
          });
        }
      })

      if (this.diffLoading) {
        Column() {
          OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else if (this.diffError.length > 0) {
        Column() {
          OrcaInlineBanner({ message: this.diffError, tone: 'error' })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else if (this.diffSnapshot && this.diffSnapshot.kind === 'binary') {
        EmptyStateView({
          symbolIcon: $r('sys.symbol.doc_text'),
          title: this.diffSnapshot.isImage
            ? t('sourceControl.harmony.binaryImageDiff')
            : t('sourceControl.harmony.binaryDiff'),
          subtitle: this.diffSnapshot.mimeType
        })
      } else if (this.diffSnapshot && this.diffSnapshot.kind === 'too-large') {
        EmptyStateView({
          symbolIcon: $r('sys.symbol.doc_text'),
          title: this.diffSnapshot.byteLength > 0
            ? t('sourceControl.harmony.tooLargeDiffWithSize', buildI18nParams('size', formatByteSize(this.diffSnapshot.byteLength)))
            : t('sourceControl.harmony.tooLargeDiff'),
          subtitle: ''
        })
      } else if (!this.diffSnapshot || this.diffSnapshot.lines.length === 0) {
        EmptyStateView({
          symbolIcon: $r('sys.symbol.checkmark_circle'),
          title: t('sourceControl.harmony.noDiff'),
          subtitle: ''
        })
      } else {
        Scroll() {
          Column({ space: 1 }) {
            ForEach(this.diffSnapshot.lines, (line: string, idx: number) => {
              Text(line || ' ')
                .fontSize($r('app.float.orca_codedense_size'))
                .lineHeight($r('app.float.orca_codedense_line'))
                .fontFamily(OrcaTypography.MONO_FAMILY)
                .fontColor(this.diffLineColor(line))
                .backgroundColor(this.diffLineBackground(line))
                .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 1, bottom: 1 })
                .width('100%')
                .copyOption(CopyOptions.LocalDevice)
            }, (_line: string, idx: number) => `${this.diffPath}:${idx}`)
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
  private branchesPickerSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: 'Branches',
        cancelLabel: t('common.close'),
        onCancel: () => {
          this.branchesSheetOpen = false;
        }
      })

      if (this.branchesLoading) {
        Column() {
          OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else if (this.localBranches.length === 0) {
        EmptyStateView({
          symbolIcon: $r('sys.symbol.arrow_triangle_merge'),
          title: 'No local branches',
          subtitle: ''
        })
      } else {
        List({ space: OrcaSpacing.XS }) {
          ForEach(this.localBranches, (name: string) => {
            ListItem() {
              Row({ space: OrcaSpacing.SM }) {
                SymbolGlyph(
                  name === this.branch ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.arrow_triangle_merge')
                )
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([name === this.branch ? $r('app.color.orca_done') : $r('app.color.orca_muted')])
                Text(name)
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontWeight(name === this.branch ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.switchingBranch === name) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color($r('app.color.orca_blue'))
                }
              }
              .width('100%')
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 12, bottom: 12 })
              .borderRadius(OrcaRadius.SURFACE)
              .backgroundColor($r('app.color.orca_card'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .attributeModifier(orcaPointLight('row'))
              .onClick(() => {
                systemKits.haptics.impact('selection');
                void this.runCheckoutBranch(name);
              })
            }
          }, (name: string) => name)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private commitDetailSheet() {
    Column({ space: OrcaSpacing.MD }) {
      if (this.commitDiffPath.length > 0) {
        OrcaSheetHeader({
          title: this.commitDiffPath,
          cancelLabel: t('terminal.panels.back'),
          actionLabel: this.store.kits && this.commitDiffShareableText().length > 0 ? t('common.share') : '',
          actionEnabled: !this.commitDiffLoading && this.commitDiffShareableText().length > 0,
          onCancel: () => {
            this.commitDiffPath = '';
            this.commitDiffSnapshot = null;
            this.commitDiffError = '';
          },
          onAction: () => {
            void this.store.kits?.share.shareText({
              title: `Commit ${this.selectedCommit?.displayId ?? ''}: ${this.commitDiffPath}`,
              text: this.commitDiffShareableText()
            });
          }
        })

        if (this.commitDiffLoading) {
          Column() {
            OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        } else if (this.commitDiffError.length > 0) {
          Column() {
            OrcaInlineBanner({ message: this.commitDiffError, tone: 'error' })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        } else if (this.commitDiffSnapshot && this.commitDiffSnapshot.kind === 'binary') {
          EmptyStateView({
            symbolIcon: $r('sys.symbol.doc_text'),
            title: this.commitDiffSnapshot.isImage
              ? t('sourceControl.harmony.binaryImageDiff')
              : t('sourceControl.harmony.binaryDiff'),
            subtitle: this.commitDiffSnapshot.mimeType
          })
        } else if (this.commitDiffSnapshot && this.commitDiffSnapshot.kind === 'too-large') {
          EmptyStateView({
            symbolIcon: $r('sys.symbol.doc_text'),
            title: this.commitDiffSnapshot.byteLength > 0
              ? t('sourceControl.harmony.tooLargeDiffWithSize', buildI18nParams('size', formatByteSize(this.commitDiffSnapshot.byteLength)))
              : t('sourceControl.harmony.tooLargeDiff'),
            subtitle: ''
          })
        } else if (!this.commitDiffSnapshot || this.commitDiffSnapshot.lines.length === 0) {
          EmptyStateView({
            symbolIcon: $r('sys.symbol.checkmark_circle'),
            title: t('sourceControl.harmony.noDiff'),
            subtitle: ''
          })
        } else {
          Scroll() {
            Column({ space: 1 }) {
              ForEach(this.commitDiffSnapshot.lines, (line: string, idx: number) => {
                Text(line || ' ')
                  .fontSize($r('app.float.orca_codedense_size'))
                  .lineHeight($r('app.float.orca_codedense_line'))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontColor(this.diffLineColor(line))
                  .backgroundColor(this.diffLineBackground(line))
                  .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 1, bottom: 1 })
                  .width('100%')
                  .copyOption(CopyOptions.LocalDevice)
              }, (_line: string, idx: number) => `cdiff:${this.commitDiffPath}:${idx}`)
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
      } else {
        OrcaSheetHeader({
          title: this.selectedCommit?.displayId ?? 'Commit',
          cancelLabel: t('common.close'),
          onCancel: () => {
            this.commitSheetOpen = false;
          }
        })

        if (this.selectedCommit) {
          Column() {
            OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardPadding: OrcaSpacing.MD }) {
              Column({ space: OrcaSpacing.XS }) {
                Text(this.selectedCommit.subject)
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .width('100%')
                Row({ space: OrcaSpacing.SM }) {
                  Text([this.selectedCommit.author, formatCommitTimestamp(this.selectedCommit.timestamp)]
                    .filter((s: string) => s.length > 0)
                    .join(' · '))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.selectedCommit.insertions > 0) {
                    Text(`+${this.selectedCommit.insertions}`)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontColor($r('app.color.orca_git_added'))
                  }
                  if (this.selectedCommit.deletions > 0) {
                    Text(`-${this.selectedCommit.deletions}`)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontColor($r('app.color.orca_git_deleted'))
                  }
                }
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        }

        if (this.commitFilesLoading) {
          Column() {
            OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        } else if (this.commitFilesError.length > 0) {
          Column() {
            OrcaInlineBanner({ message: this.commitFilesError, tone: 'error' })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        } else if (this.commitFiles.length === 0) {
          EmptyStateView({
            symbolIcon: $r('sys.symbol.doc_text'),
            title: 'No changed files',
            subtitle: ''
          })
        } else {
          List({ space: OrcaSpacing.XS }) {
            ForEach(this.commitFiles, (entry: GitCommitCompareEntry) => {
              ListItem() {
                Row({ space: OrcaSpacing.SM }) {
                  Text(formatGitStatusCode(entry.status))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.gitStatusColor(entry.status))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .width(24)
                    .height(24)
                    .textAlign(TextAlign.Center)
                    .borderRadius(OrcaRadius.TILE)
                    .backgroundColor($r('app.color.orca_composer_control'))

                  Text(entry.path)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })

                  if (entry.added !== undefined && entry.added > 0) {
                    Text(`+${entry.added}`)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontColor($r('app.color.orca_git_added'))
                  }
                  if (entry.removed !== undefined && entry.removed > 0) {
                    Text(`-${entry.removed}`)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontColor($r('app.color.orca_git_deleted'))
                  }
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_text_tertiary')])
                }
                .width('100%')
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
                .borderRadius(OrcaRadius.SURFACE)
                .backgroundColor($r('app.color.orca_card'))
                .border({ width: 0.5, color: $r('app.color.orca_border') })
                .attributeModifier(orcaPointLight('row'))
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  void this.openCommitFileDiff(entry);
                })
              }
            }, (entry: GitCommitCompareEntry) => `cfile:${entry.path}:${entry.status}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({
            left: OrcaSpacing.LG,
            right: OrcaSpacing.LG,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
          })
        }
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private tabPill(tab: 'changes' | 'commits', label: string) {
    Text(label)
      .fontSize($r('app.float.orca_meta_size'))
      .fontWeight(this.activeTab === tab ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.activeTab === tab ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .padding({ top: 7, bottom: 7 })
      .borderRadius(OrcaRadius.PILL)
      .backgroundColor(this.activeTab === tab ? $r('app.color.orca_accent') : Color.Transparent)
      .onClick(() => {
        if (this.activeTab === tab) {
          return;
        }
        systemKits.haptics.impact('selection');
        this.activeTab = tab;
        if (tab === 'commits' && this.commits.length === 0) {
          void this.loadCommits(false);
        }
      })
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

  @Builder
  private discardSwipeBuilder(entry: GitChangeEntry) {
    Row() {
      OrcaSwipeActionButton({
        symbol: $r('sys.symbol.trash'),
        label: 'Discard',
        destructive: true,
        a11yLabel: `Discard ${entry.path}`,
        onTap: () => this.confirmDiscard(entry)
      })
    }
    .height('100%')
    .padding({ left: OrcaSpacing.XS })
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
              Column({ space: OrcaSpacing.SM }) {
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
                  SymbolGlyph($r('sys.symbol.chevron_down'))
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  void this.openBranchesSheet();
                })

                Row({ space: OrcaSpacing.SM }) {
                  Column() {
                    OrcaSecondaryButton({
                      label: 'Fetch',
                      leadingSymbol: $r('sys.symbol.arrow_clockwise'),
                      buttonHeight: 34,
                      horizontalPadding: OrcaSpacing.SM,
                      isEnabled: !this.syncBusy,
                      onTap: () => void this.runRemoteSync('fetch')
                    })
                  }
                  .layoutWeight(1)

                  Column() {
                    OrcaSecondaryButton({
                      label: 'Pull',
                      leadingSymbol: $r('sys.symbol.arrow_down'),
                      buttonHeight: 34,
                      horizontalPadding: OrcaSpacing.SM,
                      isEnabled: !this.syncBusy && this.hasUpstream,
                      onTap: () => void this.runRemoteSync('pull')
                    })
                  }
                  .layoutWeight(1)

                  Column() {
                    OrcaSecondaryButton({
                      label: this.hasUpstream ? 'Push' : 'Publish',
                      leadingSymbol: $r('sys.symbol.arrow_up'),
                      buttonHeight: 34,
                      horizontalPadding: OrcaSpacing.SM,
                      isEnabled: !this.syncBusy,
                      onTap: () => void this.runRemoteSync('push')
                    })
                  }
                  .layoutWeight(1)
                }
                .width('100%')
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        if (this.conflictOperation === 'merge' || this.conflictOperation === 'rebase' || this.conflictCount > 0) {
          Row({ space: OrcaSpacing.SM }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_destructive')])
            Text(
              this.conflictOperation === 'rebase'
                ? `Rebase in progress${this.conflictCount > 0 ? ` (${this.conflictCount} conflicts)` : ''}`
                : (this.conflictOperation === 'merge'
                  ? `Merge in progress${this.conflictCount > 0 ? ` (${this.conflictCount} conflicts)` : ''}`
                  : `${this.conflictCount} unresolved conflicts`)
            )
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            if (this.conflictOperation === 'merge' || this.conflictOperation === 'rebase') {
              OrcaSecondaryButton({
                label: this.conflictOperation === 'rebase' ? 'Abort Rebase' : 'Abort Merge',
                fullWidth: false,
                buttonHeight: 30,
                horizontalPadding: OrcaSpacing.SM,
                isEnabled: !this.abortBusy,
                onTap: () => this.confirmAbortConflict()
              })
            }
          }
          .width('100%')
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 8, bottom: 8 })
          .borderRadius(OrcaRadius.SURFACE)
          .backgroundColor($r('app.color.orca_card'))
          .attributeModifier(orcaStatusGlow('destructive'))
          .margin({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        Row({ space: 2 }) {
          this.tabPill('changes', this.changes.length > 0 ? `Changes (${this.changes.length})` : 'Changes')
          this.tabPill('commits', 'Commits')
        }
        .width('100%')
        .padding(2)
        .borderRadius(OrcaRadius.PILL)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .attributeModifier(orcaPointLight('pill'))
        .margin({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })

        if (this.activeTab === 'changes' && this.changes.length > 0) {
          Row({ space: OrcaSpacing.SM }) {
            if (this.hasUnstagedChanges()) {
              OrcaSecondaryButton({
                label: 'Stage all',
                leadingSymbol: $r('sys.symbol.plus'),
                fullWidth: false,
                buttonHeight: 32,
                horizontalPadding: OrcaSpacing.MD,
                isEnabled: !this.bulkBusy,
                onTap: () => void this.runBulkStage(true)
              })
            }
            if (this.hasStagedChanges()) {
              OrcaSecondaryButton({
                label: 'Unstage all',
                leadingSymbol: $r('sys.symbol.minus'),
                fullWidth: false,
                buttonHeight: 32,
                horizontalPadding: OrcaSpacing.MD,
                isEnabled: !this.bulkBusy,
                onTap: () => void this.runBulkStage(false)
              })
            }
            Blank()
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
          if (this.activeTab === 'commits') {
            if (this.commitsLoading && this.commits.length === 0) {
              Scroll() {
                Column() {
                  OrcaSkeletonCard({ rowCount: 5, showAvatar: false })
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
            } else if (this.commitsError && this.commits.length === 0) {
              Column() {
                OrcaInlineBanner({ message: this.commitsError, tone: 'error' })
              }
              .width('100%')
              .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
            } else if (this.commits.length === 0) {
              List() {
                ListItem() {
                  EmptyStateView({
                    symbolIcon: $r('sys.symbol.clock'),
                    title: 'No recent commits',
                    subtitle: ''
                  })
                }
              }
              .width('100%')
              .height('100%')
            } else {
              List({ space: OrcaSpacing.SM }) {
                ForEach(this.commits, (commit: GitHistoryCommitItem) => {
                  ListItem() {
                    OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE }) {
                      Column({ space: OrcaSpacing.XS }) {
                        Row({ space: OrcaSpacing.SM }) {
                          Text(commit.displayId)
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontFamily(OrcaTypography.MONO_FAMILY)
                            .fontColor($r('app.color.orca_blue'))
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(OrcaRadius.PILL)
                            .backgroundColor($r('app.color.orca_accent'))
                          Text(commit.subject)
                            .fontSize($r('app.float.orca_rowtitle_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_foreground'))
                            .layoutWeight(1)
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          SymbolGlyph($r('sys.symbol.chevron_right'))
                            .fontSize(OrcaIconSize.SM)
                            .fontColor([$r('app.color.orca_text_tertiary')])
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)

                        Row({ space: OrcaSpacing.SM }) {
                          Text([commit.author, formatCommitTimestamp(commit.timestamp)].filter((s: string) => s.length > 0).join(' · '))
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontColor($r('app.color.orca_muted'))
                            .layoutWeight(1)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          if (commit.insertions > 0) {
                            Text(`+${commit.insertions}`)
                              .fontSize($r('app.float.orca_badge_size'))
                              .fontFamily(OrcaTypography.MONO_FAMILY)
                              .fontColor($r('app.color.orca_git_added'))
                          }
                          if (commit.deletions > 0) {
                            Text(`-${commit.deletions}`)
                              .fontSize($r('app.float.orca_badge_size'))
                              .fontFamily(OrcaTypography.MONO_FAMILY)
                              .fontColor($r('app.color.orca_git_deleted'))
                          }
                        }
                        .width('100%')
                      }
                      .width('100%')
                      .padding(OrcaSpacing.MD)
                      .backgroundColor($r('app.color.orca_card'))
                      .stateStyles({
                        normal: { .backgroundColor($r('app.color.orca_card')) },
                        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                      })
                      .attributeModifier(orcaPointLight('row'))
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
                      .hoverEffect(HoverEffect.Highlight)
                      .onClick(() => {
                        systemKits.haptics.impact('selection');
                        void this.openCommitDetail(commit);
                      })
                    }
                  }
                }, (commit: GitHistoryCommitItem) => commit.id)

                if (this.commitsHasMore) {
                  ListItem() {
                    Row() {
                      OrcaSecondaryButton({
                        label: this.commitsLoadingMore ? 'Loading…' : 'Load more commits',
                        fullWidth: false,
                        buttonHeight: 36,
                        horizontalPadding: OrcaSpacing.LG,
                        isEnabled: !this.commitsLoadingMore,
                        onTap: () => void this.loadCommits(true)
                      })
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.Center)
                    .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.MD })
                  }
                }
              }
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
          } else if (this.loading && this.changes.length === 0) {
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
                        Text(formatGitStatusCode(entryWrap.item.status))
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
                          Row({ space: OrcaSpacing.XS }) {
                            OrcaStatusPill({
                              label: entryWrap.item.staged
                                ? t('sourceControl.harmony.staged')
                                : t('sourceControl.harmony.unstaged'),
                              tone: entryWrap.item.staged ? 'done' : 'muted'
                            })
                            if (entryWrap.item.added !== undefined && entryWrap.item.added > 0) {
                              Text(`+${entryWrap.item.added}`)
                                .fontSize($r('app.float.orca_badge_size'))
                                .fontFamily(OrcaTypography.MONO_FAMILY)
                                .fontColor($r('app.color.orca_git_added'))
                            }
                            if (entryWrap.item.removed !== undefined && entryWrap.item.removed > 0) {
                              Text(`-${entryWrap.item.removed}`)
                                .fontSize($r('app.float.orca_badge_size'))
                                .fontFamily(OrcaTypography.MONO_FAMILY)
                                .fontColor($r('app.color.orca_git_deleted'))
                            }
                          }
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
                      .attributeModifier(orcaPointLight('row'))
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
                    end: entryWrap.item.staged ? undefined : {
                      builder: () => {
                        this.discardSwipeBuilder(entryWrap.item);
                      }
                    },
                    edgeEffect: SwipeEdgeEffect.Spring
                  })
                })
                .key((entry: GitChangeEntry) => `${entry.staged ? 'S' : 'U'}:${entry.path}`)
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
          if (this.activeTab === 'commits') {
            void this.loadCommits(false);
          } else {
            void this.loadStatus();
          }
        })
      }
      .layoutWeight(1)
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })

      if (this.activeTab === 'changes') {
      Column() {
        Row({ space: OrcaSpacing.SM }) {
          OrcaIconButton({
            symbol: $r('sys.symbol.wand_and_stars'),
            iconSize: OrcaIconSize.LG,
            buttonSize: OrcaTouch.ICON_BUTTON,
            glass: true,
            isEnabled: !this.generatingMessage && !this.committing && this.changes.length > 0,
            a11yLabel: 'Generate commit message',
            onTap: () => void this.runGenerateCommitMessage()
          })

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
      .attributeModifier(orcaImmersiveSurface('bar', false))
      }

      Column().width(0).height(0)
        .bindSheet(
          this.branchesSheetOpen!!,
          this.branchesPickerSheet(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.MEDIUM)
        )
      Column().width(0).height(0)
        .bindSheet(
          this.commitSheetOpen!!,
          this.commitDetailSheet(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
        )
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
