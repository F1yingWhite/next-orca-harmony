import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { DEMO_MODE_AVAILABLE } from '../../protocol/build-info';
import { AppStore } from '../../state/AppStore';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaFilterChip, OrcaTextField } from '../../ui/OrcaPrimitives';
import { OrcaSettingsPage, OrcaSettingsSection } from '../../ui/OrcaSettingsShell';
import { OrcaIconSize, OrcaSpacing } from '../../ui/OrcaTheme';

@ComponentV2
export struct DemoModeSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private filterInput: string = '';

  @Computed
  get storeFilter(): string {
    return this.store.demoSessionFilter;
  }

  @Monitor('storeFilter')
  onStoreFilterChanged(): void {
    if (this.filterInput.trim() !== this.storeFilter) {
      this.filterInput = this.storeFilter;
    }
  }

  aboutToAppear(): void {
    if (!DEMO_MODE_AVAILABLE) {
      if (this.store.demoModeEnabled) {
        this.store.setDemoModeEnabled(false);
      }
      this.onBack();
      return;
    }
    this.filterInput = this.store.demoSessionFilter;
  }

  private applyFilter(value: string): void {
    if (!DEMO_MODE_AVAILABLE) {
      return;
    }
    this.filterInput = value;
    this.store.setDemoSessionFilter(value);
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.harmony.demoMode.title'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: t('settings.harmony.demoMode.sectionTitle'),
        footer: t('settings.harmony.demoMode.enableToggleDesc')
      }) {
        OrcaToggleRow({
          title: t('settings.harmony.demoMode.enableToggle'),
          isOn: DEMO_MODE_AVAILABLE && this.store.demoModeEnabled,
          grouped: true,
          showDivider: false,
          onChange: (enabled: boolean) => {
            if (!DEMO_MODE_AVAILABLE) {
              return;
            }
            this.store.setDemoModeEnabled(enabled);
          }
        })
      }

      OrcaSettingsSection({
        title: t('settings.harmony.demoMode.filterSection'),
        footer: t('settings.harmony.demoMode.filterDesc'),
        cardPadding: OrcaSpacing.LG
      }) {
        Column({ space: OrcaSpacing.MD }) {
          OrcaTextField({
            label: t('settings.harmony.demoMode.filterLabel'),
            value: this.filterInput,
            placeholder: t('settings.harmony.demoMode.filterPlaceholder'),
            showClearButton: true,
            onChange: (value: string) => {
              this.applyFilter(value);
            },
            onSubmit: () => {
              this.store.setDemoSessionFilter(this.filterInput);
            }
          })

          Row({ space: OrcaSpacing.SM }) {
            OrcaFilterChip({
              label: 'demo',
              selected: this.filterInput.trim().toLowerCase() === 'demo',
              onTap: () => {
                this.store.kits?.haptics.impact('selection');
                this.applyFilter('demo');
              }
            })
            if (this.filterInput.trim().length > 0) {
              OrcaFilterChip({
                label: t('settings.harmony.demoMode.clearFilter'),
                selected: false,
                onTap: () => {
                  this.store.kits?.haptics.impact('selection');
                  this.applyFilter('');
                }
              })
            }
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      OrcaSettingsSection({
        title: t('settings.harmony.demoMode.effectsSection'),
        cardPadding: OrcaSpacing.LG
      }) {
        Column({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.SM }) {
            SymbolGlyph($r('sys.symbol.eye_slash'))
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_blue')])
            Text(t('settings.harmony.demoMode.maskingHeadline'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(t('settings.harmony.demoMode.maskingBody'))
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight(19)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')

          Text(t('settings.harmony.demoMode.bannersBody'))
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight(19)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }
}
