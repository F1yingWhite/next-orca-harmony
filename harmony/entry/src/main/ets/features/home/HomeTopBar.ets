import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIconButton } from '../../ui/OrcaPrimitives';
import { OrcaIconSize, OrcaTouch } from '../../ui/OrcaTheme';
import { OrcaSearchHeader } from '../../ui/StatusViews';
import {
  HOME_TAB_BOTS,
  HOME_TAB_FEED,
  HOME_TAB_ME,
  HOME_TAB_USAGE
} from './HomeTabConfig';

@ComponentV2
export struct HomeTopBar {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param activeTab: number = 0;
  @Param title: string = '';
  @Param hostCount: number = 0;
  @Param connectedCount: number = 0;
  @Param showSidebarButton: boolean = false;
  @Param sidebarButtonOverlay: boolean = false;
  @Param sidebarActive: boolean = false;
  @Param searchTrigger: number = 0;
  @Event onOpenFilter: () => void = () => {};
  @Event onToggleSidebar: () => void = () => {};
  @Event onOpenPairSheet: () => void = () => {};
  @Event onSearchExpandedChange: (expanded: boolean) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();
  @Local private resetTrigger: number = 0;
  @Local private addDeviceBounce: number = 0;

  @Monitor('activeTab')
  onTabChanged(): void {
    this.resetTrigger++;
  }

  private supportsSearchAndFilter(): boolean {
    return this.hostCount > 0 && this.activeTab !== HOME_TAB_ME && this.activeTab !== HOME_TAB_USAGE;
  }

  private showAddDeviceAction(): boolean {
    return this.activeTab === HOME_TAB_ME && this.hostCount > 0;
  }

  private searchPlaceholder(): string {
    if (this.activeTab === HOME_TAB_FEED) {
      return t('home.harmony.searchFeed');
    }
    if (this.activeTab === HOME_TAB_BOTS) {
      return t('home.bots.search');
    }
    return t('agents.search.placeholder');
  }

  @Builder
  private trailingActions() {
    if (this.showAddDeviceAction()) {
      OrcaIconButton({
        symbol: $r('sys.symbol.plus'),
        iconSize: OrcaIconSize.XL,
        buttonSize: OrcaTouch.ICON_BUTTON,
        glass: true,
        bounceTrigger: this.addDeviceBounce,
        a11yLabel: t('hosts.tab.addDevice'),
        onTap: () => {
          this.addDeviceBounce++;
          this.onOpenPairSheet();
        }
      })
    }
  }

  build() {
    OrcaSearchHeader({
      title: this.title || this.store.tabLabel(this.activeTab),
      breakpoint: this.metrics.windowBreakpoint,
      searchQuery: this.store.getSearchQueryForTab(this.activeTab),
      searchPlaceholder: this.searchPlaceholder(),
      cancelLabel: t('common.cancel'),
      searchA11yLabel: t('home.harmony.search'),
      filterA11yLabel: t('agents.filterSheet.title'),
      showSearch: this.supportsSearchAndFilter(),
      showFilter: this.supportsSearchAndFilter(),
      filterCount: this.store.activeFilterCountForTab(this.activeTab),
      glassButtons: true,
      leftPaddingExtra: 0,
      showSidebarButton: this.showSidebarButton,
      sidebarButtonOverlay: this.sidebarButtonOverlay,
      sidebarActive: this.sidebarActive,
      sidebarA11yLabel: t('home.harmony.toggleSidebar'),
      includeStatusBarInset: true,
      backgroundColorToken: Color.Transparent,
      searchInputIdPrefix: `orca_home_top_search_${this.activeTab}`,
      searchTrigger: this.searchTrigger,
      resetTrigger: this.resetTrigger,
      trailingSlot: () => {
        this.trailingActions();
      },
      onSearchChange: (q: string) => {
        this.store.setSearchQueryForTab(this.activeTab, q);
      },
      onSearchExpandedChange: (expanded: boolean) => this.onSearchExpandedChange(expanded),
      onOpenFilter: () => this.onOpenFilter(),
      onToggleSidebar: () => this.onToggleSidebar()
    })
  }
}
