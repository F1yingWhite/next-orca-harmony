import { preferences } from '@kit.ArkData';
import { common, Want } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import { appLog } from '../platform/diagnostic-log-service';
import tsnetNapi from 'libtsnet_napi.so';
import { t } from '../i18n/harmony-i18n';
import {
  createInitialTailscaleSnapshot,
  EmbeddedTailscaleConfig,
  EmbeddedTailscaleStartOptions,
  OpenedTunnel,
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
  status?: NativeStatusPayload;
  tunnelId?: string;
  localPort?: number;
  localAddr?: string;
}

interface NativeStatusPayload {
  log?: string;
  state?: string;
  backendState?: string;
  authUrl?: string;
  selfIp?: string;
  selfDnsName?: string;
  tailnetName?: string;
  hostname?: string;
  peers?: TailscalePeer[];
  error?: string;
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

function normalizeStatus(raw: string | undefined): TailscaleStatus {
  switch (raw) {
    case 'running':
      return 'running';
    case 'needs-login':
      return 'needs-login';
    case 'starting':
      return 'starting';
    case 'stopped':
      return 'stopped';
    case 'error':
      return 'error';
    case 'unavailable':
      return 'unavailable';
    default:
      return 'stopped';
  }
}

function parseSnapshot(raw: NativeStatusPayload | undefined, fallback: TailscaleStateSnapshot): TailscaleStateSnapshot {
  if (!raw) {
    return fallback;
  }
  return {
    state: normalizeStatus(raw.state),
    backendState: raw.backendState ?? fallback.backendState,
    authUrl: raw.authUrl ?? '',
    selfIp: raw.selfIp ?? '',
    selfDnsName: raw.selfDnsName ?? '',
    tailnetName: raw.tailnetName ?? '',
    hostname: raw.hostname || fallback.hostname,
    peers: Array.isArray(raw.peers) ? raw.peers : fallback.peers,
    error: raw.error ?? ''
  };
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
      error: this.snapshot.error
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

    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable'));
      this.initialized = true;
      this.notifyInitComplete();
      return;
    }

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

  async updateConfig(patch: Partial<EmbeddedTailscaleConfig>): Promise<EmbeddedTailscaleConfig> {
    const next: EmbeddedTailscaleConfig = {
      enabled: patch.enabled !== undefined ? patch.enabled : this.config.enabled,
      hostname: patch.hostname !== undefined
        ? (patch.hostname.trim() || DEFAULT_HOSTNAME)
        : this.config.hostname,
      controlUrl: patch.controlUrl !== undefined ? patch.controlUrl.trim() : this.config.controlUrl
    };
    this.config = next;
    await this.saveConfig(next);
    return this.getConfig();
  }

  async start(options?: EmbeddedTailscaleStartOptions): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable'));
      return this.getSnapshot();
    }

    this.ensureCallbackRegistered();

    const hostname = (options?.hostname ?? this.config.hostname).trim() || DEFAULT_HOSTNAME;
    const controlUrl = (options?.controlUrl ?? this.config.controlUrl).trim();
    const authKey = (options?.authKey ?? '').trim();

    await this.updateConfig({
      enabled: true,
      hostname,
      controlUrl
    });

    const dnsServers = this.readSystemDnsServers();
    const proxyInfo = await this.readSystemHttpProxy();
    await this.updateNetwork(dnsServers, true, 'unknown');

    const stateDir = this.resolveStateDir();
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

    try {
      const raw = await Promise.resolve(tsnetNapi.start(JSON.stringify(payload)));
      const resp = parseResponse(raw);
      if (resp.status) {
        this.applySnapshot(parseSnapshot(resp.status, this.snapshot));
      } else if (!resp.ok) {
        this.applyError(resp.error ?? t('transport.tailscale.startFailed'));
      }
    } catch (err) {
      this.applyError(err instanceof Error ? err.message : String(err));
    }
    return this.getSnapshot();
  }

  async signIn(hostname?: string): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      this.applySnapshot(createInitialTailscaleSnapshot('unavailable'));
      return this.getSnapshot();
    }

    const started = await this.start({
      hostname: hostname ?? this.config.hostname,
      controlUrl: ''
    });
    if (started.state === 'running' || started.state === 'error') {
      return started;
    }
    if (started.authUrl) {
      await this.openAuthUrl(started.authUrl);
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
        if (snap.state === 'running' || snap.state === 'error' || snap.authUrl.length > 0) {
          finish(snap);
        }
      });

      timer = setTimeout(() => {
        finish(this.getSnapshot());
      }, 15000);

      void this.refreshStatus().then((snap: TailscaleStateSnapshot) => {
        if (snap.state === 'running' || snap.state === 'error' || snap.authUrl.length > 0) {
          finish(snap);
        }
      });
    });

    if (resolved.authUrl && resolved.state !== 'running') {
      await this.openAuthUrl(resolved.authUrl);
    }
    return resolved;
  }

  async stop(): Promise<TailscaleStateSnapshot> {
    await this.updateConfig({ enabled: false });
    if (!this.isAvailable()) {
      return this.getSnapshot();
    }
    try {
      const raw = await Promise.resolve(tsnetNapi.stop());
      const resp = parseResponse(raw);
      if (resp.status) {
        this.applySnapshot(parseSnapshot(resp.status, createInitialTailscaleSnapshot('stopped')));
      } else {
        this.applySnapshot(createInitialTailscaleSnapshot('stopped'));
      }
    } catch (err) {
      this.applyError(err instanceof Error ? err.message : String(err));
    }
    return this.getSnapshot();
  }

  async logout(): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      return this.getSnapshot();
    }
    try {
      const raw = await Promise.resolve(tsnetNapi.logout());
      const resp = parseResponse(raw);
      if (resp.status) {
        this.applySnapshot(parseSnapshot(resp.status, this.snapshot));
      } else if (!resp.ok) {
        this.applyError(resp.error ?? t('transport.tailscale.logoutFailed'));
      }
    } catch (err) {
      this.applyError(err instanceof Error ? err.message : String(err));
    }
    return this.getSnapshot();
  }

  async refreshStatus(): Promise<TailscaleStateSnapshot> {
    if (!this.isAvailable()) {
      return this.getSnapshot();
    }
    try {
      const raw = await Promise.resolve(tsnetNapi.status());
      const resp = parseResponse(raw);
      if (resp.status) {
        this.applySnapshot(parseSnapshot(resp.status, this.snapshot));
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

  private resolveStateDir(): string {
    if (this.context && this.context.filesDir) {
      return `${this.context.filesDir}/tailscale`;
    }
    return '/data/storage/el2/base/haps/entry/files/tailscale';
  }

  private ensureCallbackRegistered(): void {
    if (this.callbackRegistered || !this.isAvailable()) {
      return;
    }
    try {
      tsnetNapi.setEventCallback((eventJson: string) => {
        try {
          const parsed = JSON.parse(eventJson) as NativeStatusPayload;
          if (!parsed.state) {
            return;
          }
          const prevStatus = this.snapshot.state;
          const nextSnap = parseSnapshot(parsed, this.snapshot);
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

  private applyError(message: string): void {
    appLog.error('OrcaTailscale', `tailscale error=${message}`);
    const next: TailscaleStateSnapshot = {
      state: 'error',
      backendState: this.snapshot.backendState,
      authUrl: this.snapshot.authUrl,
      selfIp: this.snapshot.selfIp,
      selfDnsName: this.snapshot.selfDnsName,
      tailnetName: this.snapshot.tailnetName,
      hostname: this.snapshot.hostname,
      peers: this.snapshot.peers,
      error: message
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
        `state ${prevStatus} -> ${next.state} backend=${next.backendState || 'unknown'} peers=${onlinePeers}/${next.peers.length} hasIp=${String(Boolean(next.selfIp))}`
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
      return {
        enabled: parsed.enabled === true,
        hostname: typeof parsed.hostname === 'string' && parsed.hostname.trim().length > 0
          ? parsed.hostname.trim()
          : DEFAULT_HOSTNAME,
        controlUrl: typeof parsed.controlUrl === 'string' ? parsed.controlUrl.trim() : ''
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
      this.prefs.putSync(CONFIG_KEY, JSON.stringify(cfg));
      await this.prefs.flush();
    } catch {
      // Ignore persistence write error
    }
  }
}

export const embeddedTailscaleService: EmbeddedTailscaleService = new EmbeddedTailscaleService();
