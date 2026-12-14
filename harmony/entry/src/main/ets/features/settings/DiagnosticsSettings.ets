import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { HarmonyI18nKey, t } from '../../i18n/harmony-i18n';
import { redactConnectionLogText } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { LiveViewSupportIssue } from '../../platform/contracts';
import {
  DiagnosticFeedbackContext,
  DiagnosticLogFilter,
  diagnosticLogService
} from '../../platform/diagnostic-log-service';
import {
  APP_VERSION,
  APP_VERSION_CODE,
  BUILD_MODE_NAME,
  HARMONY_API_VERSION,
  MOBILE_PROTOCOL,
  ORCA_BASELINE
} from '../../protocol/build-info';
import { AppStore, connectionStateLabel } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { isDemoModeEffective } from '../../state/demo-mode-mask';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import { TailscalePeer } from '../../tailscale/tailscale-types';
import { connectionPathLabel, connectionPreferenceLabel } from '../../transport/transport-types';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import {
  OrcaFilterChip,
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill,
  OrcaTextArea
} from '../../ui/OrcaPrimitives';
import {
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar, StatusDot } from '../../ui/StatusViews';
import { SettingsRowItem } from '../../ui/SwipeRows';

interface FeedbackCategoryOption {
  id: string;
  labelKey: HarmonyI18nKey;
}

const FEEDBACK_CATEGORIES: FeedbackCategoryOption[] = [
  { id: 'connection', labelKey: 'settings.harmony.diagnostics.feedbackCatConn' },
  { id: 'sync', labelKey: 'settings.harmony.diagnostics.feedbackCatSync' },
  { id: 'ui', labelKey: 'settings.harmony.diagnostics.feedbackCatUi' },
  { id: 'crash', labelKey: 'settings.harmony.diagnostics.feedbackCatCrash' },
  { id: 'feature', labelKey: 'settings.harmony.diagnostics.feedbackCatFeature' }
];

const LOG_FILTER_OPTIONS: DiagnosticLogFilter[] = ['all', 'warn', 'fault'];

@ComponentV2
export struct DiagnosticsSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private exportingLogs: boolean = false;
  @Local private logLineCount: number = 0;
  @Local private faultCount: number = 0;
  @Local private logApproxKb: number = 0;
  @Local private selectedCategory: string = 'connection';
  @Local private feedbackNote: string = '';
  @Local private logViewerExpanded: boolean = false;
  @Local private logFilter: DiagnosticLogFilter = 'all';
  @Local private previewEntries: string[] = [];
  @Local private pushNote: string = '';
  @Local private pushTokenPreview: string = '';
  @Local private liveViewSupported: boolean = false;
  @Local private liveViewSupportIssue: LiveViewSupportIssue = 'none';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  @Computed
  get isAppForeground(): boolean {
    return this.windowMetrics.appForeground;
  }

  aboutToAppear(): void {
    this.liveViewSupported = this.store.liveViewSupported;
    this.liveViewSupportIssue = this.store.liveViewSupportIssue;
    this.refreshLogStats();
    if (this.store.kits) {
      this.pushNote = this.store.kits.push.getStatusNote();
      this.pushTokenPreview = this.formatPushTokenPreview(this.store.kits.push.getCachedToken());
      void this.refreshSupportState();
    }
  }

  @Monitor('isAppForeground')
  onForegroundChange(): void {
    if (this.isAppForeground) {
      this.refreshLogStats();
      void this.refreshSupportState();
    }
  }

  private refreshLogStats(): void {
    const stats = diagnosticLogService.getStats();
    this.logLineCount = stats.logLineCount;
    this.faultCount = stats.faultCount;
    this.logApproxKb = Math.max(0, Math.round(stats.approxBytes / 1024));
    if (this.logViewerExpanded) {
      this.previewEntries = diagnosticLogService.getRecentEntries(this.logFilter, 60);
    }
  }

  private selectedCategoryLabel(): string {
    for (let i = 0; i < FEEDBACK_CATEGORIES.length; i++) {
      if (FEEDBACK_CATEGORIES[i].id === this.selectedCategory) {
        return t(FEEDBACK_CATEGORIES[i].labelKey);
      }
    }
    return '';
  }

  private currentFeedbackContext(): DiagnosticFeedbackContext {
    return {
      category: this.selectedCategoryLabel(),
      note: this.feedbackNote.trim()
    };
  }

  private toggleDiagnosticLogs(enabled: boolean): void {
    this.store.setDiagnosticLogsEnabled(enabled);
    if (!enabled) {
      void diagnosticLogService.clearLogs().then(() => {
        this.previewEntries = [];
        this.refreshLogStats();
      });
    } else {
      this.refreshLogStats();
    }
    showToastMessage(
      enabled
        ? t('settings.harmony.diagnostics.logsEnabledBanner')
        : t('settings.harmony.diagnostics.logsDisabledBanner'),
      2000,
      this.getUIContext()
    );
  }

  private toggleLogViewer(): void {
    this.logViewerExpanded = !this.logViewerExpanded;
    if (this.logViewerExpanded) {
      this.previewEntries = diagnosticLogService.getRecentEntries(this.logFilter, 60);
    }
  }

  private setLogViewerFilter(filter: DiagnosticLogFilter): void {
    this.logFilter = filter;
    this.previewEntries = diagnosticLogService.getRecentEntries(filter, 60);
  }

  private logFilterLabel(filter: DiagnosticLogFilter): string {
    if (filter === 'warn') {
      return t('settings.harmony.diagnostics.logFilterWarn');
    }
    if (filter === 'fault') {
      return t('settings.harmony.diagnostics.logFilterFault');
    }
    return t('settings.harmony.diagnostics.logFilterAll');
  }

  private statsSummaryText(): string {
    if (!this.store.diagnosticLogsEnabled) {
      return t('settings.harmony.diagnostics.logsPausedNotice');
    }
    const params = buildI18nParams('lines', this.logLineCount, 'faults', this.faultCount);
    params['kb'] = this.logApproxKb;
    return t('settings.harmony.diagnostics.collectedLogsSummary', params);
  }

  private async refreshSupportState(): Promise<void> {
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

  private liveViewCapabilityLabel(): string {
    if (this.liveViewSupported) {
      return t('settings.harmony.notifications.supported');
    }
    if (this.liveViewSupportIssue === 'no-entitlement') {
      return t('settings.harmony.notifications.liveViewEntitlementMissing');
    }
    return t('settings.harmony.notifications.liveViewSystemDisabled');
  }

  private openSystemNotificationSettings(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    notificationManager.openNotificationSettings(ctx)
      .catch((error: Error) => {
        showHarmonySnackBar(this.getUIContext(), error.message, true);
      });
  }

  private formatPushTokenPreview(token: string): string {
    const trimmed = token.trim();
    if (trimmed.length === 0) {
      return '';
    }
    if (trimmed.length <= 16) {
      return trimmed;
    }
    return `${trimmed.slice(0, 8)}...${trimmed.slice(-6)}`;
  }

  private async copyDevicePushToken(): Promise<void> {
    if (!this.store.kits) {
      return;
    }
    let token = this.store.kits.push.getCachedToken().trim();
    if (token.length === 0) {
      const initResult = await this.store.kits.push.initialize();
      this.pushNote = initResult.statusNote;
      token = initResult.token.trim();
    }
    this.pushTokenPreview = this.formatPushTokenPreview(token);
    if (token.length === 0) {
      showToastMessage(
        this.pushNote || t('settings.harmony.diagnostics.pushTokenUnavailable'),
        2800,
        this.getUIContext()
      );
      return;
    }
    const copied = await this.store.kits.pasteboard.copyText(token);
    showToastMessage(
      copied
        ? t('settings.harmony.diagnostics.pushTokenCopied')
        : t('settings.harmony.diagnostics.pushTokenCopyFailed'),
      2400,
      this.getUIContext()
    );
  }

  private async triggerTestLiveView(): Promise<void> {
    if (!this.store.kits) {
      return;
    }
    const result = await this.store.kits.liveView.upsertAgentStatus({
      liveViewId: 402601,
      hostId: 'test',
      hostName: 'Test',
      worktreeId: 'test',
      paneKey: 'test',
      agentName: 'Orca',
      agentType: 'claude',
      title: t('settings.harmony.diagnostics.testLiveViewTitle'),
      statusText: t('platform.state.liveViewInProgress'),
      phase: 'running',
      startedAtMs: Date.now(),
      sound: false,
      totalSessionCount: 3,
      sessions: [
        {
          title: t('settings.harmony.diagnostics.testLiveViewTitle'),
          agentName: 'Claude',
          hostName: 'Test',
          phase: 'approval'
        },
        {
          title: 'WeChat Article Swarm Analysis',
          agentName: 'Codex',
          hostName: 'Test',
          phase: 'running'
        },
        {
          title: 'Build & Deploy Verification',
          agentName: 'Orca',
          hostName: 'Test',
          phase: 'completed'
        }
      ]
    });
    await this.refreshSupportState();
    const msg = result.ok
      ? `OK: ${result.message}`
      : `ERR ${result.code ?? -1}: ${result.message}`;
    showToastMessage(msg, 3500, this.getUIContext());
  }

  private buildReportText(): string {
    const demoMasked = isDemoModeEffective(this.store.demoModeEnabled);
    const tsSnap = embeddedTailscaleService.getSnapshot();
    const onlinePeers = tsSnap.peers.filter((p: TailscalePeer) => p.online).length;
    const tsIp = tsSnap.selfIp ? (demoMasked ? '100.x.x.x' : tsSnap.selfIp) : 'none';
    const lines: string[] = [
      `PodPilot Diagnostics`,
      `App Version: ${APP_VERSION}`,
      `Harmony API: ${HARMONY_API_VERSION}`,
      `Protocol: v${MOBILE_PROTOCOL}`,
      `Baseline: ${ORCA_BASELINE}`,
      `Paired Hosts: ${this.store.hosts.length}`,
      `Connected Hosts: ${this.store.connectedIds.length}`,
      `Embedded Tailscale: ${tsSnap.state} (ip=${tsIp}, peers=${onlinePeers}/${tsSnap.peers.length})`,
      `Push Status: ${this.store.kits?.push.getStatusNote() ?? 'N/A'}`,
      `Live View: ${this.store.liveViewEnabled ? 'enabled' : 'disabled'} (${this.liveViewSupported ? 'supported' : this.liveViewSupportIssue})`,
      ''
    ];
    for (const host of this.store.hosts) {
      const state = this.store.hostStates.get(host.id) ?? 'disconnected';
      const path = this.store.hostPath(host.id);
      const caps = this.store.service?.capabilities.get(host.id) ?? [];
      lines.push(`Host: ${this.store.displayHostName(host.id, host.name)} (${demoMasked ? 'demo-host' : host.id})`);
      lines.push(`  State: ${state}`);
      lines.push(`  Active Path: ${path ?? 'offline'}`);
      lines.push(`  Preference: ${host.connectionPreference ?? 'auto'}`);
      lines.push(`  Endpoint: ${this.store.displayEndpoint(host.endpoint, host.id)}`);
      if (host.vpnEndpoint) {
        lines.push(`  Private Mesh / Tailscale Endpoint: ${this.store.displayEndpoint(host.vpnEndpoint, host.id)}`);
      }
      if (host.relay) {
        lines.push(`  Relay Host ID: ${demoMasked ? 'demo-relay-host' : host.relay.relayHostId}`);
        lines.push(`  Relay Cell: ${this.store.displayEndpoint(host.relay.cellUrl, host.id)} (epoch ${host.relay.assignmentEpoch})`);
        lines.push(`  Relay Director: ${this.store.displayEndpoint(host.relay.directorUrl, host.id)}`);
      }
      lines.push(`  Capabilities (${caps.length}): ${caps.join(', ')}`);
    }
    return redactConnectionLogText(lines.join('\n'));
  }

  private async exportAndShareLogs(): Promise<void> {
    if (!this.store.kits || this.exportingLogs) {
      return;
    }
    this.exportingLogs = true;
    try {
      const exported = await diagnosticLogService.exportLogFile(
        this.buildReportText(),
        this.currentFeedbackContext()
      );
      this.refreshLogStats();
      if (!exported.ok) {
        showToastMessage(
          t('settings.harmony.diagnostics.exportLogFailed', buildI18nParams('message', exported.message)),
          2800,
          this.getUIContext()
        );
        return;
      }
      const shareRes = await this.store.kits.share.shareFile({
        title: exported.message,
        description: 'PodPilot Diagnostics Log Bundle',
        fileUri: exported.fileUri,
        mimeType: 'text/plain'
      });
      if (!shareRes.ok && shareRes.message) {
        this.store.setBanner(shareRes.message, true);
      }
    } finally {
      this.exportingLogs = false;
    }
  }

  private async copyDiagnosticSummary(): Promise<void> {
    if (!this.store.kits) {
      return;
    }
    const summary = diagnosticLogService.buildCompactSummary(
      this.buildReportText(),
      this.currentFeedbackContext()
    );
    const copied = await this.store.kits.pasteboard.copyText(summary);
    if (copied) {
      showToastMessage(t('settings.harmony.diagnostics.summaryCopied'), 2000, this.getUIContext());
    }
  }

  private buildFeedbackIssueBody(): string {
    const feedback = this.currentFeedbackContext();
    const lines: string[] = [
      '### 问题描述 / Issue Description'
    ];
    if (feedback.category) {
      lines.push(`- 分类 / Category: ${feedback.category}`);
    }
    lines.push(feedback.note ? feedback.note : '请描述遇到的问题、复现步骤与预期表现：');
    lines.push('');
    lines.push('### 运行环境 / Environment');
    lines.push(`- App: PodPilot ${APP_VERSION} (${APP_VERSION_CODE}) [${BUILD_MODE_NAME}]`);
    lines.push(`- Device: ${deviceInfo.brand} ${deviceInfo.marketName} (${deviceInfo.productModel})`);
    lines.push(`- OS: ${deviceInfo.osFullName} (SDK API ${deviceInfo.sdkApiVersion})`);
    lines.push(`- Connected Hosts: ${this.store.connectedIds.length} / ${this.store.hosts.length}`);
    lines.push(`- Diagnostics Logging: ${this.store.diagnosticLogsEnabled ? 'enabled' : 'disabled'} (${this.faultCount} faults / ${this.logLineCount} lines)`);
    lines.push('');
    lines.push('### 诊断日志 / Diagnostic Log');
    lines.push('（请将应用内导出的 `podpilot-diagnostics-*.log` 文件拖拽附带在此处）');
    return lines.join('\n');
  }

  private async submitFeedbackIssue(): Promise<void> {
    const categoryLabel = this.selectedCategoryLabel();
    const prefix = categoryLabel ? `[Beta ${APP_VERSION}][${categoryLabel}] ` : `[Beta ${APP_VERSION}] `;
    const title = encodeURIComponent(prefix);
    const body = encodeURIComponent(this.buildFeedbackIssueBody());
    const url = `https://github.com/warecast/next-orca-harmony/issues/new?title=${title}&body=${body}`;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await ctx.startAbility({
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      });
    } catch {
      if (this.store.kits) {
        await this.store.kits.pasteboard.copyText(this.buildFeedbackIssueBody());
      }
      showToastMessage(
        t('settings.harmony.diagnostics.feedbackFallbackCopied'),
        2800,
        this.getUIContext()
      );
    }
  }

  private async clearCollectedLogs(): Promise<void> {
    await diagnosticLogService.clearLogs();
    this.previewEntries = [];
    this.refreshLogStats();
    showToastMessage(t('settings.harmony.diagnostics.logsCleared'), 2000, this.getUIContext());
  }

  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('settings.harmony.diagnostics.title'),
        onBack: () => this.onBack()
      })

      Scroll() {
        Column() {
          Column({ space: OrcaSpacing.LG }) {
            Column() {
              Text(t('settings.harmony.diagnostics.clientRuntime'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('settings.harmony.diagnostics.appVersion'))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  Text(`${APP_VERSION} · API ${HARMONY_API_VERSION}`)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .constraintSize({ maxWidth: '55%' })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .constraintSize({ minHeight: 52 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                Row({ space: OrcaSpacing.SM }) {
                  Text(t('settings.harmony.diagnostics.protocolAndBaseline'))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  Text(`v${MOBILE_PROTOCOL} · ${ORCA_BASELINE.slice(0, 8)}`)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_muted'))
                    .constraintSize({ maxWidth: '55%' })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .constraintSize({ minHeight: 52 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.diagnostics.feedbackAndLogsTitle'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                OrcaToggleRow({
                  title: t('settings.harmony.diagnostics.collectLogsTitle'),
                  subtitle: t('settings.harmony.diagnostics.collectLogsDesc'),
                  subtitleMaxLines: 0,
                  isOn: this.store.diagnosticLogsEnabled,
                  grouped: true,
                  showDivider: true,
                  onChange: (checked: boolean) => {
                    this.toggleDiagnosticLogs(checked);
                  }
                })

                Column({ space: OrcaSpacing.MD }) {
                  Text(this.statsSummaryText())
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.store.diagnosticLogsEnabled ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
                    .width('100%')

                  Column({ space: OrcaSpacing.SM }) {
                    Text(t('settings.harmony.diagnostics.feedbackComposerTitle'))
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_muted'))
                      .width('100%')

                    Flex({
                      wrap: FlexWrap.Wrap,
                      space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) }
                    }) {
                      ForEach(FEEDBACK_CATEGORIES, (opt: FeedbackCategoryOption) => {
                        OrcaFilterChip({
                          label: t(opt.labelKey),
                          selected: this.selectedCategory === opt.id,
                          onTap: () => {
                            this.selectedCategory = this.selectedCategory === opt.id ? '' : opt.id;
                          }
                        })
                      }, (opt: FeedbackCategoryOption) => opt.id)
                    }
                    .width('100%')

                    OrcaTextArea({
                      value: this.feedbackNote,
                      placeholder: t('settings.harmony.diagnostics.feedbackNotePlaceholder'),
                      maxLength: 800,
                      areaHeight: 92,
                      onChange: (next: string) => {
                        this.feedbackNote = next;
                      }
                    })

                    if (this.store.kits) {
                      if (this.effectiveBreakpoint() === 'sm') {
                        Column({ space: OrcaSpacing.SM }) {
                          OrcaPrimaryButton({
                            label: this.exportingLogs
                              ? t('settings.harmony.diagnostics.exporting')
                              : t('settings.harmony.diagnostics.exportShareLogTitle'),
                            leadingSymbol: $r('sys.symbol.share'),
                            loading: this.exportingLogs,
                            buttonHeight: OrcaTouch.ICON_BUTTON,
                            onTap: () => {
                              void this.exportAndShareLogs();
                            }
                          })
                          OrcaSecondaryButton({
                            label: t('settings.harmony.diagnostics.copySummaryButton'),
                            leadingSymbol: $r('sys.symbol.doc_text_on_doc_text'),
                            buttonHeight: OrcaTouch.ICON_BUTTON,
                            onTap: () => {
                              void this.copyDiagnosticSummary();
                            }
                          })
                        }
                        .width('100%')
                      } else {
                        Row({ space: OrcaSpacing.MD }) {
                          Column() {
                            OrcaPrimaryButton({
                              label: this.exportingLogs
                                ? t('settings.harmony.diagnostics.exporting')
                                : t('settings.harmony.diagnostics.exportShareLogTitle'),
                              leadingSymbol: $r('sys.symbol.share'),
                              loading: this.exportingLogs,
                              buttonHeight: OrcaTouch.ICON_BUTTON,
                              onTap: () => {
                                void this.exportAndShareLogs();
                              }
                            })
                          }
                          .layoutWeight(1)

                          Column() {
                            OrcaSecondaryButton({
                              label: t('settings.harmony.diagnostics.copySummaryButton'),
                              leadingSymbol: $r('sys.symbol.doc_text_on_doc_text'),
                              buttonHeight: OrcaTouch.ICON_BUTTON,
                              onTap: () => {
                                void this.copyDiagnosticSummary();
                              }
                            })
                          }
                          .layoutWeight(1)
                        }
                        .width('100%')
                      }
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                SettingsRowItem({
                  title: t('settings.harmony.diagnostics.submitFeedbackTitle'),
                  subtitle: t('settings.harmony.diagnostics.submitFeedbackSubtitle'),
                  leadingSymbol: $r('sys.symbol.ellipsis_bubble'),
                  leadingSymbolColor: $r('app.color.orca_done'),
                  grouped: true,
                  onTap: () => {
                    void this.submitFeedbackIssue();
                  }
                })

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                SettingsRowItem({
                  title: t('settings.harmony.diagnostics.clearLogsTitle'),
                  subtitle: t('settings.harmony.diagnostics.clearLogsSubtitle'),
                  leadingSymbol: $r('sys.symbol.trash'),
                  leadingSymbolColor: $r('app.color.orca_muted'),
                  grouped: true,
                  onTap: () => {
                    void this.clearCollectedLogs();
                  }
                })
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.diagnostics.logViewerTitle'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                Row({ space: OrcaSpacing.MD }) {
                  Column({ space: OrcaSpacing.XXS }) {
                    Text(this.logViewerExpanded
                      ? t('settings.harmony.diagnostics.logViewerCollapse')
                      : t('settings.harmony.diagnostics.logViewerExpand'))
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_foreground'))
                    Text(t('settings.harmony.diagnostics.logViewerSubtitle'))
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  SymbolGlyph($r(this.logViewerExpanded ? 'sys.symbol.chevron_up' : 'sys.symbol.chevron_down'))
                    .fontSize(16)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width('100%')
                .constraintSize({ minHeight: OrcaTouch.MIN_TARGET })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                .onClick(() => {
                  this.toggleLogViewer();
                })

                if (this.logViewerExpanded) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                  Column({ space: OrcaSpacing.SM }) {
                    Row({ space: OrcaSpacing.SM }) {
                      Flex({
                        wrap: FlexWrap.Wrap,
                        space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) }
                      }) {
                        ForEach(LOG_FILTER_OPTIONS, (filterOption: DiagnosticLogFilter) => {
                          OrcaFilterChip({
                            label: this.logFilterLabel(filterOption),
                            selected: this.logFilter === filterOption,
                            onTap: () => {
                              this.setLogViewerFilter(filterOption);
                            }
                          })
                        }, (filterOption: DiagnosticLogFilter) => filterOption)
                      }
                      .layoutWeight(1)

                      OrcaIconButton({
                        symbol: $r('sys.symbol.arrow_clockwise'),
                        a11yLabel: t('settings.harmony.diagnostics.refreshLogs'),
                        onTap: () => {
                          this.refreshLogStats();
                        }
                      })
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Column({ space: OrcaSpacing.XS }) {
                      if (this.previewEntries.length === 0) {
                        Text(t('settings.harmony.diagnostics.logViewerEmpty'))
                          .fontSize($r('app.float.orca_rowsubtitle_size'))
                          .fontColor($r('app.color.orca_muted'))
                          .width('100%')
                          .padding(OrcaSpacing.MD)
                      } else {
                        Scroll() {
                          Column({ space: OrcaSpacing.XS }) {
                            ForEach(this.previewEntries, (line: string, idx: number) => {
                              Text(line)
                                .fontSize(11)
                                .lineHeight(16)
                                .fontFamily(OrcaTypography.MONO_FAMILY)
                                .fontColor($r('app.color.orca_foreground'))
                                .width('100%')
                                .wordBreak(WordBreak.BREAK_ALL)
                            }, (line: string, idx: number) => `${idx}:${line.slice(0, 24)}`)
                          }
                          .width('100%')
                          .alignItems(HorizontalAlign.Start)
                          .padding(OrcaSpacing.MD)
                        }
                        .width('100%')
                        .constraintSize({ maxHeight: 280 })
                        .edgeEffect(EdgeEffect.Spring)
                      }
                    }
                    .width('100%')
                    .backgroundColor($r('app.color.orca_composer_control'))
                    .borderRadius(OrcaRadius.CONTROL)
                    .border({ width: 0.5, color: $r('app.color.orca_separator') })
                  }
                  .width('100%')
                  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                }
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.diagnostics.pairedComputers'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                if (this.store.hosts.length === 0) {
                  Text(t('settings.harmony.diagnostics.noPairedComputers'))
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                    .padding(OrcaSpacing.LG)
                } else {
                  Repeat(this.store.hosts)
                    .each((hostWrap: RepeatItem<PairedHost>) => {
                      Column() {
                        if (hostWrap.index > 0) {
                          Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
                        }
                        Column({ space: OrcaSpacing.XS }) {
                          Row({ space: 10 }) {
                            StatusDot({
                              state: this.store.connectedIds.includes(hostWrap.item.id) ? 'connected' : 'inactive',
                              dotSize: 8
                            })
                            Column({ space: OrcaSpacing.XXS }) {
                              Text(this.store.displayHostName(hostWrap.item.id, hostWrap.item.name))
                                .fontSize($r('app.float.orca_rowtitle_size'))
                                .fontWeight(FontWeight.Medium)
                                .fontColor($r('app.color.orca_foreground'))
                              Text(`${connectionStateLabel(this.store.hostStates.get(hostWrap.item.id) ?? 'disconnected', this.store.language)} · ${connectionPathLabel(this.store.hostPath(hostWrap.item.id), this.store.language)}`)
                                .fontSize($r('app.float.orca_rowsubtitle_size'))
                                .fontColor($r('app.color.orca_muted'))
                            }
                            .layoutWeight(1)
                            .alignItems(HorizontalAlign.Start)

                            OrcaStatusPill({
                              label: `${(this.store.service?.capabilities.get(hostWrap.item.id) ?? []).length} caps`,
                              tone: this.store.connectedIds.includes(hostWrap.item.id) ? 'accent' : 'muted'
                            })
                          }
                          .width('100%')

                          Text(`${t('settings.harmony.diagnostics.mode')}: ${connectionPreferenceLabel(hostWrap.item.connectionPreference ?? 'auto', this.store.language)}`)
                            .fontSize($r('app.float.orca_badge_size'))
                            .fontColor($r('app.color.orca_muted'))
                            .padding({ left: 18 })
                          if (hostWrap.item.vpnEndpoint) {
                            Text(`${t('hosts.networkSheet.privateMeshLabel')}: ${this.store.displayEndpoint(hostWrap.item.vpnEndpoint, hostWrap.item.id)}`)
                              .fontSize($r('app.float.orca_badge_size'))
                              .fontFamily(OrcaTypography.MONO_FAMILY)
                              .fontColor($r('app.color.orca_muted'))
                              .padding({ left: 18 })
                              .wordBreak(WordBreak.BREAK_ALL)
                          }
                          if (hostWrap.item.relay) {
                            Text(`Relay: ${isDemoModeEffective(this.store.demoModeEnabled) ? 'demo-relay-host' : hostWrap.item.relay.relayHostId} · ${this.store.displayEndpoint(hostWrap.item.relay.cellUrl, hostWrap.item.id)} (ep ${hostWrap.item.relay.assignmentEpoch})`)
                              .fontSize($r('app.float.orca_badge_size'))
                              .fontFamily(OrcaTypography.MONO_FAMILY)
                              .fontColor($r('app.color.orca_muted'))
                              .padding({ left: 18 })
                              .wordBreak(WordBreak.BREAK_ALL)
                          }
                        }
                        .width('100%')
                        .alignItems(HorizontalAlign.Start)
                        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                        .hoverEffect(HoverEffect.Highlight)
                        .accessibilityGroup(true)
                      }
                      .width('100%')
                    })
                    .key((host: PairedHost) => host.id)
                }
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.diagnostics.liveViewLabTitle'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                Text(t('settings.harmony.diagnostics.liveViewLabNotice'))
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight(19)
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
                  .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                OrcaToggleRow({
                  title: t('settings.harmony.notifications.liveViewTitle'),
                  subtitle: this.liveViewSubtitle(),
                  isOn: this.store.liveViewEnabled,
                  grouped: true,
                  showDivider: true,
                  onChange: (checked: boolean) => {
                    this.store.setLiveViewEnabled(checked);
                    void this.refreshSupportState();
                    showToastMessage(
                      checked
                        ? t('settings.harmony.notifications.liveViewEnabled')
                        : t('settings.harmony.notifications.liveViewDisabled'),
                      1800,
                      this.getUIContext()
                    );
                  }
                })

                Row({ space: OrcaSpacing.SM }) {
                  Text(t('settings.harmony.notifications.liveViewCapability'))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  OrcaStatusPill({
                    label: this.liveViewCapabilityLabel(),
                    tone: this.liveViewSupported ? 'done' : 'muted'
                  })
                }
                .width('100%')
                .constraintSize({ minHeight: 56 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
                .accessibilityGroup(true)

                if (this.store.liveViewEnabled && !this.liveViewSupported && this.liveViewSupportIssue !== 'no-entitlement') {
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                  SettingsRowItem({
                    title: t('settings.harmony.notifications.liveViewOpenSystemSettings'),
                    subtitle: t('settings.harmony.notifications.liveViewOpenSystemSettingsHint'),
                    leadingSymbol: $r('sys.symbol.gearshape'),
                    leadingSymbolColor: $r('app.color.orca_question'),
                    grouped: true,
                    onTap: () => this.openSystemNotificationSettings()
                  })
                }

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                SettingsRowItem({
                  title: t('settings.harmony.diagnostics.copyPushTokenTitle'),
                  subtitle: this.pushTokenPreview
                    ? t('settings.harmony.diagnostics.copyPushTokenSubtitleWithValue', buildI18nParams('token', this.pushTokenPreview))
                    : t('settings.harmony.diagnostics.copyPushTokenSubtitleEmpty'),
                  leadingSymbol: $r('sys.symbol.doc_text_on_doc_text'),
                  leadingSymbolColor: $r('app.color.orca_blue'),
                  grouped: true,
                  onTap: () => {
                    void this.copyDevicePushToken();
                  }
                })

                if (this.store.liveViewEnabled) {
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                  SettingsRowItem({
                    title: t('settings.harmony.diagnostics.sendTestLiveViewTitle'),
                    subtitle: t('settings.harmony.diagnostics.sendTestLiveViewSubtitle'),
                    leadingSymbol: $r('sys.symbol.play_circle'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => {
                      void this.triggerTestLiveView();
                    }
                  })
                }
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.diagnostics.troubleshootingTitle'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
                Text(t('settings.harmony.diagnostics.troubleshootingBody'))
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight(19)
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              }
            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            top: OrcaSpacing.SM,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }
}
