import { preferences } from '@kit.ArkData';
import { common, Want } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import { appLog } from '../platform/diagnostic-log-service';
import tsnetNapi from 'libtsnet_napi.so';
import { t } from '../i18n/harmony-i18n';
import {
  ControlUrlValidationResult,
  formatControlServerHost,
  resolveControlServerStateDir,
  sanitizeTailscaleAuthKey,
  TailscaleControlUrlErrorCode,
  validateControlUrl
} from './tailscale-control-server';
import {
  categorizeTailscaleError,
  isTailscaleActiveState,
  mergeNativeStatusSnapshot,
  NativeStatusSnapshotInput,
  shouldStopNativeBeforeStart
} from './tailscale-state-machine';
import {
  ControlServerSwitchOptions,
  ControlServerSwitchResult,
  createInitialTailscaleSnapshot,
  EmbeddedTailscaleConfig,
  EmbeddedTailscaleSignInOptions,
  EmbeddedTailscaleStartOptions,
  OpenedTunnel,
  TailscaleErrorCode,
  TailscalePeer,
  TailscaleStateSnapshot,
  TailscaleStatus
} from './tailscale-types';

const PREFS_NAME = 'orca-embedded-tailscale';
const CONFIG_KEY = 'tailscale_config_v1';
const DEFAULT_HOSTNAME = 'orca-harmony';

interface NativeBridgeResponse {
  ok?: boolean;
  error?: string;
  status?: NativeStatusSnapshotInput;
  tunnelId?: string;
  localPort?: number;
  localAddr?: string;
}

interface NativeStartConfig {
  stateDir: string;
  hostname: string;
  authKey?: string;
  controlUrl?: string;
  ephemeral?: boolean;
  dnsServers?: string[];
  httpProxy?: string;
  noProxy?: string;
}

interface NativeNetworkPayload {
  dnsServers: string[];
  online: boolean;
  bearer: string;
  httpProxy?: string;
  noProxy?: string;
}

interface SystemHttpProxyInfo {
  httpProxy: string;
  noProxy: string;
}

function isNativeAvailable(): boolean {
  try {
    return tsnetNapi !== undefined && tsnetNapi !== null && typeof tsnetNapi.start === 'function';
  } catch {
    return false;
  }
}

function parseResponse(jsonText: string): NativeBridgeResponse {
  try {
    return JSON.parse(jsonText) as NativeBridgeResponse;
  } catch {
    return { ok: false, error: 'Invalid JSON response from native tsnet' };
  }
}

export class EmbeddedTailscaleService {
  private context: common.UIAbilityContext | null = null;
  private prefs: preferences.Preferences | null = null;
  private config: EmbeddedTailscaleConfig = {
    enabled: false,
    hostname: DEFAULT_HOSTNAME,
    controlUrl: ''
  };
  private snapshot: TailscaleStateSnapshot = createInitialTailscaleSnapshot(
    isNativeAvailable() ? 'stopped' : 'unavailable'
  );
  private readonly stateListeners: Set<(snap: TailscaleStateSnapshot) => void> = new Set();
  private readonly statusListeners: Set<(status: TailscaleStatus) => void> = new Set();
  private readonly initListeners: Set<() => void> = new Set();
  private initialized: boolean = false;
  private callbackRegistered: boolean = false;
  private activeControlUrl: string = '';
  private activeHostname: string = DEFAULT_HOSTNAME;
  private lifecycleEpoch: number = 0;
  private lifecycleQueue: Promise<void> = Promise.resolve();

  isAvailable(): boolean {
    return isNativeAvailable();
  }

  getConfig(): EmbeddedTailscaleConfig {
    return {
      enabled: this.config.enabled,
      hostname: this.config.hostname,
      controlUrl: this.config.controlUrl
    };
  }

  getControlUrl(): string {
    return this.config.controlUrl;
  }

  getActiveControlUrl(): string {
    return isTailscaleActiveState(this.snapshot.state) ? this.activeControlUrl : this.config.controlUrl;
  }

  isCustomControlServer(): boolean {
    return this.config.controlUrl.length > 0;
  }

  getControlServerDisplayHost(): string {
    return formatControlServerHost(this.config.controlUrl);
  }

  validateControlUrl(rawUrl: string): ControlUrlValidationResult {
    return validateControlUrl(rawUrl);
  }

  getSnapshot(): TailscaleStateSnapshot {
    return {
      state: this.snapshot.state,
      backendState: this.snapshot.backendState,
      authUrl: this.snapshot.authUrl,
      selfIp: this.snapshot.selfIp,
      selfDnsName: this.snapshot.selfDnsName,
      tailnetName: this.snapshot.tailnetName,
      hostname: this.snapshot.hostname,
      peers: this.snapshot.peers.slice(),
      error: this.snapshot.error,
      errorCode: this.snapshot.errorCode,
      controlUrl: this.snapshot.controlUrl,
      isCustomControlServer: this.snapshot.isCustomControlServer
    };
  }

  getStatus(): TailscaleStatus {
    return this.snapshot.state;
  }

  isReady(): boolean {
    return this.snapshot.state === 'running';
  }

  isEnabled(): boolean {
    return this.config.enabled;
  }

  shouldUseEmbeddedTunnel(): boolean {
    if (!this.isAvailable()) {
      return false;
    }
    if (!this.initialized) {
      return true;
    }
    return this.config.enabled ||
      this.snapshot.state === 'starting' ||
      this.snapshot.state === 'running';
  }

  async waitUntilReady(timeoutMs: number = 6000): Promise<boolean> {
    if (!this.isAvailable()) {
      return false;
    }
    if (this.isReady()) {
      return true;
    }
    if (this.snapshot.state === 'needs-login' || this.snapshot.state === 'error' || this.snapshot.state === 'unavailable') {
      return false;
    }
    if (this.initialized && !this.config.enabled && this.snapshot.state !== 'starting') {
      return false;
    }

    const boundedTimeout = Math.max(100, timeoutMs);
    return new Promise<boolean>((resolve) => {
      let settled = false;
      let timer: number = -1;
      let unsubStatus: (() => void) | null = null;
      const onInit = (): void => {
        if (this.isReady()) {
          finish(true);
        } else if (!this.config.enabled && this.snapshot.state !== 'starting') {
          finish(false);
        }
      };

      const finish = (ready: boolean): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (timer >= 0) {
          clearTimeout(timer);
          timer = -1;
        }
        if (unsubStatus) {
          unsubStatus();
          unsubStatus = null;
        }
        this.initListeners.delete(onInit);
        resolve(ready);
      };

      this.initListeners.add(onInit);
      unsubStatus = this.onStatusChange((status: TailscaleStatus) => {
        if (status === 'running') {
          finish(true);
        } else if (status === 'needs-login' || status === 'error' || status === 'unavailable') {
          finish(false);
        } else if (status === 'stopped' && this.initialized && !this.config.enabled) {
          finish(false);
        }
      });

      timer = setTimeout(() => {
        finish(this.isReady());
      }, boundedTimeout);
    });
  }

  private notifyInitComplete(): void {
    this.initListeners.forEach((listener: () => void) => {
      try {
        listener();
      } catch {
        // Isolate listener errors
      }
    });
    this.initListeners.clear();
  }

  private runSerialized<T>(op: () => Promise<T>): Promise<T> {
    const previous = this.lifecycleQueue;
    let releaseQueue: () => void = () => {};
    this.lifecycleQueue = new Promise<void>((resolve) => {
      releaseQueue = resolve;
    });
    return previous
      .then(() => op())
      .finally(() => {
        releaseQueue();
      });
  }

  init(context: common.UIAbilityContext): void {
    this.context = context;
    if (!this.prefs) {
      try {
        this.prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
        this.config = this.readConfigSync();
      } catch {
        this.prefs = null;
      }
    }

    this.activeControlUrl = this.config.controlUrl;
    this.activeHostname = this.config.hostname;

    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable', this.config.controlUrl, this.config.hostname));
      this.initialized = true;
      this.notifyInitComplete();
      return;
    }

    this.applySnapshot(createInitialTailscaleSnapshot(this.snapshot.state, this.config.controlUrl, this.config.hostname));
    this.ensureCallbackRegistered();
    this.initialized = true;

    const dnsServers = this.readSystemDnsServers();
    if (dnsServers.length > 0) {
      void this.updateNetwork(dnsServers, true, 'unknown');
    }

    if (this.config.enabled && this.snapshot.state === 'stopped') {
      void this.start();
    } else {
      void this.refreshStatus();
    }
    this.notifyInitComplete();
  }

  onStateChange(listener: (snapshot: TailscaleStateSnapshot) => void): () => void {
    this.stateListeners.add(listener);
    return () => {
      this.stateListeners.delete(listener);
    };
  }

  onStatusChange(listener: (status: TailscaleStatus) => void): () => void {
    this.statusListeners.add(listener);
    return () => {
      this.statusListeners.delete(listener);
    };
  }

  clearError(): void {
    if (this.snapshot.state === 'error') {
      this.applySnapshot(createInitialTailscaleSnapshot('stopped', this.config.controlUrl, this.config.hostname));
    }
  }

  async updateConfig(patch: Partial<EmbeddedTailscaleConfig>): Promise<EmbeddedTailscaleConfig> {
    let nextControlUrl = this.config.controlUrl;
    if (patch.controlUrl !== undefined) {
      const validation = validateControlUrl(patch.controlUrl);
      if (!validation.valid) {
        throw new Error(this.formatControlUrlError(validation.errorCode));
      }
      nextControlUrl = validation.normalizedUrl;
    }
    const next: EmbeddedTailscaleConfig = {
      enabled: patch.enabled !== undefined ? patch.enabled : this.config.enabled,
      hostname: patch.hostname !== undefined
        ? (patch.hostname.trim() || DEFAULT_HOSTNAME)
        : this.config.hostname,
      controlUrl: nextControlUrl
    };
    this.config = next;
    await this.saveConfig(next);
    return this.getConfig();
  }

  async setControlServer(
    rawUrl: string,
    options?: ControlServerSwitchOptions
  ): Promise<ControlServerSwitchResult> {
    return this.runSerialized(async (): Promise<ControlServerSwitchResult> => {
      const validation = validateControlUrl(rawUrl);
      const wasRunning = isTailscaleActiveState(this.snapshot.state);
      if (!validation.valid) {
        return {
          ok: false,
          changed: false,
          wasRunning,
          controlUrl: this.config.controlUrl,
          isCustomControlServer: this.isCustomControlServer(),
          errorCode: validation.errorCode,
          snapshot: this.getSnapshot()
        };
      }

      const nextUrl = validation.normalizedUrl;
      const changed = nextUrl !== this.config.controlUrl;
      const authKey = sanitizeTailscaleAuthKey(options?.authKey);
      const autoRestart = options?.autoRestart === true;

      if (!changed) {
        if (autoRestart && (authKey.length > 0 || !wasRunning)) {
          await this.startLocked({
            hostname: this.config.hostname,
            controlUrl: nextUrl,
            authKey: authKey.length > 0 ? authKey : undefined
          });
        }
        return {
          ok: true,
          changed: false,
          wasRunning,
          controlUrl: this.config.controlUrl,
          isCustomControlServer: this.isCustomControlServer(),
          errorCode: null,
          snapshot: this.getSnapshot()
        };
      }

      appLog.info(
        'OrcaTailscale',
        `switching control server custom=${String(nextUrl.length > 0)} host=${validation.displayHost} wasActive=${String(wasRunning)}`
      );

      this.lifecycleEpoch++;
      if (this.isAvailable() && this.snapshot.state !== 'stopped' && this.snapshot.state !== 'unavailable') {
        await this.stopNativeOnly(nextUrl, this.config.hostname);
      }

      await this.updateConfig({
        enabled: autoRestart,
        controlUrl: nextUrl
      });
      this.activeControlUrl = nextUrl;

      if (!this.isAvailable()) {
        this.applySnapshot(createInitialTailscaleSnapshot('unavailable', nextUrl, this.config.hostname));
      } else if (autoRestart) {
        await this.startLocked({
          hostname: this.config.hostname,
          controlUrl: nextUrl,
          authKey: authKey.length > 0 ? authKey : undefined
        });
      } else {
        this.applySnapshot(createInitialTailscaleSnapshot('stopped', nextUrl, this.config.hostname));
      }

      return {
        ok: true,
        changed: true,
        wasRunning,
        controlUrl: this.config.controlUrl,
        isCustomControlServer: this.isCustomControlServer(),
        errorCode: null,
        snapshot: this.getSnapshot()
      };
    });
  }

  async resetControlServer(options?: ControlServerSwitchOptions): Promise<ControlServerSwitchResult> {
    return this.setControlServer('', options);
  }

  async start(options?: EmbeddedTailscaleStartOptions): Promise<TailscaleStateSnapshot> {
    return this.runSerialized(() => this.startLocked(options));
  }

  private async startLocked(options?: EmbeddedTailscaleStartOptions): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable', this.config.controlUrl, this.config.hostname));
      return this.getSnapshot();
    }

    this.ensureCallbackRegistered();

    const hostname = (options?.hostname ?? this.config.hostname).trim() || DEFAULT_HOSTNAME;
    const rawControlUrl = options?.controlUrl !== undefined ? options.controlUrl : this.config.controlUrl;
    const validation = validateControlUrl(rawControlUrl);
    if (!validation.valid) {
      const code: TailscaleControlUrlErrorCode = validation.errorCode ?? 'invalid-url';
      this.applyError(this.formatControlUrlError(code), code);
      return this.getSnapshot();
    }

    const controlUrl = validation.normalizedUrl;
    const authKey = sanitizeTailscaleAuthKey(options?.authKey);

    if (shouldStopNativeBeforeStart(
      this.snapshot.state,
      this.activeControlUrl,
      this.activeHostname,
      controlUrl,
      hostname,
      authKey.length > 0
    )) {
      await this.stopNativeOnly(controlUrl, hostname);
    }

    this.lifecycleEpoch++;
    const opEpoch = this.lifecycleEpoch;

    await this.updateConfig({
      enabled: true,
      hostname,
      controlUrl
    });
    this.activeControlUrl = controlUrl;
    this.activeHostname = hostname;

    const dnsServers = this.readSystemDnsServers();
    const proxyInfo = await this.readSystemHttpProxy();
    await this.updateNetwork(dnsServers, true, 'unknown');

    const stateDir = this.resolveStateDir(controlUrl);
    const payload: NativeStartConfig = {
      stateDir,
      hostname,
      authKey: authKey.length > 0 ? authKey : undefined,
      controlUrl: controlUrl.length > 0 ? controlUrl : undefined,
      ephemeral: options?.ephemeral,
      dnsServers: dnsServers.length > 0 ? dnsServers : undefined,
      httpProxy: proxyInfo.httpProxy.length > 0 ? proxyInfo.httpProxy : undefined,
      noProxy: proxyInfo.noProxy.length > 0 ? proxyInfo.noProxy : undefined
    };

    appLog.info(
      'OrcaTailscale',
      `starting tsnet custom=${String(controlUrl.length > 0)} host=${validation.displayHost} hasAuthKey=${String(authKey.length > 0)}`
    );

    try {
      const raw = await Promise.resolve(tsnetNapi.start(JSON.stringify(payload)));
      if (opEpoch !== this.lifecycleEpoch) {
        return this.getSnapshot();
      }
      const resp = parseResponse(raw);
      if (resp.status) {
        this.applySnapshot(mergeNativeStatusSnapshot(resp.status, this.snapshot, controlUrl));
      } else if (!resp.ok) {
        const errMsg = resp.error ?? t('transport.tailscale.startFailed');
        this.applyError(errMsg, categorizeTailscaleError(errMsg, 'start-failed'));
      }
    } catch (err) {
      if (opEpoch !== this.lifecycleEpoch) {
        return this.getSnapshot();
      }
      const errMsg = err instanceof Error ? err.message : String(err);
      this.applyError(errMsg, categorizeTailscaleError(errMsg, 'start-failed'));
    }
    return this.getSnapshot();
  }

  async signIn(options?: string | EmbeddedTailscaleSignInOptions): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable', this.config.controlUrl, this.config.hostname));
      return this.getSnapshot();
    }

    const opts: EmbeddedTailscaleSignInOptions = typeof options === 'string'
      ? { hostname: options }
      : (options ?? {});
    const shouldOpenBrowser = opts.openBrowser !== false;
    const hasAuthKey = sanitizeTailscaleAuthKey(opts.authKey).length > 0;

    const started = await this.start({
      hostname: opts.hostname ?? this.config.hostname,
      controlUrl: opts.controlUrl !== undefined ? opts.controlUrl : this.config.controlUrl,
      authKey: opts.authKey,
      ephemeral: opts.ephemeral
    });
    const waitEpoch = this.lifecycleEpoch;

    if (
      started.state === 'running' ||
      started.state === 'error' ||
      started.state === 'stopped' ||
      started.state === 'unavailable'
    ) {
      return started;
    }
    if (started.authUrl) {
      if (shouldOpenBrowser && !hasAuthKey) {
        await this.openAuthUrl(started.authUrl);
      }
      return started;
    }

    const resolved = await new Promise<TailscaleStateSnapshot>((resolve) => {
      let done = false;
      let timer: number = -1;
      let unsub: (() => void) | null = null;
      const finish = (snap: TailscaleStateSnapshot): void => {
        if (done) {
          return;
        }
        done = true;
        if (timer >= 0) {
          clearTimeout(timer);
        }
        if (unsub) {
          unsub();
        }
        resolve(snap);
      };

      unsub = this.onStateChange((snap: TailscaleStateSnapshot) => {
        if (
          this.lifecycleEpoch !== waitEpoch ||
          snap.state === 'running' ||
          snap.state === 'error' ||
          snap.state === 'stopped' ||
          snap.authUrl.length > 0
        ) {
          finish(snap);
        }
      });

      timer = setTimeout(() => {
        finish(this.getSnapshot());
      }, 15000);

      void this.refreshStatus().then((snap: TailscaleStateSnapshot) => {
        if (
          this.lifecycleEpoch !== waitEpoch ||
          snap.state === 'running' ||
          snap.state === 'error' ||
          snap.state === 'stopped' ||
          snap.authUrl.length > 0
        ) {
          finish(snap);
        }
      });
    });

    if (
      resolved.authUrl &&
      resolved.state !== 'running' &&
      resolved.state !== 'stopped' &&
      this.lifecycleEpoch === waitEpoch &&
      shouldOpenBrowser &&
      !hasAuthKey
    ) {
      await this.openAuthUrl(resolved.authUrl);
    }
    return resolved;
  }

  async stop(): Promise<TailscaleStateSnapshot> {
    return this.runSerialized(async (): Promise<TailscaleStateSnapshot> => {
      this.lifecycleEpoch++;
      await this.updateConfig({ enabled: false });
      if (!this.isAvailable()) {
        return this.getSnapshot();
      }
      try {
        await Promise.resolve(tsnetNapi.stop());
        this.applySnapshot(createInitialTailscaleSnapshot('stopped', this.config.controlUrl, this.config.hostname));
      } catch (err) {
        const errMsg = err instanceof Error ? err.message : String(err);
        this.applyError(errMsg, categorizeTailscaleError(errMsg, 'unknown'));
      }
      return this.getSnapshot();
    });
  }

  async logout(): Promise<TailscaleStateSnapshot> {
    return this.runSerialized(async (): Promise<TailscaleStateSnapshot> => {
      if (!this.isAvailable() || this.snapshot.state === 'stopped') {
        return this.getSnapshot();
      }
      this.lifecycleEpoch++;
      const opEpoch = this.lifecycleEpoch;
      try {
        const raw = await Promise.resolve(tsnetNapi.logout());
        if (opEpoch !== this.lifecycleEpoch) {
          return this.getSnapshot();
        }
        const resp = parseResponse(raw);
        if (resp.status) {
          this.applySnapshot(mergeNativeStatusSnapshot(resp.status, this.snapshot, this.activeControlUrl));
        } else if (!resp.ok) {
          const errMsg = resp.error ?? t('transport.tailscale.logoutFailed');
          this.applyError(errMsg, categorizeTailscaleError(errMsg, 'logout-failed'));
        }
      } catch (err) {
        if (opEpoch !== this.lifecycleEpoch) {
          return this.getSnapshot();
        }
        const errMsg = err instanceof Error ? err.message : String(err);
        this.applyError(errMsg, categorizeTailscaleError(errMsg, 'logout-failed'));
      }
      return this.getSnapshot();
    });
  }

  async refreshStatus(): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      return this.getSnapshot();
    }
    const epoch = this.lifecycleEpoch;
    try {
      const raw = await Promise.resolve(tsnetNapi.status());
      if (epoch !== this.lifecycleEpoch) {
        return this.getSnapshot();
      }
      const resp = parseResponse(raw);
      if (resp.status) {
        const controlUrl = isTailscaleActiveState(this.snapshot.state)
          ? this.activeControlUrl
          : this.config.controlUrl;
        this.applySnapshot(mergeNativeStatusSnapshot(resp.status, this.snapshot, controlUrl));
      }
    } catch {
      // Keep last known snapshot on transient poll failure
    }
    return this.getSnapshot();
  }

  async openTunnel(targetHostPort: string): Promise<OpenedTunnel | null> {
    if (!this.isAvailable() || !this.isReady()) {
      return null;
    }
    try {
      const raw = await Promise.resolve(tsnetNapi.openTunnel(targetHostPort));
      const resp = parseResponse(raw);
      if (resp.ok && resp.tunnelId && resp.localPort && resp.localAddr) {
        return {
          tunnelId: resp.tunnelId,
          localPort: resp.localPort,
          localAddr: resp.localAddr
        };
      }
      appLog.warn('OrcaTailscale', `openTunnel failed target=${targetHostPort} err=${resp.error ?? 'unknown'}`);
      return null;
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      appLog.warn('OrcaTailscale', `openTunnel threw target=${targetHostPort} err=${message}`);
      return null;
    }
  }

  async closeTunnel(tunnelId: string): Promise<void> {
    if (!this.isAvailable() || !tunnelId) {
      return;
    }
    try {
      await Promise.resolve(tsnetNapi.closeTunnel(tunnelId));
    } catch {
      // Best-effort cleanup
    }
  }

  async updateNetwork(dnsServers: string[], online: boolean, bearer: string): Promise<void> {
    if (!this.isAvailable()) {
      return;
    }
    const effectiveDns = dnsServers.length > 0 ? dnsServers : this.readSystemDnsServers();
    const proxyInfo = await this.readSystemHttpProxy();
    const payload: NativeNetworkPayload = {
      dnsServers: effectiveDns,
      online,
      bearer,
      httpProxy: proxyInfo.httpProxy,
      noProxy: proxyInfo.noProxy
    };
    try {
      await Promise.resolve(tsnetNapi.updateNetwork(JSON.stringify(payload)));
    } catch {
      // Best-effort network update
    }
  }

  async readSystemHttpProxy(): Promise<SystemHttpProxyInfo> {
    try {
      const proxy = await connection.getDefaultHttpProxy();
      if (proxy && proxy.host && proxy.host.trim().length > 0 && proxy.port > 0) {
        const host = proxy.host.trim();
        const httpProxy = `http://${host}:${proxy.port}`;
        const exclusions: string[] = ['127.0.0.1', 'localhost'];
        if (Array.isArray(proxy.exclusionList)) {
          for (const item of proxy.exclusionList) {
            if (typeof item === 'string' && item.trim().length > 0) {
              exclusions.push(item.trim());
            }
          }
        }
        appLog.info('OrcaTsnetNapi', `system httpProxy=${httpProxy}`);
        return {
          httpProxy,
          noProxy: exclusions.join(',')
        };
      }
    } catch {
      // Proxy query unavailable
    }
    return { httpProxy: '', noProxy: '' };
  }

  async setForeground(foreground: boolean): Promise<void> {
    if (!this.isAvailable()) {
      return;
    }
    try {
      await Promise.resolve(tsnetNapi.setForeground(foreground));
      if (foreground && this.config.enabled) {
        void this.refreshStatus();
      }
    } catch {
      // Best-effort lifecycle notification
    }
  }

  async openAuthUrl(urlOverride?: string): Promise<boolean> {
    const targetUrl = (urlOverride ?? this.snapshot.authUrl).trim();
    if (!targetUrl || !this.context) {
      return false;
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: targetUrl
    };
    try {
      await this.context.startAbility(want);
      return true;
    } catch {
      return false;
    }
  }

  readSystemDnsServers(): string[] {
    const servers: string[] = [];
    try {
      const netHandle = connection.getDefaultNetSync();
      if (!netHandle || netHandle.netId <= 0) {
        return servers;
      }
      const props = connection.getConnectionPropertiesSync(netHandle);
      if (props && Array.isArray(props.dnses)) {
        for (const dns of props.dnses) {
          if (dns && typeof dns.address === 'string' && dns.address.trim().length > 0) {
            servers.push(dns.address.trim());
          }
        }
      }
    } catch {
      // NetworkKit may be unavailable in Previewer or when offline
    }
    return servers;
  }

  private async stopNativeOnly(nextControlUrl: string, nextHostname: string): Promise<void> {
    try {
      await Promise.resolve(tsnetNapi.stop());
    } catch {
      // Best-effort native stop before switching control server or restarting
    }
    this.applySnapshot(createInitialTailscaleSnapshot('stopped', nextControlUrl, nextHostname));
  }

  private resolveBaseFilesDir(): string {
    if (this.context && this.context.filesDir) {
      return this.context.filesDir;
    }
    return '/data/storage/el2/base/haps/entry/files';
  }

  private resolveStateDir(controlUrl: string): string {
    return resolveControlServerStateDir(this.resolveBaseFilesDir(), controlUrl);
  }

  private formatControlUrlError(errorCode: TailscaleControlUrlErrorCode | null): string {
    switch (errorCode) {
      case 'invalid-scheme':
        return 'Control server URL must start with http:// or https://';
      case 'missing-host':
        return 'Control server URL must include a valid host';
      case 'unsupported-credentials':
        return 'Control server URL must not include embedded credentials';
      case 'has-query-or-fragment':
        return 'Control server URL must not include query parameters or fragments';
      default:
        return 'Invalid control server URL';
    }
  }

  private ensureCallbackRegistered(): void {
    if (this.callbackRegistered || !this.isAvailable()) {
      return;
    }
    try {
      tsnetNapi.setEventCallback((eventJson: string) => {
        try {
          const parsed = JSON.parse(eventJson) as NativeStatusSnapshotInput;
          if (!parsed.state) {
            return;
          }
          const prevStatus = this.snapshot.state;
          const nextSnap = mergeNativeStatusSnapshot(parsed, this.snapshot, this.activeControlUrl);
          this.applySnapshot(nextSnap);
          if (nextSnap.state === 'running' && (prevStatus !== 'running' || !nextSnap.selfIp || !nextSnap.tailnetName)) {
            void this.refreshStatus();
          }
        } catch {
          // Ignore malformed native event
        }
      });
      this.callbackRegistered = true;
    } catch {
      this.callbackRegistered = false;
    }
  }

  private applyError(message: string, errorCode: TailscaleErrorCode = 'unknown'): void {
    appLog.error('OrcaTailscale', `tailscale error code=${errorCode || 'unknown'} detail=${message}`);
    const next: TailscaleStateSnapshot = {
      state: 'error',
      backendState: this.snapshot.backendState,
      authUrl: this.snapshot.authUrl,
      selfIp: '',
      selfDnsName: '',
      tailnetName: '',
      hostname: this.snapshot.hostname,
      peers: [],
      error: message,
      errorCode,
      controlUrl: this.config.controlUrl,
      isCustomControlServer: this.config.controlUrl.length > 0
    };
    this.applySnapshot(next);
  }

  private applySnapshot(next: TailscaleStateSnapshot): void {
    const prevStatus = this.snapshot.state;
    this.snapshot = next;

    const copy = this.getSnapshot();
    this.stateListeners.forEach((listener: (snap: TailscaleStateSnapshot) => void) => {
      try {
        listener(copy);
      } catch {
        // Isolate subscriber errors
      }
    });

    if (prevStatus !== next.state) {
      const onlinePeers = next.peers.filter((peer: TailscalePeer) => peer.online).length;
      appLog.info(
        'OrcaTailscale',
        `state ${prevStatus} -> ${next.state} backend=${next.backendState || 'unknown'} custom=${String(next.isCustomControlServer)} peers=${onlinePeers}/${next.peers.length} hasIp=${String(Boolean(next.selfIp))}`
      );
      this.statusListeners.forEach((listener: (status: TailscaleStatus) => void) => {
        try {
          listener(next.state);
        } catch {
          // Isolate subscriber errors
        }
      });
    }
  }

  private readConfigSync(): EmbeddedTailscaleConfig {
    if (!this.prefs) {
      return this.config;
    }
    try {
      const raw = this.prefs.getSync(CONFIG_KEY, '') as string;
      if (!raw) {
        return this.config;
      }
      const parsed = JSON.parse(raw) as Partial<EmbeddedTailscaleConfig>;
      const rawControlUrl = typeof parsed.controlUrl === 'string' ? parsed.controlUrl : '';
      const validation = validateControlUrl(rawControlUrl);
      return {
        enabled: parsed.enabled === true,
        hostname: typeof parsed.hostname === 'string' && parsed.hostname.trim().length > 0
          ? parsed.hostname.trim()
          : DEFAULT_HOSTNAME,
        controlUrl: validation.valid ? validation.normalizedUrl : ''
      };
    } catch {
      return this.config;
    }
  }

  private async saveConfig(cfg: EmbeddedTailscaleConfig): Promise<void> {
    if (!this.prefs) {
      return;
    }
    try {
      const persisted: EmbeddedTailscaleConfig = {
        enabled: cfg.enabled,
        hostname: cfg.hostname,
        controlUrl: cfg.controlUrl
      };
      this.prefs.putSync(CONFIG_KEY, JSON.stringify(persisted));
      await this.prefs.flush();
    } catch {
      // Ignore persistence write error
    }
  }
}

export const embeddedTailscaleService: EmbeddedTailscaleService = new EmbeddedTailscaleService();
