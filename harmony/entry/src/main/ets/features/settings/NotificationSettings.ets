import { common } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { HarmonyI18nKey, t, tDynamic } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { LiveViewSupportIssue } from '../../platform/contracts';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaInlineBanner, OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard, OrcaPrimaryButton, OrcaStatusPill } from '../../ui/OrcaPrimitives';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection,
  SETTINGS_DIVIDER_INSET_ICON
} from '../../ui/OrcaSettingsShell';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import { OrcaRadius, OrcaSpacing, OrcaTypography, safeBottomInset } from '../../ui/OrcaTheme';
import { SettingsRowItem } from '../../ui/SwipeRows';

const DESKTOP_GATEWAY_ENV_TEMPLATE: string = 'ORCA_PUSH_GATEWAY_URL=https://push.yourdomain.com';

interface SystemNotificationChannelState {
  notificationEnabled?: boolean;
  bannerEnabled?: boolean;
  lockScreenEnabled?: boolean;
  badgeNumberEnabled?: boolean;
}

@ComponentV2
export struct NotificationSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private pushNote: string = '';
  @Local private pushRegistered: boolean = false;
  @Local private systemSettingResult: SystemNotificationChannelState | null = null;
  @Local private liveViewSupported: boolean = false;
  @Local private liveViewSupportIssue: LiveViewSupportIssue = 'none';
  @Local private sendingTest: boolean = false;
  @Local private testResultMessage: string = '';
  @Local private testResultIsError: boolean = false;
  @Local private selfHostedGuideOpen: boolean = false;
  private unsubscribePushStatus: (() => void) | null = null;

  aboutToAppear(): void {
    this.liveViewSupported = this.store.liveViewSupported;
    this.liveViewSupportIssue = this.store.liveViewSupportIssue;
    this.refreshPushStatus();
    if (this.store.kits) {
      void this.refreshLiveViewSupport();
      this.unsubscribePushStatus = this.store.kits.push.subscribeStatusChange(() => {
        this.refreshPushStatus();
      });
    }
  }

  aboutToDisappear(): void {
    if (this.unsubscribePushStatus) {
      this.unsubscribePushStatus();
      this.unsubscribePushStatus = null;
    }
  }

  private refreshPushStatus(): void {
    if (this.store.kits) {
      this.pushNote = this.store.kits.push.getStatusNote();
      this.pushRegistered = this.store.kits.push.isRegistered();
    }
  }

  private async refreshLiveViewSupport(): Promise<void> {
    const supported = await this.store.refreshLiveViewSupport();
    this.liveViewSupported = supported;
    this.liveViewSupportIssue = this.store.liveViewSupportIssue;
  }

  private liveViewSubtitle(): string {
    if (this.liveViewSupported) {
      return t('settings.harmony.notifications.liveViewDescAvailable');
    }
    if (this.liveViewSupportIssue === 'no-entitlement') {
      return t('settings.harmony.notifications.liveViewNoEntitlementDesc');
    }
    return t('settings.harmony.notifications.liveViewSystemOffDesc');
  }

  private async sendTestNotification(): Promise<void> {
    if (this.sendingTest) {
      return;
    }
    this.sendingTest = true;
    this.testResultMessage = '';
    this.testResultIsError = false;
    try {
      if (!this.store.notificationsEnabled) {
        const msg = tDynamic(
          'settings.notificationDisplayTest.disabled',
          undefined,
          'Notifications are turned off in Orca. Enable notifications and try again.'
        );
        this.testResultMessage = msg;
        this.testResultIsError = true;
        showToastMessage(msg, 2400, this.getUIContext());
        return;
      }
      let systemEnabled = false;
      try {
        systemEnabled = await notificationManager.isNotificationEnabled();
      } catch {
        systemEnabled = false;
      }
      if (!systemEnabled) {
        const msg = tDynamic(
          'settings.notificationDisplayTest.osDisabled',
          undefined,
          'Notifications are turned off in system settings. Allow notifications and try again.'
        );
        this.testResultMessage = msg;
        this.testResultIsError = true;
        showToastMessage(msg, 2400, this.getUIContext());
        return;
      }

      const now = Date.now();
      const title = tDynamic('settings.notificationDisplayTest.localTitle', undefined, 'Test notification');
      const body = tDynamic(
        'settings.notificationDisplayTest.localBody',
        undefined,
        'Local notification test from this phone.'
      );
      if (this.store.service) {
        const targetHost: PairedHost = this.store.currentHost ?? this.store.hosts[0] ?? {
          id: 'local-test',
          name: 'PodPilot',
          endpoint: '',
          publicKeyB64: '',
          fingerprint: ''
        };
        const event: Record<string, Object> = {
          'type': 'notification',
          'source': 'plugin',
          'desktopAllowed': true,
          'desktopAway': true,
          'notificationSeq': now,
          'notificationEpoch': 'local-test',
          'notificationId': `local-test-${now}`,
          'title': title,
          'body': body
        };
        const published = await this.store.service.notifications.present(targetHost, event);
        if (!published) {
          throw new Error(
            tDynamic('settings.notificationDisplayTest.sendFailed', undefined, 'Could not send test notification.')
          );
        }
      } else {
        await notificationManager.publish({
          id: (now % 2147483646) + 1,
          notificationSlotType: this.store.notifySound
            ? notificationManager.SlotType.SOCIAL_COMMUNICATION
            : notificationManager.SlotType.SERVICE_INFORMATION,
          content: {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: {
              title: title,
              text: body,
              additionalText: 'PodPilot'
            }
          }
        });
      }
      const okMsg = tDynamic(
        'settings.notificationDisplayTest.localScheduled',
        buildI18nParams('reason', ''),
        'Local test scheduled. Check for the notification.'
      ).trim();
      this.testResultMessage = okMsg;
      this.testResultIsError = false;
      showToastMessage(okMsg, 2200, this.getUIContext());
    } catch (error) {
      const errMsg = (error as Error).message ||
        tDynamic('settings.notificationDisplayTest.sendFailed', undefined, 'Could not send test notification.');
      this.testResultMessage = errMsg;
      this.testResultIsError = true;
      showHarmonySnackBar(this.getUIContext(), errMsg, true);
    } finally {
      this.sendingTest = false;
    }
  }

  private async handleNotificationToggle(checked: boolean): Promise<void> {
    const actual = await this.store.setNotificationsEnabled(checked);
    if (checked && !actual) {
      showToastMessage(
        t('settings.harmony.notifications.permissionDenied'),
        2400,
        this.getUIContext()
      );
      return;
    }
    showToastMessage(
      actual
        ? t('settings.harmony.notifications.enabled')
        : t('settings.harmony.notifications.disabled'),
      1800,
      this.getUIContext()
    );
  }

  private openSystemNotificationSettings(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (deviceInfo.apiAvailable('26.0.0') && canIUse('SystemCapability.Notification.NotificationSettings')) {
      void this.openSystemNotificationSettingsApi26(ctx);
      return;
    }
    notificationManager.openNotificationSettings(ctx)
      .catch((error: Error) => {
        showHarmonySnackBar(this.getUIContext(), error.message, true);
      });
  }

  private async openSystemNotificationSettingsApi26(ctx: common.UIAbilityContext): Promise<void> {
    if (deviceInfo.apiAvailable('26.0.0')) {
      try {
        const res = await notificationManager.openNotificationSettingsWithResult(ctx);
        this.systemSettingResult = {
          notificationEnabled: res.notificationEnabled,
          bannerEnabled: res.bannerEnabled,
          lockScreenEnabled: res.lockScreenEnabled,
          badgeNumberEnabled: res.badgeNumberEnabled
        };
        if (res.notificationEnabled === false) {
          showToastMessage(
            t('settings.harmony.notifications.permissionDenied'),
            2400,
            this.getUIContext()
          );
        } else if (res.bannerEnabled === false || res.lockScreenEnabled === false) {
          showToastMessage(
            t('settings.harmony.notifications.channelsPartiallyDisabled'),
            2400,
            this.getUIContext()
          );
        }
      } catch (error) {
        showHarmonySnackBar(this.getUIContext(), (error as Error).message, true);
      }
    }
  }

  private channelStateLabel(labelKey: HarmonyI18nKey, enabled?: boolean): string {
    const state = enabled === false
      ? t('settings.harmony.menu.off')
      : t('settings.harmony.menu.on');
    return t('settings.harmony.notifications.channelState', buildI18nParams('label', t(labelKey), 'state', state));
  }

  private async copyDesktopEnvTemplate(): Promise<void> {
    const copied = this.store.kits
      ? await this.store.kits.pasteboard.copyText(DESKTOP_GATEWAY_ENV_TEMPLATE)
      : false;
    if (copied) {
      showToastMessage(
        t('settings.harmony.notifications.envCommandCopied'),
        2000,
        this.getUIContext()
      );
    }
  }

  @Builder
  private selfHostedGuideStep(title: string, body: string) {
    OrcaGroupedCard({
      cardRadius: OrcaRadius.CARD,
      cardPadding: OrcaSpacing.LG
    }) {
      Column({ space: OrcaSpacing.XS }) {
        Text(title)
          .fontSize($r('app.float.orca_rowtitle_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .width('100%')
        Text(body)
          .fontSize($r('app.float.orca_rowsubtitle_size'))
          .fontColor($r('app.color.orca_muted'))
          .lineHeight(20)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  private selfHostedGuideSheetBuilder() {
    Column() {
      OrcaSheetHeader({
        title: t('settings.harmony.notifications.selfHostedGuideTitle'),
        actionLabel: t('common.done'),
        onAction: () => {
          this.selfHostedGuideOpen = false;
        }
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          Column({ space: OrcaSpacing.XS }) {
            Text(t('settings.harmony.notifications.selfHostedPrivacyTitle'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .width('100%')
            Text(t('settings.harmony.notifications.selfHostedPrivacyBody'))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .lineHeight(20)
              .width('100%')
          }
          .width('100%')
          .padding(OrcaSpacing.LG)
          .borderRadius(OrcaRadius.CARD)
          .backgroundColor($r('app.color.orca_skill_token_bg'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })

          this.selfHostedGuideStep(
            t('settings.harmony.notifications.selfHostedStep1Title'),
            t('settings.harmony.notifications.selfHostedStep1Body')
          )
          this.selfHostedGuideStep(
            t('settings.harmony.notifications.selfHostedStep2Title'),
            t('settings.harmony.notifications.selfHostedStep2Body')
          )
          this.selfHostedGuideStep(
            t('settings.harmony.notifications.selfHostedStep3Title'),
            t('settings.harmony.notifications.selfHostedStep3Body')
          )

          Column({ space: OrcaSpacing.SM }) {
            Text(DESKTOP_GATEWAY_ENV_TEMPLATE)
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_foreground'))
              .width('100%')
              .padding(OrcaSpacing.MD)
              .borderRadius(OrcaRadius.CONTROL)
              .backgroundColor($r('app.color.orca_surface_raised'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .copyOption(CopyOptions.LocalDevice)

            OrcaPrimaryButton({
              label: t('settings.harmony.notifications.copyEnvCommand'),
              onTap: () => {
                void this.copyDesktopEnvTemplate();
              }
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.SM,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LGX)
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_sheet_surface'))
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.menuItems.notifications'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: t('settings.harmony.notifications.systemPermissions')
      }) {
        OrcaToggleRow({
          title: t('settings.harmony.notifications.enableNotifications'),
          subtitle: t('settings.harmony.notifications.localAlertsDesc'),
          isOn: this.store.notificationsEnabled,
          grouped: true,
          showDivider: false,
          onChange: (checked: boolean) => {
            void this.handleNotificationToggle(checked);
          }
        })
        OrcaSettingsDivider()

        SettingsRowItem({
          title: t('settings.harmony.notifications.systemTitle'),
          subtitle: t('settings.harmony.notifications.systemSubtitle'),
          leadingSymbol: $r('sys.symbol.bell_fill'),
          leadingSymbolColor: $r('app.color.orca_question'),
          grouped: true,
          onTap: () => this.openSystemNotificationSettings()
        })

        if (this.systemSettingResult !== null) {
          OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
          Column({ space: OrcaSpacing.SM }) {
            Flex({
              wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(OrcaSpacing.XS), cross: LengthMetrics.vp(OrcaSpacing.XS) }
            }) {
              OrcaStatusPill({
                label: this.channelStateLabel('settings.harmony.notifications.channelMaster', this.systemSettingResult.notificationEnabled),
                tone: this.systemSettingResult.notificationEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('settings.harmony.notifications.channelBanner', this.systemSettingResult.bannerEnabled),
                tone: this.systemSettingResult.bannerEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('settings.harmony.notifications.channelLockScreen', this.systemSettingResult.lockScreenEnabled),
                tone: this.systemSettingResult.lockScreenEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('settings.harmony.notifications.channelBadge', this.systemSettingResult.badgeNumberEnabled),
                tone: this.systemSettingResult.badgeNumberEnabled === false ? 'muted' : 'done'
              })
            }
            .width('100%')

            if (
              this.systemSettingResult.notificationEnabled === false ||
              this.systemSettingResult.bannerEnabled === false ||
              this.systemSettingResult.lockScreenEnabled === false
            ) {
              Text(t('settings.harmony.notifications.enableBannerLockScreenHint'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_question'))
                .width('100%')
            }
          }
          .width('100%')
          .padding({
            left: OrcaSpacing.LG,
            right: OrcaSpacing.LG,
            top: OrcaSpacing.SM,
            bottom: OrcaSpacing.MD
          })
        }
      }

      if (this.store.notificationsEnabled) {
        OrcaSettingsSection({
          title: t('settings.harmony.notifications.deliveryRules')
        }) {
          OrcaToggleRow({
            title: t('settings.harmony.notifications.onlyDesktopAway'),
            subtitle: t('settings.harmony.notifications.onlyDesktopAwayDesc'),
            isOn: this.store.notifyOnlyWhenDesktopAway,
            grouped: true,
            showDivider: false,
            onChange: (v: boolean) => this.store.setNotifyOnlyWhenDesktopAway(v)
          })
          OrcaSettingsDivider()
          OrcaToggleRow({
            title: t('settings.harmony.notifications.onlyNeedsInput'),
            subtitle: t('settings.harmony.notifications.onlyNeedsInputDesc'),
            isOn: this.store.notifyOnlyWhenAgentNeedsInput,
            grouped: true,
            showDivider: false,
            onChange: (v: boolean) => this.store.setNotifyOnlyWhenAgentNeedsInput(v)
          })
          OrcaSettingsDivider()
          OrcaToggleRow({
            title: t('settings.harmony.notifications.muteViewing'),
            subtitle: t('settings.harmony.notifications.muteViewingDesc'),
            isOn: this.store.notifySuppressWhileViewing,
            grouped: true,
            showDivider: false,
            onChange: (v: boolean) => this.store.setNotifySuppressWhileViewing(v)
          })
          OrcaSettingsDivider()
          OrcaToggleRow({
            title: t('settings.harmony.notifications.sound'),
            subtitle: t('settings.harmony.notifications.soundDesc'),
            isOn: this.store.notifySound,
            grouped: true,
            showDivider: false,
            onChange: (v: boolean) => this.store.setNotifySound(v)
          })
        }
      }

      OrcaSettingsSection({
        title: t('settings.harmony.notifications.pushAndLive'),
        footer: this.pushNote
      }) {
        OrcaToggleRow({
          title: t('settings.harmony.notifications.liveViewTitle'),
          subtitle: this.liveViewSubtitle(),
          isOn: this.store.liveViewEnabled,
          grouped: true,
          showDivider: false,
          onChange: (checked: boolean) => {
            this.store.setLiveViewEnabled(checked);
            void this.refreshLiveViewSupport();
            showToastMessage(
              checked
                ? t('settings.harmony.notifications.liveViewEnabled')
                : t('settings.harmony.notifications.liveViewDisabled'),
              1800,
              this.getUIContext()
            );
          }
        })
        if (this.store.liveViewEnabled && !this.liveViewSupported && this.liveViewSupportIssue !== 'no-entitlement') {
          OrcaSettingsDivider()
          SettingsRowItem({
            title: t('settings.harmony.notifications.liveViewOpenSystemSettings'),
            subtitle: t('settings.harmony.notifications.liveViewOpenSystemSettingsHint'),
            leadingSymbol: $r('sys.symbol.gearshape'),
            leadingSymbolColor: $r('app.color.orca_question'),
            grouped: true,
            onTap: () => this.openSystemNotificationSettings()
          })
        }
        OrcaSettingsDivider()
        Row({ space: OrcaSpacing.SM }) {
          Text('HarmonyOS Push Kit')
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .layoutWeight(1)
          OrcaStatusPill({
            label: this.pushRegistered
              ? t('settings.harmony.notifications.registered')
              : t('settings.harmony.notifications.localOnly'),
            tone: this.pushRegistered ? 'done' : 'muted'
          })
        }
        .width('100%')
        .constraintSize({ minHeight: 52 })
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
        .attributeModifier(orcaPointLight('row'))
        .accessibilityGroup(true)

        OrcaSettingsDivider()

        SettingsRowItem({
          title: t('settings.harmony.notifications.selfHostedGuideTitle'),
          subtitle: t('settings.harmony.notifications.selfHostedGuideSubtitle'),
          leadingSymbol: $r('sys.symbol.doc_text'),
          leadingSymbolColor: $r('app.color.orca_blue'),
          grouped: true,
          onTap: () => {
            this.selfHostedGuideOpen = true;
          }
        })
      }

      OrcaSettingsSection({
        title: tDynamic('settings.notificationDisplayTest.troubleReceivingAlerts', undefined, 'Having trouble receiving alerts?'),
        footer: tDynamic('settings.notificationDisplayTest.description', undefined, 'Send a local test notification to verify alert display on this device.')
      }) {
        SettingsRowItem({
          title: tDynamic('settings.notificationDisplayTest.sendButton', undefined, 'Send test notification'),
          trailingValue: this.sendingTest
            ? tDynamic('settings.notificationDisplayTest.sending', undefined, 'Sending…')
            : '',
          leadingSymbol: $r('sys.symbol.play_circle'),
          leadingSymbolColor: $r('app.color.orca_blue'),
          grouped: true,
          onTap: () => {
            void this.sendTestNotification();
          }
        })

        if (this.testResultMessage.length > 0) {
          OrcaSettingsDivider()
          Column() {
            OrcaInlineBanner({
              message: this.testResultMessage,
              tone: this.testResultIsError ? 'error' : 'success',
              cardRadius: OrcaRadius.CONTROL
            })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.SM, bottom: OrcaSpacing.MD })
        }
      }

      Column().width(0).height(0)
        .bindSheet(
          this.selfHostedGuideOpen!!,
          this.selfHostedGuideSheetBuilder(),
          orcaSheetOptions(this.breakpoint, SheetSize.LARGE)
        )
    }
  }
}
