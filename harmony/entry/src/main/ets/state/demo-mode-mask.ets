import { FeedItemModel } from '../application/feed-action-service';
import { Workspace } from '../application/agent-catalog-service';
import { HomeRow } from '../mobile/orca-mobile';
import { PairedHost } from '../persistence/host-store';
import { DEMO_MODE_AVAILABLE } from '../protocol/build-info';

export function isDemoModeEffective(demoMode: boolean): boolean {
  return DEMO_MODE_AVAILABLE && demoMode;
}

const IPV4_EXACT_RE = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;
const IPV4_GLOBAL_RE = /\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b/g;
const URL_GLOBAL_RE = /\b((?:wss?|https?):\/\/)([^\s/'"<>]+)/gi;
const MAC_HOME_PATH_RE = /\/Users\/[^/\s"'`),:;]+/g;
const LINUX_HOME_PATH_RE = /\/home\/[^/\s"'`),:;]+/g;
export const DEMO_SHOWCASE_HOST_PREFIX: string = 'demo-showcase-host-';

export function isDemoShowcaseHostId(hostId: string): boolean {
  return hostId.startsWith(DEMO_SHOWCASE_HOST_PREFIX);
}

export function findHostIndex(hostId: string, hosts: PairedHost[]): number {
  if (!hostId) {
    return 0;
  }
  for (let i = 0; i < hosts.length; i++) {
    if (hosts[i].id === hostId) {
      return i;
    }
  }
  return 0;
}

export function maskDemoHostName(
  hostId: string,
  originalName: string,
  hosts: PairedHost[],
  demoMode: boolean
): string {
  if (!isDemoModeEffective(demoMode)) {
    return originalName;
  }
  if (!hostId && !originalName) {
    return '';
  }
  if (isDemoShowcaseHostId(hostId) && originalName.trim().length > 0) {
    return originalName;
  }
  const idx = findHostIndex(hostId, hosts);
  if (idx <= 0) {
    return 'Demo MacBook';
  }
  return `Dev Host #${idx + 1}`;
}

export function maskDemoIp(ip: string, demoMode: boolean): string {
  if (!isDemoModeEffective(demoMode) || !ip) {
    return ip;
  }
  const trimmed = ip.trim();
  const match = IPV4_EXACT_RE.exec(trimmed);
  if (match) {
    return `${match[1]}.${match[2]}.•••.•••`;
  }
  if (trimmed.includes(':')) {
    return 'fe80::••••:••••';
  }
  return 'demo-host.local';
}

export function maskDemoTailnet(tailnet: string, demoMode: boolean): string {
  if (!isDemoModeEffective(demoMode) || !tailnet) {
    return tailnet;
  }
  return 'demo-tailnet.ts.net';
}

export function maskDemoEndpoint(endpoint: string, demoMode: boolean, hostIndex: number = 0): string {
  if (!isDemoModeEffective(demoMode) || !endpoint) {
    return endpoint;
  }
  const trimmed = endpoint.trim();
  if (!trimmed) {
    return '';
  }

  let scheme = '';
  let rest = trimmed;
  const schemeIdx = rest.indexOf('://');
  if (schemeIdx >= 0) {
    scheme = rest.slice(0, schemeIdx + 3);
    rest = rest.slice(schemeIdx + 3);
  }

  let pathSuffix = '';
  const slashIdx = rest.indexOf('/');
  if (slashIdx >= 0) {
    pathSuffix = rest.slice(slashIdx);
    rest = rest.slice(0, slashIdx);
  }

  let hostPart = rest;
  let portPart = '';
  if (rest.startsWith('[')) {
    const closeIdx = rest.indexOf(']');
    if (closeIdx >= 0) {
      hostPart = rest.slice(1, closeIdx);
      portPart = rest.slice(closeIdx + 1);
    }
  } else {
    const colonIdx = rest.lastIndexOf(':');
    if (colonIdx > 0 && /^\d+$/.test(rest.slice(colonIdx + 1))) {
      hostPart = rest.slice(0, colonIdx);
      portPart = rest.slice(colonIdx);
    }
  }

  let maskedHost: string;
  const ipv4 = IPV4_EXACT_RE.exec(hostPart);
  if (ipv4) {
    maskedHost = `${ipv4[1]}.${ipv4[2]}.•••.•••`;
  } else if (hostPart.includes(':')) {
    maskedHost = '[fe80::••••:••••]';
  } else if (hostPart.toLowerCase().includes('relay') || scheme.toLowerCase().startsWith('https://')) {
    maskedHost = 'relay.demo-host.local';
  } else {
    maskedHost = hostIndex > 0 ? `demo-host-${hostIndex + 1}.local` : 'demo-host.local';
  }

  const cleanPath = pathSuffix.length > 0 && pathSuffix !== '/' ? '/•••' : '';
  return `${scheme}${maskedHost}${portPart}${cleanPath}`;
}

export function maskDemoText(text: string, hosts: PairedHost[], demoMode: boolean): string {
  if (!isDemoModeEffective(demoMode) || !text) {
    return text;
  }
  let out = text.replace(URL_GLOBAL_RE, (full: string): string => maskDemoEndpoint(full, true, 0));
  out = out.replace(IPV4_GLOBAL_RE, (_m: string, a: string, b: string): string => `${a}.${b}.•••.•••`);
  out = out.replace(MAC_HOME_PATH_RE, '/Users/demo');
  out = out.replace(LINUX_HOME_PATH_RE, '/home/demo');
  for (let i = 0; i < hosts.length; i++) {
    const host = hosts[i];
    const masked = maskDemoHostName(host.id, host.name, hosts, true);
    if (host.name && host.name.length > 0 && host.name !== masked && out.includes(host.name)) {
      out = out.split(host.name).join(masked);
    }
    if (host.id && host.id.length > 0 && !isDemoShowcaseHostId(host.id) && out.includes(host.id)) {
      out = out.split(host.id).join(`demo-host-${i + 1}`);
    }
  }
  return out;
}

export function parseDemoFilterTokens(filterText: string): string[] {
  const raw = filterText.trim().toLowerCase();
  if (!raw) {
    return [];
  }
  const parts = raw.split(/[\s,;|]+/);
  const tokens: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const token = parts[i].trim();
    if (token.length > 0 && !tokens.includes(token)) {
      tokens.push(token);
    }
  }
  return tokens;
}

export function isDemoFilterActive(demoMode: boolean, filterText: string): boolean {
  return isDemoModeEffective(demoMode) && parseDemoFilterTokens(filterText).length > 0;
}

export function matchesDemoFilter(
  fields: (string | undefined | null)[],
  demoMode: boolean,
  filterText: string
): boolean {
  if (!isDemoModeEffective(demoMode)) {
    return true;
  }
  const tokens = parseDemoFilterTokens(filterText);
  if (tokens.length === 0) {
    return true;
  }
  for (let i = 0; i < fields.length; i++) {
    const val = fields[i];
    if (!val) {
      continue;
    }
    const lower = val.toLowerCase();
    for (let j = 0; j < tokens.length; j++) {
      if (lower.includes(tokens[j])) {
        return true;
      }
    }
  }
  return false;
}

function readRawString(rec: Record<string, Object>, key: string): string {
  const val = rec[key];
  return typeof val === 'string' ? val : '';
}

export function workspaceMatchesDemoFilter(
  workspace: Workspace,
  demoMode: boolean,
  filterText: string
): boolean {
  if (!isDemoFilterActive(demoMode, filterText)) {
    return true;
  }
  const raw = workspace.raw;
  const pathBase = workspace.path ? workspace.path.split(/[\\/]/).pop() ?? workspace.path : '';
  const fields: string[] = [
    workspace.name,
    workspace.repo,
    pathBase,
    readRawString(raw, 'branch'),
    readRawString(raw, 'displayName'),
    readRawString(raw, 'repoName'),
    readRawString(raw, 'title')
  ];
  for (let i = 0; i < workspace.agents.length; i++) {
    const ag = workspace.agents[i];
    if (ag.title) {
      fields.push(ag.title);
    }
    if (ag.detail) {
      fields.push(ag.detail);
    }
  }

  const tabsRaw = raw['tabs'];
  if (Array.isArray(tabsRaw)) {
    const tabs = tabsRaw as Object[];
    for (let i = 0; i < tabs.length; i++) {
      const tab = tabs[i];
      if (tab && typeof tab === 'object') {
        const tabRec = tab as Record<string, Object>;
        const title = readRawString(tabRec, 'title');
        const name = readRawString(tabRec, 'name');
        const label = readRawString(tabRec, 'label');
        if (title) {
          fields.push(title);
        }
        if (name) {
          fields.push(name);
        }
        if (label) {
          fields.push(label);
        }
      }
    }
  }

  return matchesDemoFilter(fields, demoMode, filterText);
}

export function homeRowMatchesDemoFilter(
  row: HomeRow,
  demoMode: boolean,
  filterText: string
): boolean {
  if (!isDemoFilterActive(demoMode, filterText)) {
    return true;
  }
  return matchesDemoFilter(
    [
      row.title,
      row.detail,
      row.workspace,
      row.place,
      row.groupTitle,
      row.botAgent,
      row.agentType
    ],
    demoMode,
    filterText
  );
}

export function feedItemMatchesDemoFilter(
  item: FeedItemModel,
  demoMode: boolean,
  filterText: string
): boolean {
  if (!isDemoFilterActive(demoMode, filterText)) {
    return true;
  }
  return matchesDemoFilter(
    [
      item.title,
      item.detail,
      item.workspace,
      item.subtitle,
      item.botAgent,
      item.agentType
    ],
    demoMode,
    filterText
  );
}
