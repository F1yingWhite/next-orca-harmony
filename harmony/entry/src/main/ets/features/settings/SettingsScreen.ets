import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { OrcaSettingsPage } from '../../ui/OrcaSettingsShell';
import { SettingsMenuSections } from './SettingsMenuSections';

@ComponentV2
export struct SettingsScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onNavigate: (route: string) => void = () => {};

  build() {
    OrcaSettingsPage({
      title: t('common.settings'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      SettingsMenuSections({
        store: this.store,
        rev: this.rev,
        showDevicesAndWorkspaces: false,
        onSelectRoute: (route: string) => this.onNavigate(route)
      })
    }
  }
}
