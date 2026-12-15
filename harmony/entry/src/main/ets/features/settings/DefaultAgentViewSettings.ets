import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { DefaultAgentViewPreference } from '../../persistence/settings-store';
import { AppStore } from '../../state/AppStore';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection
} from '../../ui/OrcaSettingsShell';

@ComponentV2
export struct DefaultAgentViewSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private selectedView(): DefaultAgentViewPreference {
    return this.store.settingsState.defaultAgentView;
  }

  private selectView(next: DefaultAgentViewPreference): void {
    if (this.selectedView() !== next) {
      this.store.settingsState.setDefaultAgentView(next);
    }
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.harmony.defaultAgentView.title'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        footer: t('settings.harmony.defaultAgentView.footer')
      }) {
        OrcaSelectRow({
          title: t('settings.harmony.defaultAgentView.chatTitle'),
          subtitle: t('settings.harmony.defaultAgentView.chatSubtitle'),
          leadingSymbol: OrcaIcons.CHAT,
          leadingSymbolColor: $r('app.color.orca_blue'),
          selected: this.selectedView() === 'chat',
          grouped: true,
          showDivider: false,
          onTap: () => this.selectView('chat')
        })
        OrcaSettingsDivider({ insetLeft: 60 })
        OrcaSelectRow({
          title: t('settings.harmony.defaultAgentView.tuiTitle'),
          subtitle: t('settings.harmony.defaultAgentView.tuiSubtitle'),
          leadingSymbol: OrcaIcons.TUI,
          leadingSymbolColor: $r('app.color.orca_foreground'),
          selected: this.selectedView() === 'terminal',
          grouped: true,
          showDivider: false,
          onTap: () => this.selectView('terminal')
        })
      }
    }
  }
}
