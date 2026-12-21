import { curves, LengthMetrics } from '@kit.ArkUI';
import { formatReadableToolDetail } from '../../application/activity-ranking';
import {
  ChatAgentSenderInfo,
  ChatBackgroundTaskItem,
  ChatBotItemNoteInfo,
  ChatBotItemRef,
  ChatMessageCategory,
  ChatRow,
  ChatSubagentEntry,
  ChatToolCategory,
  ChatToolItem,
  isBackgroundTaskActive,
  isBackgroundTaskFailed
} from '../../application/chat-transcript';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import {
  ChatAgent,
  chatAgents,
  HarmonyVisualReadResult,
  HarmonyVisualReadyResult,
  HomeRow,
  NormalizedChatTask,
  NormalizedChatTaskList,
  stripPendingVisualDirectiveTail,
  stripVisualDirectiveLines
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import {
  CHAT_TEXT_SIZE_DEFAULT,
  ChatFontStylePreference,
  ChatLineSpacingPreference
} from '../../persistence/settings-store';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight, orcaPointLightEffect } from '../../ui/OrcaImmersiveLight';
import { OrcaSkeletonCard } from '../../ui/OrcaPrimitives';
import { OrcaActivityGlyph } from '../../ui/OrcaStatusIndicator';
import {
  contentMaxWidth,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';
import { BotAvatarView } from '../../ui/StatusViews';
import { createQuoteEditMenuOptions } from '../composer/quote-reply';
import { ComposerQuote } from '../composer/quote-state';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';
import { markdownNeedsFullBubbleWidth } from '../markdown/markdown-parser';
import {
  getExpandedToolItemKeys,
  isToolRunExpanded,
  setToolRunExpanded,
  toggleExpandedToolItemKey,
  ToolRunLiveState
} from './chat-turn-collapse';

const TRANSCRIPT_CHEVRON_SIZE: number = 14;

function collapseBgTaskSingleLine(raw: string): string {
  return raw.replace(/\s+/g, ' ').trim();
}

function formatBgTaskKindLabel(kind: string, isZh: boolean): string {
  const normalized = kind.trim().toLowerCase();
  if (normalized === 'command' || normalized === 'shell' || normalized === 'bash') {
    return isZh ? '后台命令' : 'Background command';
  }
  if (normalized === 'schedule' || normalized === 'timer' || normalized === 'cron') {
    return isZh ? '定时任务' : 'Schedule';
  }
  return isZh ? '后台任务' : 'Background task';
}

function formatBgTaskStateLabel(state: string, isZh: boolean): string {
  const normalized = state.trim().toLowerCase();
  if (isBackgroundTaskActive(normalized)) {
    return isZh ? '运行中' : 'Running';
  }
  if (
    normalized === 'blocked' ||
    normalized === 'terminated' ||
    normalized === 'killed' ||
    normalized === 'cancelled' ||
    normalized === 'canceled'
  ) {
    return isZh ? '已中止' : 'Stopped';
  }
  if (isBackgroundTaskFailed(normalized)) {
    return isZh ? '失败' : 'Failed';
  }
  return isZh ? '已完成' : 'Done';
}

function isRedundantBgStartText(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed) {
    return true;
  }
  return /^Started background (?:command|task)\b/i.test(trimmed);
}

function resolveBgTaskExtraDetail(task: ChatBackgroundTaskItem, fallbackText: string): string {
  if (task.error.trim().length > 0) {
    return task.error.trim();
  }
  if (task.summary.trim().length > 0) {
    return task.summary.trim();
  }
  const trimmedFallback = fallbackText.trim();
  if (
    trimmedFallback.length > 0 &&
    !isRedundantBgStartText(trimmedFallback) &&
    trimmedFallback !== task.label.trim()
  ) {
    return trimmedFallback;
  }
  return '';
}

function isBgTaskExpandable(task: ChatBackgroundTaskItem, fallbackText: string): boolean {
  const label = task.label.trim();
  if (label.indexOf('\n') >= 0 || label.length > 42) {
    return true;
  }
  if (task.outputFile.trim().length > 0) {
    return true;
  }
  return resolveBgTaskExtraDetail(task, fallbackText).length > 0;
}

function extractFallbackBackgroundTasks(row: ChatRow): ChatBackgroundTaskItem[] {
  if (row.backgroundTasks && row.backgroundTasks.length > 0) {
    return row.backgroundTasks;
  }
  const trimmed = row.text.trim();
  const match = /^Started background (command|task)\s+([\s\S]+)$/i.exec(trimmed);
  if (!match) {
    return [];
  }
  const kind = match[1].toLowerCase() === 'command' ? 'command' : 'task';
  let label = match[2].trim();
  if (
    (label.startsWith('"') && label.endsWith('"')) ||
    (label.startsWith("'") && label.endsWith("'"))
  ) {
    label = label.slice(1, -1).trim();
  }
  return [
    {
      taskId: row.id,
      kind: kind,
      label: label || trimmed,
      state: 'completed',
      summary: '',
      error: '',
      outputFile: ''
    }
  ];
}

function rowSpeaksAsAssistantReply(row: ChatRow): boolean {
  if (row.role !== 'assistant' || row.isQuietNothingToReport) {
    return false;
  }
  if (row.agentSender && (row.messageCategory === 'agent-mail' || row.messageCategory === 'handoff')) {
    return false;
  }
  return row.text.trim().length > 0;
}

/** Copy/actions wait for a turn to settle, then appear only under its last speaking assistant reply. */
export function computeReplyActionRowIds(rows: readonly ChatRow[], isLiveWorking: boolean): Set<string> {
  const allowed = new Set<string>();
  let lastUserIndex = -1;
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].role === 'user') {
      lastUserIndex = i;
      break;
    }
  }
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (!rowSpeaksAsAssistantReply(row)) {
      continue;
    }
    if (isLiveWorking && i > lastUserIndex) {
      continue;
    }
    let hasLaterReplyInTurn = false;
    for (let next = i + 1; next < rows.length; next++) {
      if (rows[next].role === 'user') {
        break;
      }
      if (rowSpeaksAsAssistantReply(rows[next])) {
        hasLaterReplyInTurn = true;
        break;
      }
    }
    if (!hasLaterReplyInTurn && row.id) {
      allowed.add(row.id);
    }
  }
  return allowed;
}

function agentDisplayLabel(agentId: string): string {
  const found = chatAgents.find((a: ChatAgent) => a.id === agentId);
  return found ? found.label : agentId;
}

function formatDurationMs(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  if (ms < 1000) {
    return `${ms}ms`;
  }
  return `${(ms / 1000).toFixed(1)}s`;
}

function formatTurnDuration(ms: number): string {
  if (!Number.isFinite(ms) || ms <= 0) {
    return '';
  }
  const totalSec = Math.max(1, Math.round(ms / 1000));
  const mins = Math.floor(totalSec / 60);
  const secs = totalSec % 60;
  if (mins > 0) {
    const p: I18nParams = {};
    p['mins'] = mins;
    if (secs > 0) {
      p['secs'] = secs;
      return t('session.screen.durationMinSec', p);
    }
    return t('session.screen.durationMin', p);
  }
  const p: I18nParams = {};
  p['secs'] = secs;
  return t('session.screen.durationSec', p);
}

function formatTurnSummaryLabel(durationMs: number, toolCount: number, intermediateStepCount: number): string {
  const durationText = formatTurnDuration(durationMs);
  if (toolCount > 0) {
    const p: I18nParams = {};
    p['count'] = toolCount;
    if (durationText) {
      p['duration'] = durationText;
      return t('session.screen.turnSummaryWorkedTools_one', p);
    }
    return t('session.screen.turnSummaryTools_one', p);
  }
  const stepCount = Math.max(1, intermediateStepCount);
  const p: I18nParams = {};
  p['count'] = stepCount;
  if (durationText) {
    p['duration'] = durationText;
    return t('session.screen.turnSummaryWorkedSteps_one', p);
  }
  return t('session.screen.turnSummarySteps_one', p);
}

@Builder
function chatUnreadBadgeDivider(breakpoint: BreakpointType) {
  Row({ space: OrcaSpacing.SM }) {
    Divider()
      .layoutWeight(1)
      .color($r('app.color.orca_blue'))
      .opacity(0.45)
    Text(t('common.newBadge'))
      .fontSize($r('app.float.orca_badge_size'))
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.orca_button_primary_fg'))
      .backgroundColor($r('app.color.orca_blue'))
      .borderRadius(OrcaRadius.PILL)
      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
    Divider()
      .layoutWeight(1)
      .color($r('app.color.orca_blue'))
      .opacity(0.45)
  }
  .width('100%')
  .constraintSize({ maxWidth: contentMaxWidth(breakpoint) })
  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.SM })
  .alignItems(VerticalAlign.Center)
}

function hasAssistantSenderHeader(
  activeBot: HomeRow | null,
  sessionAgent: string,
  agentFromName: string,
  messageCategory: ChatMessageCategory | undefined,
  subagentOwner: string
): boolean {
  return Boolean(
    activeBot ||
    agentFromName ||
    (sessionAgent && resolveAgentIcon(sessionAgent) !== undefined) ||
    messageCategory === 'handoff' ||
    subagentOwner
  );
}

@Builder
function chatAssistantSenderHeader(
  activeBot: HomeRow | null,
  sessionAgent: string,
  agentFromName: string,
  messageCategory: ChatMessageCategory | undefined,
  subagentOwner: string
) {
  Row({ space: OrcaSpacing.SM }) {
    if (messageCategory === 'handoff') {
      SymbolGlyph($r('sys.symbol.arrow_up_right'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_blue')])
    } else if (subagentOwner) {
      SymbolGlyph(OrcaIcons.BOT)
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_blue')])
    } else if (activeBot) {
      BotAvatarView({
        avatarUri: activeBot.avatarUri ?? '',
        mascot: activeBot.mascot ?? '',
        avatarColor: activeBot.avatarColor ?? '',
        avatarText: activeBot.avatarText ?? '',
        avatarSize: 24
      })
    } else if (sessionAgent && resolveAgentIcon(sessionAgent) !== undefined) {
      Image(resolveAgentIcon(sessionAgent) as Resource)
        .width(OrcaIconSize.LG)
        .height(OrcaIconSize.LG)
        .borderRadius(5)
    } else if (agentFromName) {
      SymbolGlyph(OrcaIcons.BOT)
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_blue')])
    } else {
      SymbolGlyph($r('sys.symbol.AI_message'))
        .fontSize(OrcaIconSize.MD)
        .fontColor([$r('app.color.orca_blue')])
    }

    if (activeBot) {
      Text(agentFromName || activeBot.title || 'Bot')
        .fontSize($r('app.float.orca_chatauthor_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
    } else if (sessionAgent && resolveAgentIcon(sessionAgent) !== undefined) {
      Text(agentFromName || agentDisplayLabel(sessionAgent))
        .fontSize($r('app.float.orca_chatauthor_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
    } else if (agentFromName) {
      Text(agentFromName)
        .fontSize($r('app.float.orca_chatauthor_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
    }

    if (subagentOwner) {
      Text(t('session.screen.subagentBadge'))
        .fontSize($r('app.float.orca_badge_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_blue'))
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.PILL)
        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
    }

    if (messageCategory === 'handoff') {
      Text(t('session.screen.handoffBadge'))
        .fontSize($r('app.float.orca_badge_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_blue'))
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.PILL)
        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
    }
    Blank()
  }
  .width('100%')
  .alignItems(VerticalAlign.Center)
}

function toolCategorySymbol(category: ChatToolCategory): Resource {
  if (category === 'read') {
    return $r('sys.symbol.eye');
  }
  if (category === 'search') {
    return $r('sys.symbol.magnifyingglass');
  }
  if (category === 'listFiles') {
    return OrcaIcons.FILES;
  }
  if (category === 'terminal') {
    return $r('sys.symbol.chevron_right_circle');
  }
  if (category === 'fileChange') {
    return $r('sys.symbol.square_and_pencil');
  }
  if (category === 'webSearch' || category === 'browser') {
    return $r('sys.symbol.discover');
  }
  if (category === 'mcpToolCall') {
    return $r('sys.symbol.puzzle');
  }
  if (category === 'subAgentActivity') {
    return OrcaIcons.BOT;
  }
  if (category === 'todoList') {
    return $r('sys.symbol.list_checkmask');
  }
  return $r('sys.symbol.wrench_and_screwdriver');
}

function toolCategoryColor(tool: ChatToolItem): Resource {
  if (tool.isError || tool.state === 'failed') {
    return $r('app.color.orca_destructive');
  }
  if (tool.state === 'running') {
    return $r('app.color.orca_working');
  }
  if (tool.category === 'fileChange' || tool.category === 'todoList') {
    return $r('app.color.orca_green');
  }
  if (tool.category === 'mcpToolCall') {
    return $r('app.color.orca_working');
  }
  if (tool.category === 'terminal') {
    return $r('app.color.orca_foreground');
  }
  if (tool.category === 'other') {
    return $r('app.color.orca_muted');
  }
  return $r('app.color.orca_blue');
}

function systemCategorySymbol(row: ChatRow): Resource {
  const cat: ChatMessageCategory = row.messageCategory ?? 'status';
  if (cat === 'approval') {
    if (row.categoryDetail === 'allowed') {
      return $r('sys.symbol.checkmark_shield');
    }
    if (row.categoryDetail === 'denied') {
      return $r('sys.symbol.xmark_circle_fill');
    }
    return $r('sys.symbol.exclamationmark_shield_fill');
  }
  if (cat === 'question') {
    return OrcaIcons.CHAT;
  }
  if (cat === 'error') {
    return $r('sys.symbol.exclamationmark_circle');
  }
  if (cat === 'warning') {
    return $r('sys.symbol.exclamationmark_triangle');
  }
  if (cat === 'item') {
    return $r('sys.symbol.list_bullet_square');
  }
  if (cat === 'handoff') {
    return $r('sys.symbol.arrow_up_right');
  }
  if (cat === 'heartbeat') {
    return $r('sys.symbol.heart');
  }
  if (cat === 'automation') {
    return OrcaIcons.HISTORY;
  }
  if (cat === 'browser') {
    return OrcaIcons.BROWSER;
  }
  if (cat === 'plan') {
    return OrcaIcons.MD_NOTE;
  }
  return $r('sys.symbol.info_circle');
}

function systemCategoryColor(row: ChatRow): Resource {
  const cat: ChatMessageCategory = row.messageCategory ?? 'status';
  if (cat === 'error') {
    return $r('app.color.orca_destructive');
  }
  if (cat === 'warning') {
    return $r('app.color.orca_question');
  }
  if (cat === 'approval') {
    if (row.categoryDetail === 'allowed') {
      return $r('app.color.orca_green');
    }
    if (row.categoryDetail === 'denied') {
      return $r('app.color.orca_destructive');
    }
    return $r('app.color.orca_muted');
  }
  if (
    cat === 'question' ||
    cat === 'item' ||
    cat === 'handoff' ||
    cat === 'automation' ||
    cat === 'browser' ||
    cat === 'plan'
  ) {
    return $r('app.color.orca_blue');
  }
  return $r('app.color.orca_muted');
}

@ComponentV2
export struct ChatEmptyStateView {
  @Param activeBot: HomeRow | null = null;
  @Param sessionTitle: string = '';
  @Param sessionAgent: string = '';
  @Param sessionOpening: boolean = false;
  @Param chatFence: number = -1;
  @Param breakpoint: BreakpointType = 'sm';

  build() {
    Column({ space: OrcaSpacing.MD }) {
      if (this.activeBot) {
        BotAvatarView({
          avatarUri: this.activeBot.avatarUri ?? '',
          mascot: this.activeBot.mascot ?? '',
          avatarColor: this.activeBot.avatarColor ?? '',
          avatarText: this.activeBot.avatarText ?? '',
          avatarSize: 52
        })
        Text(this.activeBot.title || this.sessionTitle || 'Bot')
          .fontSize($r('app.float.orca_detailtitle_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
      } else if (this.sessionAgent && resolveAgentIcon(this.sessionAgent) !== undefined) {
        Image(resolveAgentIcon(this.sessionAgent) as Resource)
          .width(42)
          .height(42)
          .borderRadius(OrcaRadius.CONTROL)
        Text(this.sessionTitle || agentDisplayLabel(this.sessionAgent))
          .fontSize($r('app.float.orca_detailtitle_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
      }
      if (this.sessionOpening || this.chatFence < 0) {
        Column({ space: 10 }) {
          OrcaSkeletonCard({ rowCount: 3, showAvatar: true })
        }
        .width('100%')
        .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
        .padding({ top: OrcaSpacing.MD })
      } else {
        Text(t('session.screen.sendMessageToStart'))
          .fontSize($r('app.float.orca_footnote_size'))
          .fontColor($r('app.color.orca_muted'))
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding(OrcaSpacing.XL)
  }
}

@ComponentV2
export struct ChatTurnSummaryRowView {
  @Param expanded: boolean = false;
  @Param durationMs: number = 0;
  @Param toolCount: number = 0;
  @Param intermediateStepCount: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param isFirstUnread: boolean = false;
  @Param activeBot: HomeRow | null = null;
  @Param sessionAgent: string = '';
  @Param showSenderHeader: boolean = false;
  @Param isContinuation: boolean = false;
  @Event onToggle: () => void = () => {};

  private summaryText(): string {
    return formatTurnSummaryLabel(this.durationMs, this.toolCount, this.intermediateStepCount);
  }

  build() {
    Column() {
      if (this.isFirstUnread) {
        chatUnreadBadgeDivider(this.breakpoint)
      }

      Column({ space: OrcaSpacing.SM }) {
        if (
          this.showSenderHeader &&
          hasAssistantSenderHeader(this.activeBot, this.sessionAgent, '', undefined, '')
        ) {
          chatAssistantSenderHeader(this.activeBot, this.sessionAgent, '', undefined, '')
        }

        Row() {
          Row({ space: OrcaSpacing.XSM }) {
            SymbolGlyph(this.durationMs > 0 ? OrcaIcons.CLOCK : $r('sys.symbol.wrench_and_screwdriver'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([this.expanded ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
            Text(this.summaryText())
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.expanded ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              .constraintSize({ maxWidth: '82%' })
            SymbolGlyph(this.expanded ? OrcaIcons.CHEVRON_DOWN : OrcaIcons.CHEVRON_RIGHT)
              .fontSize(OrcaIconSize.XS)
              .fontColor([this.expanded ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
          }
          .constraintSize({ minHeight: 34 })
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
          .backgroundColor(this.expanded ? $r('app.color.orca_accent') : $r('app.color.orca_panel'))
          .borderRadius(OrcaRadius.PILL)
          .border({
            width: 0.5,
            color: this.expanded ? $r('app.color.orca_blue') : $r('app.color.orca_border')
          })
          .alignItems(VerticalAlign.Center)
          .responseRegion({ x: 0, y: -5, width: '100%', height: 44 })
          .stateStyles({
            normal: { .opacity(1) },
            pressed: { .opacity(0.76) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityGroup(true)
          .accessibilityText(this.summaryText())
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onToggle();
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        top: this.isContinuation ? 0 : OrcaSpacing.SM
      })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

function compactToolSummaryText(tool: ChatToolItem): string {
  const raw = (tool.summary || '').trim();
  if (!raw) {
    return '';
  }
  const readable = formatReadableToolDetail(raw);
  const nameLower = (tool.name || '').trim().toLowerCase();
  if (nameLower) {
    const lower = readable.toLowerCase();
    if (lower.startsWith(`${nameLower}: `)) {
      return readable.slice(nameLower.length + 2).trim();
    }
    if (lower.startsWith(`${nameLower} · `)) {
      return readable.slice(nameLower.length + 3).trim();
    }
  }
  return readable;
}

function toolRunClause(category: ChatToolCategory, count: number, live: boolean, isZh: boolean): string {
  if (isZh) {
    if (live) {
      switch (category) {
        case 'read': return `正在读取 ${count} 个文件`;
        case 'search': return `正在搜索 ${count} 次`;
        case 'listFiles': return `正在浏览 ${count} 个目录`;
        case 'terminal': return `正在执行 ${count} 条命令`;
        case 'fileChange': return `正在编辑 ${count} 个文件`;
        case 'webSearch': return `正在联网搜索 ${count} 次`;
        case 'browser': return count === 1 ? '正在使用浏览器' : `正在使用浏览器 ${count} 次`;
        case 'mcpToolCall': return `正在调用 ${count} 项集成`;
        case 'subAgentActivity': return `正在运行 ${count} 个智能体`;
        case 'todoList': return count === 1 ? '正在更新计划' : `正在更新计划 ${count} 次`;
        default: return `正在使用 ${count} 个工具`;
      }
    }
    switch (category) {
      case 'read': return `读取了 ${count} 个文件`;
      case 'search': return `搜索了 ${count} 次`;
      case 'listFiles': return `浏览了 ${count} 个目录`;
      case 'terminal': return `执行了 ${count} 条命令`;
      case 'fileChange': return `编辑了 ${count} 个文件`;
      case 'webSearch': return `联网搜索了 ${count} 次`;
      case 'browser': return count === 1 ? '使用了浏览器' : `使用了浏览器 ${count} 次`;
      case 'mcpToolCall': return `调用了 ${count} 项集成`;
      case 'subAgentActivity': return `运行了 ${count} 个智能体`;
      case 'todoList': return count === 1 ? '更新了计划' : `更新了计划 ${count} 次`;
      default: return `使用了 ${count} 个工具`;
    }
  }
  if (live) {
    switch (category) {
      case 'read': return count === 1 ? 'Reading 1 file' : `Reading ${count} files`;
      case 'search': return count === 1 ? 'Searching 1 time' : `Searching ${count} times`;
      case 'listFiles': return count === 1 ? 'Listing 1 directory' : `Listing ${count} directories`;
      case 'terminal': return count === 1 ? 'Running 1 command' : `Running ${count} commands`;
      case 'fileChange': return count === 1 ? 'Editing 1 file' : `Editing ${count} files`;
      case 'webSearch': return count === 1 ? 'Searching web 1 time' : `Searching web ${count} times`;
      case 'browser': return count === 1 ? 'Using browser' : `Using browser ${count} times`;
      case 'mcpToolCall': return count === 1 ? 'Using 1 integration' : `Using ${count} integrations`;
      case 'subAgentActivity': return count === 1 ? 'Running 1 agent' : `Running ${count} agents`;
      case 'todoList': return count === 1 ? 'Updating plan' : `Updating plan ${count} times`;
      default: return count === 1 ? 'Using 1 tool' : `Using ${count} tools`;
    }
  }
  switch (category) {
    case 'read': return count === 1 ? 'Read 1 file' : `Read ${count} files`;
    case 'search': return count === 1 ? 'Searched 1 time' : `Searched ${count} times`;
    case 'listFiles': return count === 1 ? 'Listed 1 directory' : `Listed ${count} directories`;
    case 'terminal': return count === 1 ? 'Ran 1 command' : `Ran ${count} commands`;
    case 'fileChange': return count === 1 ? 'Edited 1 file' : `Edited ${count} files`;
    case 'webSearch': return count === 1 ? 'Searched web 1 time' : `Searched web ${count} times`;
    case 'browser': return count === 1 ? 'Used browser' : `Used browser ${count} times`;
    case 'mcpToolCall': return count === 1 ? 'Used 1 integration' : `Used ${count} integrations`;
    case 'subAgentActivity': return count === 1 ? 'Ran 1 agent' : `Ran ${count} agents`;
    case 'todoList': return count === 1 ? 'Updated plan' : `Updated plan ${count} times`;
    default: return count === 1 ? 'Used 1 tool' : `Used ${count} tools`;
  }
}

function formatToolRunSentence(tools: readonly ChatToolItem[], live: boolean, isZh: boolean): string {
  const seenOrder: ChatToolCategory[] = [];
  const counts: Map<ChatToolCategory, number> = new Map();
  for (let i = 0; i < tools.length; i++) {
    const cat = tools[i].category;
    if (!counts.has(cat)) {
      seenOrder.push(cat);
    }
    counts.set(cat, (counts.get(cat) ?? 0) + 1);
  }
  const clauses: string[] = [];
  for (let i = 0; i < seenOrder.length; i++) {
    const cat = seenOrder[i];
    const count = counts.get(cat) ?? 0;
    if (count > 0) {
      clauses.push(toolRunClause(cat, count, live && clauses.length === 0, isZh));
      if (clauses.length >= 4) {
        break;
      }
    }
  }
  if (clauses.length === 0) {
    return toolRunClause('other', Math.max(1, tools.length), live, isZh);
  }
  if (clauses.length === 1) {
    return clauses[0];
  }
  if (isZh) {
    return clauses.join('、');
  }
  if (clauses.length === 2) {
    return `${clauses[0]} and ${clauses[1]}`;
  }
  const head = clauses.slice(0, clauses.length - 1).join(', ');
  return `${head}, and ${clauses[clauses.length - 1]}`;
}

function primaryToolRunCategory(tools: readonly ChatToolItem[]): ChatToolCategory {
  for (let i = tools.length - 1; i >= 0; i--) {
    if (tools[i].state === 'running') {
      return tools[i].category;
    }
  }
  if (tools.length > 0) {
    return tools[tools.length - 1].category;
  }
  return 'other';
}

function countFailedTools(tools: readonly ChatToolItem[]): number {
  let failed = 0;
  for (let i = 0; i < tools.length; i++) {
    if (tools[i].isError || tools[i].state === 'failed') {
      failed++;
    }
  }
  return failed;
}

function latestToolPreview(tools: readonly ChatToolItem[]): string {
  if (tools.length === 0) {
    return '';
  }
  let target: ChatToolItem = tools[tools.length - 1];
  for (let i = tools.length - 1; i >= 0; i--) {
    if (tools[i].state === 'running') {
      target = tools[i];
      break;
    }
  }
  const detail = compactToolSummaryText(target);
  if (detail.length > 0) {
    return detail;
  }
  return target.name || '';
}

@ComponentV2
export struct ChatToolRunCardView {
  @Param runKey: string = '';
  @Param runState: ToolRunLiveState | null = null;
  @Param tools: ChatToolItem[] = [];
  @Param thoughts: string[] = [];
  @Param live: boolean = false;
  @Param isZh: boolean = false;
  @Param maskText: (text: string) => string = (text: string) => text;
  @Event onQuoteReply: (quote: ComposerQuote) => void = () => {};

  @Local private expanded: boolean = false;
  @Local private expandedThoughts: boolean = false;
  @Local private expandedToolKeys: string[] = [];

  aboutToAppear(): void {
    this.expanded = isToolRunExpanded(this.runKey);
    this.expandedToolKeys = getExpandedToolItemKeys(this.runKey);
  }

  @Monitor('runKey')
  onRunKeyChanged(): void {
    this.expanded = isToolRunExpanded(this.runKey);
    this.expandedToolKeys = getExpandedToolItemKeys(this.runKey);
  }

  private currentTools(): ChatToolItem[] {
    if (this.runState !== null) {
      const _rev = this.runState.revision;
      return _rev >= 0 ? this.runState.tools : this.runState.tools;
    }
    return this.tools;
  }

  private currentThoughts(): string[] {
    if (this.runState !== null) {
      const _rev = this.runState.revision;
      return _rev >= 0 ? this.runState.thoughts : this.runState.thoughts;
    }
    return this.thoughts;
  }

  private isRunLive(): boolean {
    if (this.runState !== null ? this.runState.live : this.live) {
      return true;
    }
    const items = this.currentTools();
    for (let i = 0; i < items.length; i++) {
      if (items[i].state === 'running') {
        return true;
      }
    }
    return false;
  }

  private itemKey(tool: ChatToolItem, idx: number): string {
    return `${this.runKey}:${tool.callId || idx}`;
  }

  private isItemExpanded(key: string): boolean {
    return this.expandedToolKeys.includes(key);
  }

  private toggleItemExpanded(key: string): void {
    systemKits.haptics.impact('selection');
    this.expandedToolKeys = toggleExpandedToolItemKey(this.runKey, key);
  }

  private headerSentence(): string {
    return formatToolRunSentence(this.currentTools(), this.isRunLive(), this.isZh);
  }

  private failedCount(): number {
    return countFailedTools(this.currentTools());
  }

  private latestPreview(): string {
    return this.maskText(latestToolPreview(this.currentTools()));
  }

  private memberSummaryText(tool: ChatToolItem): string {
    const compact = compactToolSummaryText(tool);
    if (compact.length > 0) {
      return compact;
    }
    if (tool.taskList && tool.taskList.tasks.length > 0) {
      return `${tool.taskList.completedCount}/${tool.taskList.tasks.length}`;
    }
    return '';
  }

  private memberHasDetail(tool: ChatToolItem): boolean {
    if (tool.inputDetail || tool.output) {
      return true;
    }
    return Boolean(tool.taskList && tool.taskList.tasks.length > 0);
  }

  @Builder
  private memberToolLine(tool: ChatToolItem, idx: number) {
    Column({ space: OrcaSpacing.XSM }) {
      Row({ space: OrcaSpacing.SM }) {
        if (tool.state === 'running') {
          OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
        } else {
          SymbolGlyph(toolCategorySymbol(tool.category))
            .fontSize(OrcaIconSize.SM)
            .fontColor([toolCategoryColor(tool)])
        }

        Text(tool.name)
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor(
            tool.isError || tool.state === 'failed'
              ? $r('app.color.orca_destructive')
              : $r('app.color.orca_foreground')
          )
          .flexShrink(0)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.memberSummaryText(tool).length > 0) {
          Text(this.maskText(this.memberSummaryText(tool)))
            .layoutWeight(1)
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Blank()
        }

        if (tool.isError || tool.state === 'failed') {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_destructive')])
        }

        if (tool.durationMs > 0) {
          Text(formatDurationMs(tool.durationMs))
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_muted'))
        }

        if (this.memberHasDetail(tool)) {
          SymbolGlyph(
            $r(
              this.isItemExpanded(this.itemKey(tool, idx))
                ? 'sys.symbol.chevron_down'
                : 'sys.symbol.chevron_right'
            )
          )
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 30 })
      .alignItems(VerticalAlign.Center)

      if (this.isItemExpanded(this.itemKey(tool, idx)) && this.memberHasDetail(tool)) {
        Column({ space: OrcaSpacing.SM }) {
          if (tool.taskList && tool.taskList.tasks.length > 0) {
            Column({ space: OrcaSpacing.XS }) {
              ForEach(tool.taskList.tasks, (taskItem: NormalizedChatTask, taskIdx: number) => {
                Row({ space: OrcaSpacing.XS }) {
                  SymbolGlyph(
                    $r(
                      taskItem.status === 'completed'
                        ? 'sys.symbol.checkmark_circle_fill'
                        : (taskItem.status === 'failed'
                          ? 'sys.symbol.xmark_circle_fill'
                          : 'sys.symbol.circle')
                    )
                  )
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([
                      taskItem.status === 'completed'
                        ? $r('app.color.orca_green')
                        : (taskItem.status === 'failed'
                          ? $r('app.color.orca_destructive')
                          : $r('app.color.orca_muted'))
                    ])
                  Text(this.maskText(taskItem.label))
                    .layoutWeight(1)
                    .fontSize($r('app.float.orca_meta_size'))
                    .lineHeight($r('app.float.orca_meta_line'))
                    .fontColor(
                      taskItem.status === 'completed'
                        ? $r('app.color.orca_muted')
                        : $r('app.color.orca_foreground')
                    )
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (taskItem: NormalizedChatTask, taskIdx: number) => `${this.itemKey(tool, idx)}:tl:${taskIdx}:${taskItem.status}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (tool.inputDetail) {
            Column({ space: 3 }) {
              Text(t('session.screen.toolInput'))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
              Scroll() {
                Text(this.maskText(tool.inputDetail))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_codedense_size'))
                  .lineHeight($r('app.float.orca_codedense_line'))
                  .fontColor($r('app.color.orca_foreground'))
                  .copyOption(CopyOptions.LocalDevice)
                  .editMenuOptions(
                    createQuoteEditMenuOptions(
                      this.maskText(tool.inputDetail),
                      true,
                      (selected: string) =>
                        this.onQuoteReply({
                          text: selected,
                          sourceLabel: tool.summary || tool.name || 'Tool',
                          rowId: this.runKey
                        })
                    )
                  )
              }
              .scrollable(ScrollDirection.Horizontal)
              .constraintSize({ maxHeight: 160 })
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (tool.output) {
            Column({ space: 3 }) {
              Text(tool.isError ? t('session.screen.toolError') : t('session.screen.toolOutput'))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor(tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_muted'))
              Scroll() {
                Text(this.maskText(tool.output))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_codedense_size'))
                  .lineHeight($r('app.float.orca_codedense_line'))
                  .fontColor(tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_foreground'))
                  .copyOption(CopyOptions.LocalDevice)
                  .editMenuOptions(
                    createQuoteEditMenuOptions(
                      this.maskText(tool.output),
                      true,
                      (selected: string) =>
                        this.onQuoteReply({
                          text: selected,
                          sourceLabel: tool.summary || tool.name || 'Tool',
                          rowId: this.runKey
                        })
                    )
                  )
              }
              .scrollable(ScrollDirection.Horizontal)
              .constraintSize({ maxHeight: 200 })
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ top: OrcaSpacing.XSM })
        .border({ width: { top: 0.5 }, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 5, bottom: 5 })
    .backgroundColor($r('app.color.orca_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({
      width: 0.5,
      color: tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
    })
    .stateStyles({
      normal: { .backgroundColor($r('app.color.orca_panel')) },
      pressed: { .backgroundColor($r('app.color.orca_pressed')) }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    .onClick(() => {
      if (this.memberHasDetail(tool)) {
        this.toggleItemExpanded(this.itemKey(tool, idx));
      }
    })
  }

  build() {
    Column({ space: OrcaSpacing.XSM }) {
      Column({ space: 2 }) {
        Row({ space: OrcaSpacing.SM }) {
          if (this.isRunLive()) {
            OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
          } else {
            SymbolGlyph(toolCategorySymbol(primaryToolRunCategory(this.currentTools())))
              .fontSize(OrcaIconSize.SM)
              .fontColor([this.failedCount() > 0 ? $r('app.color.orca_destructive') : $r('app.color.orca_muted')])
          }

          Text(this.headerSentence())
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })
            .fontSize($r('app.float.orca_footnote_size'))
            .lineHeight($r('app.float.orca_footnote_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isRunLive() ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.failedCount() > 0) {
            Text(this.isZh ? `${this.failedCount()} 失败` : `${this.failedCount()} failed`)
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor($r('app.color.orca_destructive'))
              .flexShrink(0)
              .maxLines(1)
          }

          SymbolGlyph(this.expanded ? OrcaIcons.CHEVRON_DOWN : OrcaIcons.CHEVRON_RIGHT)
            .fontSize(TRANSCRIPT_CHEVRON_SIZE)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (!this.expanded && this.latestPreview().length > 0) {
          Text(this.latestPreview())
            .width('100%')
            .padding({ left: 22 })
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontSize($r('app.float.orca_badge_size'))
            .lineHeight(16)
            .fontColor($r('app.color.orca_text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 34 })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({
        width: 0.5,
        color: this.failedCount() > 0
          ? $r('app.color.orca_destructive')
          : (this.expanded ? $r('app.color.orca_blue') : $r('app.color.orca_border'))
      })
      .alignItems(HorizontalAlign.Start)
      .stateStyles({
        normal: { .backgroundColor($r('app.color.orca_panel')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .accessibilityText(this.headerSentence())
      .onClick(() => {
        systemKits.haptics.impact('selection');
        const nextExpanded = !this.expanded;
        setToolRunExpanded(this.runKey, nextExpanded);
        this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
          this.expanded = nextExpanded;
        });
      })

      if (this.expanded) {
        Scroll() {
          Column({ space: OrcaSpacing.XSM }) {
            if (this.currentThoughts().length > 0) {
              Column({ space: OrcaSpacing.XS }) {
                Row({ space: OrcaSpacing.SM }) {
                  SymbolGlyph($r('sys.symbol.lightbulb'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([this.expandedThoughts ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
                  Text(
                    this.isZh
                      ? `思考过程 (${this.currentThoughts().length})`
                      : `Thinking (${this.currentThoughts().length})`
                  )
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                  if (!this.expandedThoughts) {
                    Text(
                      this.maskText(this.currentThoughts()[this.currentThoughts().length - 1])
                        .replace(/\s+/g, ' ')
                        .trim()
                    )
                      .layoutWeight(1)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  } else {
                    Blank()
                  }
                  SymbolGlyph($r(this.expandedThoughts ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width('100%')
                .constraintSize({ minHeight: 30 })
                .alignItems(VerticalAlign.Center)

                if (this.expandedThoughts) {
                  Column({ space: OrcaSpacing.SM }) {
                    ForEach(this.currentThoughts(), (thought: string, tIdx: number) => {
                      Text(this.maskText(thought))
                        .width('100%')
                        .fontSize($r('app.float.orca_meta_size'))
                        .lineHeight($r('app.float.orca_meta_line'))
                        .fontColor($r('app.color.orca_muted'))
                        .copyOption(CopyOptions.LocalDevice)
                    }, (thought: string, tIdx: number) => `${this.runKey}:th:${tIdx}:${thought.length}`)
                  }
                  .width('100%')
                  .padding({ top: OrcaSpacing.XS })
                  .border({ width: { top: 0.5 }, color: $r('app.color.orca_border') })
                }
              }
              .width('100%')
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.orca_panel'))
              .borderRadius(OrcaRadius.SURFACE)
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
                  this.expandedThoughts = !this.expandedThoughts;
                });
              })
            }

            ForEach(this.currentTools(), (tool: ChatToolItem, idx: number) => {
              this.memberToolLine(tool, idx)
            }, (tool: ChatToolItem, idx: number) => `${this.runKey}:${tool.callId || idx}:${tool.state}:${tool.isError ? 1 : 0}:${tool.durationMs}:${tool.summary.length}:${tool.inputDetail.length}:${tool.output.length}`)
          }
          .width('100%')
          .padding({ left: 10, top: 2, bottom: 2 })
          .border({ width: { left: 1.5 }, color: $r('app.color.orca_separator') })
        }
        .align(Alignment.TopStart)
        .width('100%')
        .constraintSize({ maxHeight: this.expandedToolKeys.length > 0 || this.expandedThoughts ? 400 : 288 })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .nestedScroll({
          scrollForward: NestedScrollMode.SELF_FIRST,
          scrollBackward: NestedScrollMode.SELF_FIRST
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct ChatToolRunRowView {
  @Param runKey: string = '';
  @Param runState: ToolRunLiveState | null = null;
  @Param tools: ChatToolItem[] = [];
  @Param thoughts: string[] = [];
  @Param live: boolean = false;
  @Param breakpoint: BreakpointType = 'sm';
  @Param compactWidth: boolean = false;
  @Param isFirstUnread: boolean = false;
  @Param activeBot: HomeRow | null = null;
  @Param sessionAgent: string = '';
  @Param agentFromName: string = '';
  @Param subagentOwner: string = '';
  @Param messageCategory: ChatMessageCategory | undefined = undefined;
  @Param showSenderHeader: boolean = true;
  @Param isContinuation: boolean = false;
  @Param isZh: boolean = false;
  @Param maskText: (text: string) => string = (text: string) => text;
  @Event onQuoteReply: (quote: ComposerQuote) => void = () => {};

  build() {
    Column() {
      if (this.isFirstUnread) {
        chatUnreadBadgeDivider(this.breakpoint)
      }
      Column({ space: OrcaSpacing.SM }) {
        if (
          this.showSenderHeader &&
          hasAssistantSenderHeader(
            this.activeBot,
            this.sessionAgent,
            this.agentFromName,
            this.messageCategory,
            this.subagentOwner
          )
        ) {
          chatAssistantSenderHeader(
            this.activeBot,
            this.sessionAgent,
            this.agentFromName,
            this.messageCategory,
            this.subagentOwner
          )
        }
        ChatToolRunCardView({
          runKey: this.runKey,
          runState: this.runState,
          tools: this.tools,
          thoughts: this.thoughts,
          live: this.live,
          isZh: this.isZh,
          maskText: this.maskText,
          onQuoteReply: (quote: ComposerQuote) => this.onQuoteReply(quote)
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({
        left: this.compactWidth ? OrcaSpacing.MD : OrcaSpacing.LG,
        right: this.compactWidth ? OrcaSpacing.MD : OrcaSpacing.LG,
        top: this.isContinuation ? OrcaSpacing.XS : OrcaSpacing.SM
      })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

@ComponentV2
export struct ChatTimelineRowView {
  @Require @Param row: ChatRow;
  @Param isDark: boolean = false;
  @Param activeBot: HomeRow | null = null;
  @Param sessionAgent: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param isFirstUnread: boolean = false;
  @Param demoMode: boolean = false;
  @Param hideInlineWorkParts: boolean = false;
  @Param suppressInlineWorkSummary: boolean = false;
  @Param showReplyActions: boolean = true;
  @Param compactWidth: boolean = false;
  @Param showSenderHeader: boolean = true;
  @Param isContinuation: boolean = false;
  @Param canRewind: boolean = false;
  @Param canForkChat: boolean = false;
  @Param isSearchMatch: boolean = false;
  @Param isZh: boolean = false;
  @Param chatTextSize: number = CHAT_TEXT_SIZE_DEFAULT;
  @Param chatFontStyle: ChatFontStylePreference = 'system';
  @Param chatLineSpacing: ChatLineSpacingPreference = 'default';

  @Param maskText: (text: string) => string = (text: string) => text;
  @Param visualScopeKey: string = '';
  @Param loadVisual: ((file: string, forceRefresh?: boolean) => Promise<HarmonyVisualReadResult>) | null = null;
  @Param peekVisual: ((file: string) => HarmonyVisualReadyResult | null) | null = null;
  @Event onOpenLink: (url: string) => void = () => {};
  @Event onCopyText: (text: string, bannerMsg: string) => void = () => {};
  @Event onShareCode: (code: string, lang: string) => void = () => {};
  @Event onOpenBotItems: () => void = () => {};
  @Event onQuoteReply: (quote: ComposerQuote) => void = () => {};
  @Event onRewindMessage: (row: ChatRow) => void = () => {};
  @Event onForkFromMessage: (row: ChatRow) => void = () => {};

  @Local private expandedReasoning: boolean = false;
  @Local private expandedEvent: boolean = false;
  @Local private expandedWorkTools: boolean = false;
  @Local private expandedToolKeys: string[] = [];
  @Local private expandedSubagentKeys: string[] = [];
  @Local private expandedBgTaskKeys: string[] = [];
  private lastRowId: string = '';

  aboutToAppear(): void {
    this.lastRowId = this.row.id;
  }

  @Monitor('row')
  onRowChanged(): void {
    if (this.row.id !== this.lastRowId) {
      this.lastRowId = this.row.id;
      this.expandedReasoning = false;
      this.expandedEvent = false;
      this.expandedWorkTools = false;
      this.expandedToolKeys = [];
      this.expandedSubagentKeys = [];
      this.expandedBgTaskKeys = [];
    }
  }

  private assistantMarkdownText(row: ChatRow): string {
    const raw = this.masked(row.text);
    return row.turnIsRunning === true ? stripPendingVisualDirectiveTail(raw) : raw;
  }

  private assistantPlainText(row: ChatRow): string {
    const stripped = stripVisualDirectiveLines(row.text);
    return stripped.length > 0 ? stripped : row.text;
  }

  private masked(text: string): string {
    return this.demoMode ? this.maskText(text) : text;
  }

  private effectiveMessageFontSize(): number {
    return Math.max(11, Math.min(28, Math.round(this.chatTextSize || CHAT_TEXT_SIZE_DEFAULT)));
  }

  private effectiveSecondaryFontSize(): number {
    return Math.max(11, this.effectiveMessageFontSize() - 1);
  }

  private effectiveCompactFontSize(): number {
    return Math.max(11, this.effectiveMessageFontSize() - 2);
  }

  private effectiveFontFamily(): string {
    if (this.chatFontStyle === 'mono') {
      return OrcaTypography.MONO_FAMILY;
    }
    if (this.chatFontStyle === 'serif') {
      return 'serif';
    }
    return '';
  }

  private effectiveLineHeight(baseFontSize: number): number {
    const mult = this.chatLineSpacing === 'compact' ? 1.32 : (this.chatLineSpacing === 'relaxed' ? 1.7 : 1.48);
    return Math.round(baseFontSize * mult);
  }

  private effectiveRowVerticalPadding(): number {
    if (this.chatLineSpacing === 'compact') {
      return OrcaSpacing.XS;
    }
    if (this.chatLineSpacing === 'relaxed') {
      return OrcaSpacing.MD;
    }
    return OrcaSpacing.SM;
  }

  private canActOnRow(row: ChatRow): boolean {
    return !row.pending &&
      Boolean(row.id) &&
      !row.id.startsWith('pending:') &&
      !row.id.endsWith(':reasoning');
  }

  private quoteSourceLabel(row: ChatRow): string {
    if (row.role === 'user') {
      return row.askerLabel || 'You';
    }
    if (row.role === 'system') {
      return row.messageCategory === 'plan' ? t('session.screen.plan') : 'System';
    }
    return this.activeBot?.title || agentDisplayLabel(this.sessionAgent) || 'Assistant';
  }

  private hasRunningTool(tools: ChatToolItem[]): boolean {
    for (const tool of tools) {
      if (tool.state === 'running') {
        return true;
      }
    }
    return false;
  }

  private toolKey(rowId: string, tool: ChatToolItem, idx: number): string {
    return `${rowId}:${tool.callId || idx}`;
  }

  private toolRenderKey(rowId: string, tool: ChatToolItem, idx: number): string {
    let taskSig = '';
    if (tool.taskList) {
      const statuses: string[] = [];
      for (let i = 0; i < tool.taskList.tasks.length; i++) {
        statuses.push(`${tool.taskList.tasks[i].status}:${tool.taskList.tasks[i].label.length}`);
      }
      taskSig = `:${tool.taskList.completedCount}/${tool.taskList.tasks.length}:${statuses.join(',')}`;
    }
    return `${rowId}:tool:${tool.callId || idx}:${tool.category}:${tool.state}:${tool.output.length}${taskSig}`;
  }

  private isToolExpanded(key: string): boolean {
    return this.expandedToolKeys.includes(key);
  }

  private toggleToolExpanded(key: string): void {
    systemKits.haptics.impact('selection');
    this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
      if (this.expandedToolKeys.includes(key)) {
        this.expandedToolKeys = this.expandedToolKeys.filter((item: string) => item !== key);
      } else {
        this.expandedToolKeys = this.expandedToolKeys.concat(key);
      }
    });
  }

  private isSubagentExpanded(key: string): boolean {
    return this.expandedSubagentKeys.includes(key);
  }

  private toggleSubagentExpanded(key: string): void {
    systemKits.haptics.impact('selection');
    this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
      if (this.expandedSubagentKeys.includes(key)) {
        this.expandedSubagentKeys = this.expandedSubagentKeys.filter((item: string) => item !== key);
      } else {
        this.expandedSubagentKeys = this.expandedSubagentKeys.concat(key);
      }
    });
  }

  private isBgTaskExpanded(key: string): boolean {
    return this.expandedBgTaskKeys.includes(key);
  }

  private toggleBgTaskExpanded(key: string): void {
    systemKits.haptics.impact('selection');
    this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
      if (this.expandedBgTaskKeys.includes(key)) {
        this.expandedBgTaskKeys = this.expandedBgTaskKeys.filter((item: string) => item !== key);
      } else {
        this.expandedBgTaskKeys = this.expandedBgTaskKeys.concat(key);
      }
    });
  }

  private mergedUpdatesLabel(count: number): string {
    const p: I18nParams = {};
    p['count'] = count;
    return t('session.screen.mergedUpdates_one', p);
  }

  private notSentToLabel(name: string): string {
    const p: I18nParams = {};
    p['name'] = name;
    return t('session.screen.notSentTo', p);
  }

  private inlineTaskListTools(tools: ChatToolItem[]): ChatToolItem[] {
    return tools.filter((tool: ChatToolItem) => tool.taskList !== undefined);
  }

  private inlineRegularTools(tools: ChatToolItem[]): ChatToolItem[] {
    return tools.filter((tool: ChatToolItem) => tool.taskList === undefined);
  }

  private workedForLabel(durationMs: number): string {
    const p: I18nParams = {};
    p['duration'] = formatTurnDuration(durationMs);
    return t('session.screen.workedFor', p);
  }

  private ranToolsLabel(count: number): string {
    const p: I18nParams = {};
    p['count'] = count;
    return t('session.screen.ranTools_one', p);
  }

  @Builder
  private thinkingRowView(row: ChatRow) {
    Column({ space: OrcaSpacing.XSM }) {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph($r('sys.symbol.AI_deep_thinking'))
          .fontSize(OrcaIconSize.MD)
          .fontColor([
            this.expandedReasoning ? $r('app.color.orca_blue') : $r('app.color.orca_muted')
          ])
        Text(t('session.screen.thinkingProcess'))
          .fontSize($r('app.float.orca_footnote_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
        if (!this.expandedReasoning && row.text.trim().length > 0) {
          Text(this.masked(row.text).replace(/\s+/g, ' ').trim())
            .layoutWeight(1)
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .opacity(0.75)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Blank()
        }
        SymbolGlyph($r(this.expandedReasoning ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_muted')])
      }
      .width('100%')
      .constraintSize({ minHeight: 36 })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .stateStyles({
        normal: { .backgroundColor($r('app.color.orca_panel')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .attributeModifier(orcaPointLight('card'))
      .onClick(() => {
        systemKits.haptics.impact('selection');
        this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
          this.expandedReasoning = !this.expandedReasoning;
        });
      })

      if (this.expandedReasoning) {
        Scroll() {
          MarkdownMessageView({
            content: this.masked(row.text),
            isDark: this.isDark,
            fontSize: this.effectiveCompactFontSize(),
            role: 'reasoning',
            showBubble: false,
            quoteEnabled: true,
            onOpenLink: (url: string) => this.onOpenLink(url),
            onQuoteText: (selected: string) =>
              this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(row), rowId: row.id })
          })
        }
        .align(Alignment.TopStart)
        .constraintSize({ maxHeight: 260 })
        .width('100%')
        .padding({ left: 14, right: OrcaSpacing.MD, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private taskProgressLabel(taskList: NormalizedChatTaskList): string {
    if (taskList.tasks.length === 0) {
      return t('session.screen.taskListEmpty');
    }
    const p: I18nParams = {
      'completed': taskList.completedCount,
      'total': taskList.tasks.length
    };
    return t('session.screen.taskListProgress', p);
  }

  private taskActiveLabel(taskList: NormalizedChatTaskList): string {
    for (let i = 0; i < taskList.tasks.length; i++) {
      if (taskList.tasks[i].status === 'in_progress') {
        return taskList.tasks[i].label;
      }
    }
    return '';
  }

  @Builder
  private taskListCardView(rowId: string, tool: ChatToolItem, idx: number, taskList: NormalizedChatTaskList) {
    Column({ space: OrcaSpacing.SM }) {
      Row({ space: OrcaSpacing.SM }) {
        if (tool.state === 'running') {
          OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
        } else {
          SymbolGlyph($r('sys.symbol.list_checkmask'))
            .fontSize(OrcaIconSize.SM)
            .fontColor([
              taskList.tasks.length > 0 && taskList.completedCount === taskList.tasks.length
                ? $r('app.color.orca_green')
                : $r('app.color.orca_blue')
            ])
        }
        Text(
          this.taskActiveLabel(taskList)
            ? `${this.taskProgressLabel(taskList)} · ${this.masked(this.taskActiveLabel(taskList))}`
            : this.taskProgressLabel(taskList)
        )
          .layoutWeight(1)
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (tool.durationMs > 0) {
          Text(formatDurationMs(tool.durationMs))
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_muted'))
        }
        if (taskList.tasks.length > 0 || taskList.explanation) {
          SymbolGlyph(
            $r(
              this.isToolExpanded(this.toolKey(rowId, tool, idx))
                ? 'sys.symbol.chevron_down'
                : 'sys.symbol.chevron_right'
            )
          )
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 28 })
      .alignItems(VerticalAlign.Center)

      if (this.isToolExpanded(this.toolKey(rowId, tool, idx))) {
        if (taskList.explanation) {
          Text(this.masked(taskList.explanation))
            .width('100%')
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
        }

        if (taskList.tasks.length > 0) {
          Column({ space: OrcaSpacing.XSM }) {
            ForEach(taskList.tasks, (task: NormalizedChatTask, taskIdx: number) => {
              Row({ space: OrcaSpacing.SM }) {
                if (task.status === 'in_progress') {
                  OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
                } else if (task.status === 'completed') {
                  SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_green')])
                } else if (task.status === 'failed') {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_destructive')])
                } else if (task.status === 'skipped') {
                  SymbolGlyph($r('sys.symbol.minus_circle'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_muted')])
                } else {
                  SymbolGlyph($r('sys.symbol.circle'))
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_muted')])
                }

                Text(this.masked(task.label))
                  .layoutWeight(1)
                  .fontSize($r('app.float.orca_footnote_size'))
                  .lineHeight($r('app.float.orca_footnote_line'))
                  .fontWeight(task.status === 'in_progress' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(
                    task.status === 'failed'
                      ? $r('app.color.orca_destructive')
                      : (task.status === 'completed' || task.status === 'skipped'
                        ? $r('app.color.orca_muted')
                        : $r('app.color.orca_foreground'))
                  )
                  .decoration(
                    task.status === 'completed'
                      ? { type: TextDecorationType.LineThrough, color: $r('app.color.orca_muted') }
                      : { type: TextDecorationType.None }
                  )

                if (task.status === 'skipped') {
                  Text(t('session.screen.skipped'))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                } else if (task.status === 'failed') {
                  Text(t('session.screen.taskFailed'))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_destructive'))
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }, (task: NormalizedChatTask, taskIdx: number) => `${tool.callId || 'plan'}:${taskIdx}:${task.status}:${task.label}`)
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
    .backgroundColor($r('app.color.orca_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({
      width: 0.5,
      color: tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
    })
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      if (taskList.tasks.length > 0 || taskList.explanation) {
        this.toggleToolExpanded(this.toolKey(rowId, tool, idx));
      }
    })
  }

  private compactToolSummary(tool: ChatToolItem): string {
    const raw = (tool.summary || '').trim();
    if (!raw) {
      return '';
    }
    const readable = formatReadableToolDetail(raw);
    const nameLower = (tool.name || '').trim().toLowerCase();
    if (nameLower) {
      const lower = readable.toLowerCase();
      if (lower.startsWith(`${nameLower}: `)) {
        return readable.slice(nameLower.length + 2).trim();
      }
      if (lower.startsWith(`${nameLower} · `)) {
        return readable.slice(nameLower.length + 3).trim();
      }
    }
    return readable;
  }

  @Builder
  private toolCallCardView(rowId: string, tool: ChatToolItem, idx: number) {
    if (tool.taskList !== undefined) {
      this.taskListCardView(rowId, tool, idx, tool.taskList)
    } else {
      Column({ space: OrcaSpacing.XSM }) {
        Row({ space: OrcaSpacing.SM }) {
          if (tool.state === 'running') {
            OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
          } else {
            SymbolGlyph(toolCategorySymbol(tool.category))
              .fontSize(OrcaIconSize.SM)
              .fontColor([toolCategoryColor(tool)])
          }

          Text(tool.name)
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor(tool.isError || tool.state === 'failed' ? $r('app.color.orca_destructive') : $r('app.color.orca_foreground'))
            .flexShrink(0)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.compactToolSummary(tool).length > 0) {
            Text(this.masked(this.compactToolSummary(tool)))
              .layoutWeight(1)
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Blank()
          }

          if (tool.isError || tool.state === 'failed') {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([$r('app.color.orca_destructive')])
          }

          if (tool.durationMs > 0) {
            Text(formatDurationMs(tool.durationMs))
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor($r('app.color.orca_muted'))
          }

          if (tool.inputDetail || tool.output) {
            SymbolGlyph(
              $r(
                this.isToolExpanded(this.toolKey(rowId, tool, idx))
                  ? 'sys.symbol.chevron_down'
                  : 'sys.symbol.chevron_right'
              )
            )
              .fontSize(OrcaIconSize.SM)
              .fontColor([$r('app.color.orca_muted')])
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 28 })
        .alignItems(VerticalAlign.Center)

      if (this.isToolExpanded(this.toolKey(rowId, tool, idx)) && (tool.inputDetail || tool.output)) {
        Column({ space: OrcaSpacing.SM }) {
          if (tool.inputDetail) {
            Column({ space: 3 }) {
              Text(t('session.screen.toolInput'))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
              Scroll() {
                Text(this.masked(tool.inputDetail))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_codedense_size'))
                  .lineHeight($r('app.float.orca_codedense_line'))
                  .fontColor($r('app.color.orca_foreground'))
                  .copyOption(CopyOptions.LocalDevice)
                  .editMenuOptions(
                    createQuoteEditMenuOptions(
                      this.masked(tool.inputDetail),
                      true,
                      (selected: string) =>
                        this.onQuoteReply({
                          text: selected,
                          sourceLabel: tool.summary || tool.name || 'Tool',
                          rowId
                        })
                    )
                  )
              }
              .scrollable(ScrollDirection.Horizontal)
              .constraintSize({ maxHeight: 160 })
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          if (tool.output) {
            Column({ space: 3 }) {
              Text(tool.isError ? t('session.screen.toolError') : t('session.screen.toolOutput'))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor(tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_muted'))
              Scroll() {
                Text(this.masked(tool.output))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_codedense_size'))
                  .lineHeight($r('app.float.orca_codedense_line'))
                  .fontColor(tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_foreground'))
                  .copyOption(CopyOptions.LocalDevice)
                  .editMenuOptions(
                    createQuoteEditMenuOptions(
                      this.masked(tool.output),
                      true,
                      (selected: string) =>
                        this.onQuoteReply({
                          text: selected,
                          sourceLabel: tool.summary || tool.name || 'Tool',
                          rowId
                        })
                    )
                  )
              }
              .scrollable(ScrollDirection.Horizontal)
              .constraintSize({ maxHeight: 200 })
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ top: OrcaSpacing.XSM })
        .border({ width: { top: 0.5 }, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
    .backgroundColor($r('app.color.orca_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({
      width: 0.5,
      color: tool.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
    })
    .stateStyles({
      normal: { .backgroundColor($r('app.color.orca_panel')) },
      pressed: { .backgroundColor($r('app.color.orca_pressed')) }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    .attributeModifier(
      orcaPointLight(
        'card',
        tool.isError || tool.state === 'failed'
          ? 'destructive'
          : (tool.state === 'running' ? 'working' : 'none')
      )
    )
    .onClick(() => {
      if (tool.inputDetail || tool.output) {
        this.toggleToolExpanded(this.toolKey(rowId, tool, idx));
      }
    })
    }
  }

  @Builder
  private botItemNoteCardView(note: ChatBotItemNoteInfo) {
    Column({ space: OrcaSpacing.XSM }) {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph($r('sys.symbol.list_bullet_square'))
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_blue')])
        Text(note.summaryLine)
          .layoutWeight(1)
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight(18)
          .fontColor($r('app.color.orca_muted'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (note.items.length > 0) {
        Flex({
          wrap: FlexWrap.Wrap,
          space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) }
        }) {
          ForEach(note.items, (itemRef: ChatBotItemRef) => {
            Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.list_bullet_square'))
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_blue')])
                Text(itemRef.number > 0 ? `#${itemRef.number} ${itemRef.title}` : (itemRef.title || itemRef.uid))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .flexShrink(1)
                  .constraintSize({ minWidth: 0 })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(VerticalAlign.Center)
            }
            .height(28)
            .constraintSize({ maxWidth: '100%' })
            .padding({ left: 10, right: 10 })
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => this.onOpenBotItems())
          }, (itemRef: ChatBotItemRef) => `${note.noteId}:${itemRef.uid}:${itemRef.status}`)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
    .backgroundColor($r('app.color.orca_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private subagentGroupView(subagents: ChatSubagentEntry[], rowId: string) {
    Column({ space: OrcaSpacing.XSM }) {
      ForEach(subagents, (agent: ChatSubagentEntry, idx: number) => {
        Column({ space: OrcaSpacing.XSM }) {
          Row({ space: OrcaSpacing.SM }) {
            if (agent.state === 'working') {
              OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
            } else if (agent.state === 'failed') {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_destructive')])
            } else if (agent.state === 'completed') {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_green')])
            } else {
              SymbolGlyph(OrcaIcons.BOT)
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_blue')])
            }

            Text(agent.label)
              .fontSize($r('app.float.orca_footnote_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .flexShrink(1)
              .constraintSize({ minWidth: 0 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            if (agent.agentType || agent.model) {
              Text(agent.agentType || agent.model)
                .fontSize($r('app.float.orca_badge_size'))
                .fontColor($r('app.color.orca_blue'))
                .backgroundColor($r('app.color.orca_accent'))
                .borderRadius(OrcaRadius.PILL)
                .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: 1, bottom: 1 })
                .flexShrink(1)
                .constraintSize({ minWidth: 0, maxWidth: 110 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (agent.operation) {
              Text(agent.operation)
                .layoutWeight(1)
                .fontFamily(OrcaTypography.MONO_FAMILY)
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Blank()
            }

            if (agent.lastMessage) {
              SymbolGlyph(
                $r(
                  this.isSubagentExpanded(`${rowId}:sub:${agent.id || idx}`)
                    ? 'sys.symbol.chevron_down'
                    : 'sys.symbol.chevron_right'
                )
              )
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_muted')])
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 34 })
          .alignItems(VerticalAlign.Center)

          if (agent.lastMessage && this.isSubagentExpanded(`${rowId}:sub:${agent.id || idx}`)) {
            MarkdownMessageView({
              content: this.masked(agent.lastMessage),
              isDark: this.isDark,
              fontSize: this.effectiveCompactFontSize(),
              role: 'assistant',
              showBubble: false,
              quoteEnabled: true,
              onOpenLink: (url: string) => this.onOpenLink(url),
              onQuoteText: (selected: string) =>
                this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(this.row), rowId: rowId })
            })
          }
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({
          width: 0.5,
          color: agent.state === 'failed' ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
        })
        .stateStyles({
          normal: { .backgroundColor($r('app.color.orca_panel')) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
        .attributeModifier(
          orcaPointLight(
            'card',
            agent.state === 'failed' ? 'destructive' : (agent.state === 'working' ? 'working' : 'none')
          )
        )
        .onClick(() => {
          if (agent.lastMessage) {
            this.toggleSubagentExpanded(`${rowId}:sub:${agent.id || idx}`);
          }
        })
      }, (agent: ChatSubagentEntry, idx: number) => `${rowId}:sub:${agent.id || idx}:${agent.state}:${agent.lastMessage.length}`)
    }
    .width('100%')
  }

  @Builder
  private backgroundTaskListView(tasks: ChatBackgroundTaskItem[], rowId: string, fallbackText: string = '') {
    Column({ space: OrcaSpacing.XSM }) {
      ForEach(tasks, (task: ChatBackgroundTaskItem, idx: number) => {
        Column({ space: 0 }) {
          Row({ space: OrcaSpacing.SM }) {
            if (isBackgroundTaskActive(task.state)) {
              OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.SM })
            } else if (isBackgroundTaskFailed(task.state)) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_destructive')])
            } else {
              SymbolGlyph($r('sys.symbol.bolt_circle'))
                .fontSize(OrcaIconSize.MD)
                .fontColor([$r('app.color.orca_blue')])
            }

            Text(formatBgTaskKindLabel(task.kind, this.isZh))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)

            Text(this.masked(collapseBgTaskSingleLine(task.label)))
              .layoutWeight(1)
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(formatBgTaskStateLabel(task.state, this.isZh))
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor(
                isBackgroundTaskFailed(task.state)
                  ? $r('app.color.orca_destructive')
                  : (isBackgroundTaskActive(task.state) ? $r('app.color.orca_blue') : $r('app.color.orca_muted'))
              )
              .backgroundColor($r('app.color.orca_accent'))
              .borderRadius(OrcaRadius.PILL)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })

            if (isBgTaskExpandable(task, fallbackText)) {
              SymbolGlyph(
                $r(
                  this.isBgTaskExpanded(`${rowId}:bg:${task.taskId || idx}`)
                    ? 'sys.symbol.chevron_down'
                    : 'sys.symbol.chevron_right'
                )
              )
                .fontSize(TRANSCRIPT_CHEVRON_SIZE)
                .fontColor([$r('app.color.orca_muted')])
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 36 })
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
          .alignItems(VerticalAlign.Center)

          if (this.isBgTaskExpanded(`${rowId}:bg:${task.taskId || idx}`)) {
            Divider()
              .color($r('app.color.orca_border'))
              .strokeWidth(0.5)
              .margin({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })

            Scroll() {
              Column({ space: OrcaSpacing.XS }) {
                Text(this.masked(task.label))
                  .width('100%')
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_foreground'))
                  .copyOption(CopyOptions.LocalDevice)

                if (resolveBgTaskExtraDetail(task, fallbackText).length > 0) {
                  Text(this.masked(resolveBgTaskExtraDetail(task, fallbackText)))
                    .width('100%')
                    .fontSize($r('app.float.orca_meta_size'))
                    .lineHeight($r('app.float.orca_meta_line'))
                    .fontColor(
                      task.error || isBackgroundTaskFailed(task.state)
                        ? $r('app.color.orca_destructive')
                        : $r('app.color.orca_muted')
                    )
                    .copyOption(CopyOptions.LocalDevice)
                }

                if (task.outputFile.trim().length > 0) {
                  Text(this.masked(task.outputFile.trim()))
                    .width('100%')
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .copyOption(CopyOptions.LocalDevice)
                }
              }
              .width('100%')
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(HorizontalAlign.Start)
            }
            .constraintSize({ maxHeight: 200 })
            .scrollBar(BarState.Auto)
            .width('100%')
          }
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({
          width: 0.5,
          color: isBackgroundTaskFailed(task.state) ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
        })
        .clip(true)
        .onClick(() => {
          if (isBgTaskExpandable(task, fallbackText)) {
            this.toggleBgTaskExpanded(`${rowId}:bg:${task.taskId || idx}`);
          }
        })
      }, (task: ChatBackgroundTaskItem, idx: number) => `${rowId}:bg:${task.taskId || idx}:${task.state}:${task.summary.length}:${task.error.length}`)
    }
    .width('100%')
  }

  @Builder
  private scheduledRunRowView(row: ChatRow) {
    Column({ space: OrcaSpacing.XSM }) {
      Column({ space: OrcaSpacing.XS }) {
        Row({ space: OrcaSpacing.SM }) {
          SymbolGlyph((row.mergedUpdateCount ?? 0) > 1 ? OrcaIcons.QUICK_COMMANDS : OrcaIcons.AUTOMATIONS)
            .fontSize(OrcaIconSize.MD)
            .fontColor([row.automationError ? $r('app.color.orca_destructive') : $r('app.color.orca_blue')])
          Text(
            (row.mergedUpdateCount ?? 0) > 1
              ? this.mergedUpdatesLabel(row.mergedUpdateCount ?? 0)
              : t('session.screen.scheduledBadge')
          )
            .fontSize($r('app.float.orca_badge_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_skill_token'))
            .backgroundColor($r('app.color.orca_skill_token_bg'))
            .borderRadius(OrcaRadius.PILL)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          Text(row.automationName || t('session.screen.scheduledRun'))
            .layoutWeight(1)
            .fontSize($r('app.float.orca_footnote_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.timestampLabel) {
            Text(row.timestampLabel)
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
          SymbolGlyph(this.expandedEvent ? OrcaIcons.CHEVRON_DOWN : OrcaIcons.CHEVRON_RIGHT)
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (row.automationError) {
          Text(this.masked(row.automationError))
            .width('100%')
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_destructive'))
            .maxLines(this.expandedEvent ? 6 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 23 })
        } else if (!this.expandedEvent && row.text.trim().length > 0) {
          Text(this.masked(row.text).replace(/\s+/g, ' ').trim())
            .width('100%')
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 23 })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .backgroundColor(row.automationError ? $r('app.color.orca_diff_deleted_bg') : $r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({
        width: 0.5,
        color: row.automationError ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
      })
      .stateStyles({
        normal: { .backgroundColor(row.automationError ? $r('app.color.orca_diff_deleted_bg') : $r('app.color.orca_panel')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .onClick(() => {
        systemKits.haptics.impact('selection');
        this.expandedEvent = !this.expandedEvent;
      })

      if (this.expandedEvent) {
        Column({ space: 10 }) {
          if (row.automationInstructions || row.text.trim().length > 0) {
            Column({ space: OrcaSpacing.XSM }) {
              Row() {
                Text(t('session.screen.instructions'))
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                Blank()
                Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                  Row({ space: OrcaSpacing.XS }) {
                    SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
                      .fontSize(OrcaIconSize.XS)
                      .fontColor([$r('app.color.orca_muted')])
                    Text(t('session.screen.copy'))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .height(26)
                .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
                .backgroundColor($r('app.color.orca_composer_control'))
                .responseRegion({ x: -4, y: -9, width: '115%', height: OrcaTouch.ICON_BUTTON })
                .stateEffect(false)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  const body = row.automationInstructions || row.text;
                  this.onCopyText(body, t('session.screen.instructionsCopied'));
                })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              MarkdownMessageView({
                content: this.masked(row.automationInstructions || row.text),
                isDark: this.isDark,
                fontSize: this.effectiveCompactFontSize(),
                role: 'assistant',
                showBubble: false,
                isBot: this.activeBot !== null,
                quoteEnabled: true,
                onCopyCode: (code: string) => this.onCopyText(code, t('session.screen.codeCopied')),
                onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
                onOpenLink: (url: string) => this.onOpenLink(url),
                onQuoteText: (selected: string) =>
                  this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(row), rowId: row.id })
              })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (row.automationEventText) {
            Column({ space: OrcaSpacing.XS }) {
              Text(t('session.screen.triggerAndEvent'))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_text_tertiary'))
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              Text(this.masked(row.automationEventText))
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight(18)
                .fontColor($r('app.color.orca_muted'))
                .copyOption(CopyOptions.LocalDevice)
                .width('100%')
            }
            .width('100%')
            .padding(10)
            .borderRadius(OrcaRadius.CONTROL)
            .backgroundColor($r('app.color.orca_composer_control'))
            .alignItems(HorizontalAlign.Start)
          }

          if (
            row.automationInstructions &&
            row.text.trim().length > 0 &&
            row.text.trim() !== row.automationInstructions.trim()
          ) {
            MarkdownMessageView({
              content: this.masked(row.text),
              isDark: this.isDark,
              fontSize: this.effectiveCompactFontSize(),
              role: 'assistant',
              showBubble: false,
              isBot: this.activeBot !== null,
              quoteEnabled: true,
              onCopyCode: (code: string) => this.onCopyText(code, t('session.screen.codeCopied')),
              onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
              onOpenLink: (url: string) => this.onOpenLink(url),
              onQuoteText: (selected: string) =>
                this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(row), rowId: row.id })
            })
          }
        }
        .width('100%')
        .padding(OrcaSpacing.MD)
        .backgroundColor($r('app.color.orca_chat_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private agentMailMessageView(row: ChatRow, sender: ChatAgentSenderInfo) {
    Column({ space: OrcaSpacing.XSM }) {
      Column({ space: OrcaSpacing.XS }) {
        Row({ space: OrcaSpacing.SM }) {
          if (row.deliveryFailed) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_destructive')])
          } else if (row.taskHeading) {
            SymbolGlyph(OrcaIcons.ITEMS)
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_blue')])
          } else if (row.peerBotAvatar) {
            BotAvatarView({
              avatarUri: row.peerBotAvatar,
              avatarSize: OrcaIconSize.XL
            })
          } else if (sender.agent && resolveAgentIcon(sender.agent) !== undefined) {
            Image(resolveAgentIcon(sender.agent) as Resource)
              .width(OrcaIconSize.LG)
              .height(OrcaIconSize.LG)
              .borderRadius(5)
          } else {
            SymbolGlyph(OrcaIcons.BOT)
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_blue')])
          }

          Flex({
            wrap: FlexWrap.Wrap,
            alignItems: ItemAlign.Center,
            space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XS) }
          }) {
            if (row.deliveryFailed) {
              Text(this.notSentToLabel(row.peerBotName || sender.name || row.agentFromName || 'Bot'))
                .fontSize($r('app.float.orca_footnote_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_destructive'))
                .constraintSize({ minWidth: 0, maxWidth: '100%' })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else if (row.taskHeading) {
              Text(row.taskHeading)
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_skill_token'))
                .backgroundColor($r('app.color.orca_skill_token_bg'))
                .borderRadius(OrcaRadius.PILL)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              Text(row.peerBotName || sender.name || row.agentFromName || 'Task')
                .fontSize($r('app.float.orca_footnote_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .constraintSize({ minWidth: 0, maxWidth: '100%' })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Text(row.peerBotName || sender.name || row.agentFromName || 'Agent')
                .fontSize($r('app.float.orca_footnote_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .constraintSize({ minWidth: 0, maxWidth: '100%' })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (row.peerHostLabel || sender.host) {
              Text(row.peerHostLabel || sender.host)
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .backgroundColor($r('app.color.orca_composer_control'))
                .borderRadius(OrcaRadius.MARK)
                .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: 2, bottom: 2 })
                .maxLines(1)
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (row.deliveryFailed && row.deliveryFailureReason) {
              Text(row.deliveryFailureReason)
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_destructive'))
                .backgroundColor($r('app.color.orca_diff_deleted_bg'))
                .borderRadius(OrcaRadius.PILL)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .maxLines(1)
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else if (sender.relation) {
              Text(sender.relation)
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
                .backgroundColor($r('app.color.orca_accent'))
                .borderRadius(OrcaRadius.PILL)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            }
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })

          if (row.timestampLabel) {
            Text(row.timestampLabel)
              .fontSize($r('app.float.orca_badge_size'))
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }

          SymbolGlyph(this.expandedEvent ? OrcaIcons.CHEVRON_DOWN : OrcaIcons.CHEVRON_RIGHT)
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (!this.expandedEvent && row.text.trim().length > 0) {
          Text(this.masked(row.text).replace(/\s+/g, ' ').trim())
            .width('100%')
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 26 })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .backgroundColor(row.deliveryFailed ? $r('app.color.orca_diff_deleted_bg') : $r('app.color.orca_chat_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({
        width: 0.5,
        color: row.deliveryFailed ? $r('app.color.orca_destructive') : $r('app.color.orca_border')
      })
      .stateStyles({
        normal: { .backgroundColor(row.deliveryFailed ? $r('app.color.orca_diff_deleted_bg') : $r('app.color.orca_chat_panel')) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .onClick(() => {
        systemKits.haptics.impact('selection');
        this.expandedEvent = !this.expandedEvent;
      })

      if (this.expandedEvent && row.text.trim().length > 0) {
        MarkdownMessageView({
          content: this.assistantMarkdownText(row),
          isDark: this.isDark,
          fontSize: this.effectiveSecondaryFontSize(),
          role: 'assistant',
          showBubble: true,
          isBot: sender.isBot,
          quoteEnabled: true,
          enableVisuals: this.loadVisual !== null,
          visualScopeKey: this.visualScopeKey,
          loadVisual: this.loadVisual,
          peekVisual: this.peekVisual,
          onCopyCode: (code: string) => this.onCopyText(code, t('session.screen.codeCopied')),
          onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
          onOpenLink: (url: string) => this.onOpenLink(url),
          onQuoteText: (selected: string) =>
            this.onQuoteReply({ text: selected, sourceLabel: sender.name || this.quoteSourceLabel(row), rowId: row.id })
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private systemMessageView(row: ChatRow) {
    if (row.botItemNote && !row.botItemNote.isOwnerComment) {
      this.botItemNoteCardView(row.botItemNote)
    } else if (row.messageCategory === 'automation') {
      this.scheduledRunRowView(row)
    } else if (row.messageCategory === 'compaction') {
      Row({ space: OrcaSpacing.SM }) {
        Divider()
          .layoutWeight(1)
          .color($r('app.color.orca_border'))
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize(OrcaIconSize.XS)
            .fontColor([$r('app.color.orca_muted')])
          Text(this.masked(row.text))
            .fontSize($r('app.float.orca_meta_size'))
            .fontColor($r('app.color.orca_muted'))
            .flexShrink(1)
            .constraintSize({ minWidth: 0 })
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .constraintSize({ maxWidth: '78%' })
        .padding({ left: 10, right: 10, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.PILL)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        Divider()
          .layoutWeight(1)
          .color($r('app.color.orca_border'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    } else if (row.messageCategory === 'heartbeat') {
      Row({ space: OrcaSpacing.XSM }) {
        SymbolGlyph($r('sys.symbol.heart'))
          .fontSize(OrcaIconSize.SM)
          .fontColor([$r('app.color.orca_muted')])
        Text(this.masked(row.text) || t('session.screen.nothingToReport'))
          .fontSize($r('app.float.orca_meta_size'))
          .fontColor($r('app.color.orca_muted'))
          .flexShrink(1)
          .constraintSize({ minWidth: 0 })
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .constraintSize({ maxWidth: '100%' })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 5, bottom: 5 })
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.PILL)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .alignItems(VerticalAlign.Center)
    } else if (row.messageCategory === 'plan') {
      Column({ space: OrcaSpacing.SM }) {
        Row({ space: OrcaSpacing.XSM }) {
          SymbolGlyph($r('sys.symbol.doc_text'))
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_blue')])
          Text(t('session.screen.plan'))
            .fontSize($r('app.float.orca_footnote_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_blue'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        MarkdownMessageView({
          content: this.masked(row.text),
          isDark: this.isDark,
          fontSize: this.effectiveSecondaryFontSize(),
          role: 'plan',
          showBubble: false,
          quoteEnabled: true,
          onOpenLink: (url: string) => this.onOpenLink(url),
          onQuoteText: (selected: string) =>
            this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(row), rowId: row.id })
        })
      }
      .width('100%')
      .padding(14)
      .backgroundColor($r('app.color.orca_card'))
      .borderRadius(OrcaRadius.CARD)
      .border({ width: 0.5, color: $r('app.color.orca_blue') })
      .alignItems(HorizontalAlign.Start)
    } else if (extractFallbackBackgroundTasks(row).length > 0) {
      this.backgroundTaskListView(
        extractFallbackBackgroundTasks(row),
        row.id,
        row.backgroundTasks && row.backgroundTasks.length > 0 ? row.text : ''
      )
    } else {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph(systemCategorySymbol(row))
          .fontSize(OrcaIconSize.MD)
          .fontColor([systemCategoryColor(row)])
          .margin({ top: OrcaSpacing.XXS })
        Text(this.masked(row.text))
          .layoutWeight(1)
          .fontFamily(this.effectiveFontFamily())
          .fontSize(this.effectiveCompactFontSize())
          .lineHeight(this.effectiveLineHeight(this.effectiveCompactFontSize()))
          .fontColor(
            row.messageCategory === 'error'
              ? $r('app.color.orca_destructive')
              : (row.messageCategory === 'warning' ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
          )
          .copyOption(CopyOptions.LocalDevice)
      }
      .width('100%')
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({
        width: 0.5,
        color: row.messageCategory === 'error'
          ? $r('app.color.orca_destructive')
          : (row.messageCategory === 'warning' ? $r('app.color.orca_question') : $r('app.color.orca_border'))
      })
      .alignItems(VerticalAlign.Top)
    }
  }

  @Builder
  private assistantMessageView(row: ChatRow) {
    if (row.agentSender && (row.messageCategory === 'agent-mail' || row.messageCategory === 'handoff')) {
      this.agentMailMessageView(row, row.agentSender)
    } else {
      Column({ space: OrcaSpacing.SM }) {
        if (
          this.showSenderHeader &&
          hasAssistantSenderHeader(
            this.activeBot,
            this.sessionAgent,
            row.agentFromName ?? '',
            row.messageCategory,
            row.subagentOwner ?? ''
          )
        ) {
          chatAssistantSenderHeader(
            this.activeBot,
            this.sessionAgent,
            row.agentFromName ?? '',
            row.messageCategory,
            row.subagentOwner ?? ''
          )
        }

        if (row.botItemNote && !row.botItemNote.isOwnerComment) {
          this.botItemNoteCardView(row.botItemNote)
        }

        if (!this.hideInlineWorkParts && row.tools && row.tools.length > 0) {
          ChatToolRunCardView({
            runKey: `row:${row.id}`,
            tools: row.tools,
            live: this.hasRunningTool(row.tools),
            isZh: this.isZh,
            maskText: (text: string) => this.masked(text),
            onQuoteReply: (quote: ComposerQuote) => this.onQuoteReply(quote)
          })
            .margin({ top: OrcaSpacing.XS })
        }

        if (!this.hideInlineWorkParts && row.subagents && row.subagents.length > 0) {
          this.subagentGroupView(row.subagents, row.id)
        }

        if (!this.hideInlineWorkParts && row.backgroundTasks && row.backgroundTasks.length > 0) {
          this.backgroundTaskListView(row.backgroundTasks, row.id, '')
        }

        if (row.isQuietNothingToReport) {
          Row({ space: OrcaSpacing.XSM }) {
            SymbolGlyph($r('sys.symbol.heart'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([$r('app.color.orca_muted')])
            Text(t('session.screen.nothingToReport'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 5, bottom: 5 })
          .backgroundColor($r('app.color.orca_panel'))
          .borderRadius(OrcaRadius.PILL)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .alignItems(VerticalAlign.Center)
        } else if (row.text.trim().length > 0) {
          MarkdownMessageView({
            content: this.assistantMarkdownText(row),
            isDark: this.isDark,
            fontSize: this.effectiveMessageFontSize(),
            role: row.role,
            showBubble: true,
            isBot: this.activeBot !== null,
            quoteEnabled: true,
            enableVisuals: this.loadVisual !== null,
            visualScopeKey: this.visualScopeKey,
            loadVisual: this.loadVisual,
            peekVisual: this.peekVisual,
            onCopyCode: (code: string) => this.onCopyText(code, t('session.screen.codeCopied')),
            onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
            onOpenLink: (url: string) => this.onOpenLink(url),
            onQuoteText: (selected: string) =>
              this.onQuoteReply({ text: selected, sourceLabel: this.quoteSourceLabel(row), rowId: row.id })
          })

          if (this.showReplyActions) {
            Row({ space: 10 }) {
              Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                Row({ space: OrcaSpacing.XS }) {
                  SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_muted')])
                  Text(t('session.screen.copy'))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(26)
              .padding({ left: 10, right: 10 })
              .backgroundColor(Color.Transparent)
              .stateEffect(false)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.onCopyText(this.assistantPlainText(row), t('session.screen.replyCopied'));
              })
              Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                Row({ space: OrcaSpacing.XS }) {
                  SymbolGlyph($r('sys.symbol.arrowshape_turn_up_left'))
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_muted')])
                  Text(t('session.markdown.quoteReply'))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(26)
              .padding({ left: 10, right: 10 })
              .backgroundColor(Color.Transparent)
              .stateEffect(false)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.onQuoteReply({
                  text: this.assistantPlainText(row),
                  sourceLabel: this.quoteSourceLabel(row),
                  rowId: row.id
                });
              })
              if (this.canForkChat && this.canActOnRow(row)) {
                Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                  Row({ space: OrcaSpacing.XS }) {
                    SymbolGlyph($r('sys.symbol.arrow_triangle_merge'))
                      .fontSize(OrcaIconSize.XS)
                      .fontColor([$r('app.color.orca_muted')])
                    Text(this.isZh ? '分叉' : 'Fork')
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .height(26)
                .padding({ left: 10, right: 10 })
                .backgroundColor(Color.Transparent)
                .stateEffect(false)
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  this.onForkFromMessage(row);
                })
              }
              if (this.canRewind && this.canActOnRow(row)) {
                Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                  Row({ space: OrcaSpacing.XS }) {
                    SymbolGlyph(OrcaIcons.CLOCK)
                      .fontSize(OrcaIconSize.XS)
                      .fontColor([$r('app.color.orca_muted')])
                    Text(this.isZh ? '回退' : 'Rewind')
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .height(26)
                .padding({ left: 10, right: 10 })
                .backgroundColor(Color.Transparent)
                .stateEffect(false)
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  this.onRewindMessage(row);
                })
              }
            }
            .padding({ left: OrcaSpacing.XS })
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column() {
      if (this.isFirstUnread) {
        chatUnreadBadgeDivider(this.breakpoint)
      }

      Column() {
        if (this.row.role === 'user') {
          Column({ space: OrcaSpacing.XS }) {
            if (this.row.askerLabel) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_blue')])
                Text(this.row.askerLabel)
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_muted'))
              }
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
              .backgroundColor($r('app.color.orca_chat_panel'))
              .borderRadius(OrcaRadius.PILL)
            } else if (this.row.botItemNote && this.row.botItemNote.items.length > 0) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.list_bullet_square'))
                  .fontSize(OrcaIconSize.XS)
                  .fontColor([$r('app.color.orca_skill_token')])
                Text(
                  this.row.botItemNote.items[0].number > 0
                    ? `#${this.row.botItemNote.items[0].number} ${this.row.botItemNote.items[0].title}`
                    : (this.row.botItemNote.items[0].title || t('session.screen.itemFallback'))
                )
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_skill_token'))
                  .flexShrink(1)
                  .constraintSize({ minWidth: 0 })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .constraintSize({ maxWidth: '100%' })
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
              .backgroundColor($r('app.color.orca_skill_token_bg'))
              .borderRadius(OrcaRadius.PILL)
              .onClick(() => this.onOpenBotItems())
            }
            Column() {
              MarkdownMessageView({
                content: this.masked(this.row.text),
                isDark: this.isDark,
                fontSize: this.effectiveMessageFontSize(),
                role: this.row.role,
                showBubble: true,
                isBot: false,
                quoteEnabled: true,
                onCopyCode: (code: string) => this.onCopyText(code, t('session.screen.codeCopied')),
                onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
                onOpenLink: (url: string) => this.onOpenLink(url),
                onQuoteText: (selected: string) =>
                  this.onQuoteReply({
                    text: selected,
                    sourceLabel: this.quoteSourceLabel(this.row),
                    rowId: this.row.id
                  })
              })
            }
            .borderRadius(OrcaRadius.CARD)
            .attributeModifier(orcaPointLight('card'))
            if (this.row.pending) {
              Row({ space: 5 }) {
                OrcaActivityGlyph({ state: 'working', glyphSize: OrcaIconSize.XS })
                Text(t('session.screen.sending'))
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
              }
              .padding({ right: OrcaSpacing.XS })
              .alignItems(VerticalAlign.Center)
            } else if (this.canActOnRow(this.row) && (this.canRewind || this.canForkChat)) {
              Row({ space: OrcaSpacing.XS }) {
                if (this.canRewind) {
                  Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                    Row({ space: OrcaSpacing.XXS }) {
                      SymbolGlyph(OrcaIcons.CLOCK)
                        .fontSize(OrcaIconSize.XS)
                        .fontColor([$r('app.color.orca_muted')])
                      Text(this.isZh ? '回退到此' : 'Rewind')
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                    .alignItems(VerticalAlign.Center)
                  }
                  .height(24)
                  .padding({ left: 8, right: 8 })
                  .backgroundColor(Color.Transparent)
                  .stateEffect(false)
                  .stateStyles({
                    normal: { .backgroundColor(Color.Transparent) },
                    pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                  })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    this.onRewindMessage(this.row);
                  })
                }
                if (this.canForkChat) {
                  Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
                    Row({ space: OrcaSpacing.XXS }) {
                      SymbolGlyph($r('sys.symbol.arrow_triangle_merge'))
                        .fontSize(OrcaIconSize.XS)
                        .fontColor([$r('app.color.orca_muted')])
                      Text(this.isZh ? '分叉' : 'Fork')
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                    .alignItems(VerticalAlign.Center)
                  }
                  .height(24)
                  .padding({ left: 8, right: 8 })
                  .backgroundColor(Color.Transparent)
                  .stateEffect(false)
                  .stateStyles({
                    normal: { .backgroundColor(Color.Transparent) },
                    pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                  })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    this.onForkFromMessage(this.row);
                  })
                }
              }
              .padding({ right: OrcaSpacing.XS })
            }
          }
          .opacity(this.row.pending ? 0.78 : 1)
          .width(
            markdownNeedsFullBubbleWidth(this.masked(this.row.text))
              ? (this.compactWidth ? '94%' : '88%')
              : undefined
          )
          .constraintSize({ maxWidth: this.compactWidth ? '94%' : '88%' })
          .alignItems(HorizontalAlign.End)
        } else if (this.row.role === 'reasoning') {
          if (!this.activeBot) {
            Column({ space: OrcaSpacing.SM }) {
              if (
                this.showSenderHeader &&
                hasAssistantSenderHeader(
                  this.activeBot,
                  this.sessionAgent,
                  this.row.agentFromName ?? '',
                  this.row.messageCategory,
                  this.row.subagentOwner ?? ''
                )
              ) {
                chatAssistantSenderHeader(
                  this.activeBot,
                  this.sessionAgent,
                  this.row.agentFromName ?? '',
                  this.row.messageCategory,
                  this.row.subagentOwner ?? ''
                )
              }
              this.thinkingRowView(this.row)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        } else if (this.row.role === 'system') {
          this.systemMessageView(this.row)
        } else {
          this.assistantMessageView(this.row)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.breakpoint) })
      .padding({
        left: this.compactWidth ? OrcaSpacing.MD : OrcaSpacing.LG,
        right: this.compactWidth ? OrcaSpacing.MD : OrcaSpacing.LG,
        top: this.row.role === 'user' ? this.effectiveRowVerticalPadding() : (this.isContinuation ? 0 : this.effectiveRowVerticalPadding()),
        bottom: this.row.role === 'user' ? this.effectiveRowVerticalPadding() : 0
      })
      .alignItems(this.row.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
      .backgroundColor(this.isSearchMatch ? $r('app.color.orca_accent') : Color.Transparent)
      .borderRadius(this.isSearchMatch ? OrcaRadius.SURFACE : 0)
      .visualEffect(this.isSearchMatch ? orcaPointLightEffect('card', 'working') : undefined)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}
