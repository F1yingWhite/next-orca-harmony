import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import {
  HARMONY_SUPPORTED_LOCALES,
  getHarmonyLocaleNativeName,
  resolveHarmonySystemLocale,
  t
} from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { setWindowStorageBoolean, WINDOW_STORAGE_KEYS } from '../../state/WindowStorageKeys';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection
} from '../../ui/OrcaSettingsShell';

function buildLocaleOptions(): string[] {
  const options: string[] = ['system'];
  for (let i = 0; i < HARMONY_SUPPORTED_LOCALES.length; i++) {
    options.push(HARMONY_SUPPORTED_LOCALES[i]);
  }
  return options;
}

const LANGUAGE_PICKER_OPTIONS: string[] = buildLocaleOptions();
const THEME_INDICES: number[] = [0, 1, 2];

@ComponentV2
export struct AppearanceSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private selectedThemeIndex(): number {
    return Math.max(0, Math.min(2, this.store.themeIndex));
  }

  private selectedLanguagePreference(): string {
    return this.store.languagePreference || 'system';
  }

  private languageOptionTitle(option: string): string {
    if (option === 'system') {
      const currentSystem = getHarmonyLocaleNativeName(resolveHarmonySystemLocale());
      return t('settings.appearance.language.systemWithCurrent', buildI18nParams('language', currentSystem));
    }
    return getHarmonyLocaleNativeName(option);
  }

  private syncSystemBarContrast(themeIndex: number): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const isDark = themeIndex === 2
        ? true
        : themeIndex === 1
          ? false
          : (ctx.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_DARK_MODE, isDark);
      if (this.windowMetrics.is2in1) {
        return;
      }
      const contentColor = isDark ? '#E5FFFFFF' : '#E5000000';
      void window.getLastWindow(ctx).then((win: window.Window) => {
        void win.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000',
          statusBarContentColor: contentColor,
          navigationBarContentColor: contentColor
        });
      }).catch(() => {});
    } catch {
      // EntryAbility.onConfigurationUpdate also syncs system bar contrast
    }
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.menuItems.appearance'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: t('settings.appearance.theme.heading')
      }) {
        Repeat(THEME_INDICES)
          .each((itemWrap: RepeatItem<number>) => {
            Column() {
              OrcaSelectRow({
                title: this.store.themeName(itemWrap.item),
                selected: this.selectedThemeIndex() === itemWrap.item,
                grouped: true,
                showDivider: false,
                onTap: () => {
                  this.store.setThemeIndex(itemWrap.item);
                  this.syncSystemBarContrast(itemWrap.item);
                }
              })
              if (itemWrap.index < THEME_INDICES.length - 1) {
                OrcaSettingsDivider()
              }
            }
            .width('100%')
          })
          .key((idx: number) => `theme:${idx}`)
      }

      OrcaSettingsSection({
        title: t('settings.appearance.language.heading'),
        footer: t('settings.appearance.language.footer')
      }) {
        Repeat(LANGUAGE_PICKER_OPTIONS)
          .each((optWrap: RepeatItem<string>) => {
            Column() {
              OrcaSelectRow({
                title: this.languageOptionTitle(optWrap.item),
                selected: this.selectedLanguagePreference() === optWrap.item,
                grouped: true,
                showDivider: false,
                onTap: () => {
                  void this.store.changeLanguage(optWrap.item);
                }
              })
              if (optWrap.index < LANGUAGE_PICKER_OPTIONS.length - 1) {
                OrcaSettingsDivider()
              }
            }
            .width('100%')
          })
          .key((option: string) => `lang:${option}`)
      }
    }
  }
}
