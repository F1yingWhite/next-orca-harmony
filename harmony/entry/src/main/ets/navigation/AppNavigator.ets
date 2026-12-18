import {
  AppRouteCommand,
  BotDetailRouteParam,
  BotGroupRouteParam,
  BrowserRouteParam,
  HostRouteParam,
  ROUTE_AUTOMATIONS,
  ROUTE_BOT_DETAIL,
  ROUTE_BOT_GROUP,
  ROUTE_BROWSER,
  ROUTE_HOME,
  ROUTE_HOST,
  ROUTE_MCP,
  ROUTE_ONBOARDING,
  ROUTE_PAIR,
  ROUTE_SESSION,
  ROUTE_SETTINGS,
  ROUTE_SETTINGS_BROWSER,
  ROUTE_SETTINGS_CHAT,
  ROUTE_SETTINGS_DEFAULT_AGENT_VIEW,
  ROUTE_SETTINGS_DEMO_MODE,
  ROUTE_SETTINGS_DEVICES,
  ROUTE_SETTINGS_TAILSCALE,
  ROUTE_SETTINGS_VOICE,
  ROUTE_TASKS,
  ROUTE_FILES,
  SessionRouteParam,
  TasksRouteParam,
  WorkspaceToolParam
} from './Routes';

const SINGLETON_TOP_ROUTES: ReadonlyArray<string> = [
  ROUTE_SETTINGS,
  ROUTE_SETTINGS_CHAT,
  ROUTE_SETTINGS_VOICE,
  ROUTE_SETTINGS_BROWSER,
  ROUTE_SETTINGS_DEFAULT_AGENT_VIEW,
  ROUTE_SETTINGS_DEMO_MODE,
  ROUTE_SETTINGS_DEVICES,
  ROUTE_SETTINGS_TAILSCALE,
  ROUTE_PAIR,
  ROUTE_HOST,
  ROUTE_TASKS,
  ROUTE_AUTOMATIONS,
  ROUTE_BOT_DETAIL,
  ROUTE_BOT_GROUP,
  ROUTE_MCP,
  ROUTE_ONBOARDING
];

export interface AppRouteDispatcher {
  dispatch(command: AppRouteCommand): void;
}

export class AppNavigator implements AppRouteDispatcher {
  readonly pathStack: NavPathStack = new NavPathStack();
  private onStackChanged: () => void = () => {};

  setListener(listener: () => void): void {
    this.onStackChanged = listener;
  }

  dispatch(command: AppRouteCommand): void {
    if (command.kind === 'host') {
      this.openHost(command.hostId);
    } else if (command.kind === 'session') {
      this.openSession(command.hostId, command.worktreeId, command.sessionKey, command.paneIntent ?? '');
    } else if (command.kind === 'tasks') {
      this.openTasks(command.hostId);
    } else if (command.kind === 'bot-detail') {
      this.openBotDetail(command.hostId, command.botId);
    } else if (command.kind === 'bot-group') {
      this.openBotGroup(command.hostId, command.groupId, command.executionHostId ?? '', command.threadId ?? '');
    } else if (command.kind === 'files') {
      this.push(
        ROUTE_FILES,
        new WorkspaceToolParam(command.hostId, command.workspaceId, command.workspaceName, command.workspacePath)
      );
    } else if (command.kind === 'source-control') {
      // Source Control is disabled for this release.
      return;
    } else if (command.kind === 'browser') {
      this.push(ROUTE_BROWSER, new BrowserRouteParam(command.initialUrl, command.title ?? ''));
    } else if (command.kind === 'settings') {
      this.push(command.route || ROUTE_SETTINGS);
    } else if (command.kind === 'pair' || command.kind === 'confirm' || command.kind === 'mcp' || command.kind === 'automations') {
      this.push(command.kind);
    }
  }

  push(name: string, param?: Object, animated: boolean = true): void {
    if (name === ROUTE_SESSION) {
      const names = this.pathStack.getAllPathName();
      if (names.length > 0 && names[names.length - 1] === ROUTE_SESSION) {
        // Honor repeat notification taps and side-chat switches when already on Session (1cfe008a2).
        if (param !== undefined && param !== null) {
          this.replace(ROUTE_SESSION, param, false);
        }
        return;
      }
      const existingIdx = names.indexOf(ROUTE_SESSION);
      if (existingIdx >= 0) {
        this.pathStack.popToIndex(existingIdx, animated);
        if (param !== undefined && param !== null) {
          this.replace(ROUTE_SESSION, param, false);
          return;
        }
        this.onStackChanged();
        return;
      }
    } else if (SINGLETON_TOP_ROUTES.includes(name) && this.currentRoute() === name) {
      if (param !== undefined && param !== null) {
        this.replace(name, param, animated);
      }
      return;
    }
    this.pathStack.pushPathByName(name, param ?? null, animated);
    this.onStackChanged();
  }

  openHost(hostId: string): void {
    this.push(ROUTE_HOST, new HostRouteParam(hostId));
  }

  openSession(hostId: string, worktreeId: string = '', sessionKey: string = '', paneIntent: string = ''): void {
    this.push(ROUTE_SESSION, new SessionRouteParam(hostId, worktreeId, sessionKey, paneIntent));
  }

  openTasks(hostId: string = ''): void {
    this.push(ROUTE_TASKS, new TasksRouteParam(hostId));
  }

  openBotDetail(hostId: string, botId: string): void {
    this.push(ROUTE_BOT_DETAIL, new BotDetailRouteParam(hostId, botId));
  }

  openBotGroup(hostId: string, groupId: string, executionHostId: string = '', threadId: string = ''): void {
    this.push(ROUTE_BOT_GROUP, new BotGroupRouteParam(hostId, groupId, executionHostId, threadId));
  }

  replace(name: string, param?: Object, animated: boolean = true): void {
    this.pathStack.replacePathByName(name, param ?? null, animated);
    this.onStackChanged();
  }

  pop(animated: boolean = true): boolean {
    const names = this.pathStack.getAllPathName();
    if (names.length === 0) {
      return false;
    }
    this.pathStack.pop(animated);
    this.onStackChanged();
    return true;
  }

  clearToHome(animated: boolean = true): void {
    this.pathStack.clear(animated);
    this.onStackChanged();
  }

  currentRoute(): string {
    const names = this.pathStack.getAllPathName();
    if (names.length === 0) {
      return ROUTE_HOME;
    }
    return names[names.length - 1];
  }

  depth(): number {
    return this.pathStack.getAllPathName().length;
  }
}
