import { tDynamic } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { BrowserLinkModePreference } from '../../persistence/settings-store';
import { AppStore } from '../../state/AppStore';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection
} from '../../ui/OrcaSettingsShell';

interface LinkModeOption {
  id: BrowserLinkModePreference;
  labelKey: string;
  labelFallback: string;
  subtitleKey: string;
  subtitleFallback: string;
}

const LINK_MODE_OPTIONS: LinkModeOption[] = [
  {
    id: 'ask',
    labelKey: 'settings.browserSettingsScreen.askEachTime',
    labelFallback: 'Ask each time',
    subtitleKey: 'settings.browserSettingsScreen.askHint',
    subtitleFallback: 'Pick a browser or copy the link'
  },
  {
    id: 'orca-browser',
    labelKey: 'settings.browserSettingsScreen.desktopBrowser',
    labelFallback: 'Orca browser on desktop',
    subtitleKey: 'settings.browserSettingsScreen.desktopHint',
    subtitleFallback: 'Streamed from your computer'
  },
  {
    id: 'phone-browser',
    labelKey: 'settings.browserSettingsScreen.phoneBrowser',
    labelFallback: 'Phone browser',
    subtitleKey: 'settings.browserSettingsScreen.phoneHint',
    subtitleFallback: 'Open in your device browser'
  }
];

@ComponentV2
export struct BrowserSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private selectedMode(): BrowserLinkModePreference {
    return this.store.settingsState.browserLinkMode;
  }

  build() {
    OrcaSettingsPage({
      title: tDynamic('settings.browserSettingsScreen.title', undefined, 'Browser'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: tDynamic('settings.browserSettingsScreen.openLinks', undefined, 'Open links')
      }) {
        Repeat(LINK_MODE_OPTIONS)
          .each((optWrap: RepeatItem<LinkModeOption>) => {
            Column() {
              OrcaSelectRow({
                title: tDynamic(optWrap.item.labelKey, undefined, optWrap.item.labelFallback),
                subtitle: tDynamic(optWrap.item.subtitleKey, undefined, optWrap.item.subtitleFallback),
                selected: this.selectedMode() === optWrap.item.id,
                grouped: true,
                showDivider: false,
                onTap: () => {
                  this.store.settingsState.setBrowserLinkMode(optWrap.item.id);
                }
              })
              if (optWrap.index < LINK_MODE_OPTIONS.length - 1) {
                OrcaSettingsDivider()
              }
            }
            .width('100%')
          })
          .key((opt: LinkModeOption) => opt.id)
      }
    }
  }
}
