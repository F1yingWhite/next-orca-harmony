import { huks } from '@kit.UniversalKeystoreKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  hashRelayCredential as adapterHashRelayCredential,
  MobileRelayCredentialBundle,
  MobileRelayCredentialBundleSchema,
  PendingRelayCredentialEntry,
  RelayCredentialEntry
} from '../mobile/orca-mobile';
import { fromBase64, fromUtf8, hostFingerprint, randomBytes, toBase64, utf8 } from '../security/byte-codec';
import { isCanonicalHttpsOrigin, PairingOffer } from '../security/pairing-codec';
import { ConnectionPreference, MobileRelayEndpoint } from '../protocol/connection-types';
import { t } from '../i18n/harmony-i18n';

const KEY_ALIAS = 'orca.harmony.host-secrets.v1';
const STORE_NAME = 'orca-harmony-hosts';
const HOSTS_KEY = 'hosts';
const SECRET_PREFIX = 'secret:';

export interface PairedHost {
  id: string;
  name: string;
  endpoint: string;
  publicKeyB64: string;
  fingerprint: string;
  vpnEndpoint?: string;
  relay?: MobileRelayEndpoint;
  connectionPreference?: ConnectionPreference;
}

export interface RelayCredentialRecord {
  token: string;
  version: number;
  expiresAt: number;
}

interface StoredSecret {
  token: string;
  relayResumeToken?: string;
  relayResumeHash?: string;
  relayResumeVersion?: number;
  relayResumeExpiresAt?: number;
  relayGrace?: RelayCredentialEntry;
  relayPending?: PendingRelayCredentialEntry;
}

function parseConnectionPreference(value: Object | undefined): ConnectionPreference | undefined {
  if (value === 'auto' || value === 'direct' || value === 'tailscale' || value === 'relay') {
    return value as ConnectionPreference;
  }
  return undefined;
}

function parseStoredRelay(value: Object | undefined): MobileRelayEndpoint | undefined {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return undefined;
  }
  const rec = value as Record<string, Object>;
  const directorUrl = rec['directorUrl'];
  const cellUrl = rec['cellUrl'];
  const relayHostId = rec['relayHostId'];
  const assignmentEpoch = rec['assignmentEpoch'];
  if (rec['v'] !== 1 || rec['e2eeFraming'] !== 2 ||
    typeof directorUrl !== 'string' || !isCanonicalHttpsOrigin(directorUrl) ||
    typeof cellUrl !== 'string' || !isCanonicalHttpsOrigin(cellUrl) ||
    typeof relayHostId !== 'string' || relayHostId.length === 0 ||
    typeof assignmentEpoch !== 'number' || !Number.isInteger(assignmentEpoch) || assignmentEpoch < 0) {
    return undefined;
  }
  return {
    v: 1,
    directorUrl,
    cellUrl,
    assignmentEpoch,
    relayHostId,
    e2eeFraming: 2
  };
}

export class HostStore {
  private readonly store: preferences.Preferences | null;
  readonly initError: string;
  private writeQueue: Promise<void> = Promise.resolve();

  constructor(context: common.Context) {
    let resolvedStore: preferences.Preferences | null = null;
    let resolvedError = '';
    try {
      resolvedStore = preferences.getPreferencesSync(context, { name: STORE_NAME });
    } catch (err) {
      resolvedError = err instanceof Error ? err.message : String(err);
    }
    this.store = resolvedStore;
    this.initError = resolvedError;
  }

  private requireStore(): preferences.Preferences {
    if (!this.store) {
      throw new Error(this.initError || t('transport.persistence.credentialUnavailable'));
    }
    return this.store;
  }

  private enqueueWrite<T>(action: () => Promise<T>): Promise<T> {
    const prev = this.writeQueue;
    const next = prev.catch(() => {}).then(action);
    this.writeQueue = next.then(() => {}, () => {});
    return next;
  }

  listHosts(): PairedHost[] {
    if (!this.store) {
      return [];
    }
    try {
      const raw = this.store.getSync(HOSTS_KEY, '[]') as string;
      const rows = JSON.parse(raw) as Record<string, Object>[];
      const hosts: PairedHost[] = [];
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        if (typeof row['id'] === 'string' && typeof row['name'] === 'string' &&
          typeof row['endpoint'] === 'string' && typeof row['publicKeyB64'] === 'string' &&
          typeof row['fingerprint'] === 'string') {
          const host: PairedHost = {
            id: row['id'] as string,
            name: row['name'] as string,
            endpoint: row['endpoint'] as string,
            publicKeyB64: row['publicKeyB64'] as string,
            fingerprint: row['fingerprint'] as string
          };
          if (typeof row['vpnEndpoint'] === 'string' && (row['vpnEndpoint'] as string).length > 0) {
            host.vpnEndpoint = row['vpnEndpoint'] as string;
          }
          const relay = parseStoredRelay(row['relay']);
          if (relay) {
            host.relay = relay;
          }
          const pref = parseConnectionPreference(row['connectionPreference']);
          if (pref) {
            host.connectionPreference = pref;
          }
          hosts.push(host);
        }
      }
      return hosts;
    } catch {
      return [];
    }
  }

  async saveHost(offer: PairingOffer, relay?: MobileRelayEndpoint): Promise<PairedHost> {
    return this.enqueueWrite(async () => {
      const fingerprint = hostFingerprint(offer.publicKeyB64);
      const id = `direct:${fingerprint.replace(/ /g, '')}`;
      const existingList = this.listHosts();
      const prev = existingList.find((item: PairedHost) => item.id === id);
      const host: PairedHost = {
        id,
        name: offer.hostName,
        endpoint: offer.endpoint,
        publicKeyB64: offer.publicKeyB64,
        fingerprint
      };
      if (prev?.vpnEndpoint) {
        host.vpnEndpoint = prev.vpnEndpoint;
      }
      if (relay) {
        host.relay = relay;
      } else if (prev?.relay) {
        host.relay = prev.relay;
      }
      if (prev?.connectionPreference) {
        host.connectionPreference = prev.connectionPreference;
      }

      let nextSecret: StoredSecret = { token: offer.deviceToken };
      const prevSecret = await this.readSecretOrNull(id);
      if (prevSecret?.relayResumeToken) {
        nextSecret.relayResumeToken = prevSecret.relayResumeToken;
        nextSecret.relayResumeHash = prevSecret.relayResumeHash;
        nextSecret.relayResumeVersion = prevSecret.relayResumeVersion;
        nextSecret.relayResumeExpiresAt = prevSecret.relayResumeExpiresAt;
        nextSecret.relayGrace = prevSecret.relayGrace;
        nextSecret.relayPending = prevSecret.relayPending;
      }

      const store = this.requireStore();
      const encrypted = await this.encryptSecret(id, nextSecret);
      const hosts = existingList.filter((item: PairedHost) => item.id !== id);
      hosts.push(host);
      store.putSync(SECRET_PREFIX + id, encrypted);
      store.putSync(HOSTS_KEY, JSON.stringify(hosts));
      await store.flush();
      return host;
    });
  }

  async offerForHost(host: PairedHost): Promise<PairingOffer> {
    const secret = await this.readSecret(host.id);
    return {
      endpoint: host.endpoint,
      publicKeyB64: host.publicKeyB64,
      deviceToken: secret.token,
      hostName: host.name
    };
  }

  async relayCredentialForHost(host: PairedHost): Promise<RelayCredentialRecord | null> {
    const secret = await this.readSecretOrNull(host.id);
    if (!secret || !secret.relayResumeToken) {
      return null;
    }
    return {
      token: secret.relayResumeToken,
      version: secret.relayResumeVersion ?? 1,
      expiresAt: secret.relayResumeExpiresAt ?? 0
    };
  }

  async getRelayCredentialBundle(host: PairedHost): Promise<MobileRelayCredentialBundle | null> {
    const secret = await this.readSecretOrNull(host.id);
    if (!secret || !secret.relayResumeToken) {
      return null;
    }
    const currentHash = secret.relayResumeHash || adapterHashRelayCredential(secret.relayResumeToken);
    const raw: MobileRelayCredentialBundle = {
      v: 1,
      hostId: host.id,
      deviceToken: secret.token,
      current: {
        token: secret.relayResumeToken,
        hash: currentHash,
        version: secret.relayResumeVersion ?? 1,
        expiresAt: secret.relayResumeExpiresAt ?? 0
      },
      grace: secret.relayGrace,
      pending: secret.relayPending
    };
    try {
      return MobileRelayCredentialBundleSchema.parse(raw as Object);
    } catch {
      return raw;
    }
  }

  async saveRelayCredentialBundle(hostId: string, bundle: MobileRelayCredentialBundle): Promise<void> {
    return this.enqueueWrite(async () => {
      const secret = await this.readSecret(hostId);
      secret.relayResumeToken = bundle.current.token;
      secret.relayResumeHash = bundle.current.hash;
      secret.relayResumeVersion = bundle.current.version;
      secret.relayResumeExpiresAt = bundle.current.expiresAt;
      secret.relayGrace = bundle.grace;
      secret.relayPending = bundle.pending;
      const store = this.requireStore();
      store.putSync(SECRET_PREFIX + hostId, await this.encryptSecret(hostId, secret));
      await store.flush();
    });
  }

  async saveRelayCredential(
    hostId: string,
    resumeToken: string,
    version: number,
    expiresAt: number
  ): Promise<void> {
    return this.enqueueWrite(async () => {
      const secret = await this.readSecret(hostId);
      secret.relayResumeToken = resumeToken;
      secret.relayResumeHash = adapterHashRelayCredential(resumeToken);
      secret.relayResumeVersion = version;
      secret.relayResumeExpiresAt = expiresAt;
      secret.relayPending = undefined;
      const store = this.requireStore();
      store.putSync(SECRET_PREFIX + hostId, await this.encryptSecret(hostId, secret));
      await store.flush();
    });
  }

  async renameHost(hostId: string, newName: string): Promise<boolean> {
    const trimmed = newName.trim();
    if (!trimmed) {
      return false;
    }
    return this.enqueueWrite(async () => {
      const hosts = this.listHosts();
      let changed = false;
      for (let i = 0; i < hosts.length; i++) {
        if (hosts[i].id === hostId && hosts[i].name !== trimmed) {
          hosts[i].name = trimmed;
          changed = true;
        }
      }
      if (changed && this.store) {
        this.store.putSync(HOSTS_KEY, JSON.stringify(hosts));
        await this.store.flush();
      }
      return changed;
    });
  }

  async setDirectEndpoint(hostId: string, endpoint: string): Promise<void> {
    const trimmed = endpoint.trim();
    if (!trimmed) {
      return;
    }
    return this.enqueueWrite(async () => {
      const hosts = this.listHosts();
      let changed = false;
      for (let i = 0; i < hosts.length; i++) {
        if (hosts[i].id === hostId && hosts[i].endpoint !== trimmed) {
          hosts[i].endpoint = trimmed;
          changed = true;
        }
      }
      if (changed && this.store) {
        this.store.putSync(HOSTS_KEY, JSON.stringify(hosts));
        await this.store.flush();
      }
    });
  }

  async setVpnEndpoint(hostId: string, endpoint: string | undefined): Promise<void> {
    const trimmed = endpoint ? endpoint.trim() : '';
    return this.enqueueWrite(async () => {
      const hosts = this.listHosts();
      let changed = false;
      for (let i = 0; i < hosts.length; i++) {
        if (hosts[i].id === hostId) {
          if (trimmed.length > 0) {
            hosts[i].vpnEndpoint = trimmed;
          } else {
            hosts[i].vpnEndpoint = undefined;
          }
          changed = true;
        }
      }
      if (changed && this.store) {
        this.store.putSync(HOSTS_KEY, JSON.stringify(hosts));
        await this.store.flush();
      }
    });
  }

  async setRelayEndpoint(hostId: string, relay: MobileRelayEndpoint | undefined): Promise<void> {
    return this.enqueueWrite(async () => {
      const hosts = this.listHosts();
      let changed = false;
      for (let i = 0; i < hosts.length; i++) {
        if (hosts[i].id === hostId) {
          hosts[i].relay = relay;
          changed = true;
        }
      }
      if (changed && this.store) {
        this.store.putSync(HOSTS_KEY, JSON.stringify(hosts));
        await this.store.flush();
      }
    });
  }

  async setConnectionPreference(hostId: string, pref: ConnectionPreference): Promise<void> {
    return this.enqueueWrite(async () => {
      const hosts = this.listHosts();
      let changed = false;
      for (let i = 0; i < hosts.length; i++) {
        if (hosts[i].id === hostId) {
          hosts[i].connectionPreference = pref;
          changed = true;
        }
      }
      if (changed && this.store) {
        this.store.putSync(HOSTS_KEY, JSON.stringify(hosts));
        await this.store.flush();
      }
    });
  }

  async replaceToken(host: PairedHost, token: string): Promise<void> {
    return this.enqueueWrite(async () => {
      const prev = await this.readSecretOrNull(host.id);
      const next: StoredSecret = { token };
      if (prev?.relayResumeToken) {
        next.relayResumeToken = prev.relayResumeToken;
        next.relayResumeHash = prev.relayResumeHash;
        next.relayResumeVersion = prev.relayResumeVersion;
        next.relayResumeExpiresAt = prev.relayResumeExpiresAt;
        next.relayGrace = prev.relayGrace;
        next.relayPending = prev.relayPending;
      }
      const store = this.requireStore();
      store.putSync(SECRET_PREFIX + host.id, await this.encryptSecret(host.id, next));
      await store.flush();
    });
  }

  async removeHost(host: PairedHost): Promise<void> {
    if (!this.store) {
      return;
    }
    return this.enqueueWrite(async () => {
      if (!this.store) {
        return;
      }
      this.store.deleteSync(SECRET_PREFIX + host.id);
      this.store.putSync(HOSTS_KEY, JSON.stringify(this.listHosts().filter((item: PairedHost) => item.id !== host.id)));
      await this.store.flush();
    });
  }

  private async readSecret(hostId: string): Promise<StoredSecret> {
    if (!this.store) {
      throw new Error(t('transport.persistence.credentialUnavailable'));
    }
    let encrypted = '';
    try {
      encrypted = this.store.getSync(SECRET_PREFIX + hostId, '') as string;
    } catch {
      throw new Error(t('transport.persistence.credentialUnavailable'));
    }
    if (!encrypted) {
      throw new Error(t('transport.persistence.credentialUnavailable'));
    }
    return this.decryptSecret(hostId, encrypted);
  }

  private async readSecretOrNull(hostId: string): Promise<StoredSecret | null> {
    if (!this.store) {
      return null;
    }
    let encrypted = '';
    try {
      encrypted = this.store.getSync(SECRET_PREFIX + hostId, '') as string;
    } catch {
      return null;
    }
    if (!encrypted) {
      return null;
    }
    try {
      return await this.decryptSecret(hostId, encrypted);
    } catch {
      return null;
    }
  }

  private async ensureKey(): Promise<void> {
    const options: huks.HuksOptions = { properties: [] };
    try {
      if (await huks.isKeyItemExist(KEY_ALIAS, options)) {
        return;
      }
    } catch (error) {
      if ((error as BusinessError).code !== 12000011) {
        throw error as Error;
      }
    }
    try {
      await huks.generateKeyItem(KEY_ALIAS, {
        properties: [
          { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
          { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
          {
            tag: huks.HuksTag.HUKS_TAG_PURPOSE,
            value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT
          },
          { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
          { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE }
        ]
      });
    } catch (error) {
      throw new Error((error as Error).message || t('transport.persistence.huksKeyGenFailed'));
    }
  }

  private async encryptSecret(hostId: string, secret: StoredSecret): Promise<string> {
    await this.ensureKey();
    const nonce = randomBytes(12);
    const properties = this.cryptoProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, nonce, hostId);
    const options: huks.HuksOptions = {
      properties,
      inData: utf8(JSON.stringify(secret))
    };
    let handleId: number | null = null;
    try {
      const handle = await huks.initSession(KEY_ALIAS, options);
      handleId = handle.handle;
      const result = await huks.finishSession(handle.handle, options);
      handleId = null;
      if (!result.outData) {
        throw new Error(t('transport.persistence.huksEncryptFailed'));
      }
      return toBase64(nonce) + '.' + toBase64(result.outData);
    } catch (error) {
      if (handleId !== null) {
        try {
          await huks.abortSession(handleId, options);
        } catch {
          // Ignore abort cleanup errors
        }
      }
      throw new Error((error as Error).message || t('transport.persistence.huksEncryptError'));
    }
  }

  private async decryptSecret(hostId: string, encoded: string): Promise<StoredSecret> {
    const parts = encoded.split('.');
    if (parts.length !== 2) {
      throw new Error(t('transport.persistence.credentialInvalid'));
    }
    const nonce = fromBase64(parts[0]);
    const encrypted = fromBase64(parts[1]);
    if (encrypted.length < 16) {
      throw new Error(t('transport.persistence.credentialCorrupted'));
    }
    const tag = encrypted.slice(encrypted.length - 16);
    const properties = this.cryptoProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, nonce, hostId);
    properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: tag });
    const options: huks.HuksOptions = {
      properties,
      inData: encrypted.slice(0, encrypted.length - 16)
    };
    let handleId: number | null = null;
    try {
      const handle = await huks.initSession(KEY_ALIAS, options);
      handleId = handle.handle;
      const result = await huks.finishSession(handle.handle, options);
      handleId = null;
      if (!result.outData) {
        throw new Error(t('transport.persistence.huksDecryptFailed'));
      }
      return JSON.parse(fromUtf8(result.outData)) as StoredSecret;
    } catch (error) {
      if (handleId !== null) {
        try {
          await huks.abortSession(handleId, options);
        } catch {
          // Ignore abort cleanup errors
        }
      }
      throw new Error((error as Error).message || t('transport.persistence.huksDecryptError'));
    }
  }

  private cryptoProperties(purpose: huks.HuksKeyPurpose, nonce: Uint8Array, hostId: string): huks.HuksParam[] {
    return [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
      { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: utf8(hostId) }
    ];
  }
}
