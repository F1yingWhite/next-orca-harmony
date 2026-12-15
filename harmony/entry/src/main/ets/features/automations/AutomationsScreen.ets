import { LengthMetrics } from '@kit.ArkUI';
import {
  AutomationItem,
  AutomationRunItem,
  AutomationSetupOption,
  AutomationSshTargetOption,
  AutomationWorkspaceOption,
  createAutomationOnHost,
  deleteAutomationOnHost,
  formatAutomationScheduleSummary,
  listAutomationRuns,
  listHostAutomations,
  loadAutomationTargets,
  runAutomationNowOnHost,
  showHostAutomation,
  toggleAutomationEnabledOnHost,
  updateAutomationOnHost
} from '../../application/automations-service';
import { HarmonyI18nKey, t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showConfirmDialog, showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  orcaImmersiveSurface,
  orcaPointLight,
  orcaStatusGlow,
  OrcaStatusGlowTone
} from '../../ui/OrcaImmersiveLight';
import { OrcaMotion } from '../../ui/OrcaMotion';
import {
  OrcaFilterChip,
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
import { EmptyStateView, PageHeaderBar, SectionHeaderView } from '../../ui/StatusViews';

interface SchedulePresetOption {
  labelKey: HarmonyI18nKey;
  rrule: string;
}

const SCHEDULE_PRESETS: SchedulePresetOption[] = [
  { labelKey: 'harmony.automations.presetWeekdays', rrule: '0 9 * * 1-5' },
  { labelKey: 'harmony.automations.presetDaily', rrule: '0 9 * * *' },
  { labelKey: 'harmony.automations.presetHourly', rrule: '0 * * * *' },
  { labelKey: 'harmony.automations.presetMondays', rrule: '0 9 * * 1' }
];

type AutomationFilterMode = 'all' | 'enabled' | 'paused';

const AGENT_CHOICES: string[] = [
  'claude',
  'codex',
  'opencode',
  'cursor',
  'gemini',
  'amp',
  'devin',
  'antigravity'
];

function formatRelativeTime(ts: number): string {
  if (!ts || ts <= 0) {
    return '';
  }
  const diffSec = Math.floor((Date.now() - ts) / 1000);
  if (diffSec < 0) {
    const aheadMin = Math.max(1, Math.floor(-diffSec / 60));
    if (aheadMin < 60) {
      return `in ${aheadMin}m`;
    }
    const aheadHr = Math.floor(aheadMin / 60);
    if (aheadHr < 24) {
      return `in ${aheadHr}h`;
    }
    return `in ${Math.floor(aheadHr / 24)}d`;
  }
  if (diffSec < 60) {
    return 'just now';
  }
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) {
    return `${diffMin}m ago`;
  }
  const diffHr = Math.floor(diffMin / 60);
  if (diffHr < 24) {
    return `${diffHr}h ago`;
  }
  return `${Math.floor(diffHr / 24)}d ago`;
}

function runStatusTone(status: string): 'done' | 'question' | 'destructive' | 'accent' | 'muted' {
  const lower = status.toLowerCase();
  if (lower === 'completed' || lower === 'succeeded' || lower === 'done') {
    return 'done';
  }
  if (lower === 'failed' || lower === 'error' || lower === 'cancelled') {
    return 'destructive';
  }
  if (lower === 'running' || lower === 'dispatched' || lower === 'queued') {
    return 'accent';
  }
  if (lower === 'waiting' || lower === 'skipped') {
    return 'question';
  }
  return 'muted';
}

function automationGlowTone(item: AutomationItem): OrcaStatusGlowTone {
  if (!item.enabled) {
    return 'none';
  }
  const tone = runStatusTone(item.lastRunStatus);
  if (tone === 'destructive') {
    return 'destructive';
  }
  if (tone === 'accent') {
    return 'working';
  }
  return 'none';
}

function localTimeZoneName(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  } catch {
    return 'UTC';
  }
}

@ComponentV2
export struct AutomationsScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private items: AutomationItem[] = [];
  @Local private loading: boolean = false;
  @Local private refreshing: boolean = false;
  @Local private errorText: string = '';
  @Local private searchQuery: string = '';
  @Local private filterMode: AutomationFilterMode = 'all';
  @Local private togglingKey: string = '';
  @Local private toggleRevision: number = 0;

  @Local private detailSheetOpen: boolean = false;
  @Local private selectedItem: AutomationItem | null = null;
  @Local private detailRuns: AutomationRunItem[] = [];
  @Local private detailLoading: boolean = false;
  @Local private runningNow: boolean = false;
  @Local private deleting: boolean = false;
  @Local private expandedRunId: string = '';

  @Local private editorSheetOpen: boolean = false;
  @Local private editingItem: AutomationItem | null = null;
  @Local private editorHostId: string = '';
  @Local private editorTargetsLoading: boolean = false;
  @Local private editorSetups: AutomationSetupOption[] = [];
  @Local private editorWorkspaces: AutomationWorkspaceOption[] = [];
  @Local private editorSshTargets: AutomationSshTargetOption[] = [];
  @Local private draftSetupId: string = '';
  @Local private draftWorkspaceMode: 'existing' | 'new_per_run' = 'new_per_run';
  @Local private draftWorkspaceId: string = '';
  @Local private draftName: string = '';
  @Local private draftPrompt: string = '';
  @Local private draftAgentId: string = 'claude';
  @Local private draftRrule: string = '0 9 * * 1-5';
  @Local private draftTimezone: string = localTimeZoneName();
  @Local private draftBaseBranch: string = '';
  @Local private draftSaving: boolean = false;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  aboutToAppear(): void {
    void this.loadAllAutomations();
  }

  private connectedHosts(): PairedHost[] {
    return this.store.hosts.filter((h: PairedHost) => this.store.connectedIds.includes(h.id));
  }

  private enabledCount(): number {
    let count = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].enabled) {
        count++;
      }
    }
    return count;
  }

  private filteredItems(): AutomationItem[] {
    const q = this.searchQuery.trim().toLowerCase();
    return this.items.filter((item: AutomationItem) => {
      if (this.filterMode === 'enabled' && !item.enabled) {
        return false;
      }
      if (this.filterMode === 'paused' && item.enabled) {
        return false;
      }
      if (!q) {
        return true;
      }
      return item.name.toLowerCase().includes(q) ||
        item.prompt.toLowerCase().includes(q) ||
        item.agentId.toLowerCase().includes(q) ||
        item.hostName.toLowerCase().includes(q);
    });
  }

  private async loadAllAutomations(): Promise<void> {
    if (!this.store.service) {
      return;
    }
    const hosts = this.connectedHosts();
    if (hosts.length === 0) {
      this.items = [];
      this.loading = false;
      this.refreshing = false;
      return;
    }
    this.loading = true;
    this.errorText = '';
    const collected: AutomationItem[] = [];
    const errors: string[] = [];
    await Promise.all(
      hosts.map(async (host: PairedHost) => {
        if (!this.store.service) {
          return;
        }
        try {
          const rows = await listHostAutomations(
            this.store.service.client(host.id),
            host.id,
            this.store.displayHostName(host.id, host.name)
          );
          for (const row of rows) {
            collected.push(row);
          }
        } catch (err) {
          errors.push(`${this.store.displayHostName(host.id, host.name)}: ${(err as Error).message}`);
        }
      })
    );
    collected.sort((a: AutomationItem, b: AutomationItem) => {
      if (a.enabled !== b.enabled) {
        return a.enabled ? -1 : 1;
      }
      return a.name.localeCompare(b.name);
    });
    this.items = collected;
    if (collected.length === 0 && errors.length > 0) {
      this.errorText = errors[0];
    }
    this.loading = false;
    this.refreshing = false;
  }

  private async toggleEnabled(item: AutomationItem, nextEnabled: boolean): Promise<void> {
    if (!this.store.service || this.togglingKey) {
      return;
    }
    const key = `${item.hostId}:${item.id}`;
    this.togglingKey = key;
    try {
      const updated = await toggleAutomationEnabledOnHost(
        this.store.service.client(item.hostId),
        item.hostId,
        item.hostName,
        item.id,
        nextEnabled
      );
      this.replaceAutomation(updated);
      this.store.kits?.haptics.impact('light');
    } catch (err) {
      this.toggleRevision++;
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.togglingKey = '';
    }
  }

  private replaceAutomation(updated: AutomationItem): void {
    this.items = this.items.map((entry: AutomationItem) =>
      entry.hostId === updated.hostId && entry.id === updated.id ? updated : entry
    );
    if (this.selectedItem && this.selectedItem.hostId === updated.hostId && this.selectedItem.id === updated.id) {
      this.selectedItem = updated;
    }
  }

  private async openDetail(item: AutomationItem): Promise<void> {
    this.selectedItem = item;
    this.detailRuns = [];
    this.expandedRunId = '';
    this.detailLoading = true;
    this.detailSheetOpen = true;
    if (!this.store.service) {
      this.detailLoading = false;
      return;
    }
    try {
      const client = this.store.service.client(item.hostId);
      const showTask = showHostAutomation(client, item.hostId, item.hostName, item.id)
        .then((fresh: AutomationItem) => {
          this.replaceAutomation(fresh);
        })
        .catch(() => {});
      const runsTask = listAutomationRuns(client, item.id, 20)
        .then((runs: AutomationRunItem[]) => {
          this.detailRuns = runs;
        })
        .catch(() => {});
      await Promise.all([showTask, runsTask]);
    } finally {
      this.detailLoading = false;
    }
  }

  private async triggerRunNow(): Promise<void> {
    const item = this.selectedItem;
    if (!item || !this.store.service || this.runningNow) {
      return;
    }
    this.runningNow = true;
    try {
      const run = await runAutomationNowOnHost(this.store.service.client(item.hostId), item.id);
      this.detailRuns = [run, ...this.detailRuns.filter((r: AutomationRunItem) => r.id !== run.id)];
      this.store.kits?.haptics.notify('success');
      showToastMessage(t('harmony.automations.runTriggered'), 1800, this.getUIContext());
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.runningNow = false;
    }
  }

  private confirmDeleteSelected(): void {
    const item = this.selectedItem;
    if (!item) {
      return;
    }
    showConfirmDialog({
      title: t('harmony.automations.deleteTitle'),
      message: item.name,
      confirmLabel: t('common.delete'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.runDeleteSelected();
      }
    }, this.getUIContext());
  }

  private async runDeleteSelected(): Promise<void> {
    const item = this.selectedItem;
    if (!item || !this.store.service || this.deleting) {
      return;
    }
    this.deleting = true;
    try {
      await deleteAutomationOnHost(this.store.service.client(item.hostId), item.id);
      this.items = this.items.filter(
        (entry: AutomationItem) => !(entry.hostId === item.hostId && entry.id === item.id)
      );
      this.detailSheetOpen = false;
      this.selectedItem = null;
      this.store.kits?.haptics.notify('success');
      showToastMessage(t('harmony.automations.deletedToast'), 1800, this.getUIContext());
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.deleting = false;
    }
  }

  private openCreateSheet(): void {
    const hosts = this.connectedHosts();
    if (hosts.length === 0) {
      showToastMessage(t('home.harmony.allOfflineReconnecting'), 1800, this.getUIContext());
      return;
    }
    this.editingItem = null;
    this.editorHostId = hosts[0].id;
    this.draftName = '';
    this.draftPrompt = '';
    this.draftAgentId = 'claude';
    this.draftRrule = '0 9 * * 1-5';
    this.draftTimezone = localTimeZoneName();
    this.draftBaseBranch = '';
    this.draftWorkspaceMode = 'new_per_run';
    this.draftWorkspaceId = '';
    this.draftSetupId = '';
    this.editorSheetOpen = true;
    void this.loadEditorTargets(this.editorHostId);
  }

  private openEditSheet(item: AutomationItem): void {
    this.detailSheetOpen = false;
    this.editingItem = item;
    this.editorHostId = item.hostId;
    this.draftName = item.name;
    this.draftPrompt = item.prompt;
    this.draftAgentId = item.agentId || 'claude';
    this.draftRrule = item.rrule || '0 9 * * 1-5';
    this.draftTimezone = item.timezone || localTimeZoneName();
    this.draftBaseBranch = item.baseBranch;
    this.draftWorkspaceMode = item.workspaceMode;
    this.draftWorkspaceId = item.workspaceId;
    this.draftSetupId = item.runContextSetupId;
    this.editorSheetOpen = true;
  }

  private async loadEditorTargets(hostId: string): Promise<void> {
    if (!this.store.service || !hostId) {
      return;
    }
    this.editorTargetsLoading = true;
    this.editorSetups = [];
    this.editorWorkspaces = [];
    this.editorSshTargets = [];
    try {
      const bundle = await loadAutomationTargets(this.store.service.client(hostId));
      this.editorSetups = bundle.setups;
      this.editorWorkspaces = bundle.workspaces;
      this.editorSshTargets = bundle.sshTargets;
      if (bundle.setups.length > 0) {
        this.draftSetupId = bundle.setups[0].id;
        if (bundle.setups[0].kind === 'folder') {
          this.draftWorkspaceMode = 'existing';
        }
        this.syncDefaultWorkspaceForSetup(bundle.setups[0]);
      }
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.editorTargetsLoading = false;
    }
  }

  private selectedSetup(): AutomationSetupOption | null {
    return this.editorSetups.find((s: AutomationSetupOption) => s.id === this.draftSetupId) ?? null;
  }

  private workspacesForSelectedSetup(): AutomationWorkspaceOption[] {
    const setup = this.selectedSetup();
    if (!setup) {
      return [];
    }
    return this.editorWorkspaces.filter((w: AutomationWorkspaceOption) => w.repoId === setup.repoId);
  }

  private syncDefaultWorkspaceForSetup(setup: AutomationSetupOption): void {
    const matching = this.editorWorkspaces.filter((w: AutomationWorkspaceOption) => w.repoId === setup.repoId);
    this.draftWorkspaceId = matching.length > 0 ? matching[0].worktreeId : '';
  }

  private canSubmitEditor(): boolean {
    if (this.draftSaving || !this.draftName.trim() || !this.draftPrompt.trim() || !this.draftRrule.trim()) {
      return false;
    }
    if (this.editingItem !== null) {
      return true;
    }
    const setup = this.selectedSetup();
    if (!setup) {
      return false;
    }
    if (this.draftWorkspaceMode === 'existing' && !this.draftWorkspaceId) {
      return false;
    }
    return true;
  }

  private async submitEditor(): Promise<void> {
    if (!this.store.service || !this.canSubmitEditor()) {
      return;
    }
    this.draftSaving = true;
    try {
      const host = this.store.hosts.find((h: PairedHost) => h.id === this.editorHostId);
      const hostName = host ? this.store.displayHostName(host.id, host.name) : this.editorHostId;
      const client = this.store.service.client(this.editorHostId);
      if (this.editingItem !== null) {
        const updated = await updateAutomationOnHost(client, this.editorHostId, hostName, this.editingItem.id, {
          name: this.draftName,
          prompt: this.draftPrompt,
          agentId: this.draftAgentId,
          rrule: this.draftRrule,
          timezone: this.draftTimezone,
          baseBranch: this.draftBaseBranch,
          reuseSession: this.editingItem.reuseSession,
          missedRunGraceMinutes: this.editingItem.missedRunGraceMinutes
        });
        this.replaceAutomation(updated);
        showToastMessage(t('harmony.automations.updatedToast'), 1800, this.getUIContext());
      } else {
        const setup = this.selectedSetup();
        if (!setup) {
          throw new Error(t('harmony.automations.selectProjectFirst'));
        }
        const created = await createAutomationOnHost(
          client,
          this.editorHostId,
          hostName,
          {
            name: this.draftName,
            prompt: this.draftPrompt,
            agentId: this.draftAgentId,
            setup: setup,
            workspaceMode: setup.kind === 'folder' ? 'existing' : this.draftWorkspaceMode,
            workspaceId: this.draftWorkspaceId,
            rrule: this.draftRrule,
            timezone: this.draftTimezone,
            baseBranch: this.draftBaseBranch,
            reuseSession: false,
            missedRunGraceMinutes: 720
          },
          this.editorSshTargets
        );
        this.items = [created, ...this.items];
        showToastMessage(t('harmony.automations.createdToast'), 1800, this.getUIContext());
      }
      this.store.kits?.haptics.notify('success');
      this.editorSheetOpen = false;
      this.editingItem = null;
    } catch (err) {
      showHarmonySnackBar(this.getUIContext(), (err as Error).message, true);
    } finally {
      this.draftSaving = false;
    }
  }

  @Builder
  private detailSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.selectedItem?.name ?? t('harmony.automations.defaultName'),
        cancelLabel: t('common.close'),
        actionLabel: this.selectedItem && !this.selectedItem.isBotOwned ? t('harmony.automations.edit') : '',
        actionEnabled: this.selectedItem !== null,
        onCancel: () => {
          this.detailSheetOpen = false;
        },
        onAction: () => {
          if (this.selectedItem) {
            this.openEditSheet(this.selectedItem);
          }
        }
      })

      if (this.selectedItem !== null) {
        Scroll() {
          Column({ space: OrcaSpacing.MD }) {
            OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardPadding: OrcaSpacing.MD }) {
              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  OrcaStatusPill({
                    label: this.selectedItem.enabled ? t('bots.automations.enabled') : t('bots.automations.paused'),
                    tone: this.selectedItem.enabled ? 'done' : 'muted'
                  })
                  OrcaStatusPill({
                    label: this.selectedItem.agentId,
                    tone: 'accent'
                  })
                  Blank()
                  Text(this.selectedItem.hostName)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .width('100%')

                Text(
                  `${formatAutomationScheduleSummary(this.selectedItem.rrule)}${this.selectedItem.timezone ? ` · ${this.selectedItem.timezone}` : ''}`
                )
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')

                if (this.selectedItem.nextRunAt > 0 && this.selectedItem.enabled) {
                  Text(t('harmony.automations.nextRunPrefix', { 'when': formatRelativeTime(this.selectedItem.nextRunAt) }))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_text_tertiary'))
                    .width('100%')
                }

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5)

                Text(this.selectedItem.prompt)
                  .fontSize($r('app.float.orca_body_size'))
                  .fontColor($r('app.color.orca_foreground'))
                  .width('100%')
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            Row({ space: OrcaSpacing.SM }) {
              Column() {
                OrcaPrimaryButton({
                  label: this.runningNow ? t('harmony.automations.running') : t('harmony.automations.runNow'),
                  leadingSymbol: $r('sys.symbol.play_fill'),
                  loading: this.runningNow,
                  isEnabled: !this.runningNow,
                  onTap: () => void this.triggerRunNow()
                })
              }
              .layoutWeight(1)

              OrcaIconButton({
                symbol: $r('sys.symbol.trash'),
                iconSize: OrcaIconSize.LG,
                buttonSize: OrcaTouch.ICON_BUTTON,
                glass: true,
                iconColor: $r('app.color.orca_destructive'),
                isEnabled: !this.deleting,
                a11yLabel: t('common.delete'),
                onTap: () => this.confirmDeleteSelected()
              })
            }
            .width('100%')

            SectionHeaderView({ title: t('harmony.automations.recentRuns'), countText: String(this.detailRuns.length) })

            if (this.detailLoading && this.detailRuns.length === 0) {
              OrcaSkeletonCard({ rowCount: 3, showAvatar: false })
            } else if (this.detailRuns.length === 0) {
              EmptyStateView({
                symbolIcon: $r('sys.symbol.clock'),
                title: t('harmony.automations.noRunsTitle'),
                subtitle: t('harmony.automations.noRunsSubtitle')
              })
            } else {
              Column({ space: OrcaSpacing.SM }) {
                ForEach(this.detailRuns, (run: AutomationRunItem) => {
                  OrcaGroupedCard({ cardRadius: OrcaRadius.SURFACE, cardPadding: OrcaSpacing.MD }) {
                    Column({ space: OrcaSpacing.XS }) {
                      Row({ space: OrcaSpacing.SM }) {
                        OrcaStatusPill({
                          label: run.status,
                          tone: runStatusTone(run.status)
                        })
                        Text(run.workspaceDisplayName || run.trigger || run.title)
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_foreground'))
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(formatRelativeTime(run.startedAt || run.createdAt))
                          .fontSize($r('app.float.orca_badge_size'))
                          .fontColor($r('app.color.orca_muted'))
                        if (run.outputContent) {
                          SymbolGlyph(
                            this.expandedRunId === run.id
                              ? $r('sys.symbol.chevron_up')
                              : $r('sys.symbol.chevron_down')
                          )
                            .fontSize(OrcaIconSize.SM)
                            .fontColor([$r('app.color.orca_text_tertiary')])
                        }
                      }
                      .width('100%')

                      if (run.error) {
                        Text(run.error)
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontColor($r('app.color.orca_destructive'))
                          .width('100%')
                      }

                      if (run.outputContent && this.expandedRunId !== run.id) {
                        Text(t('harmony.automations.tapToInspectOutput'))
                          .fontSize($r('app.float.orca_badge_size'))
                          .fontColor($r('app.color.orca_text_tertiary'))
                      }

                      if (run.outputContent && this.expandedRunId === run.id) {
                        Text(run.outputContent)
                          .fontSize($r('app.float.orca_codedense_size'))
                          .fontFamily(OrcaTypography.MONO_FAMILY)
                          .fontColor($r('app.color.orca_foreground'))
                          .width('100%')
                          .padding(OrcaSpacing.SM)
                          .borderRadius(OrcaRadius.CONTROL)
                          .backgroundColor($r('app.color.orca_chat_panel'))
                          .copyOption(CopyOptions.LocalDevice)
                          .transition(TransitionEffect.OPACITY.animation({ curve: OrcaMotion.SPRING_SNAPPY }))
                      }
                    }
                    .width('100%')
                    .alignItems(HorizontalAlign.Start)
                    .onClick(() => {
                      if (run.outputContent) {
                        systemKits.haptics.impact('selection');
                        try {
                          this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SNAPPY }, () => {
                            this.expandedRunId = this.expandedRunId === run.id ? '' : run.id;
                          });
                        } catch {
                          this.expandedRunId = this.expandedRunId === run.id ? '' : run.id;
                        }
                      }
                    })
                  }
                }, (run: AutomationRunItem) => `${run.id}:${this.expandedRunId === run.id ? 1 : 0}`)
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({
            left: OrcaSpacing.LG,
            right: OrcaSpacing.LG,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
          })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private editorSheet() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.editingItem ? t('harmony.automations.editAutomation') : t('harmony.automations.createTitle'),
        cancelLabel: t('common.cancel'),
        actionLabel: this.draftSaving ? t('harmony.automations.saving') : t('common.save'),
        actionEnabled: this.canSubmitEditor(),
        onCancel: () => {
          this.editorSheetOpen = false;
        },
        onAction: () => {
          void this.submitEditor();
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          if (this.editingItem === null && this.connectedHosts().length > 1) {
            Column({ space: OrcaSpacing.XS }) {
              Text(t('harmony.automations.computer'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
              Flex({
                wrap: FlexWrap.Wrap,
                space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
              }) {
                ForEach(this.connectedHosts(), (host: PairedHost) => {
                  OrcaFilterChip({
                    label: this.store.displayHostName(host.id, host.name),
                    selected: this.editorHostId === host.id,
                    onTap: () => {
                      if (this.editorHostId !== host.id) {
                        this.editorHostId = host.id;
                        void this.loadEditorTargets(host.id);
                      }
                    }
                  })
                }, (host: PairedHost) => host.id)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.editingItem === null) {
            Column({ space: OrcaSpacing.XS }) {
              Text(t('harmony.automations.project'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
              if (this.editorTargetsLoading) {
                OrcaSkeletonCard({ rowCount: 2, showAvatar: false })
              } else if (this.editorSetups.length === 0) {
                Text(t('harmony.automations.noProjects'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
              } else {
                Flex({
                  wrap: FlexWrap.Wrap,
                  space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
                }) {
                  ForEach(this.editorSetups, (setup: AutomationSetupOption) => {
                    OrcaFilterChip({
                      label: setup.displayName,
                      selected: this.draftSetupId === setup.id,
                      onTap: () => {
                        this.draftSetupId = setup.id;
                        if (setup.kind === 'folder') {
                          this.draftWorkspaceMode = 'existing';
                        }
                        this.syncDefaultWorkspaceForSetup(setup);
                      }
                    })
                  }, (setup: AutomationSetupOption) => setup.id)
                }
                .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            if (this.selectedSetup() !== null && this.selectedSetup()!.kind !== 'folder') {
              Row({ space: OrcaSpacing.SM }) {
                OrcaSecondaryButton({
                  label: t('harmony.automations.newWorktree'),
                  buttonHeight: 34,
                  isEnabled: true,
                  onTap: () => {
                    this.draftWorkspaceMode = 'new_per_run';
                  }
                })
                  .opacity(this.draftWorkspaceMode === 'new_per_run' ? 1 : 0.55)
                  .layoutWeight(1)

                OrcaSecondaryButton({
                  label: t('harmony.automations.existingWorkspace'),
                  buttonHeight: 34,
                  isEnabled: this.workspacesForSelectedSetup().length > 0,
                  onTap: () => {
                    this.draftWorkspaceMode = 'existing';
                    const list = this.workspacesForSelectedSetup();
                    if (!this.draftWorkspaceId && list.length > 0) {
                      this.draftWorkspaceId = list[0].worktreeId;
                    }
                  }
                })
                  .opacity(this.draftWorkspaceMode === 'existing' ? 1 : 0.55)
                  .layoutWeight(1)
              }
              .width('100%')
            }

            if (this.draftWorkspaceMode === 'existing' && this.workspacesForSelectedSetup().length > 0) {
              Flex({
                wrap: FlexWrap.Wrap,
                space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
              }) {
                ForEach(this.workspacesForSelectedSetup(), (ws: AutomationWorkspaceOption) => {
                  OrcaFilterChip({
                    label: ws.displayName,
                    selected: this.draftWorkspaceId === ws.worktreeId,
                    onTap: () => {
                      this.draftWorkspaceId = ws.worktreeId;
                    }
                  })
                }, (ws: AutomationWorkspaceOption) => ws.worktreeId)
              }
              .width('100%')
            }
          }

          Column({ space: OrcaSpacing.XS }) {
            Text(t('harmony.automations.name'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            OrcaTextField({
              value: this.draftName,
              placeholder: t('harmony.automations.namePlaceholder'),
              fieldHeight: OrcaTouch.ICON_BUTTON,
              onChange: (v: string) => {
                this.draftName = v;
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: OrcaSpacing.XS }) {
            Text(t('harmony.automations.agent'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
            }) {
              ForEach(AGENT_CHOICES, (agent: string) => {
                OrcaFilterChip({
                  label: agent,
                  selected: this.draftAgentId === agent,
                  onTap: () => {
                    this.draftAgentId = agent;
                  }
                })
              }, (agent: string) => agent)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: OrcaSpacing.XS }) {
            Text(t('harmony.automations.prompt'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            TextArea({
              text: this.draftPrompt,
              placeholder: t('harmony.automations.promptPlaceholder')
            })
              .width('100%')
              .constraintSize({ minHeight: 96, maxHeight: 180 })
              .fontSize($r('app.float.orca_field_size'))
              .fontColor($r('app.color.orca_foreground'))
              .placeholderColor($r('app.color.orca_muted'))
              .backgroundColor($r('app.color.orca_card'))
              .borderRadius(OrcaRadius.SURFACE)
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .padding(OrcaSpacing.MD)
              .onChange((v: string) => {
                this.draftPrompt = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: OrcaSpacing.XS }) {
            Text(t('harmony.automations.scheduleLabel'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
            }) {
              ForEach(SCHEDULE_PRESETS, (preset: SchedulePresetOption) => {
                OrcaFilterChip({
                  label: t(preset.labelKey),
                  selected: this.draftRrule === preset.rrule,
                  onTap: () => {
                    this.draftRrule = preset.rrule;
                  }
                })
              }, (preset: SchedulePresetOption) => preset.rrule)
            }
            .width('100%')
            OrcaTextField({
              value: this.draftRrule,
              placeholder: '0 9 * * 1-5',
              fieldHeight: OrcaTouch.ICON_BUTTON,
              monospace: true,
              onChange: (v: string) => {
                this.draftRrule = v;
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: OrcaSpacing.XS }) {
            Text(t('harmony.automations.baseBranch'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
            OrcaTextField({
              value: this.draftBaseBranch,
              placeholder: 'main',
              fieldHeight: OrcaTouch.ICON_BUTTON,
              monospace: true,
              onChange: (v: string) => {
                this.draftBaseBranch = v;
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
        })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private automationCardContent(item: AutomationItem) {
    Row({ space: OrcaSpacing.MD }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(item.enabled ? $r('sys.symbol.clock') : $r('sys.symbol.pause'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([
            runStatusTone(item.lastRunStatus) === 'destructive' && item.enabled
              ? $r('app.color.orca_destructive')
              : (item.enabled ? $r('app.color.orca_blue') : $r('app.color.orca_muted'))
          ])
      }
      .width(38)
      .height(38)
      .borderRadius(12)
      .backgroundColor(
        runStatusTone(item.lastRunStatus) === 'destructive' && item.enabled
          ? $r('app.color.orca_glow_destructive')
          : (item.enabled ? $r('app.color.orca_selected') : $r('app.color.orca_accent'))
      )

      Column({ space: 4 }) {
        Row({ space: OrcaSpacing.XS }) {
          Text(item.name)
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.lastRunStatus) {
            OrcaStatusPill({
              label: item.lastRunStatus,
              tone: runStatusTone(item.lastRunStatus)
            })
          }
        }
        .width('100%')

        Row({ space: OrcaSpacing.XS }) {
          OrcaStatusPill({
            label: item.agentId,
            tone: item.enabled ? 'accent' : 'muted'
          })
          Text(`${formatAutomationScheduleSummary(item.rrule)} · ${item.hostName}`)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (item.nextRunAt > 0 && item.enabled) {
          Text(t('harmony.automations.nextRunPrefix', { 'when': formatRelativeTime(item.nextRunAt) }))
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_blue'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else if (item.prompt) {
          Text(item.prompt)
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_text_tertiary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: item.enabled })
        .selectedColor($r('app.color.orca_blue'))
        .enabled(this.togglingKey !== `${item.hostId}:${item.id}`)
        .onChange((isOn: boolean) => {
          if (isOn !== item.enabled) {
            void this.toggleEnabled(item, isOn);
          }
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .opacity(item.enabled ? 1 : 0.72)
    .onClick(() => {
      systemKits.haptics.impact('selection');
      void this.openDetail(item);
    })
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      PageHeaderBar({
        title: t('harmony.automations.title'),
        subtitle: t('harmony.automations.countSubtitle', {
          'enabled': this.enabledCount(),
          'total': this.items.length
        }),
        frosted: true,
        onBack: () => this.onBack()
      })

      Column({ space: OrcaSpacing.SM }) {
        Row({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.SM }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_muted')])
            TextInput({
              text: this.searchQuery,
              placeholder: t('common.search')
            })
              .layoutWeight(1)
              .height(OrcaTouch.ICON_BUTTON)
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0 })
              .fontSize($r('app.float.orca_field_size'))
              .fontColor($r('app.color.orca_foreground'))
              .placeholderColor($r('app.color.orca_muted'))
              .onChange((v: string) => {
                this.searchQuery = v;
              })
            if (this.searchQuery.length > 0) {
              Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
                SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([$r('app.color.orca_muted')])
              }
              .width(24)
              .height(24)
              .padding(0)
              .backgroundColor(Color.Transparent)
              .responseRegion({ x: -10, y: -10, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.searchQuery = '';
              })
            }
          }
          .layoutWeight(1)
          .height(OrcaTouch.ICON_BUTTON)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.SM })
          .borderRadius(OrcaRadius.PILL)
          .alignItems(VerticalAlign.Center)
          .attributeModifier(orcaImmersiveSurface('bar', false, 'pill'))

          OrcaIconButton({
            symbol: $r('sys.symbol.plus'),
            iconSize: OrcaIconSize.LG,
            buttonSize: OrcaTouch.ICON_BUTTON,
            glass: true,
            active: this.connectedHosts().length > 0,
            isEnabled: this.connectedHosts().length > 0,
            a11yLabel: t('harmony.automations.newAutomation'),
            onTap: () => this.openCreateSheet()
          })
        }
        .width('100%')
        .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })

        if (this.items.length > 0) {
          Row({ space: OrcaSpacing.XSM }) {
            OrcaFilterChip({
              label: `${t('harmony.automations.filterAll')} (${this.items.length})`,
              selected: this.filterMode === 'all',
              onTap: () => {
                this.filterMode = 'all';
              }
            })
            OrcaFilterChip({
              label: `${t('harmony.automations.filterEnabled')} (${this.enabledCount()})`,
              selected: this.filterMode === 'enabled',
              onTap: () => {
                this.filterMode = 'enabled';
              }
            })
            OrcaFilterChip({
              label: `${t('harmony.automations.filterPaused')} (${this.items.length - this.enabledCount()})`,
              selected: this.filterMode === 'paused',
              onTap: () => {
                this.filterMode = 'paused';
              }
            })
          }
          .width('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        if (this.errorText) {
          Column() {
            OrcaInlineBanner({ message: this.errorText, tone: 'error' })
          }
          .width('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
        }

        Refresh({ refreshing: this.refreshing!! }) {
          if (this.loading && this.items.length === 0) {
            Scroll() {
              Column() {
                OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
              }
              .width('100%')
              .padding({
                left: horizontalInset(this.effectiveBreakpoint()),
                right: horizontalInset(this.effectiveBreakpoint()),
                top: OrcaSpacing.SM
              })
            }
            .width('100%')
            .height('100%')
          } else if (this.connectedHosts().length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  symbolIcon: $r('sys.symbol.clock'),
                  title: t('harmony.automations.noConnectedTitle'),
                  subtitle: t('harmony.automations.noConnectedSubtitle'),
                  actionLabel: t('home.harmony.retry'),
                  actionSymbol: $r('sys.symbol.arrow_clockwise'),
                  onAction: () => {
                    void this.store.refreshAllHosts().then(() => this.loadAllAutomations());
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else if (this.filteredItems().length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  symbolIcon: $r('sys.symbol.clock'),
                  title: this.items.length > 0
                    ? t('harmony.automations.noMatchesTitle')
                    : t('harmony.automations.noAutomationsTitle'),
                  subtitle: this.items.length > 0
                    ? t('harmony.automations.noMatchesSubtitle')
                    : t('harmony.automations.noAutomationsSubtitle'),
                  actionLabel: this.items.length > 0
                    ? t('harmony.automations.clearFilter')
                    : t('harmony.automations.newAutomation'),
                  actionSymbol: this.items.length > 0 ? $r('sys.symbol.xmark') : $r('sys.symbol.plus'),
                  onAction: () => {
                    if (this.items.length > 0) {
                      this.searchQuery = '';
                      this.filterMode = 'all';
                    } else {
                      this.openCreateSheet();
                    }
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            List({ space: OrcaSpacing.SM, scroller: this.listScroller }) {
              ForEach(this.filteredItems(), (item: AutomationItem) => {
                ListItem() {
                  Column() {
                    this.automationCardContent(item)
                  }
                  .width('100%')
                  .padding(OrcaSpacing.MD)
                  .borderRadius(OrcaRadius.CARD)
                  .backgroundColor($r('app.color.orca_card'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .attributeModifier(
                    automationGlowTone(item) !== 'none'
                      ? orcaStatusGlow(automationGlowTone(item))
                      : orcaPointLight('card')
                  )
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.985 })
                  .hoverEffect(HoverEffect.Highlight)
                  .transition(TransitionEffect.OPACITY.animation({ curve: OrcaMotion.SPRING_SNAPPY }))
                }
              }, (item: AutomationItem) => `${item.hostId}:${item.id}:${item.enabled ? 1 : 0}:${item.lastRunStatus}:${this.toggleRevision}`)
            }
            .width('100%')
            .height('100%')
            .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
            .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
            .fadingEdge(true)
            .edgeEffect(EdgeEffect.Spring)
            .padding({
              left: horizontalInset(this.effectiveBreakpoint()),
              right: horizontalInset(this.effectiveBreakpoint()),
              top: OrcaSpacing.XS,
              bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.LG)
            })
          }
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          void this.loadAllAutomations();
        })
      }
      .layoutWeight(1)
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })

      Column().width(0).height(0)
        .bindSheet(
          this.editorSheetOpen!!,
          this.editorSheet(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
        )
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet(
      this.detailSheetOpen!!,
      this.detailSheet(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
    )
  }
}
