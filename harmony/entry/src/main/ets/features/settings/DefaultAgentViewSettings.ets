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

  private isZh(): boolean {
    return this.store.language.toLowerCase().startsWith('zh');
  }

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
      title: this.isZh() ? '智能体默认视图' : 'Default Agent View',
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        footer: this.isZh()
          ? '打开智能体会话时默认进入所选视图，也可在会话顶部随时切换。'
          : 'Opens agent sessions in the selected view by default. You can switch anytime from the session header.'
      }) {
        OrcaSelectRow({
          title: this.isZh() ? '聊天界面' : 'Chat UI',
          subtitle: this.isZh()
            ? '阅读排版清晰的消息和代码。'
            : 'Read formatted messages and code.',
          leadingSymbol: OrcaIcons.CHAT,
          leadingSymbolColor: $r('app.color.orca_blue'),
          selected: this.selectedView() === 'chat',
          grouped: true,
          showDivider: false,
          onTap: () => this.selectView('chat')
        })
        OrcaSettingsDivider({ insetLeft: 60 })
        OrcaSelectRow({
          title: 'TUI',
          subtitle: this.isZh()
            ? '在终端中操控智能体。'
            : 'Control the agent in the terminal.',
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
