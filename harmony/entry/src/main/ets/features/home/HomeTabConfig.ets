import { HarmonyI18nKey, t } from '../../i18n/harmony-i18n';

export interface HomeTabItem {
  index: number;
  id: string;
  icon?: Resource;
  selectedIcon?: Resource;
  symbolIcon?: Resource;
  symbolSelectedIcon?: Resource;
  labelKey: HarmonyI18nKey;
  hasSidebar: boolean;
  showFab: boolean;
}

export const HOME_TAB_FEED: number = 0;
export const HOME_TAB_BOTS: number = 1;
export const HOME_TAB_AGENTS: number = 2;
export const HOME_TAB_USAGE: number = 3;
export const HOME_TAB_ME: number = 4;

export const HOME_TABS: HomeTabItem[] = [
  {
    index: HOME_TAB_FEED,
    id: 'feed',
    icon: $r('app.media.tab_feed'),
    selectedIcon: $r('app.media.tab_feed_selected'),
    labelKey: 'home.tabs.feed',
    hasSidebar: false,
    showFab: false
  },
  {
    index: HOME_TAB_BOTS,
    id: 'bots',
    icon: $r('app.media.tab_bots'),
    selectedIcon: $r('app.media.tab_bots_selected'),
    labelKey: 'home.tabs.bots',
    hasSidebar: true,
    showFab: true
  },
  {
    index: HOME_TAB_AGENTS,
    id: 'agents',
    icon: $r('app.media.tab_agents'),
    selectedIcon: $r('app.media.tab_agents_selected'),
    labelKey: 'home.tabs.agents',
    hasSidebar: true,
    showFab: true
  },
  {
    index: HOME_TAB_USAGE,
    id: 'usage',
    symbolIcon: $r('sys.symbol.histogram'),
    symbolSelectedIcon: $r('sys.symbol.histogram_fill'),
    labelKey: 'home.tabs.usage',
    hasSidebar: false,
    showFab: false
  },
  {
    index: HOME_TAB_ME,
    id: 'me',
    symbolIcon: $r('sys.symbol.person'),
    symbolSelectedIcon: $r('sys.symbol.person_fill'),
    labelKey: 'home.tabs.me',
    hasSidebar: false,
    showFab: false
  }
];

export function getHomeTabConfig(index: number): HomeTabItem {
  const safe = Math.max(0, Math.min(HOME_TABS.length - 1, index));
  return HOME_TABS[safe];
}

export function homeTabLabel(index: number): string {
  return t(getHomeTabConfig(index).labelKey);
}
