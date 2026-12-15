import { t } from '../../i18n/harmony-i18n';
import {
  BreakpointType,
  ROUTE_SETTINGS_BROWSER,
  ROUTE_SETTINGS_CHAT,
  ROUTE_SETTINGS_VOICE
} from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { OrcaSettingsPage } from '../../ui/OrcaSettingsShell';
import { BrowserSettings } from './BrowserSettings';
import { ChatSettings } from './ChatSettings';
import { SettingsMenuSections } from './SettingsMenuSections';
import { VoiceSettings } from './VoiceSettings';

@ComponentV2
export struct SettingsScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onNavigate: (route: string) => void = () => {};

  @Local private inlineRoute: string = '';

  private handleSelectRoute(route: string): void {
    if (route === ROUTE_SETTINGS_CHAT || route === ROUTE_SETTINGS_VOICE || route === ROUTE_SETTINGS_BROWSER) {
      this.inlineRoute = route;
      return;
    }
    this.onNavigate(route);
  }

  build() {
    if (this.inlineRoute === ROUTE_SETTINGS_CHAT) {
      ChatSettings({
        store: this.store,
        rev: this.rev,
        breakpoint: this.breakpoint,
        onBack: () => {
          this.inlineRoute = '';
        }
      })
    } else if (this.inlineRoute === ROUTE_SETTINGS_VOICE) {
      VoiceSettings({
        store: this.store,
        rev: this.rev,
        breakpoint: this.breakpoint,
        onBack: () => {
          this.inlineRoute = '';
        }
      })
    } else if (this.inlineRoute === ROUTE_SETTINGS_BROWSER) {
      BrowserSettings({
        store: this.store,
        rev: this.rev,
        breakpoint: this.breakpoint,
        onBack: () => {
          this.inlineRoute = '';
        }
      })
    } else {
      OrcaSettingsPage({
        title: t('common.settings'),
        breakpoint: this.breakpoint,
        onBack: () => this.onBack()
      }) {
        SettingsMenuSections({
          store: this.store,
          rev: this.rev,
          showDevicesAndWorkspaces: false,
          onSelectRoute: (route: string) => this.handleSelectRoute(route)
        })
      }
    }
  }
}
