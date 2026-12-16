import { uniformTypeDescriptor } from '@kit.ArkData';
import { harmonyShare, systemShare } from '@kit.ShareKit';
import { getHarmonyLocale, t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import {
  APP_BUNDLE_NAME,
  APP_VERSION,
  APP_VERSION_CODE,
  HARMONY_API_VERSION,
  MOBILE_PROTOCOL,
  ORCA_BASELINE
} from '../../protocol/build-info';
import {
  RELEASE_NOTES_EN,
  RELEASE_NOTES_VERSION,
  RELEASE_NOTES_ZH
} from '../../protocol/release-notes.generated';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaSecondaryButton } from '../../ui/OrcaPrimitives';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection,
  SETTINGS_DIVIDER_INSET_ICON
} from '../../ui/OrcaSettingsShell';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import { SettingsRowItem } from '../../ui/SwipeRows';
import { getAboutLegalCopy, LegalDocumentKind } from '../legal/legal-content';
import { LegalDocumentSheet } from '../legal/LegalDocumentSheet';
import {
  OrcaRadius,
  OrcaShadow,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';

@ComponentV2
export struct AboutSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onOpenOnboarding: () => void = () => {};

  @Local private legalSheetOpen: boolean = false;
  @Local private legalDocKind: LegalDocumentKind = 'privacy';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private knockShareRegistered: boolean = false;
  private readonly knockShareHandler = (target: harmonyShare.SharableTarget): void => {
    try {
      const shareData = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.HYPERLINK,
        content: 'https://github.com/F1yingWhite/next-orca-harmony',
        title: 'PodPilot (HarmonyOS)',
        description: 'HarmonyOS companion for Orca — remote AI agents & terminals'
      });
      void target.share(shareData).catch(() => {});
    } catch {
      // Ignore knock-share failure on unsupported devices
    }
  };

  aboutToAppear(): void {
    if (!canIUse('SystemCapability.Collaboration.HarmonyShare')) {
      return;
    }
    try {
      harmonyShare.on('knockShare', this.knockShareHandler);
      this.knockShareRegistered = true;
    } catch {
      this.knockShareRegistered = false;
    }
  }

  aboutToDisappear(): void {
    if (!this.knockShareRegistered) {
      return;
    }
    this.knockShareRegistered = false;
    try {
      harmonyShare.off('knockShare', this.knockShareHandler);
    } catch {
      // Ignore cleanup failure
    }
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private summaryText(): string {
    const params = buildI18nParams('version', APP_VERSION, 'api', HARMONY_API_VERSION);
    params['protocol'] = MOBILE_PROTOCOL;
    return t('settings.harmony.about.summaryLine', params);
  }

  private whatsNewBody(): string {
    const locale = getHarmonyLocale().toLowerCase();
    const preferred = locale.startsWith('zh') ? RELEASE_NOTES_ZH : RELEASE_NOTES_EN;
    const text = preferred.trim() || RELEASE_NOTES_ZH.trim() || RELEASE_NOTES_EN.trim();
    return text.length > 0 ? text : t('settings.harmony.about.whatsNewEmpty');
  }

  private openLegalDocument(kind: LegalDocumentKind): void {
    this.legalDocKind = kind;
    this.legalSheetOpen = true;
  }

  @Builder
  private legalDocumentSheetBuilder() {
    LegalDocumentSheet({
      kind: this.legalDocKind,
      language: this.store.language,
      breakpoint: this.effectiveBreakpoint(),
      onClose: () => {
        this.legalSheetOpen = false;
      }
    })
  }

  build() {
    Column() {
      OrcaSettingsPage({
        title: t('settings.menuItems.about'),
        breakpoint: this.breakpoint,
        onBack: () => this.onBack()
      }) {
        OrcaSettingsSection({ cardPadding: OrcaSpacing.XL }) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Image($r('app.media.background'))
                .width(68)
                .height(68)
                .objectFit(ImageFit.Cover)
              Image($r('app.media.foreground'))
                .width(68)
                .height(68)
                .objectFit(ImageFit.Contain)
            }
            .width(68)
            .height(68)
            .borderRadius(OrcaRadius.SURFACE)
            .clip(true)
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .shadow(OrcaShadow.HAIRLINE)
            .margin({ bottom: OrcaSpacing.XS })

            Text(t('settings.harmony.about.appName'))
              .fontWeight(FontWeight.Bold)
              .fontSize($r('app.float.orca_pagetitle_size'))
              .fontColor($r('app.color.orca_foreground'))
            Text(t('settings.harmony.about.subtitle'))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .textAlign(TextAlign.Center)
            Text(this.summaryText())
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
            Text(t('settings.harmony.about.baseline', buildI18nParams('baseline', ORCA_BASELINE.slice(0, 8))))
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_text_tertiary'))

            Column() {
              OrcaSecondaryButton({
                label: t('settings.harmony.about.replayOnboarding'),
                fullWidth: false,
                buttonHeight: OrcaTouch.ICON_BUTTON,
                onTap: () => this.onOpenOnboarding()
              })
            }
            .margin({ top: OrcaSpacing.SM })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }

        OrcaSettingsSection({
          title: t('settings.harmony.about.versionDetails')
        }) {
          Row() {
            Text(t('settings.harmony.about.versionLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(t('settings.harmony.about.version', buildI18nParams('version', `${APP_VERSION} (${APP_VERSION_CODE})`)))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)

          OrcaSettingsDivider()

          Row() {
            Text(t('settings.harmony.about.sdkLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(`API ${HARMONY_API_VERSION}`)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)

          OrcaSettingsDivider()

          Row() {
            Text(t('settings.harmony.about.mobileProtocol'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(`v${MOBILE_PROTOCOL}`)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)

          OrcaSettingsDivider()

          Row({ space: OrcaSpacing.SM }) {
            Text(t('settings.harmony.about.bundleNameLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(APP_BUNDLE_NAME)
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .constraintSize({ maxWidth: '55%' })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)
        }

        OrcaSettingsSection({
          title: t('settings.harmony.about.whatsNewTitle', buildI18nParams('version', RELEASE_NOTES_VERSION || APP_VERSION)),
          cardPadding: OrcaSpacing.LG
        }) {
          Text(this.whatsNewBody())
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight(20)
            .fontColor($r('app.color.orca_foreground'))
            .width('100%')
        }

        OrcaSettingsSection({
          title: getAboutLegalCopy(this.store.language).sectionTitle
        }) {
          SettingsRowItem({
            title: getAboutLegalCopy(this.store.language).privacyTitle,
            subtitle: getAboutLegalCopy(this.store.language).privacySubtitle,
            leadingSymbol: $r('sys.symbol.checkmark_shield_fill'),
            leadingSymbolColor: $r('app.color.orca_blue'),
            grouped: true,
            onTap: () => this.openLegalDocument('privacy')
          })

          OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })

          SettingsRowItem({
            title: getAboutLegalCopy(this.store.language).termsTitle,
            subtitle: getAboutLegalCopy(this.store.language).termsSubtitle,
            leadingSymbol: $r('sys.symbol.doc_text'),
            leadingSymbolColor: $r('app.color.orca_foreground'),
            grouped: true,
            onTap: () => this.openLegalDocument('terms')
          })
        }

        OrcaSettingsSection({
          title: t('settings.harmony.about.projectInfo'),
          footer: t('settings.harmony.about.communityNotice')
        }) {
          Row({ space: OrcaSpacing.SM }) {
            Text(t('settings.harmony.about.repositoryLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text('F1yingWhite/next-orca-harmony')
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .constraintSize({ maxWidth: '55%' })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)

          OrcaSettingsDivider()

          Row() {
            Text(t('settings.harmony.about.licenseLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text('MIT License')
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)

          OrcaSettingsDivider()

          Row() {
            Text(t('settings.harmony.about.upstreamLabel'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text('stablyai/orca')
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
          .accessibilityGroup(true)
        }
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet(
      this.legalSheetOpen!!,
      this.legalDocumentSheetBuilder(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE, () => {
        this.legalSheetOpen = false;
      })
    )
  }
}
