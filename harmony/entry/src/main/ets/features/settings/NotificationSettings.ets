import { common } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaStatusPill } from '../../ui/OrcaPrimitives';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection,
  SETTINGS_DIVIDER_INSET_ICON
} from '../../ui/OrcaSettingsShell';
import { OrcaSpacing } from '../../ui/OrcaTheme';
import { SettingsRowItem } from '../../ui/SwipeRows';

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
  @Local private systemSettingResult: SystemNotificationChannelState | null = null;

  aboutToAppear(): void {
    if (this.store.kits) {
      this.pushNote = this.store.kits.push.getStatusNote();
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

  private isZh(): boolean {
    return this.store.language.toLowerCase().startsWith('zh');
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
    if (!deviceInfo.apiAvailable('26.0.0')) {
      return;
    }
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
          this.isZh()
            ? '部分系统通知展示通道已关闭，可能收不到横幅或锁屏提醒。'
            : 'Some system alert channels are disabled; banner or lock-screen alerts may be hidden.',
          2400,
          this.getUIContext()
        );
      }
    } catch (error) {
      showHarmonySnackBar(this.getUIContext(), (error as Error).message, true);
    }
  }

  private channelStateLabel(nameZh: string, nameEn: string, enabled?: boolean): string {
    const label = this.isZh() ? nameZh : nameEn;
    const state = enabled === false
      ? (this.isZh() ? '已关闭' : 'Off')
      : (this.isZh() ? '已开启' : 'On');
    return `${label}: ${state}`;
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
                label: this.channelStateLabel('总开关', 'Master', this.systemSettingResult.notificationEnabled),
                tone: this.systemSettingResult.notificationEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('横幅', 'Banner', this.systemSettingResult.bannerEnabled),
                tone: this.systemSettingResult.bannerEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('锁屏', 'Lock screen', this.systemSettingResult.lockScreenEnabled),
                tone: this.systemSettingResult.lockScreenEnabled === false ? 'question' : 'done'
              })
              OrcaStatusPill({
                label: this.channelStateLabel('角标', 'Badge', this.systemSettingResult.badgeNumberEnabled),
                tone: this.systemSettingResult.badgeNumberEnabled === false ? 'muted' : 'done'
              })
            }
            .width('100%')

            if (
              this.systemSettingResult.notificationEnabled === false ||
              this.systemSettingResult.bannerEnabled === false ||
              this.systemSettingResult.lockScreenEnabled === false
            ) {
              Text(
                this.isZh()
                  ? '建议开启“横幅”与“锁屏”通知，以确保后台审批与任务完成提醒及时触达。'
                  : 'Enable Banner and Lock screen notifications so approval and completion alerts surface reliably.'
              )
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
        Row({ space: OrcaSpacing.SM }) {
          Text('HarmonyOS Push Kit')
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .layoutWeight(1)
          OrcaStatusPill({
            label: this.store.kits?.push.isSupported()
              ? t('settings.harmony.notifications.registered')
              : t('settings.harmony.notifications.localOnly'),
            tone: this.store.kits?.push.isSupported() ? 'done' : 'muted'
          })
        }
        .width('100%')
        .constraintSize({ minHeight: 52 })
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
        .accessibilityGroup(true)
      }
    }
  }
}
