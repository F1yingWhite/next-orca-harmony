import { describe, expect, it } from '@ohos/hypium';
import {
  formatControlServerHost,
  hashControlServerUrl,
  OFFICIAL_TAILSCALE_CONTROL_HOST,
  OFFICIAL_TAILSCALE_CONTROL_URL,
  resolveControlServerStateDir,
  sanitizeTailscaleAuthKey,
  validateControlUrl
} from '../main/ets/tailscale/tailscale-control-server';
import {
  isBuiltinTailscaleHost,
  isTailscaleEndpointForSnapshot
} from '../main/ets/tailscale/tailscale-endpoint-matcher';
import {
  categorizeTailscaleError,
  mergeNativeStatusSnapshot,
  shouldStopNativeBeforeStart
} from '../main/ets/tailscale/tailscale-state-machine';
import { createInitialTailscaleSnapshot, TailscaleStateSnapshot } from '../main/ets/tailscale/tailscale-types';

export default function tailscaleControlServerTest(): void {
  describe('Tailscale control server validation, stateDir isolation, MagicDNS, and state machine', () => {
    it('normalizes empty and official control URLs to default and canonicalizes custom Headscale URLs', 0, () => {
      const emptyRes = validateControlUrl('   ');
      expect(emptyRes.valid).assertTrue();
      expect(emptyRes.normalizedUrl).assertEqual('');
      expect(emptyRes.isCustom).assertFalse();
      expect(emptyRes.displayHost).assertEqual(OFFICIAL_TAILSCALE_CONTROL_HOST);
      expect(emptyRes.errorCode).assertNull();

      const officialRes = validateControlUrl(`${OFFICIAL_TAILSCALE_CONTROL_URL}:443/`);
      expect(officialRes.valid).assertTrue();
      expect(officialRes.normalizedUrl).assertEqual('');
      expect(officialRes.isCustom).assertFalse();

      const customRes = validateControlUrl('  HTTPS://Headscale.Example.COM:443/sub/// ');
      expect(customRes.valid).assertTrue();
      expect(customRes.normalizedUrl).assertEqual('https://headscale.example.com/sub');
      expect(customRes.isCustom).assertTrue();
      expect(customRes.displayHost).assertEqual('headscale.example.com');

      const customPortRes = validateControlUrl('http://10.0.0.5:8080/');
      expect(customPortRes.valid).assertTrue();
      expect(customPortRes.normalizedUrl).assertEqual('http://10.0.0.5:8080');
      expect(customPortRes.displayHost).assertEqual('10.0.0.5:8080');
      expect(formatControlServerHost('http://10.0.0.5:8080/')).assertEqual('10.0.0.5:8080');

      const ipv6Res = validateControlUrl('https://[fd00::1]:8443/');
      expect(ipv6Res.valid).assertTrue();
      expect(ipv6Res.normalizedUrl).assertEqual('https://[fd00::1]:8443');
      expect(ipv6Res.displayHost).assertEqual('[fd00::1]:8443');
    });

    it('rejects malformed control URLs with typed error codes', 0, () => {
      expect(validateControlUrl('headscale.example.com').errorCode).assertEqual('invalid-scheme');
      expect(validateControlUrl('ftp://headscale.example.com').errorCode).assertEqual('invalid-scheme');
      expect(validateControlUrl('https:///path').errorCode).assertEqual('missing-host');
      expect(validateControlUrl('https://user:pass@headscale.example.com').errorCode).assertEqual('unsupported-credentials');
      expect(validateControlUrl('https://headscale.example.com?foo=bar').errorCode).assertEqual('has-query-or-fragment');
      expect(validateControlUrl('https://headscale.example.com#frag').errorCode).assertEqual('has-query-or-fragment');
      expect(validateControlUrl('https://headscale.example.com/../etc').errorCode).assertEqual('invalid-url');
      expect(validateControlUrl('https://headscale.example.com:99999').errorCode).assertEqual('invalid-url');
      expect(validateControlUrl('https://bad host.example.com').errorCode).assertEqual('invalid-url');
    });

    it('isolates stateDir deterministically per control server without path traversal', 0, () => {
      const base = '/data/app/files/';
      const officialDir = resolveControlServerStateDir(base, '');
      expect(officialDir).assertEqual('/data/app/files/tailscale');
      expect(resolveControlServerStateDir(base, `${OFFICIAL_TAILSCALE_CONTROL_URL}/`)).assertEqual(officialDir);

      const dirA1 = resolveControlServerStateDir(base, 'https://hs.example.com/');
      const dirA2 = resolveControlServerStateDir(base, 'HTTPS://HS.EXAMPLE.COM:443');
      const dirB = resolveControlServerStateDir(base, 'https://hs2.example.com');

      expect(dirA1).assertEqual(dirA2);
      expect(dirA1 !== officialDir).assertTrue();
      expect(dirA1 !== dirB).assertTrue();
      expect(dirA1.startsWith('/data/app/files/tailscale/custom-')).assertTrue();
      expect(dirA1.indexOf('..')).assertEqual(-1);

      const hash = hashControlServerUrl('https://hs.example.com');
      expect(hash.length).assertEqual(16);
    });

    it('matches builtin Tailscale hosts and Headscale custom MagicDNS domains safely', 0, () => {
      expect(isBuiltinTailscaleHost('macbook.tail1234.ts.net.')).assertTrue();
      expect(isBuiltinTailscaleHost('100.64.0.1')).assertTrue();
      expect(isBuiltinTailscaleHost('100.127.255.254')).assertTrue();
      expect(isBuiltinTailscaleHost('100.63.255.254')).assertFalse();
      expect(isBuiltinTailscaleHost('100.128.0.1')).assertFalse();
      expect(isBuiltinTailscaleHost('fd7a:115c:a1e0::1')).assertTrue();
      expect(isBuiltinTailscaleHost('192.168.1.20')).assertFalse();

      const headscaleSnap: TailscaleStateSnapshot = {
        state: 'running',
        backendState: 'Running',
        authUrl: '',
        selfIp: '100.64.0.9',
        selfDnsName: 'orca-harmony.corp.internal.',
        tailnetName: 'corp.internal',
        hostname: 'orca-harmony',
        peers: [
          {
            id: 'p1',
            hostName: 'mac-studio',
            dnsName: 'mac-studio.mesh.private.',
            tailscaleIps: ['100.64.0.2', 'fd7a:115c:a1e0::2'],
            online: true,
            os: 'macOS'
          }
        ],
        error: '',
        errorCode: '',
        controlUrl: 'https://hs.corp.internal',
        isCustomControlServer: true
      };

      expect(isTailscaleEndpointForSnapshot('wss://MacBook.Corp.Internal.:6768/ws', headscaleSnap)).assertTrue();
      expect(isTailscaleEndpointForSnapshot('ws://mac-studio.mesh.private:6768', headscaleSnap)).assertTrue();
      expect(isTailscaleEndpointForSnapshot('ws://192.168.1.20:6768', headscaleSnap)).assertFalse();
      expect(isTailscaleEndpointForSnapshot('https://notcorp.internal:6768', headscaleSnap)).assertFalse();

      // Official Tailscale email-shaped tailnetName must not match arbitrary domains
      const emailTailnetSnap = createInitialTailscaleSnapshot('running');
      emailTailnetSnap.tailnetName = 'alice@gmail.com';
      expect(isTailscaleEndpointForSnapshot('wss://gmail.com:443', emailTailnetSnap)).assertFalse();
    });

    it('enforces native restart rules, snapshot cleanup, error categorization, and authKey sanitization', 0, () => {
      expect(shouldStopNativeBeforeStart('stopped', '', 'orca', 'https://hs.example.com', 'orca', false)).assertFalse();
      expect(shouldStopNativeBeforeStart('running', '', 'orca', '', 'orca', false)).assertFalse();
      expect(shouldStopNativeBeforeStart('running', '', 'orca', 'https://hs.example.com', 'orca', false)).assertTrue();
      expect(shouldStopNativeBeforeStart('needs-login', '', 'orca', '', 'orca', true)).assertTrue();
      expect(shouldStopNativeBeforeStart('error', '', 'orca', '', 'orca', false)).assertTrue();

      const runningSnap: TailscaleStateSnapshot = {
        state: 'running',
        backendState: 'Running',
        authUrl: '',
        selfIp: '100.64.0.5',
        selfDnsName: 'orca.example.internal',
        tailnetName: 'example.internal',
        hostname: 'orca',
        peers: [
          {
            id: 'p1',
            hostName: 'box',
            dnsName: 'box.example.internal',
            tailscaleIps: ['100.64.0.2'],
            online: true,
            os: 'linux'
          }
        ],
        error: '',
        errorCode: '',
        controlUrl: 'https://hs.example.com',
        isCustomControlServer: true
      };

      const stopped = mergeNativeStatusSnapshot({ state: 'stopped' }, runningSnap, '');
      expect(stopped.selfIp).assertEqual('');
      expect(stopped.tailnetName).assertEqual('');
      expect(stopped.peers.length).assertEqual(0);
      expect(stopped.isCustomControlServer).assertFalse();

      const needsLogin = mergeNativeStatusSnapshot(
        { state: 'needs-login', authUrl: 'https://hs.example.com/register/abc' },
        runningSnap,
        'https://hs.example.com'
      );
      expect(needsLogin.selfIp).assertEqual('');
      expect(needsLogin.peers.length).assertEqual(0);
      expect(needsLogin.authUrl).assertEqual('https://hs.example.com/register/abc');

      expect(categorizeTailscaleError('invalid preauth key: 401 unauthorized')).assertEqual('auth-failed');
      expect(categorizeTailscaleError('dial tcp: i/o timeout')).assertEqual('network-error');
      expect(sanitizeTailscaleAuthKey('  tskey-auth-abc123  ')).assertEqual('tskey-auth-abc123');
      expect(sanitizeTailscaleAuthKey('tskey-auth-\nnewline')).assertEqual('');
    });
  });
}
