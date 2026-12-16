import { LengthMetrics } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { BotsFilterPreference } from '../../platform/contracts';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
import { OrcaFilterChip, OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import { filterSheetPadding, OrcaSheetHeader } from '../../ui/OrcaSheet';
import { OrcaSpacing } from '../../ui/OrcaTheme';

const BOTS_FILTER_IDS: BotsFilterPreference[] = ['all', 'needs-you', 'active', 'paused'];

function botsFilterLabel(filter: BotsFilterPreference): string {
  if (filter === 'needs-you') {
    return t('home.botsFilter.needsYou');
  }
  if (filter === 'active') {
    return t('home.botsFilter.activeOnly');
  }
  if (filter === 'paused') {
    return t('home.botsFilter.pausedOnly');
  }
  return t('home.botsFilter.allBots');
}

@ComponentV2
export struct BotsFilterSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('agents.filterSheet.title'),
        cancelLabel: this.store.activeBotsFilterCount() > 0 ? t('home.harmony.reset') : '',
        actionLabel: t('home.harmony.done'),
        onCancel: () => {
          this.store.resetBotFilters();
        },
        onAction: () => {
          this.onClose();
        }
      })

      Column() {
        if (this.metrics.windowBreakpoint === 'sm') {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) } }) {
            ForEach(BOTS_FILTER_IDS, (filterId: BotsFilterPreference) => {
              OrcaFilterChip({
                label: botsFilterLabel(filterId),
                selected: this.store.botsFilter === filterId,
                onTap: () => {
                  this.store.setBotsFilter(filterId);
                }
              })
            }, (filterId: BotsFilterPreference) => `bot-filter:${filterId}`)
          }
          .width('100%')
        } else {
          OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
            ForEach(BOTS_FILTER_IDS, (filterId: BotsFilterPreference, idx: number) => {
              OrcaSelectRow({
                title: botsFilterLabel(filterId),
                selected: this.store.botsFilter === filterId,
                grouped: true,
                showDivider: idx < BOTS_FILTER_IDS.length - 1,
                onTap: () => {
                  this.store.setBotsFilter(filterId);
                }
              })
            }, (filterId: BotsFilterPreference) => `bot-filter:${filterId}`)
          }
        }
      }
      .width('100%')
      .padding(filterSheetPadding(this.metrics))
    }
    .width('100%')
  }
}
