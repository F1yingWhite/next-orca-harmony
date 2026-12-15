import { tDynamic } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import {
  VoiceDictationModePreference,
  VoiceTranscribeOnPreference
} from '../../persistence/settings-store';
import { AppStore } from '../../state/AppStore';
import { OrcaSelectRow, OrcaToggleRow } from '../../ui/OrcaFormRows';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection
} from '../../ui/OrcaSettingsShell';

interface DictationModeOption {
  id: VoiceDictationModePreference;
  labelKey: string;
  labelFallback: string;
  subtitleKey: string;
  subtitleFallback: string;
}

interface TranscribeOnOption {
  id: VoiceTranscribeOnPreference;
  labelKey: string;
  labelFallback: string;
  subtitleKey: string;
  subtitleFallback: string;
}

const DICTATION_MODES: DictationModeOption[] = [
  {
    id: 'auto',
    labelKey: 'settings.voiceSettingsScreen.autoMode',
    labelFallback: 'Auto',
    subtitleKey: 'settings.voiceSettingsScreen.autoModeHint',
    subtitleFallback: 'Tap to toggle, or hold to talk'
  },
  {
    id: 'toggle',
    labelKey: 'settings.voiceSettingsScreen.toggleMode',
    labelFallback: 'Toggle',
    subtitleKey: 'settings.voiceSettingsScreen.toggleModeHint',
    subtitleFallback: 'Tap to start, tap again to stop'
  },
  {
    id: 'hold',
    labelKey: 'settings.voiceSettingsScreen.holdMode',
    labelFallback: 'Hold',
    subtitleKey: 'settings.voiceSettingsScreen.holdModeHint',
    subtitleFallback: 'Talk while you hold'
  }
];

const TRANSCRIBE_TARGETS: TranscribeOnOption[] = [
  {
    id: 'automatic',
    labelKey: 'settings.voiceTranscribeOn.automatic',
    labelFallback: 'Automatic',
    subtitleKey: '',
    subtitleFallback: ''
  },
  {
    id: 'phone',
    labelKey: 'settings.voiceTranscribeOn.phone',
    labelFallback: 'This phone',
    subtitleKey: 'settings.voiceTranscribeOn.phoneReady',
    subtitleFallback: 'Ready on this phone'
  },
  {
    id: 'computer',
    labelKey: 'settings.voiceTranscribeOn.computer',
    labelFallback: 'Computer',
    subtitleKey: '',
    subtitleFallback: ''
  }
];

@ComponentV2
export struct VoiceSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private isEnabled(): boolean {
    return this.store.settingsState.voiceDictationEnabled;
  }

  private currentMode(): VoiceDictationModePreference {
    return this.store.settingsState.voiceDictationMode;
  }

  private currentTranscribeOn(): VoiceTranscribeOnPreference {
    return this.store.settingsState.voiceTranscribeOn;
  }

  build() {
    OrcaSettingsPage({
      title: tDynamic('settings.voiceSettingsScreen.title', undefined, 'Voice'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: tDynamic('settings.voiceSettingsScreen.dictation', undefined, 'Dictation'),
        footer: this.isEnabled()
          ? undefined
          : tDynamic('settings.voiceSettingsScreen.dictationOffFooter', undefined, 'Turn on dictation to use the microphone button in chat and terminal.')
      }) {
        OrcaToggleRow({
          title: tDynamic('settings.voiceSettingsScreen.dictation', undefined, 'Dictation'),
          isOn: this.isEnabled(),
          grouped: true,
          showDivider: false,
          onChange: (enabled: boolean) => {
            this.store.settingsState.setVoiceDictationEnabled(enabled);
          }
        })
      }

      if (this.isEnabled()) {
        OrcaSettingsSection({
          title: tDynamic('settings.voiceSettingsScreen.mode', undefined, 'Mode')
        }) {
          Repeat(DICTATION_MODES)
            .each((modeWrap: RepeatItem<DictationModeOption>) => {
              Column() {
                OrcaSelectRow({
                  title: tDynamic(modeWrap.item.labelKey, undefined, modeWrap.item.labelFallback),
                  subtitle: tDynamic(modeWrap.item.subtitleKey, undefined, modeWrap.item.subtitleFallback),
                  selected: this.currentMode() === modeWrap.item.id,
                  grouped: true,
                  showDivider: false,
                  onTap: () => {
                    this.store.settingsState.setVoiceDictationMode(modeWrap.item.id);
                  }
                })
                if (modeWrap.index < DICTATION_MODES.length - 1) {
                  OrcaSettingsDivider()
                }
              }
              .width('100%')
            })
            .key((opt: DictationModeOption) => opt.id)
        }

        OrcaSettingsSection({
          title: tDynamic('settings.voiceTranscribeOn.heading', undefined, 'Transcribe on'),
          footer: tDynamic('settings.voiceTranscribeOn.footer', undefined, 'Automatic uses this phone when it can.')
        }) {
          Repeat(TRANSCRIBE_TARGETS)
            .each((targetWrap: RepeatItem<TranscribeOnOption>) => {
              Column() {
                OrcaSelectRow({
                  title: tDynamic(targetWrap.item.labelKey, undefined, targetWrap.item.labelFallback),
                  subtitle: targetWrap.item.subtitleKey
                    ? tDynamic(targetWrap.item.subtitleKey, undefined, targetWrap.item.subtitleFallback)
                    : '',
                  selected: this.currentTranscribeOn() === targetWrap.item.id,
                  grouped: true,
                  showDivider: false,
                  onTap: () => {
                    this.store.settingsState.setVoiceTranscribeOn(targetWrap.item.id);
                  }
                })
                if (targetWrap.index < TRANSCRIBE_TARGETS.length - 1) {
                  OrcaSettingsDivider()
                }
              }
              .width('100%')
            })
            .key((opt: TranscribeOnOption) => opt.id)
        }
      }
    }
  }
}
