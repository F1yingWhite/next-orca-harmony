function stringField(record: Record<string, Object>, key: string): string {
  const val = record[key];
  return typeof val === 'string' ? val : '';
}

function pushUnique(list: string[], value: string): void {
  if (value && !list.includes(value)) {
    list.push(value);
  }
}

export function extractSessionIdFromPaneKey(pane: string): string {
  if (!pane) {
    return '';
  }
  if (pane.startsWith('structured-agent-session-')) {
    const rest = pane.slice('structured-agent-session-'.length);
    const colonIdx = rest.indexOf(':');
    return colonIdx >= 0 ? rest.slice(0, colonIdx) : rest;
  }
  if (pane.startsWith('agent-session:')) {
    return pane.slice('agent-session:'.length);
  }
  if (pane.startsWith('chat:')) {
    return pane.slice('chat:'.length);
  }
  return '';
}

export function collectRelayedResourcesFromRecord(
  rec: Record<string, Object>,
  terminals: string[],
  sessions: string[],
  panes: string[]
): void {
  pushUnique(terminals, stringField(rec, 'terminal'));
  pushUnique(terminals, stringField(rec, 'handle'));
  pushUnique(sessions, stringField(rec, 'sessionId'));
  pushUnique(sessions, stringField(rec, 'providerSessionId'));
  pushUnique(sessions, stringField(rec, 'orcaSessionId'));
  const paneKey = stringField(rec, 'paneKey');
  if (paneKey) {
    pushUnique(panes, paneKey);
    pushUnique(sessions, extractSessionIdFromPaneKey(paneKey));
  }
  const pane = stringField(rec, 'pane');
  if (pane) {
    pushUnique(panes, pane);
    pushUnique(sessions, extractSessionIdFromPaneKey(pane));
  }
  const address = stringField(rec, 'address');
  if (address) {
    pushUnique(sessions, extractSessionIdFromPaneKey(address));
  }
}

export function pickWorkspaceExecutionHost(
  resolvedForWorkspace: string,
  isKnownLocalWorkspace: boolean,
  workspaceId: string,
  selectedWorkspace: string,
  selectedExecutionHost: string
): string {
  if (resolvedForWorkspace) {
    return resolvedForWorkspace;
  }
  if (isKnownLocalWorkspace) {
    return '';
  }
  if (!workspaceId || workspaceId === selectedWorkspace) {
    return selectedExecutionHost;
  }
  return '';
}
