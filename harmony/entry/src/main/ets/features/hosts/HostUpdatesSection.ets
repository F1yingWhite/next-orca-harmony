import {
  AGENT_CLI_UPDATE_MOBILE_RUNTIME_CAPABILITY,
  AgentCliUpdateItem,
  checkAgentCliUpdates,
  checkRemoteOrcaUpdate,
  downloadRemoteOrcaUpdate,
  formatHostPlatformLabel,
  HostDesktopIdentity,
  installRemoteOrcaUpdate,
  readHostDesktopIdentity,
  readRemoteOrcaRestartImpact,
  readRemoteOrcaUpdateStatus,
  REMOTE_SERVER_UPDATE_MOBILE_CAPABILITY,
  RemoteOrcaUpdateSnapshot,
  runAgentCliUpdate
} from '../../application/host-updates-service';
import { t, tDynamic } from '../../i18n/harmony-i18n';
import { AppStore } from '../../state/AppStore';
import {
  showConfirmDialog,
  showHarmonySnackBar,
  showToastMessage
} from '../../ui/Feedback';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaStatusPill } from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';

@ComponentV2
export struct HostUpdatesSection {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param connected: boolean = false;

  @Local private identity: HostDesktopIdentity | null = null;
  @Local private orcaSnapshot: RemoteOrcaUpdateSnapshot | null = null;
  @Local private cliUpdates: AgentCliUpdateItem[] = [];
  @Local private checking: boolean = false;
  @Local private orcaActionBusy: boolean = false;
  @Local private runningCliAgent: string = '';
  @Local private checkedOnce: boolean = false;

  aboutToAppear(): void {
    this.syncCachedIdentity();
    if (this.connected && this.hostId) {
      void this.loadInitialStatus();
    }
  }

  @Monitor('connected', 'hostId')
  onConnectionChanged(): void {
    this.syncCachedIdentity();
    if (this.connected && this.hostId && !this.checkedOnce) {
      void this.loadInitialStatus();
    }
  }

  private syncCachedIdentity(): void {
    if (!this.hostId || !this.store.service) {
      return;
    }
    const cached = this.store.service.getHostIdentity(this.hostId);
    if (cached) {
      this.identity = cached;
    }
  }

  private hostCapabilities(): string[] {
    if (!this.hostId || !this.store.service) {
      return [];
    }
    return this.store.service.capabilities.get(this.hostId) ?? [];
  }

  private supportsOrcaUpdates(): boolean {
    return this.hostCapabilities().includes(REMOTE_SERVER_UPDATE_MOBILE_CAPABILITY);
  }

  private supportsCliUpdates(): boolean {
    return this.hostCapabilities().includes(AGENT_CLI_UPDATE_MOBILE_RUNTIME_CAPABILITY);
  }

  private isZh(): boolean {
    return this.store.language.toLowerCase().startsWith('zh');
  }

  private downloadingPercent(): number {
    if (!this.orcaSnapshot || this.orcaSnapshot.status.state !== 'downloading') {
      return 0;
    }
    return Math.max(0, Math.min(100, Math.round(this.orcaSnapshot.status.percent)));
  }

  private localizedText(key: string, zhFallback: string, enFallback: string): string {
    return tDynamic(key, undefined, this.isZh() ? zhFallback : enFallback);
  }

  private versionSummaryText(): string {
    const version = this.orcaSnapshot?.appVersion || this.identity?.appVersion || '';
    const platform = this.identity?.hostPlatform ? formatHostPlatformLabel(this.identity.hostPlatform) : '';
    const parts: string[] = [];
    if (version) {
      parts.push(`Orca ${version.startsWith('v') ? version : `v${version}`}`);
    }
    if (platform) {
      parts.push(platform);
    }
    return parts.join(' · ');
  }

  private orcaStatePillLabel(): string {
    const snap = this.orcaSnapshot;
    if (!snap) {
      return '';
    }
    const state = snap.status.state;
    if (state === 'available' && snap.status.version) {
      return this.isZh()
        ? `新版本 v${snap.status.version}`
        : `v${snap.status.version} available`;
    }
    if (state === 'downloading') {
      const pct = Math.max(0, Math.min(100, Math.round(snap.status.percent)));
      return this.isZh() ? `下载中 ${pct}%` : `Downloading ${pct}%`;
    }
    if (state === 'downloaded' && snap.status.version) {
      return snap.status.installing
        ? (this.isZh() ? '正在安装…' : 'Installing…')
        : (this.isZh() ? `可安装 v${snap.status.version}` : `Ready: v${snap.status.version}`);
    }
    if (state === 'checking') {
      return this.isZh() ? '检查中…' : 'Checking…';
    }
    if (state === 'not-available') {
      return this.isZh() ? '已是最新' : 'Up to date';
    }
    if (state === 'error') {
      return this.isZh() ? '更新异常' : 'Update error';
    }
    return '';
  }

  private orcaStatePillTone(): 'accent' | 'done' | 'question' | 'muted' {
    const state = this.orcaSnapshot?.status.state ?? '';
    if (state === 'available' || state === 'downloaded' || state === 'downloading') {
      return 'accent';
    }
    if (state === 'not-available') {
      return 'done';
    }
    if (state === 'error') {
      return 'question';
    }
    return 'muted';
  }

  private async loadInitialStatus(): Promise<void> {
    if (!this.connected || !this.hostId || !this.store.service) {
      return;
    }
    this.checkedOnce = true;
    try {
      const client = this.store.service.client(this.hostId);
      if (!this.identity) {
        this.identity = await readHostDesktopIdentity(client);
      }
      if (this.supportsOrcaUpdates()) {
        this.orcaSnapshot = await readRemoteOrcaUpdateStatus(client);
      }
    } catch {
      // Passive read on card appear; keep silent on older hosts.
    }
  }

  private async handleCheckUpdates(): Promise<void> {
    if (this.checking || !this.connected || !this.hostId || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.checking = true;
    try {
      const client = this.store.service.client(this.hostId);
      if (this.supportsOrcaUpdates()) {
        this.orcaSnapshot = await checkRemoteOrcaUpdate(client);
      }
      if (this.supportsCliUpdates()) {
        this.cliUpdates = await checkAgentCliUpdates(client);
      }
      if (
        (!this.supportsOrcaUpdates() || this.orcaSnapshot?.status.state === 'not-available') &&
        this.cliUpdates.length === 0
      ) {
        showToastMessage(
          this.isZh() ? '桌面端与智能体 CLI 均为最新版本' : 'Desktop and agent CLIs are up to date',
          1800,
          uiContext
        );
      }
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.checking = false;
    }
  }

  private async handleDownloadOrcaUpdate(): Promise<void> {
    if (this.orcaActionBusy || !this.connected || !this.hostId || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.orcaActionBusy = true;
    try {
      const client = this.store.service.client(this.hostId);
      this.orcaSnapshot = await downloadRemoteOrcaUpdate(client);
      showToastMessage(
        this.isZh() ? '已开始下载桌面端更新' : 'Downloading Orca update on desktop',
        1800,
        uiContext
      );
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.orcaActionBusy = false;
    }
  }

  private async handleInstallOrcaUpdate(): Promise<void> {
    if (this.orcaActionBusy || !this.connected || !this.hostId || !this.store.service || !this.orcaSnapshot) {
      return;
    }
    const uiContext = this.getUIContext();
    const targetVersion = this.orcaSnapshot.status.version;
    this.orcaActionBusy = true;
    try {
      const client = this.store.service.client(this.hostId);
      let impactLine = '';
      try {
        const impact = await readRemoteOrcaRestartImpact(client);
        const activeCount = impact.chatCount + impact.terminalCount + impact.sshTerminalCount;
        if (activeCount > 0) {
          impactLine = this.isZh()
            ? `\n将中断 ${impact.chatCount} 个活跃对话与 ${impact.terminalCount + impact.sshTerminalCount} 个终端。`
            : `\nActive sessions affected: ${impact.chatCount} chat(s), ${impact.terminalCount + impact.sshTerminalCount} terminal(s).`;
        }
      } catch {
        // Older host may omit restartImpact; proceed with confirmation.
      }
      const message = this.isZh()
        ? `立即在桌面端安装 Orca v${targetVersion} 并重启？${impactLine}`
        : `Install Orca v${targetVersion} and restart the desktop host now?${impactLine}`;
      showConfirmDialog({
        title: this.isZh() ? '安装桌面端更新' : 'Install Desktop Update',
        message,
        confirmLabel: this.isZh() ? '安装并重启' : 'Install & Restart',
        cancelLabel: t('common.cancel'),
        destructive: false,
        onConfirm: () => {
          void this.confirmInstallOrca(targetVersion);
        }
      }, uiContext);
    } finally {
      this.orcaActionBusy = false;
    }
  }

  private async confirmInstallOrca(expectedVersion: string): Promise<void> {
    if (!this.store.service || !this.hostId) {
      return;
    }
    const uiContext = this.getUIContext();
    this.orcaActionBusy = true;
    try {
      const client = this.store.service.client(this.hostId);
      const accepted = await installRemoteOrcaUpdate(client, expectedVersion);
      if (accepted) {
        showToastMessage(
          this.isZh() ? '桌面端正在安装更新并重启…' : 'Desktop host is installing update and restarting…',
          2200,
          uiContext
        );
      }
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.orcaActionBusy = false;
    }
  }

  private async handleRunCliUpdate(item: AgentCliUpdateItem): Promise<void> {
    if (this.runningCliAgent.length > 0 || !this.connected || !this.hostId || !this.store.service) {
      return;
    }
    const uiContext = this.getUIContext();
    this.runningCliAgent = item.agent;
    try {
      const client = this.store.service.client(this.hostId);
      const result = await runAgentCliUpdate(client, item.agent);
      if (result.ok) {
        showToastMessage(
          this.isZh()
            ? `已更新 ${item.agent} 至 ${item.latestVersion}`
            : `Updated ${item.agent} to ${item.latestVersion}`,
          2000,
          uiContext
        );
        this.cliUpdates = this.cliUpdates.filter((u: AgentCliUpdateItem) => u.agent !== item.agent);
      } else {
        showHarmonySnackBar(
          uiContext,
          result.output || (this.isZh() ? `${item.agent} 更新失败` : `Failed to update ${item.agent}`),
          true
        );
      }
    } catch (error) {
      showHarmonySnackBar(uiContext, (error as Error).message, true);
    } finally {
      this.runningCliAgent = '';
    }
  }

  private shouldRender(): boolean {
    if (!this.connected) {
      return false;
    }
    return this.versionSummaryText().length > 0 || this.supportsOrcaUpdates() || this.supportsCliUpdates();
  }

  build() {
    if (this.shouldRender()) {
      Column({ space: OrcaSpacing.SM }) {
        Row({ space: OrcaSpacing.SM }) {
          Column({ space: 2 }) {
            Text(this.versionSummaryText() || this.localizedText('hosts.updates.title', '桌面端更新', 'Desktop Updates'))
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.orcaStatePillLabel().length > 0) {
              OrcaStatusPill({
                label: this.orcaStatePillLabel(),
                tone: this.orcaStatePillTone()
              })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.supportsOrcaUpdates() || this.supportsCliUpdates()) {
            Button({ type: ButtonType.Capsule }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.checking
                  ? this.localizedText('hosts.updates.checking', '检查中…', 'Checking…')
                  : this.localizedText('hosts.updates.check', '检查更新', 'Check updates'))
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_blue'))
              }
            }
            .height(28)
            .padding({ left: 10, right: 10 })
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .responseRegion({ x: 0, y: -6, width: '100%', height: OrcaTouch.ICON_BUTTON })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
            .hoverEffect(HoverEffect.Highlight)
            .enabled(!this.checking)
            .onClick(() => {
              void this.handleCheckUpdates();
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.orcaSnapshot && this.orcaSnapshot.status.state === 'downloading') {
          Row({ space: OrcaSpacing.SM }) {
            Progress({ value: this.downloadingPercent(), total: 100, type: ProgressType.Linear })
              .color($r('app.color.orca_blue'))
              .backgroundColor($r('app.color.orca_border'))
              .height(6)
              .style({ strokeWidth: 5, enableSmoothEffect: true })
              .layoutWeight(1)
            Text(`${this.downloadingPercent()}%`)
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_blue'))
              .flexShrink(0)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }

        if (this.orcaSnapshot && this.orcaSnapshot.support.automatic) {
          if (this.orcaSnapshot.status.state === 'available') {
            Button(
              this.orcaActionBusy
                ? this.localizedText('hosts.updates.downloading', '正在下载…', 'Downloading…')
                : (this.isZh()
                  ? `下载 Orca v${this.orcaSnapshot.status.version}`
                  : `Download Orca v${this.orcaSnapshot.status.version}`),
              { type: ButtonType.Capsule }
            )
              .width('100%')
              .height(34)
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_button_primary_bg'))
              .fontColor($r('app.color.orca_button_primary_fg'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .hoverEffect(HoverEffect.Highlight)
              .enabled(!this.orcaActionBusy)
              .onClick(() => {
                void this.handleDownloadOrcaUpdate();
              })
          } else if (this.orcaSnapshot.status.state === 'downloaded' && !this.orcaSnapshot.status.installing) {
            Button(
              this.orcaActionBusy
                ? this.localizedText('hosts.updates.preparing', '正在准备…', 'Preparing…')
                : (this.isZh()
                  ? `安装 v${this.orcaSnapshot.status.version} 并重启桌面`
                  : `Install v${this.orcaSnapshot.status.version} & Restart`),
              { type: ButtonType.Capsule }
            )
              .width('100%')
              .height(34)
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_button_primary_bg'))
              .fontColor($r('app.color.orca_button_primary_fg'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .hoverEffect(HoverEffect.Highlight)
              .enabled(!this.orcaActionBusy)
              .onClick(() => {
                void this.handleInstallOrcaUpdate();
              })
          }
        }

        if (this.cliUpdates.length > 0) {
          Column({ space: OrcaSpacing.XS }) {
            ForEach(this.cliUpdates, (item: AgentCliUpdateItem) => {
              Row({ space: OrcaSpacing.SM }) {
                Column({ space: 2 }) {
                  Text(item.agent)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                  Text(item.installedVersion
                    ? `${item.installedVersion} → ${item.latestVersion}`
                    : item.latestVersion)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (item.runnable) {
                  Button(
                    this.runningCliAgent === item.agent
                      ? (this.isZh() ? '更新中…' : 'Updating…')
                      : (this.isZh() ? '更新' : 'Update'),
                    { type: ButtonType.Capsule }
                  )
                    .height(28)
                    .padding({ left: 12, right: 12 })
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontWeight(FontWeight.Medium)
                    .backgroundColor($r('app.color.orca_button_primary_bg'))
                    .fontColor($r('app.color.orca_button_primary_fg'))
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                    .hoverEffect(HoverEffect.Highlight)
                    .enabled(this.runningCliAgent.length === 0)
                    .onClick(() => {
                      void this.handleRunCliUpdate(item);
                    })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }, (item: AgentCliUpdateItem) => `${item.agent}:${item.latestVersion}`)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(OrcaSpacing.SM)
      .borderRadius(OrcaRadius.SURFACE)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .attributeModifier(orcaPointLight('card'))
      .alignItems(HorizontalAlign.Start)
    }
  }
}
