export const OFFICIAL_TAILSCALE_CONTROL_URL: string = 'https://controlplane.tailscale.com';
export const OFFICIAL_TAILSCALE_CONTROL_HOST: string = 'controlplane.tailscale.com';
const DEFAULT_FILES_DIR: string = '/data/storage/el2/base/haps/entry/files';

export type TailscaleControlUrlErrorCode =
  | 'invalid-scheme'
  | 'invalid-url'
  | 'missing-host'
  | 'unsupported-credentials'
  | 'has-query-or-fragment';

export interface ControlUrlValidationResult {
  valid: boolean;
  normalizedUrl: string;
  isCustom: boolean;
  displayHost: string;
  errorCode: TailscaleControlUrlErrorCode | null;
}

function invalidResult(errorCode: TailscaleControlUrlErrorCode): ControlUrlValidationResult {
  return {
    valid: false,
    normalizedUrl: '',
    isCustom: false,
    displayHost: OFFICIAL_TAILSCALE_CONTROL_HOST,
    errorCode
  };
}

function hasControlOrWhitespace(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) {
      return true;
    }
  }
  return false;
}

function parsePort(portStr: string): number {
  if (portStr.length === 0 || portStr.length > 5) {
    return -1;
  }
  for (let i = 0; i < portStr.length; i++) {
    const code = portStr.charCodeAt(i);
    if (code < 0x30 || code > 0x39) {
      return -1;
    }
  }
  const num = Number(portStr);
  if (!Number.isInteger(num) || num < 1 || num > 65535) {
    return -1;
  }
  return num;
}

function isValidIpv4(host: string): boolean {
  const parts = host.split('.');
  if (parts.length !== 4) {
    return false;
  }
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (part.length === 0 || part.length > 3) {
      return false;
    }
    for (let j = 0; j < part.length; j++) {
      const code = part.charCodeAt(j);
      if (code < 0x30 || code > 0x39) {
        return false;
      }
    }
    const octet = Number(part);
    if (octet < 0 || octet > 255) {
      return false;
    }
  }
  return true;
}

function isValidHostname(host: string): boolean {
  if (host.length === 0 || host.length > 253) {
    return false;
  }
  if (isValidIpv4(host)) {
    return true;
  }
  if (host.startsWith('.') || host.endsWith('.')) {
    return false;
  }
  const labels = host.split('.');
  for (let i = 0; i < labels.length; i++) {
    const label = labels[i];
    if (label.length === 0 || label.length > 63) {
      return false;
    }
    if (label.startsWith('-') || label.endsWith('-')) {
      return false;
    }
    for (let j = 0; j < label.length; j++) {
      const code = label.charCodeAt(j);
      const isAlpha = code >= 0x61 && code <= 0x7a;
      const isDigit = code >= 0x30 && code <= 0x39;
      const isDash = code === 0x2d;
      if (!isAlpha && !isDigit && !isDash) {
        return false;
      }
    }
  }
  return true;
}

function isValidBracketedIpv6(host: string): boolean {
  if (!host.startsWith('[') || !host.endsWith(']') || host.length <= 2) {
    return false;
  }
  const inner = host.slice(1, host.length - 1);
  if (inner.indexOf(':') < 0) {
    return false;
  }
  for (let i = 0; i < inner.length; i++) {
    const code = inner.charCodeAt(i);
    const isHex = (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);
    const isColonOrDot = code === 0x3a || code === 0x2e;
    if (!isHex && !isColonOrDot) {
      return false;
    }
  }
  return true;
}

function normalizeUrlPath(rawPath: string): string | null {
  if (rawPath.length === 0) {
    return '';
  }
  if (rawPath.indexOf('\\') >= 0) {
    return null;
  }
  const segments = rawPath.split('/');
  for (let i = 0; i < segments.length; i++) {
    if (segments[i] === '..') {
      return null;
    }
  }
  let end = rawPath.length;
  while (end > 0 && rawPath.charAt(end - 1) === '/') {
    end--;
  }
  return rawPath.slice(0, end);
}

export function validateControlUrl(rawUrl: string): ControlUrlValidationResult {
  const trimmed = rawUrl.trim();
  if (trimmed.length === 0) {
    return {
      valid: true,
      normalizedUrl: '',
      isCustom: false,
      displayHost: OFFICIAL_TAILSCALE_CONTROL_HOST,
      errorCode: null
    };
  }

  if (hasControlOrWhitespace(trimmed)) {
    return invalidResult('invalid-url');
  }

  const schemeSep = trimmed.indexOf('://');
  if (schemeSep <= 0) {
    return invalidResult('invalid-scheme');
  }

  const scheme = trimmed.slice(0, schemeSep).toLowerCase();
  if (scheme !== 'http' && scheme !== 'https') {
    return invalidResult('invalid-scheme');
  }

  const afterScheme = trimmed.slice(schemeSep + 3);
  if (afterScheme.indexOf('?') >= 0 || afterScheme.indexOf('#') >= 0) {
    return invalidResult('has-query-or-fragment');
  }

  const slashIdx = afterScheme.indexOf('/');
  const authority = slashIdx >= 0 ? afterScheme.slice(0, slashIdx) : afterScheme;
  const rawPath = slashIdx >= 0 ? afterScheme.slice(slashIdx) : '';

  if (authority.length === 0) {
    return invalidResult('missing-host');
  }
  if (authority.indexOf('@') >= 0) {
    return invalidResult('unsupported-credentials');
  }

  let host = '';
  let port = -1;
  if (authority.startsWith('[')) {
    const closeBracket = authority.indexOf(']');
    if (closeBracket <= 1) {
      return invalidResult('invalid-url');
    }
    host = authority.slice(0, closeBracket + 1).toLowerCase();
    if (!isValidBracketedIpv6(host)) {
      return invalidResult('invalid-url');
    }
    const tail = authority.slice(closeBracket + 1);
    if (tail.length > 0) {
      if (!tail.startsWith(':')) {
        return invalidResult('invalid-url');
      }
      port = parsePort(tail.slice(1));
      if (port < 0) {
        return invalidResult('invalid-url');
      }
    }
  } else {
    const firstColon = authority.indexOf(':');
    const lastColon = authority.lastIndexOf(':');
    if (firstColon !== lastColon) {
      return invalidResult('invalid-url');
    }
    if (firstColon >= 0) {
      host = authority.slice(0, firstColon).toLowerCase();
      port = parsePort(authority.slice(firstColon + 1));
      if (port < 0) {
        return invalidResult('invalid-url');
      }
    } else {
      host = authority.toLowerCase();
    }
    if (host.length === 0) {
      return invalidResult('missing-host');
    }
    if (!isValidHostname(host)) {
      return invalidResult('invalid-url');
    }
  }

  const normalizedPath = normalizeUrlPath(rawPath);
  if (normalizedPath === null) {
    return invalidResult('invalid-url');
  }

  const isDefaultPort = (scheme === 'https' && port === 443) || (scheme === 'http' && port === 80);
  const canonicalAuthority = port > 0 && !isDefaultPort ? `${host}:${port}` : host;
  const normalizedUrl = `${scheme}://${canonicalAuthority}${normalizedPath}`;

  if (normalizedUrl === OFFICIAL_TAILSCALE_CONTROL_URL) {
    return {
      valid: true,
      normalizedUrl: '',
      isCustom: false,
      displayHost: OFFICIAL_TAILSCALE_CONTROL_HOST,
      errorCode: null
    };
  }

  return {
    valid: true,
    normalizedUrl,
    isCustom: true,
    displayHost: canonicalAuthority,
    errorCode: null
  };
}

export function isCustomControlUrl(controlUrl: string): boolean {
  return validateControlUrl(controlUrl).isCustom;
}

export function formatControlServerHost(controlUrl: string): string {
  const result = validateControlUrl(controlUrl);
  return result.valid ? result.displayHost : OFFICIAL_TAILSCALE_CONTROL_HOST;
}

// Deterministic 64-bit hash (paired 32-bit FNV-1a with distinct seeds) for safe stateDir isolation.
export function hashControlServerUrl(normalizedUrl: string): string {
  let h1 = 0x811c9dc5;
  let h2 = 0x01000193;
  for (let i = 0; i < normalizedUrl.length; i++) {
    const code = normalizedUrl.charCodeAt(i);
    h1 ^= code;
    h1 = Math.imul(h1, 0x01000193) >>> 0;
    h2 ^= (code + i * 31) & 0xff;
    h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
  }
  const part1 = (h1 >>> 0).toString(16).padStart(8, '0');
  const part2 = (h2 >>> 0).toString(16).padStart(8, '0');
  return `${part1}${part2}`;
}

export function resolveControlServerStateDir(baseFilesDir: string, controlUrl: string): string {
  let cleanBase = baseFilesDir.trim();
  while (cleanBase.length > 1 && cleanBase.endsWith('/')) {
    cleanBase = cleanBase.slice(0, cleanBase.length - 1);
  }
  if (cleanBase.length === 0) {
    cleanBase = DEFAULT_FILES_DIR;
  }

  const validation = validateControlUrl(controlUrl);
  if (!validation.valid || !validation.isCustom) {
    return `${cleanBase}/tailscale`;
  }
  return `${cleanBase}/tailscale/custom-${hashControlServerUrl(validation.normalizedUrl)}`;
}

export function sanitizeTailscaleAuthKey(rawKey: string | undefined): string {
  if (!rawKey) {
    return '';
  }
  const trimmed = rawKey.trim();
  if (trimmed.length === 0) {
    return '';
  }
  for (let i = 0; i < trimmed.length; i++) {
    const code = trimmed.charCodeAt(i);
    if (code < 0x20 || code === 0x7f) {
      return '';
    }
  }
  return trimmed;
}
