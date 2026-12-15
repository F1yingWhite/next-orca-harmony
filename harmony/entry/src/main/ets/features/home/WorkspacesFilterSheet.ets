import { t, tDynamic } from '../../i18n/harmony-i18n';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';

export type ExtendedWorkspacesGroupBy = 'desktop' | 'recent' | 'repo' | 'status';

@ObservedV2
export class WorkspacesGroupByStore {
  @Trace mode: ExtendedWorkspacesGroupBy = 'desktop';
}

export const workspacesGroupByStore: WorkspacesGroupByStore = new WorkspacesGroupByStore();

interface GroupByOption {
  id: ExtendedWorkspacesGroupBy;
  labelKey: string;
  labelFallback: string;
  descKey: string;
  descFallback: string;
}

const GROUP_BY_OPTIONS: GroupByOption[] = [
  {
    id: 'desktop',
    labelKey: 'home.workspaces.byDevice',
    labelFallback: 'By device',
    descKey: 'home.workspaces.byDeviceDesc',
    descFallback: 'Group workspaces under each paired desktop'
  },
  {
    id: 'recent',
    labelKey: 'home.workspaces.recent',
    labelFallback: 'Recent',
    descKey: 'home.workspaces.recentDesc',
    descFallback: 'Flat list sorted by latest activity'
  },
  {
    id: 'repo',
    labelKey: 'home.workspaces.byRepo',
    labelFallback: 'By repository',
    descKey: 'home.workspaces.byRepoDesc',
    descFallback: 'Group workspaces by repository or folder'
  },
  {
    id: 'status',
    labelKey: 'home.workspaces.byStatus',
    labelFallback: 'By status',
    descKey: 'home.workspaces.byStatusDesc',
    descFallback: 'Group by Needs you, Active, and Idle'
  }
];

@ComponentV2
export struct WorkspacesFilterSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  private activeGroupBy(): ExtendedWorkspacesGroupBy {
    const storeGroupBy = this.store.workspacesFilterState.groupBy;
    if (storeGroupBy === 'recent' && (workspacesGroupByStore.mode === 'repo' || workspacesGroupByStore.mode === 'status')) {
      return workspacesGroupByStore.mode;
    }
    return storeGroupBy;
  }

  private selectGroupBy(mode: ExtendedWorkspacesGroupBy): void {
    workspacesGroupByStore.mode = mode;
    if (mode === 'desktop' || mode === 'recent') {
      this.store.setWorkspacesGroupBy(mode);
    } else {
      this.store.setWorkspacesGroupBy('recent');
    }
  }

  private hasCustomFilters(): boolean {
    const state = this.store.workspacesFilterState;
    return this.activeGroupBy() !== 'desktop' || state.onlyActive || state.hideFolders;
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('home.workspaces.filterTitle'),
        cancelLabel: this.hasCustomFilters() ? t('home.harmony.reset') : '',
        actionLabel: t('home.harmony.done'),
        onCancel: () => {
          workspacesGroupByStore.mode = 'desktop';
          this.store.resetWorkspacesFilters();
        },
        onAction: () => {
          this.onClose();
        }
      })

      Scroll() {
        Column({ space: 14 }) {
          Text(t('home.workspaces.groupBy'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
            ForEach(GROUP_BY_OPTIONS, (opt: GroupByOption, idx: number) => {
              OrcaSelectRow({
                title: tDynamic(opt.labelKey, undefined, opt.labelFallback),
                subtitle: tDynamic(opt.descKey, undefined, opt.descFallback),
                selected: this.activeGroupBy() === opt.id,
                grouped: true,
                showDivider: idx < GROUP_BY_OPTIONS.length - 1,
                onTap: () => {
                  this.selectGroupBy(opt.id);
                }
              })
            }, (opt: GroupByOption) => opt.id)
          }

          Text(t('home.workspaces.display'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
            OrcaToggleRow({
              title: t('home.workspaces.activeOnly'),
              subtitle: t('home.workspaces.activeOnlyDesc'),
              isOn: this.store.workspacesFilterState.onlyActive,
              grouped: true,
              showDivider: true,
              onChange: (value: boolean) => {
                this.store.setWorkspacesOnlyActive(value);
              }
            })

            OrcaToggleRow({
              title: t('home.workspaces.hideFolders'),
              subtitle: t('home.workspaces.hideFoldersDesc'),
              isOn: this.store.workspacesFilterState.hideFolders,
              grouped: true,
              showDivider: false,
              onChange: (value: boolean) => {
                this.store.setWorkspacesHideFolders(value);
              }
            })
          }
        }
        .padding({
          left: OrcaSpacing.LGX,
          right: OrcaSpacing.LGX,
          top: OrcaSpacing.LG,
          bottom: safeBottomInset(this.metrics.navIndicatorHeightVp, OrcaSpacing.LGX)
        })
        .width('100%')
      }
      .align(Alignment.TopStart)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.metrics.windowBreakpoint, this.metrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
  }
}
