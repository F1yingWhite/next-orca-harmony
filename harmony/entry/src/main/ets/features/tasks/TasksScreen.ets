import { LengthMetrics } from '@kit.ArkUI';
import { HarmonyI18nKey, I18nParams, t } from '../../i18n/harmony-i18n';
import {
  MOBILE_TASKS_CAPABILITY,
  TaskItemEntry,
  TaskSectionGroup
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import {
  GitHubTaskKind,
  GitHubTaskPreset,
  GitLabTaskFilter,
  GitLabTaskView,
  JiraTaskFilter,
  LinearTaskFilter,
  LinearTaskGroupBy,
  TasksProvider
} from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { BasicDataSource } from '../../state/DataSource';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { showHarmonySnackBar } from '../../ui/Feedback';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaInlineBanner, OrcaLoadingBanner } from '../../ui/OrcaFormRows';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaSecondaryButton,
  OrcaSkeletonCard
} from '../../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  chunkGridRows,
  emptyGridSlotIndices,
  floatingTabBottomClearance,
  gridLanes,
  horizontalInset,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import {
  EmptyStateView,
  OrcaSearchHeader,
  PageHeaderBar,
  SectionHeaderView
} from '../../ui/StatusViews';
import { TaskDetailSheet } from './TaskDetailSheet';
import { TaskRowCard, taskProviderLabel } from './TaskRowCard';
import { TasksFilterSheet } from './TasksFilterSheet';

const DEFAULT_PROVIDERS: TasksProvider[] = ['github', 'gitlab', 'linear', 'jira'];

const GITHUB_PRESET_KEYS: Record<string, HarmonyI18nKey> = {
  'issues': 'tasks.harmony.presets.issues',
  'my_issues': 'tasks.harmony.presets.myIssues',
  'prs': 'tasks.harmony.presets.prs',
  'my_prs': 'tasks.harmony.presets.myPrs',
  'review_requested': 'tasks.harmony.presets.reviewRequested'
};

@ComponentV2
export struct TasksScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param embeddedInTab: boolean = false;
  @Param routeHostId: string = '';
  @Event onBack: () => void = () => {};

  private readonly taskSource: BasicDataSource<TaskItemEntry> = new BasicDataSource<TaskItemEntry>();
  private readonly taskRowSource: BasicDataSource<TaskItemEntry[]> = new BasicDataSource<TaskItemEntry[]>();
  private readonly listScroller: Scroller = new Scroller();

  @Local private refreshing: boolean = false;
  @Local private filterSheetOpen: boolean = false;
  @Local private detailOpen: boolean = false;
  @Local private selectedTask: TaskItemEntry | null = null;
  @Local private searchResetTrigger: number = 0;
  @Local private localWidthVp: number = 0;
  private lastAutoHydratedHost: string = '';
  private lastSnackError: string = '';
  private uiAttached: boolean = false;

  @Computed
  private get connectedHostsList(): PairedHost[] {
    return this.store.hosts.filter(
      (host: PairedHost) => this.store.connectedIds.includes(host.id)
    );
  }

  @Computed
  private get provider(): TasksProvider {
    return this.store.tasksFilterState.provider;
  }

  @Computed
  private get visibleProviders(): TasksProvider[] {
    const hydration = this.store.taskHydration;
    if (hydration && hydration.visibleProviders.length > 0) {
      const next: TasksProvider[] = [];
      for (const p of hydration.visibleProviders) {
        const cast = p as TasksProvider;
        if (!next.includes(cast)) {
          next.push(cast);
        }
      }
      if (!next.includes(this.provider)) {
        next.push(this.provider);
      }
      return next;
    }
    return DEFAULT_PROVIDERS;
  }

  @Computed
  private get activeFilterCount(): number {
    return this.store.activeTasksFilterCount();
  }

  @Computed
  private get filteredTaskItems(): TaskItemEntry[] {
    return this.store.taskItems;
  }

  @Computed
  private get storeSearchQuery(): string {
    return this.store.tasksFilterState.searchQuery;
  }

  @Computed
  private get trackedTasksError(): string {
    return this.store.tasksError;
  }

  @Computed
  private get trackedConnectedHostIds(): string {
    return this.connectedHostsList.map((h: PairedHost) => h.id).join(',');
  }

  @Computed
  private get currentTaskLanes(): number {
    return this.taskLanes();
  }

  private syncTaskSources(): void {
    const items = this.filteredTaskItems;
    const lanes = this.currentTaskLanes;
    this.taskSource.setItems(items);
    this.taskRowSource.setItems(lanes > 1 ? chunkGridRows(items, lanes) : []);
  }

  aboutToAppear(): void {
    this.uiAttached = true;
    this.syncTaskSources();
    if (this.routeHostId && this.store.taskHost !== this.routeHostId) {
      void this.store.loadTasks(this.routeHostId, false);
    }
    this.ensureHydrated();
  }

  aboutToDisappear(): void {
    this.uiAttached = false;
  }

  @Monitor('filteredTaskItems', 'rev', 'currentTaskLanes')
  private onTaskItemsChanged(): void {
    this.syncTaskSources();
  }

  @Monitor('storeSearchQuery')
  private onStoreSearchQueryChanged(monitor: IMonitor): void {
    const val = monitor.value<string>();
    if (val && val.before !== '' && val.now === '') {
      this.searchResetTrigger++;
    }
  }

  @Monitor('trackedTasksError')
  private onTasksErrorChanged(): void {
    const tasksError = this.trackedTasksError;
    if (this.uiAttached && tasksError && this.filteredTaskItems.length > 0 && tasksError !== this.lastSnackError) {
      this.lastSnackError = tasksError;
      try {
        showHarmonySnackBar(
          this.getUIContext(),
          tasksError,
          true,
          t('common.retry'),
          () => {
            void this.store.loadTasksForCurrentFilter(true);
          }
        );
      } catch {
        // Ignore if UIContext is unavailable
      }
    } else if (!tasksError) {
      this.lastSnackError = '';
    }
  }

  @Monitor('trackedConnectedHostIds')
  private onConnectedHostsChanged(): void {
    this.ensureHydrated();
  }

  private effectiveBreakpoint(): BreakpointType {
    return getWindowMetrics().windowBreakpoint;
  }

  private ensureHydrated(): void {
    if (this.connectedHostsList.length === 0) {
      return;
    }
    const preferredHost = this.store.taskHost
      || (this.connectedHostsList.some((h: PairedHost) => h.id === this.store.catalogHost)
        ? this.store.catalogHost
        : '')
      || this.connectedHostsList[0]?.id
      || '';
    if (!preferredHost) {
      return;
    }
    const needsHydration = !this.store.taskHost || !this.store.taskHydration;
    if (needsHydration && !this.store.tasksLoading && this.lastAutoHydratedHost !== preferredHost) {
      this.lastAutoHydratedHost = preferredHost;
      void this.store.hydrateTasksForHost(preferredHost);
    }
  }

  private currentHostName(): string {
    const found = this.store.hosts.find((h: PairedHost) => h.id === this.store.taskHost);
    return found?.name ?? this.connectedHostsList[0]?.name ?? '';
  }

  private repoScopeText(): string {
    if (this.store.tasksFilterState.githubRepoIds.length > 0) {
      const p: I18nParams = {};
      p['count'] = this.store.tasksFilterState.githubRepoIds.length;
      return t('tasks.harmony.summaryReposCount', p);
    }
    return t('tasks.harmony.summaryAllRepos');
  }

  private linearGroupByLabel(): string {
    const groupBy = this.store.tasksFilterState.linearGroupBy;
    if (groupBy === 'status') {
      return t('tasks.harmony.presets.groupStatus');
    }
    if (groupBy === 'assignee') {
      return t('tasks.harmony.presets.groupAssignee');
    }
    if (groupBy === 'priority') {
      return t('tasks.harmony.presets.groupPriority');
    }
    if (groupBy === 'team') {
      return t('tasks.harmony.presets.groupTeam');
    }
    return t('tasks.harmony.presets.groupNone');
  }

  private filterSummaryText(): string {
    const f = this.store.tasksFilterState;
    if (this.provider === 'github') {
      const presetKey = GITHUB_PRESET_KEYS[f.githubPreset];
      const presetText = presetKey ? t(presetKey) : f.githubKind;
      return `${presetText} · ${this.repoScopeText()}`;
    }
    if (this.provider === 'gitlab') {
      if (f.gitlabView === 'todos') {
        return t('tasks.harmony.presets.glTodos');
      }
      const viewText = f.gitlabView === 'mrs'
        ? t('tasks.harmony.presets.glMrs')
        : t('tasks.harmony.presets.glIssues');
      const stateText = f.gitlabFilter === 'merged'
        ? t('tasks.harmony.presets.merged')
        : f.gitlabFilter === 'closed'
          ? t('tasks.harmony.presets.closed')
          : f.gitlabFilter === 'all'
            ? t('tasks.harmony.presets.all')
            : t('tasks.harmony.presets.open');
      return `${viewText} · ${stateText} · ${this.repoScopeText()}`;
    }
    if (this.provider === 'linear') {
      const filterText = f.linearFilter === 'assigned'
        ? t('tasks.harmony.presets.linearMyIssues')
        : f.linearFilter === 'created'
          ? t('tasks.harmony.presets.linearCreated')
          : f.linearFilter === 'completed'
            ? t('tasks.harmony.presets.linearCompleted')
            : t('tasks.harmony.presets.linearAll');
      let groupText: string;
      if (f.linearGroupBy === 'none') {
        groupText = t('tasks.harmony.presets.groupFlat');
      } else {
        const gp: I18nParams = {};
        gp['group'] = this.linearGroupByLabel();
        groupText = t('tasks.harmony.summaryByGroup', gp);
      }
      return `${filterText} · ${groupText}`;
    }
    return f.jiraFilter === 'assigned'
      ? t('tasks.harmony.presets.jiraAssigned')
      : f.jiraFilter === 'reported'
        ? t('tasks.harmony.presets.jiraReported')
        : t('tasks.harmony.presets.jiraAll');
  }

  private unsupportedCapabilitySubtitle(): string {
    const p: I18nParams = {};
    p['capability'] = MOBILE_TASKS_CAPABILITY;
    return t('tasks.harmony.unsupportedSubtitle', p);
  }

  private isInSplitPane(): boolean {
    if (this.localWidthVp > 0) {
      return this.localWidthVp < 560;
    }
    const bp = this.effectiveBreakpoint();
    return this.embeddedInTab && (bp === 'lg' || bp === 'xl');
  }

  private taskLanes(): number {
    if (this.filteredTaskItems.length === 0) {
      return 1;
    }
    return gridLanes(this.effectiveBreakpoint(), this.isInSplitPane(), this.localWidthVp);
  }

  private shouldShowGroupedSections(): boolean {
    return this.provider === 'linear'
      && this.store.tasksFilterState.linearGroupBy !== 'none'
      && this.store.taskSections.length > 0;
  }

  private async handleRefresh(): Promise<void> {
    this.refreshing = true;
    try {
      const hostId = this.store.taskHost || this.connectedHostsList[0]?.id || '';
      if (hostId) {
        if (!this.store.taskHydration || this.store.taskHost !== hostId) {
          await this.store.hydrateTasksForHost(hostId);
        } else {
          await this.store.loadTasksForCurrentFilter(true);
        }
      }
    } finally {
      this.refreshing = false;
    }
  }

  private openTaskDetail(item: TaskItemEntry): void {
    systemKits.haptics.impact('selection');
    this.selectedTask = item;
    this.detailOpen = true;
    void this.store.loadTaskDetail(item);
  }

  @Builder
  private hostPickerLeadingSlot() {
    Select(this.connectedHostsList.map((host: PairedHost): SelectOption => ({ value: this.store.displayHostName(host.id, host.name) })))
      .selected(Math.max(0, this.connectedHostsList.findIndex((h: PairedHost) => h.id === this.store.taskHost)))
      .value(this.currentHostName())
      .layoutWeight((this.effectiveBreakpoint() === 'lg' || this.effectiveBreakpoint() === 'xl') ? 0 : 1)
      .constraintSize({ minWidth: 110, maxWidth: 180 })
      .attributeModifier(orcaPointLight('pill'))
      .onSelect((i: number) => {
        const host = this.connectedHostsList[i];
        if (host) {
          systemKits.haptics.impact('selection');
          void this.store.hydrateTasksForHost(host.id);
        }
      })
  }

  @Builder
  private standaloneHeader() {
    Column() {
      PageHeaderBar({
        title: t('tasks.harmony.title'),
        subtitle: this.currentHostName(),
        showBack: true,
        onBack: () => this.onBack()
      })

      if (this.connectedHostsList.length > 0) {
        OrcaSearchHeader({
          breakpoint: this.effectiveBreakpoint(),
          searchQuery: this.storeSearchQuery,
          searchPlaceholder: t('tasks.harmony.searchPlaceholder'),
          cancelLabel: t('common.cancel'),
          searchA11yLabel: t('tasks.harmony.searchPlaceholder'),
          filterA11yLabel: t('tasks.harmony.filterA11y'),
          showSearch: true,
          showFilter: true,
          filterCount: this.activeFilterCount,
          glassButtons: true,
          inlineSearchWidth: 0,
          searchInputIdPrefix: 'tasks_search_header',
          resetTrigger: this.searchResetTrigger,
          leadingSlot: () => {
            this.hostPickerLeadingSlot();
          },
          onSearchChange: (q: string) => {
            this.store.setTasksSearchQuery(q);
          },
          onSearchSubmit: (q: string) => {
            this.store.setTasksSearchQuery(q);
          },
          onOpenFilter: () => {
            this.filterSheetOpen = true;
          }
        })
      }
    }
    .width('100%')
  }

  @Builder
  private providerQuickStrip() {
    Column({ space: OrcaSpacing.SM }) {
      if (this.visibleProviders.length > 1) {
        Scroll() {
          Row({ space: OrcaSpacing.SM }) {
            ForEach(this.visibleProviders, (p: TasksProvider) => {
              OrcaFilterChip({
                label: taskProviderLabel(p),
                selected: this.provider === p,
                onTap: () => {
                  if (this.provider !== p) {
                    this.store.setTasksProvider(p);
                  }
                }
              })
            }, (p: TasksProvider) => `strip:${p}`)

            OrcaFilterChip({
              label: this.filterSummaryText(),
              selected: this.activeFilterCount > 0,
              leadingSymbol: $r('sys.symbol.slider_horizontal_2'),
              onTap: () => {
                this.filterSheetOpen = true;
              }
            })
          }
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            top: OrcaSpacing.XS,
            bottom: OrcaSpacing.XS
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .width('100%')
      } else {
        Scroll() {
          Row({ space: OrcaSpacing.SM }) {
            OrcaFilterChip({
              label: taskProviderLabel(this.provider),
              selected: true,
              onTap: () => {}
            })

            OrcaFilterChip({
              label: this.filterSummaryText(),
              selected: this.activeFilterCount > 0,
              leadingSymbol: $r('sys.symbol.slider_horizontal_2'),
              onTap: () => {
                this.filterSheetOpen = true;
              }
            })
          }
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            top: OrcaSpacing.XS,
            bottom: OrcaSpacing.XS
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .width('100%')
      }
    }
    .width('100%')
    .padding({ top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
  }

  @Builder
  private taskDetailSheetBuilder() {
    TaskDetailSheet({
      store: this.store,
      rev: this.rev,
      item: this.selectedTask,
      onClose: () => {
        this.detailOpen = false;
      }
    })
  }

  @Builder
  private filterSheetBuilder() {
    TasksFilterSheet({
      store: this.store,
      rev: this.rev,
      onClose: () => {
        this.filterSheetOpen = false;
      }
    })
  }

  build() {
    Column() {
      if (!this.embeddedInTab) {
        this.standaloneHeader()
      }

      if (this.connectedHostsList.length === 0) {
        Column() {
          EmptyStateView({
            title: t('tasks.harmony.noHostTitle'),
            subtitle: t('tasks.harmony.noHostSubtitle'),
            icon: $r('app.media.orca_laptop')
          })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (!this.store.tasksSupported) {
        Column() {
          EmptyStateView({
            title: t('tasks.harmony.unsupportedTitle'),
            subtitle: this.unsupportedCapabilitySubtitle(),
            icon: $r('app.media.orca_tasks'),
            actionLabel: t('common.retry'),
            onAction: () => {
              if (this.store.taskHost) {
                void this.store.hydrateTasksForHost(this.store.taskHost);
              }
            }
          })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        this.providerQuickStrip()

        if (this.store.tasksNotice) {
          Column() {
            OrcaInlineBanner({
              message: this.store.tasksNotice,
              tone: 'warning',
              cardRadius: OrcaRadius.SURFACE
            })
          }
          .width('100%')
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            bottom: OrcaSpacing.XS
          })
        }

        if (this.store.tasksLoading && this.filteredTaskItems.length === 0) {
          Column({ space: OrcaSpacing.MD }) {
            OrcaSkeletonCard({ rowCount: 5, showAvatar: false })
          }
          .width('100%')
          .layoutWeight(1)
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            top: OrcaSpacing.SM
          })
        } else {
          Refresh({ refreshing: this.refreshing!! }) {
            if (this.store.tasksError && this.filteredTaskItems.length === 0) {
              List() {
                ListItem() {
                  EmptyStateView({
                    title: t('tasks.harmony.loadFailedTitle'),
                    subtitle: this.store.tasksError,
                    icon: $r('app.media.orca_tasks'),
                    actionLabel: t('common.retry'),
                    onAction: () => {
                      void this.store.loadTasksForCurrentFilter(true);
                    }
                  })
                }
              }
              .width('100%')
              .height('100%')
            } else if (this.filteredTaskItems.length === 0) {
              List() {
                ListItem() {
                  EmptyStateView({
                    title: t('tasks.harmony.emptyTitle'),
                    subtitle: this.storeSearchQuery.trim().length > 0
                      ? t('tasks.harmony.emptySearchSubtitle')
                      : t('tasks.harmony.emptyFilterSubtitle'),
                    icon: $r('app.media.orca_tasks'),
                    actionLabel: this.activeFilterCount > 0 || this.storeSearchQuery.trim().length > 0
                      ? t('tasks.harmony.resetFilters')
                      : t('common.refresh'),
                    onAction: () => {
                      if (this.activeFilterCount > 0 || this.storeSearchQuery.trim().length > 0) {
                        this.store.resetTasksFilters();
                      } else {
                        void this.store.loadTasksForCurrentFilter(true);
                      }
                    }
                  })
                }
              }
              .width('100%')
              .height('100%')
            } else if (this.shouldShowGroupedSections()) {
              List({ space: 0, scroller: this.listScroller }) {
                ForEach(this.store.taskSections, (section: TaskSectionGroup) => {
                  ListItem() {
                    SectionHeaderView({
                      title: section.label,
                      countText: `${section.items.length}`
                    })
                  }
                  ListItem() {
                    OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
                      ForEach(section.items, (item: TaskItemEntry, idx: number) => {
                        if (idx > 0) {
                          Divider()
                            .color($r('app.color.orca_border'))
                            .strokeWidth(0.5)
                            .margin({ left: 14 })
                        }
                        TaskRowCard({
                          item: item,
                          embedded: true,
                          onTap: () => this.openTaskDetail(item)
                        })
                      }, (item: TaskItemEntry) => item.key)
                    }
                  }
                }, (section: TaskSectionGroup) => `sec:${section.key}`)
              }
              .cachedCount(6)
              .chainAnimation(true)
              .fadingEdge(true)
              .width('100%')
              .height('100%')
              .padding({
                left: horizontalInset(this.effectiveBreakpoint()),
                right: horizontalInset(this.effectiveBreakpoint()),
                bottom: this.embeddedInTab
                  ? floatingTabBottomClearance(getWindowMetrics().navIndicatorHeightVp)
                  : safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.XL)
              })
              .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
              .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
              .edgeEffect(EdgeEffect.Spring)
            } else {
              List({ space: OrcaSpacing.SM, scroller: this.listScroller }) {
                if (this.currentTaskLanes <= 1) {
                  LazyForEach(this.taskSource, (item: TaskItemEntry) => {
                    ListItem() {
                      TaskRowCard({
                        item: item,
                        embedded: false,
                        onTap: () => this.openTaskDetail(item)
                      })
                    }
                  }, (item: TaskItemEntry) => item.key)
                } else {
                  LazyForEach(this.taskRowSource, (row: TaskItemEntry[]) => {
                    ListItem() {
                      Flex({
                        direction: FlexDirection.Row,
                        alignItems: ItemAlign.Stretch,
                        space: { main: LengthMetrics.vp(OrcaSpacing.MD) }
                      }) {
                        ForEach(row, (item: TaskItemEntry) => {
                          Column() {
                            TaskRowCard({
                              item: item,
                              bare: true
                            })
                          }
                          .layoutWeight(1)
                          .alignItems(HorizontalAlign.Start)
                          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 13, bottom: 13 })
                          .backgroundColor($r('app.color.orca_card'))
                          .borderRadius(OrcaRadius.CARD)
                          .border({ width: 0.5, color: $r('app.color.orca_border') })
                          .attributeModifier(orcaPointLight('card'))
                          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.985 })
                          .hoverEffect(HoverEffect.Highlight)
                          .accessibilityGroup(true)
                          .accessibilityText(item.title)
                          .onClick(() => this.openTaskDetail(item))
                        }, (item: TaskItemEntry) => item.key)

                        if (row.length < this.currentTaskLanes) {
                          ForEach(
                            emptyGridSlotIndices(this.currentTaskLanes - row.length),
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
                  }, (row: TaskItemEntry[]) => `${row.map((item: TaskItemEntry) => item.key).join('|')}:${this.currentTaskLanes}`)
                }

                if (this.store.tasksHasMore || this.store.tasksLoadingMore) {
                  ListItem() {
                    Row() {
                      if (this.store.tasksLoadingMore) {
                        OrcaLoadingBanner({
                          message: t('tasks.harmony.loadingMore'),
                          compact: true,
                          inline: true
                        })
                      } else {
                        OrcaSecondaryButton({
                          label: t('tasks.harmony.loadMore'),
                          fullWidth: false,
                          buttonHeight: OrcaTouch.COMPACT_CHIP,
                          onTap: () => {
                            void this.store.loadMoreTasks();
                          }
                        })
                      }
                    }
                    .width('100%')
                    .padding({ top: OrcaSpacing.SM, bottom: OrcaSpacing.LG })
                    .justifyContent(FlexAlign.Center)
                  }
                }
              }
              .cachedCount(6)
              .chainAnimation(true)
              .fadingEdge(true)
              .width('100%')
              .height('100%')
              .padding({
                left: horizontalInset(this.effectiveBreakpoint()),
                right: horizontalInset(this.effectiveBreakpoint()),
                top: OrcaSpacing.XS,
                bottom: this.embeddedInTab
                  ? floatingTabBottomClearance(getWindowMetrics().navIndicatorHeightVp)
                  : safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.XL)
              })
              .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
              .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), getWindowMetrics().is2in1))
              .edgeEffect(EdgeEffect.Spring)
              .onReachEnd(() => {
                if (this.store.tasksHasMore && !this.store.tasksLoadingMore && !this.store.tasksLoading) {
                  void this.store.loadMoreTasks();
                }
              })
            }
          }
          .layoutWeight(1)
          .width('100%')
          .onRefreshing(() => void this.handleRefresh())
        }
      }

      Column().width(0).height(0)
        .bindSheet(
          this.filterSheetOpen!!,
          this.filterSheetBuilder(),
          orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE, () => {
            this.filterSheetOpen = false;
          })
        )
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .onAreaChange((_old: Area, area: Area) => {
      const nextWidth = Number(area.width);
      if (nextWidth > 0 && nextWidth !== this.localWidthVp) {
        this.localWidthVp = nextWidth;
      }
    })
    .bindSheet(
      this.detailOpen!!,
      this.taskDetailSheetBuilder(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE, () => {
        this.detailOpen = false;
      })
    )
  }
}
