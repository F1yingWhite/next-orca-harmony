import { UIContext } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { t } from '../../i18n/harmony-i18n';
import { PairedHost } from '../../persistence/host-store';
import { AppStore, HostSummary, connectionStateLabel } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { connectionPathLabel, connectionPreferenceLabel } from '../../transport/transport-types';
import {
  ActionSheetOption,
  showAlertMessage,
  showConfirmDialog,
  showHarmonySnackBar,
  showNativeActionSheet,
  showToastMessage
} from '../../ui/Feedback';
import { OrcaLiveState } from '../../ui/OrcaStatusIndicator';

export interface HostCardCallbacks {
  onOpenNetwork: () => void;
  onReconnect: () => void;
  onDisconnect: () => void;
  onDiagnostics: () => void;
  onRemove: () => void;
}

export function filterHostsByQuery(store: AppStore, hosts: PairedHost[], query: string): PairedHost[] {
  const trimmed = query.trim().toLowerCase();
  if (!trimmed) {
    return hosts;
  }
  return hosts.filter((host: PairedHost) => {
    const summary = store.hostSummary(host);
    return host.name.toLowerCase().includes(trimmed)
      || host.endpoint.toLowerCase().includes(trimmed)
      || (host.vpnEndpoint ?? '').toLowerCase().includes(trimmed)
      || summary.machineLine.toLowerCase().includes(trimmed);
  });
}

export function countConnectedHosts(hosts: PairedHost[], connectedIds: string[]): number {
  let count = 0;
  for (const host of hosts) {
    if (connectedIds.includes(host.id)) {
      count++;
    }
  }
  return count;
}

export function hostLiveState(summary: HostSummary, reconnecting: boolean): OrcaLiveState {
  if (reconnecting || summary.state === 'connecting' || summary.state === 'handshaking') {
    return 'working';
  }
  if (summary.connected) {
    return 'completed';
  }
  if (summary.state === 'auth-failed') {
    return 'error';
  }
  return 'offline';
}

export function hostStatusDotState(summary: HostSummary, reconnecting: boolean): string {
  if (summary.connected) {
    return 'connected';
  }
  if (summary.state === 'connecting' || summary.state === 'handshaking' || reconnecting) {
    return 'working';
  }
  if (summary.state === 'auth-failed') {
    return 'auth-failed';
  }
  return 'inactive';
}

export function hostOfflineDiagnosticText(store: AppStore, host: PairedHost, summary: HostSummary): string {
  if (summary.state === 'auth-failed') {
    return t('hosts.tab.authFailedDiag');
  }
  if (store.currentHost?.id === host.id && store.bannerIsError && store.bannerMessage) {
    return store.bannerMessage;
  }
  if (!host.vpnEndpoint && !host.relay) {
    return t('hosts.tab.noRemoteDiag');
  }
  return t('hosts.tab.offlineDiag');
}

export function copyHostEndpoint(store: AppStore, host: PairedHost, uiContext: UIContext): void {
  try {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, host.endpoint);
    pasteboard.getSystemPasteboard().setDataSync(data);
    store.kits?.haptics.impact('light');
    showToastMessage(t('hosts.tab.endpointCopied'), 1600, uiContext);
  } catch {
    // Ignore pasteboard error
  }
}

export function showHostDiagnosticsDialog(
  store: AppStore,
  host: PairedHost,
  summary: HostSummary,
  uiContext: UIContext
): void {
  const stateText = connectionStateLabel(summary.state, store.language);
  const activePath = connectionPathLabel(store.hostPath(host.id), store.language);
  const prefText = connectionPreferenceLabel(host.connectionPreference ?? 'auto', store.language);
  const capsCount = store.service?.capabilities.get(host.id)?.length ?? 0;
  const displayName = store.displayHostName(host.id, host.name);
  const lines: string[] = [
    `${t('hosts.tab.host')}: ${displayName}`,
    `${t('hosts.tab.primary')}: ${store.displayEndpoint(host.endpoint, host.id)}`,
    host.vpnEndpoint ? `${t('hosts.networkSheet.privateMeshLabel')}: ${store.displayEndpoint(host.vpnEndpoint, host.id)}` : '',
    `${t('hosts.tab.status')}: ${stateText}`,
    `${t('hosts.tab.activePath')}: ${activePath}`,
    `${t('hosts.tab.mode')}: ${prefText}`,
    `Relay: ${host.relay ? t('hosts.tab.configured') : t('hosts.tab.notConfigured')}`,
    `${t('hosts.tab.workspaces')}: ${summary.worktreeSummary}`,
    `${t('hosts.tab.needsYou')}: ${summary.needsYouCount}`,
    `${t('hosts.tab.capabilities')}: ${capsCount}`
  ].filter((line: string) => line.length > 0);
  showAlertMessage(
    t('hosts.tab.diagnosticsTitle'),
    lines.join('\n'),
    t('home.harmony.done'),
    uiContext
  );
}

export function confirmRemoveHostDialog(
  store: AppStore,
  host: PairedHost,
  uiContext: UIContext,
  onRemoved?: () => void
): void {
  const displayName = store.displayHostName(host.id, host.name);
  showConfirmDialog({
    title: t('home.screen.removeComputerTitle'),
    message: t('hosts.tab.removeConfirm', buildI18nParams('name', displayName)),
    confirmLabel: t('common.remove'),
    cancelLabel: t('common.cancel'),
    destructive: true,
    onConfirm: () => {
      void store.removeHost(host).then((removed: boolean) => {
        if (onRemoved) {
          onRemoved();
        }
        if (removed && !store.demoModeEnabled) {
          showToastMessage(
            t('hosts.tab.removed', buildI18nParams('name', displayName)),
            1800,
            uiContext
          );
        }
      });
    }
  }, uiContext);
}

export function showHostActionSheetMenu(
  store: AppStore,
  host: PairedHost,
  uiContext: UIContext,
  callbacks: HostCardCallbacks
): void {
  const summary: HostSummary = store.hostSummary(host);
  store.kits?.haptics.impact('medium');
  const options: ActionSheetOption[] = [
    {
      title: t('hosts.devices.connectionSettings'),
      action: () => callbacks.onOpenNetwork()
    },
    {
      title: t('hosts.devices.reconnect'),
      action: () => callbacks.onReconnect()
    }
  ];
  if (summary.connected) {
    options.push({
      title: t('hosts.tab.disconnect'),
      action: () => callbacks.onDisconnect()
    });
  }
  options.push({
    title: t('hosts.tab.diagnostics'),
    action: () => callbacks.onDiagnostics()
  });
  options.push({
    title: t('home.screen.removeComputerTitle'),
    action: () => callbacks.onRemove()
  });
  const statusLine = `${connectionStateLabel(summary.state, store.language)} · ${summary.machineLine}`;
  showNativeActionSheet(
    store.displayHostName(host.id, host.name),
    statusLine,
    options,
    t('common.cancel'),
    uiContext
  );
}

export async function reconnectHostWithFeedback(
  store: AppStore,
  host: PairedHost,
  uiContext: UIContext,
  onSynced?: () => void
): Promise<void> {
  await store.reconnectHost(host.id);
  if (onSynced) {
    onSynced();
  }
  if (store.demoModeEnabled) {
    return;
  }
  const displayName = store.displayHostName(host.id, host.name);
  if (store.connectedIds.includes(host.id)) {
    showToastMessage(
      t('hosts.tab.connectedTo', buildI18nParams('name', displayName)),
      1800,
      uiContext
    );
  } else if (store.bannerIsError && store.bannerMessage) {
    showHarmonySnackBar(uiContext, store.bannerMessage, true);
  } else {
    showHarmonySnackBar(
      uiContext,
      t('hosts.tab.couldNotReach', buildI18nParams('name', displayName)),
      true
    );
  }
}
