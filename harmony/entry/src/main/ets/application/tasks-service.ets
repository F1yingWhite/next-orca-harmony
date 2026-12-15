import { util } from '@kit.ArkTS';
import {
  buildTaskWorkspaceCreateParams,
  CROSS_REPO_DISPLAY_LIMIT,
  getTaskPagePerRepoLimit,
  getTaskPresetQuery,
  githubTaskItemsFromReply,
  gitlabTaskItemsFromReply,
  gitlabTodoItemsFromReply,
  groupLinearTaskItems,
  jiraTaskItemsFromReply,
  linearTaskItemsFromReply,
  MOBILE_TASKS_CAPABILITY,
  parseTaskDetailFromReply,
  parseTaskHydrationSettings,
  PER_REPO_FETCH_LIMIT,
  RepoCatalogOption,
  repoCatalogOptions,
  scopeGitHubTaskSearch,
  searchJiraIssuesByInput,
  sortTaskItems,
  TaskCommentEntry,
  TaskHydrationSettings,
  TaskItemDetail,
  TaskItemEntry,
  TaskSectionGroup,
  TaskViewPresetId
} from '../mobile/orca-mobile';
import {
  GitHubTaskPreset,
  SetupDecisionMode,
  TaskCommentModel,
  TaskDetailModel,
  TasksFilterState
} from '../platform/contracts';
import { I18nParams, t } from '../i18n/harmony-i18n';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { WorkspaceCreateOutcome } from './workspace-create-service';

interface RepoTaskFetchResult {
  items: TaskItemEntry[];
  error: boolean;
}

export interface TaskHydrationResult {
  supported: boolean;
  hydration: TaskHydrationSettings;
  repos: RepoCatalogOption[];
}

export interface TaskListPageResult {
  items: TaskItemEntry[];
  sections: TaskSectionGroup[];
  hasMore: boolean;
  notice: string;
}

function toAdapterPresetId(preset: GitHubTaskPreset): TaskViewPresetId {
  if (preset === 'my_issues') {
    return 'my-issues' as TaskViewPresetId;
  }
  if (preset === 'my_prs') {
    return 'my-prs' as TaskViewPresetId;
  }
  if (preset === 'review_requested') {
    return 'review' as TaskViewPresetId;
  }
  if (preset === 'prs') {
    return 'prs' as TaskViewPresetId;
  }
  return 'issues' as TaskViewPresetId;
}

export function fromAdapterPresetId(preset: string): GitHubTaskPreset {
  if (preset === 'my-issues' || preset === 'my_issues') {
    return 'my_issues';
  }
  if (preset === 'my-prs' || preset === 'my_prs') {
    return 'my_prs';
  }
  if (preset === 'review' || preset === 'review_requested') {
    return 'review_requested';
  }
  if (preset === 'prs') {
    return 'prs';
  }
  return 'issues';
}

export function defaultTasksFilterState(): TasksFilterState {
  return {
    provider: 'github',
    searchQuery: '',
    githubKind: 'issues',
    githubPreset: 'issues',
    githubRepoIds: [],
    gitlabView: 'issues',
    gitlabFilter: 'opened',
    linearFilter: 'assigned',
    linearGroupBy: 'status',
    linearOrderBy: 'priority',
    linearWorkspaceId: '',
    jiraFilter: 'assigned',
    jiraSiteId: 'all',
    sortBy: 'updated'
  };
}

export async function hydrateTasksForHost(client: DirectTransport): Promise<TaskHydrationResult> {
  const safeRequest = async (method: string, params?: Object): Promise<Record<string, Object>> => {
    try {
      return readResult(await client.request(method, params));
    } catch {
      return {};
    }
  };

  let statusRaw: Record<string, Object> = {};
  let statusOk = false;
  try {
    statusRaw = readResult(await client.request('status.get'));
    statusOk = true;
  } catch {
    statusOk = false;
  }

  const capsRaw = statusRaw['capabilities'];
  const caps: string[] = [];
  if (Array.isArray(capsRaw)) {
    for (const v of capsRaw as Object[]) {
      if (typeof v === 'string') {
        caps.push(v);
      }
    }
  }
  const supported = statusOk && caps.includes(MOBILE_TASKS_CAPABILITY);

  const preflightParams: Record<string, Object> = { 'tools': ['glab'] };
  const results = await Promise.all([
    safeRequest('settings.get'),
    safeRequest('ui.get'),
    safeRequest('preflight.check', preflightParams),
    safeRequest('linear.status'),
    safeRequest('jira.status'),
    safeRequest('repo.list')
  ]);

  const hydration = parseTaskHydrationSettings(
    results[0],
    results[1],
    results[2],
    results[3],
    results[4]
  );
  const repos = repoCatalogOptions(results[5]).filter((repo: RepoCatalogOption) => repo.isGit);

  return {
    supported: supported,
    hydration: hydration,
    repos: repos
  };
}

function buildGitHubSearchQuery(filter: TasksFilterState): string {
  const trimmed = filter.searchQuery.trim();
  if (!trimmed) {
    return getTaskPresetQuery(toAdapterPresetId(filter.githubPreset));
  }
  return scopeGitHubTaskSearch(trimmed, filter.githubKind);
}

export async function loadTasksForHost(
  client: DirectTransport,
  repos: RepoCatalogOption[],
  filter: TasksFilterState,
  page: number = 0
): Promise<TaskListPageResult> {
  const gitRepos = repos.filter((repo: RepoCatalogOption) => repo.isGit);
  const targetRepos = filter.githubRepoIds.length > 0
    ? gitRepos.filter((repo: RepoCatalogOption) => filter.githubRepoIds.includes(repo.id))
    : gitRepos;

  if (filter.provider === 'github') {
    if (targetRepos.length === 0) {
      return { items: [], sections: [], hasMore: false, notice: '' };
    }
    const perRepoLimit = getTaskPagePerRepoLimit(
      targetRepos.length,
      PER_REPO_FETCH_LIMIT,
      CROSS_REPO_DISPLAY_LIMIT
    );
    const query = buildGitHubSearchQuery(filter);
    const apiPage = page + 1;

    const results = await Promise.all(
      targetRepos.map(async (repo: RepoCatalogOption): Promise<RepoTaskFetchResult> => {
        try {
          const params: Record<string, Object> = {
            'repo': 'id:' + repo.id,
            'limit': perRepoLimit,
            'query': query,
            'page': apiPage
          };
          const raw = readResult(await client.request('github.listWorkItems', params));
          return { items: githubTaskItemsFromReply(repo.id, repo.value, raw), error: false };
        } catch {
          return { items: [], error: true };
        }
      })
    );

    const allItems: TaskItemEntry[] = [];
    let failedCount = 0;
    let mayHaveMore = false;
    for (const res of results) {
      if (res.error) {
        failedCount++;
      }
      if (res.items.length >= perRepoLimit) {
        mayHaveMore = true;
      }
      for (const item of res.items) {
        allItems.push(item);
      }
    }
    if (failedCount === targetRepos.length && allItems.length === 0) {
      throw new Error(t('application.tasks.loadGithubFailed'));
    }
    const sorted = sortTaskItems(allItems, filter.sortBy);
    const errParams: I18nParams = { 'failed': failedCount, 'total': targetRepos.length };
    const notice = failedCount > 0 ? t('application.tasks.reposFailed', errParams) : '';
    return {
      items: sorted,
      sections: [],
      hasMore: mayHaveMore,
      notice: notice
    };
  }

  if (filter.provider === 'gitlab') {
    if (targetRepos.length === 0) {
      return { items: [], sections: [], hasMore: false, notice: '' };
    }
    if (filter.gitlabView === 'todos') {
      const todoResults = await Promise.all(
        targetRepos.map(async (repo: RepoCatalogOption): Promise<RepoTaskFetchResult> => {
          try {
            const params: Record<string, Object> = { 'repo': 'id:' + repo.id };
            const raw = readResult(await client.request('gitlab.todos', params));
            return { items: gitlabTodoItemsFromReply(raw), error: false };
          } catch {
            return { items: [], error: true };
          }
        })
      );
      const seenTodoKeys: Set<string> = new Set();
      const allTodos: TaskItemEntry[] = [];
      let failedTodos = 0;
      for (const res of todoResults) {
        if (res.error) {
          failedTodos++;
        }
        for (const item of res.items) {
          if (!seenTodoKeys.has(item.key)) {
            seenTodoKeys.add(item.key);
            allTodos.push(item);
          }
        }
      }
      if (failedTodos === targetRepos.length && allTodos.length === 0) {
        throw new Error(t('application.tasks.loadGitlabFailed'));
      }
      const errParams: I18nParams = { 'failed': failedTodos, 'total': targetRepos.length };
      return {
        items: sortTaskItems(allTodos, filter.sortBy),
        sections: [],
        hasMore: false,
        notice: failedTodos > 0 ? t('application.tasks.reposFailed', errParams) : ''
      };
    }

    const queryText = filter.searchQuery.trim();
    const perPage = 30;
    let mayHaveMore = false;
    const results = await Promise.all(
      targetRepos.map(async (repo: RepoCatalogOption): Promise<RepoTaskFetchResult> => {
        try {
          const params: Record<string, Object> = {
            'repo': 'id:' + repo.id,
            'state': filter.gitlabFilter || 'opened',
            'page': page + 1,
            'perPage': perPage
          };
          if (queryText) {
            params['query'] = queryText;
          }
          const raw = readResult(await client.request('gitlab.listWorkItems', params));
          const parsed = gitlabTaskItemsFromReply(repo.id, repo.value, raw);
          if (parsed.length >= perPage) {
            mayHaveMore = true;
          }
          const wantedType = filter.gitlabView === 'mrs' ? 'mr' : 'issue';
          return {
            items: parsed.filter((item: TaskItemEntry) => item.itemType === wantedType),
            error: false
          };
        } catch {
          return { items: [], error: true };
        }
      })
    );

    const allItems: TaskItemEntry[] = [];
    let failedCount = 0;
    for (const res of results) {
      if (res.error) {
        failedCount++;
      }
      for (const item of res.items) {
        allItems.push(item);
      }
    }
    if (failedCount === targetRepos.length && allItems.length === 0) {
      throw new Error(t('application.tasks.loadGitlabFailed'));
    }
    const errParams: I18nParams = { 'failed': failedCount, 'total': targetRepos.length };
    return {
      items: sortTaskItems(allItems, filter.sortBy),
      sections: [],
      hasMore: mayHaveMore,
      notice: failedCount > 0 ? t('application.tasks.reposFailed', errParams) : ''
    };
  }

  if (filter.provider === 'linear') {
    const queryText = filter.searchQuery.trim();
    const params: Record<string, Object> = {
      'limit': 50
    };
    if (filter.linearWorkspaceId) {
      params['workspaceId'] = filter.linearWorkspaceId;
    }
    let raw: Record<string, Object>;
    if (queryText) {
      params['query'] = queryText;
      raw = readResult(await client.request('linear.searchIssues', params));
    } else {
      params['filter'] = filter.linearFilter;
      raw = readResult(await client.request('linear.listIssues', params));
    }
    const items = linearTaskItemsFromReply(raw);
    const sections = groupLinearTaskItems(items, filter.linearGroupBy, filter.linearOrderBy);
    const ordered: TaskItemEntry[] = [];
    for (const sec of sections) {
      for (const it of sec.items) {
        ordered.push(it);
      }
    }
    return {
      items: ordered,
      sections: sections,
      hasMore: false,
      notice: ''
    };
  }

  // Jira
  const jiraQuery = filter.searchQuery.trim();
  const jiraParams: Record<string, Object> = {
    'limit': 50
  };
  if (filter.jiraSiteId && filter.jiraSiteId !== 'all') {
    jiraParams['siteId'] = filter.jiraSiteId;
  }
  let jiraItems: TaskItemEntry[];
  let notice = '';
  if (jiraQuery) {
    const searchRes = await searchJiraIssuesByInput(
      jiraQuery,
      async (jql: string): Promise<Array<Record<string, object>>> => {
        const searchParams: Record<string, Object> = { 'limit': 50, 'jql': jql };
        if (filter.jiraSiteId && filter.jiraSiteId !== 'all') {
          searchParams['siteId'] = filter.jiraSiteId;
        }
        const raw = readResult(await client.request('jira.searchIssues', searchParams));
        const rows = raw['issues'];
        return Array.isArray(rows) ? rows as Array<Record<string, object>> : [];
      }
    );
    const wrappedRaw: Record<string, Object> = { 'issues': searchRes.issues as Object };
    jiraItems = sortTaskItems(jiraTaskItemsFromReply(wrappedRaw), filter.sortBy);
    if (searchRes.jqlRejection) {
      notice = searchRes.jqlRejection.reason || t('application.tasks.showingTextMatches');
    }
  } else {
    jiraParams['filter'] = filter.jiraFilter;
    const jiraRaw = readResult(await client.request('jira.listIssues', jiraParams));
    jiraItems = sortTaskItems(jiraTaskItemsFromReply(jiraRaw), filter.sortBy);
  }
  return {
    items: jiraItems,
    sections: [],
    hasMore: false,
    notice: notice
  };
}

function toDetailModel(detail: TaskItemDetail): TaskDetailModel {
  return {
    body: detail.body,
    labels: detail.labels,
    assignees: detail.assignees,
    state: detail.state,
    url: detail.url,
    mergeable: detail.mergeable,
    comments: detail.comments.map((c: TaskCommentEntry): TaskCommentModel => ({
      id: c.id,
      author: c.author,
      body: c.body,
      createdAt: c.createdAt,
      age: c.age
    }))
  };
}

export async function loadTaskDetailOnClient(
  client: DirectTransport,
  item: TaskItemEntry
): Promise<TaskDetailModel> {
  if (item.provider === 'github') {
    const params: Record<string, Object> = {
      'repo': 'id:' + item.repoId,
      'number': item.number,
      'type': item.itemType === 'pr' ? 'pr' : 'issue'
    };
    const raw = readResult(await client.request('github.workItemDetails', params));
    return toDetailModel(parseTaskDetailFromReply('github', raw));
  }

  if (item.provider === 'gitlab' || item.provider === 'gitlabTodo') {
    const params: Record<string, Object> = {
      'repo': 'id:' + item.repoId,
      'iid': item.number,
      'type': item.itemType === 'mr' || item.itemType === 'MergeRequest' ? 'mr' : 'issue'
    };
    const raw = readResult(await client.request('gitlab.workItemDetails', params));
    return toDetailModel(parseTaskDetailFromReply('gitlab', raw));
  }

  if (item.provider === 'linear') {
    const issueParams: Record<string, Object> = { 'id': item.itemId };
    const commentsParams: Record<string, Object> = { 'issueId': item.itemId };
    if (item.workspaceId) {
      issueParams['workspaceId'] = item.workspaceId;
      commentsParams['workspaceId'] = item.workspaceId;
    }
    const issueRaw = readResult(await client.request('linear.getIssue', issueParams));
    let commentsRaw: Object = [];
    try {
      commentsRaw = readResult(await client.request('linear.issueComments', commentsParams));
    } catch {
      commentsRaw = [];
    }
    return toDetailModel(parseTaskDetailFromReply('linear', issueRaw, commentsRaw));
  }

  // Jira
  const jiraParams: Record<string, Object> = { 'key': item.identifier };
  if (item.workspaceId) {
    jiraParams['siteId'] = item.workspaceId;
  }
  const issueRaw = readResult(await client.request('jira.getIssue', jiraParams));
  let commentsRaw: Object = [];
  try {
    commentsRaw = readResult(await client.request('jira.issueComments', jiraParams));
  } catch {
    commentsRaw = [];
  }
  return toDetailModel(parseTaskDetailFromReply('jira', issueRaw, commentsRaw));
}

function parseGitHubPrRepo(item: TaskItemEntry): Record<string, Object> | null {
  if (item.itemType !== 'pr') {
    return null;
  }
  const fromRepo = item.repoName.trim();
  const slashIdx = fromRepo.indexOf('/');
  if (slashIdx > 0 && slashIdx < fromRepo.length - 1) {
    const owner = fromRepo.slice(0, slashIdx).trim();
    const repo = fromRepo.slice(slashIdx + 1).trim();
    if (owner && repo && !repo.includes('/')) {
      return { 'owner': owner, 'repo': repo };
    }
  }
  const urlMatch = /github\.com[/:]([^/\s]+)\/([^/\s#?.]+?)(?:\.git)?(?:[/?#]|$)/i.exec(item.url);
  if (urlMatch) {
    return { 'owner': urlMatch[1], 'repo': urlMatch[2] };
  }
  return null;
}

export async function addTaskCommentOnClient(
  client: DirectTransport,
  item: TaskItemEntry,
  body: string
): Promise<void> {
  const trimmed = body.trim();
  if (!trimmed) {
    return;
  }
  if (item.provider === 'github') {
    const params: Record<string, Object> = {
      'repo': 'id:' + item.repoId,
      'number': item.number,
      'body': trimmed,
      'type': item.itemType === 'pr' ? 'pr' : 'issue'
    };
    const prRepo = parseGitHubPrRepo(item);
    if (prRepo) {
      params['prRepo'] = prRepo;
    }
    readResult(await client.request('github.addIssueComment', params));
    return;
  }
  if (item.provider === 'gitlab' || item.provider === 'gitlabTodo') {
    const isMr = item.itemType === 'mr' || item.itemType === 'MergeRequest';
    if (isMr) {
      const params: Record<string, Object> = {
        'repo': 'id:' + item.repoId,
        'iid': item.number,
        'body': trimmed
      };
      readResult(await client.request('gitlab.addMRComment', params));
    } else {
      const params: Record<string, Object> = {
        'repo': 'id:' + item.repoId,
        'number': item.number,
        'body': trimmed
      };
      readResult(await client.request('gitlab.addIssueComment', params));
    }
    return;
  }
  if (item.provider === 'linear') {
    const params: Record<string, Object> = {
      'issueId': item.itemId,
      'body': trimmed
    };
    if (item.workspaceId) {
      params['workspaceId'] = item.workspaceId;
    }
    readResult(await client.request('linear.addIssueComment', params));
    return;
  }
  if (item.provider === 'jira') {
    throw new Error('Commenting on Jira issues is not supported from mobile');
  }
  throw new Error('Unsupported task provider for comments');
}

export async function createWorkspaceFromTaskOnClient(
  client: DirectTransport,
  capabilities: string[],
  item: TaskItemEntry,
  targetRepoId: string,
  setupDecision: SetupDecisionMode = 'inherit',
  agent: string = 'claude',
  workspaceName: string = '',
  language: string = 'zh'
): Promise<WorkspaceCreateOutcome> {
  const params = buildTaskWorkspaceCreateParams({
    item: item,
    targetRepoId: targetRepoId,
    setupDecision: setupDecision,
    agent: agent,
    workspaceName: workspaceName.trim() ? workspaceName.trim() : undefined
  }) as Record<string, Object>;

  if (typeof params['clientMutationId'] !== 'string' || (params['clientMutationId'] as string).trim().length === 0) {
    params['clientMutationId'] = util.generateRandomUUID(true);
  }

  // Best-effort resolve PR/MR base branch metadata before creating the worktree
  if (item.provider === 'github' && item.itemType === 'pr' && item.number > 0) {
    try {
      const resolveParams: Record<string, Object> = {
        'repo': 'id:' + targetRepoId,
        'prNumber': item.number
      };
      if (item.branchName) {
        resolveParams['headRefName'] = item.branchName;
      }
      const resolved = readResult(await client.request('worktree.resolvePrBase', resolveParams));
      if (typeof resolved['error'] !== 'string' || (resolved['error'] as string).trim().length === 0) {
        if (typeof resolved['baseBranch'] === 'string' && (resolved['baseBranch'] as string).trim().length > 0) {
          params['baseBranch'] = (resolved['baseBranch'] as string).trim();
        }
        if (typeof resolved['compareBaseRef'] === 'string' && (resolved['compareBaseRef'] as string).trim().length > 0) {
          params['compareBaseRef'] = (resolved['compareBaseRef'] as string).trim();
        }
        if (typeof resolved['branchNameOverride'] === 'string' && (resolved['branchNameOverride'] as string).trim().length > 0) {
          params['branchNameOverride'] = (resolved['branchNameOverride'] as string).trim();
        }
      }
    } catch {
      // Older desktops may not support worktree.resolvePrBase
    }
  } else if (
    (item.provider === 'gitlab' || item.provider === 'gitlabTodo') &&
    (item.itemType === 'mr' || item.itemType === 'MergeRequest') &&
    item.number > 0
  ) {
    try {
      const resolveParams: Record<string, Object> = {
        'repo': 'id:' + targetRepoId,
        'mrIid': item.number
      };
      if (item.branchName) {
        resolveParams['sourceBranch'] = item.branchName;
      }
      const resolved = readResult(await client.request('worktree.resolveMrBase', resolveParams));
      if (typeof resolved['error'] !== 'string' || (resolved['error'] as string).trim().length === 0) {
        if (typeof resolved['baseBranch'] === 'string' && (resolved['baseBranch'] as string).trim().length > 0) {
          params['baseBranch'] = (resolved['baseBranch'] as string).trim();
        }
        if (typeof resolved['compareBaseRef'] === 'string' && (resolved['compareBaseRef'] as string).trim().length > 0) {
          params['compareBaseRef'] = (resolved['compareBaseRef'] as string).trim();
        }
        if (typeof resolved['branchNameOverride'] === 'string' && (resolved['branchNameOverride'] as string).trim().length > 0) {
          params['branchNameOverride'] = (resolved['branchNameOverride'] as string).trim();
        }
      }
    } catch {
      // Older desktops may not support worktree.resolveMrBase
    }
  }

  // Try worktree.create directly since buildTaskWorkspaceCreateParams preserves linkedIssue/linkedPR/linkedLinear/linkedWorkItem
  const wtRes = readResult(await client.request('worktree.create', params));
  const worktree = wtRes['worktree'] as Record<string, Object> | undefined;
  const worktreeId =
    (typeof wtRes['worktreeId'] === 'string' ? wtRes['worktreeId'] as string : '') ||
    (worktree && typeof worktree['id'] === 'string' ? worktree['id'] as string : '');
  const resolvedName =
    (worktree && typeof worktree['displayName'] === 'string' ? worktree['displayName'] as string : '') ||
    workspaceName.trim() ||
    item.title;
  const warning = typeof wtRes['warning'] === 'string' ? (wtRes['warning'] as string).trim() : '';
  if (!worktreeId) {
    void capabilities;
    void language;
    throw new Error(t('application.tasks.workspaceCreateUnconfirmed'));
  }
  return {
    worktreeId: worktreeId,
    name: resolvedName,
    warning: warning || undefined
  };
}
