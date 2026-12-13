import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { NetworkBearer, NetworkSnapshot } from './transport-types';
import { getTailscaleBridge } from './tailscale-bridge';
import { appLog } from '../platform/diagnostic-log-service';

const NETWORK_DEBOUNCE_MS = 250;

export type LifecycleListener = (foreground: boolean) => void;
export type NetworkListener = (snapshot: NetworkSnapshot) => void;

export class AppLifecycleBus {
  private foreground: boolean = true;
  private wasBackgrounded: boolean = false;
  private lastBackgroundResumeAt: number | null = null;
  private readonly listeners: Set<LifecycleListener> = new Set();

  isForeground(): boolean {
    return this.foreground;
  }

  isInBackground(): boolean {
    return !this.foreground;
  }

  getLastBackgroundResumeAt(): number | null {
    return this.lastBackgroundResumeAt;
  }

  notifyForeground(): void {
    if (this.foreground) {
      return;
    }
    this.foreground = true;
    if (this.wasBackgrounded) {
      this.wasBackgrounded = false;
      this.lastBackgroundResumeAt = Date.now();
    }
    getTailscaleBridge().setForeground(true);
    this.listeners.forEach((listener: LifecycleListener) => {
      try {
        listener(true);
      } catch {
        // Ignore listener failure
      }
    });
  }

  notifyBackground(): void {
    if (!this.foreground) {
      return;
    }
    this.foreground = false;
    this.wasBackgrounded = true;
    getTailscaleBridge().setForeground(false);
    this.listeners.forEach((listener: LifecycleListener) => {
      try {
        listener(false);
      } catch {
        // Ignore listener failure
      }
    });
  }

  subscribe(listener: LifecycleListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }
}

export class HarmonyNetworkMonitor {
  private netConn: connection.NetConnection | null = null;
  private started: boolean = false;
  private debounceTimer: number = -1;
  private lastSnapshot: NetworkSnapshot = {
    online: true,
    bearer: 'unknown',
    fingerprint: null,
    updatedAt: Date.now()
  };
  private readonly listeners: Set<NetworkListener> = new Set();

  getSnapshot(): NetworkSnapshot {
    return {
      online: this.lastSnapshot.online,
      bearer: this.lastSnapshot.bearer,
      fingerprint: this.lastSnapshot.fingerprint,
      updatedAt: this.lastSnapshot.updatedAt
    };
  }

  subscribe(listener: NetworkListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  start(): void {
    if (this.started) {
      return;
    }
    this.started = true;
    try {
      const conn = connection.createNetConnection();
      this.netConn = conn;
      conn.on('netAvailable', (_handle: connection.NetHandle) => {
        this.scheduleRefresh();
      });
      conn.on('netCapabilitiesChange', (_data: connection.NetCapabilityInfo) => {
        this.scheduleRefresh();
      });
      conn.on('netConnectionPropertiesChange', (_data: connection.NetConnectionPropertyInfo) => {
        this.scheduleRefresh();
      });
      conn.on('netLost', (_handle: connection.NetHandle) => {
        this.scheduleRefresh();
      });
      conn.on('netUnavailable', () => {
        this.scheduleRefresh();
      });
      conn.register((error: BusinessError) => {
        if (!error) {
          this.scheduleRefresh();
        }
      });
    } catch {
      // Fallback gracefully if NetworkKit is unavailable in preview/test
      this.started = false;
    }
  }

  stop(): void {
    if (!this.started) {
      return;
    }
    this.started = false;
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    const conn = this.netConn;
    this.netConn = null;
    if (conn) {
      try {
        conn.unregister(() => {});
      } catch {
        // Ignore unregister failure
      }
    }
  }

  notifyExternalHandover(): void {
    if (!this.started) {
      return;
    }
    this.scheduleRefresh();
  }

  private scheduleRefresh(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
    }
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = -1;
      void this.inspectAndPublish();
    }, NETWORK_DEBOUNCE_MS);
  }

  private async inspectAndPublish(): Promise<void> {
    try {
      const targetHandle = await connection.getDefaultNet();
      if (!targetHandle || targetHandle.netId === 0) {
        this.publish({
          online: false,
          hasInternet: false,
          bearer: 'none',
          fingerprint: null,
          updatedAt: Date.now()
        });
        return;
      }
      const caps = await connection.getNetCapabilities(targetHandle);
      const bearer = classifyBearer(caps.bearerTypes);
      if (bearer === 'none') {
        this.publish({
          online: false,
          hasInternet: false,
          bearer: 'none',
          fingerprint: null,
          updatedAt: Date.now()
        });
        return;
      }
      const hasInternet = hasInternetCapability(caps.networkCap);
      let fingerprint: string | null = bearer;
      if (bearer === 'wifi' || bearer === 'ethernet') {
        try {
          const props = await connection.getConnectionProperties(targetHandle);
          const subnet = extractIpv4Slash24(props);
          if (subnet) {
            fingerprint = `${bearer}:${subnet}`;
          }
        } catch {
          // Keep bearer-level fingerprint if properties lookup fails
        }
      }
      this.publish({
        online: true,
        hasInternet,
        bearer,
        fingerprint,
        updatedAt: Date.now()
      });
    } catch {
      this.publish({
        online: false,
        hasInternet: false,
        bearer: 'none',
        fingerprint: null,
        updatedAt: Date.now()
      });
    }
  }

  private publish(next: NetworkSnapshot): void {
    if (
      next.online === this.lastSnapshot.online &&
      next.hasInternet === this.lastSnapshot.hasInternet &&
      next.bearer === this.lastSnapshot.bearer &&
      next.fingerprint === this.lastSnapshot.fingerprint
    ) {
      return;
    }
    this.lastSnapshot = next;
    appLog.info(
      'OrcaNet',
      `network changed online=${String(next.online)} internet=${String(next.hasInternet)} bearer=${next.bearer} fp=${next.fingerprint ?? 'none'}`
    );
    getTailscaleBridge().notifyNetworkChanged(next);
    this.listeners.forEach((listener: NetworkListener) => {
      try {
        listener(next);
      } catch {
        // Ignore listener failure
      }
    });
  }
}

function hasInternetCapability(networkCap: Array<connection.NetCap> | undefined): boolean {
  if (!networkCap || networkCap.length === 0) {
    return false;
  }
  for (let i = 0; i < networkCap.length; i++) {
    if (networkCap[i] === connection.NetCap.NET_CAPABILITY_INTERNET) {
      return true;
    }
  }
  return false;
}

function classifyBearer(bearerTypes: Array<connection.NetBearType> | undefined): NetworkBearer {
  if (!bearerTypes || bearerTypes.length === 0) {
    return 'unknown';
  }
  for (let i = 0; i < bearerTypes.length; i++) {
    if (bearerTypes[i] === connection.NetBearType.BEARER_WIFI) {
      return 'wifi';
    }
  }
  for (let i = 0; i < bearerTypes.length; i++) {
    if (bearerTypes[i] === connection.NetBearType.BEARER_ETHERNET) {
      return 'ethernet';
    }
  }
  for (let i = 0; i < bearerTypes.length; i++) {
    if (bearerTypes[i] === connection.NetBearType.BEARER_CELLULAR) {
      return 'cellular';
    }
  }
  for (let i = 0; i < bearerTypes.length; i++) {
    if (bearerTypes[i] === connection.NetBearType.BEARER_VPN) {
      return 'vpn';
    }
  }
  return 'unknown';
}

function extractIpv4Slash24(props: connection.ConnectionProperties): string | null {
  const linkAddresses = props.linkAddresses;
  if (!linkAddresses || linkAddresses.length === 0) {
    return null;
  }
  for (let i = 0; i < linkAddresses.length; i++) {
    const addr = linkAddresses[i]?.address?.address;
    if (typeof addr !== 'string') {
      continue;
    }
    const parts = addr.split('.');
    if (parts.length === 4 && parts[0] !== '127') {
      return `${parts[0]}.${parts[1]}.${parts[2]}`;
    }
  }
  return null;
}

export const appLifecycleBus = new AppLifecycleBus();
export const networkMonitor = new HarmonyNetworkMonitor();
