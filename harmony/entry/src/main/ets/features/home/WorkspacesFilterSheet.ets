import { HarmonyI18nKey, t } from '../../i18n/harmony-i18n';
import { WorkspacesGroupBy } from '../../platform/contracts';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import { filterSheetPadding, OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';

interface GroupByOption {
  id: WorkspacesGroupBy;
  labelKey: HarmonyI18nKey;
  descKey: HarmonyI18nKey;
}

const GROUP_BY_OPTIONS: GroupByOption[] = [
  {
    id: 'desktop',
    labelKey: 'home.workspaces.byDevice',
    descKey: 'home.workspaces.byDeviceDesc'
  },
  {
    id: 'recent',
    labelKey: 'home.workspaces.recent',
    descKey: 'home.workspaces.recentDesc'
  }
];

@ComponentV2
export struct WorkspacesFilterSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  private hasCustomFilters(): boolean {
    const state = this.store.workspacesFilterState;
    return state.groupBy !== 'desktop' || state.onlyActive || state.hideFolders;
  }

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('home.workspaces.filterTitle'),
        cancelLabel: this.hasCustomFilters() ? t('home.harmony.reset') : '',
        actionLabel: t('home.harmony.done'),
        onCancel: () => {
          this.store.resetWorkspacesFilters();
        },
        onAction: () => {
          this.onClose();
        }
      })

      Scroll() {
        Column({ space: this.metrics.windowBreakpoint === 'sm' ? OrcaSpacing.SM : 14 }) {
          Text(t('home.workspaces.groupBy'))
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
            ForEach(GROUP_BY_OPTIONS, (opt: GroupByOption, idx: number) => {
              OrcaSelectRow({
                title: t(opt.labelKey),
                subtitle: t(opt.descKey),
                selected: this.store.workspacesFilterState.groupBy === opt.id,
                grouped: true,
                showDivider: idx < GROUP_BY_OPTIONS.length - 1,
                onTap: () => {
                  this.store.setWorkspacesGroupBy(opt.id);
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
        .padding(filterSheetPadding(this.metrics))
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
