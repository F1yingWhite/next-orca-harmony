import { HarmonyI18nKey, t } from '../../i18n/harmony-i18n';
import { FeedFilterPreference } from '../../platform/contracts';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import { filterSheetPadding, OrcaSheetHeader } from '../../ui/OrcaSheet';

interface FeedFilterOption {
  id: FeedFilterPreference;
  labelKey: HarmonyI18nKey;
  descKey: HarmonyI18nKey;
}

const FEED_FILTER_OPTIONS: FeedFilterOption[] = [
  {
    id: 'all',
    labelKey: 'home.feed.allActivity',
    descKey: 'home.feed.allActivityDesc'
  },
  {
    id: 'needs-you',
    labelKey: 'home.feed.needsYourAction',
    descKey: 'home.feed.needsYourActionDesc'
  },
  {
    id: 'running',
    labelKey: 'home.feed.running',
    descKey: 'home.feed.runningDesc'
  }
];

@ComponentV2
export struct FeedFilterSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Event onClose: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  build() {
    Column() {
      OrcaSheetHeader({
        title: t('agents.filterSheet.title'),
        cancelLabel: this.store.feedFilterState.filter !== 'all' ? t('home.harmony.reset') : '',
        actionLabel: t('home.harmony.done'),
        onCancel: () => {
          this.store.resetFeedFilters();
        },
        onAction: () => {
          this.onClose();
        }
      })

      Column() {
        OrcaGroupedCard({ cardColor: $r('app.color.orca_sheet_group') }) {
          ForEach(FEED_FILTER_OPTIONS, (option: FeedFilterOption, idx: number) => {
            OrcaSelectRow({
              title: t(option.labelKey),
              subtitle: t(option.descKey),
              selected: this.store.feedFilterState.filter === option.id,
              grouped: true,
              showDivider: idx < FEED_FILTER_OPTIONS.length - 1,
              onTap: () => {
                this.store.setFeedFilter(option.id);
              }
            })
          }, (option: FeedFilterOption) => `feed-filter:${option.id}`)
        }
      }
      .width('100%')
      .padding(filterSheetPadding(this.metrics))
    }
    .width('100%')
  }
}
