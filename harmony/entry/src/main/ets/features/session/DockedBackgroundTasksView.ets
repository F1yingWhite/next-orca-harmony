import {
  ChatBackgroundTaskItem,
  ChatRow,
  isBackgroundTaskActive
} from '../../application/chat-transcript';
import { systemKits } from '../../platform/system-kits-facade';
import { SPRING_SMOOTH } from '../../ui/OrcaMotion';
import { OrcaActivityGlyph } from '../../ui/OrcaStatusIndicator';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTypography } from '../../ui/OrcaTheme';

const MAX_REMEMBERED_SESSIONS = 64;
const openStateByConversation: Map<string, boolean> = new Map();

function getRememberedBgTrayOpen(key: string): boolean {
  if (!key) {
    return false;
  }
  return openStateByConversation.get(key) ?? false;
}

function setRememberedBgTrayOpen(key: string, open: boolean): void {
  if (!key) {
    return;
  }
  openStateByConversation.delete(key);
  openStateByConversation.set(key, open);
  if (openStateByConversation.size > MAX_REMEMBERED_SESSIONS) {
    const oldest = openStateByConversation.keys().next().value as string | undefined;
    if (oldest !== undefined) {
      openStateByConversation.delete(oldest);
    }
  }
}

function collapseBgLine(raw: string): string {
  return raw.replace(/\s+/g, ' ').trim();
}

function isGenericBgLabel(label: string): boolean {
  const normalized = label.trim().toLowerCase();
  return normalized.length === 0 || normalized === 'background task' || normalized === '后台任务';
}

function mergeBackgroundTaskUpdate(
  prev: ChatBackgroundTaskItem,
  next: ChatBackgroundTaskItem
): ChatBackgroundTaskItem {
  const mergedKind =
    next.kind && next.kind !== 'unknown' && next.kind !== 'task' ? next.kind : prev.kind;
  const mergedLabel =
    !isGenericBgLabel(next.label) ? next.label : prev.label;
  return {
    taskId: next.taskId || prev.taskId,
    kind: mergedKind || 'task',
    label: mergedLabel,
    state: next.state || prev.state,
    summary: next.summary || prev.summary,
    error: next.error || prev.error,
    outputFile: next.outputFile || prev.outputFile,
    startedAt: next.startedAt ?? prev.startedAt,
    settledAt: next.settledAt ?? prev.settledAt
  };
}

function formatDockedBgKindTag(kind: string, isZh: boolean): string {
  const normalized = kind.trim().toLowerCase();
  if (normalized === 'command' || normalized === 'shell' || normalized === 'bash') {
    return isZh ? '命令' : 'Cmd';
  }
  if (normalized === 'schedule' || normalized === 'timer' || normalized === 'cron') {
    return isZh ? '定时' : 'Timer';
  }
  return isZh ? '任务' : 'Task';
}

function formatElapsedShort(startedAt: number | undefined): string {
  if (startedAt === undefined || startedAt <= 0) {
    return '';
  }
  const diffSec = Math.floor((Date.now() - startedAt) / 1000);
  if (diffSec < 0) {
    return '';
  }
  if (diffSec < 60) {
    return `${diffSec}s`;
  }
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) {
    return `${mins}m`;
  }
  const hours = Math.floor(mins / 60);
  const remMins = mins % 60;
  return remMins > 0 ? `${hours}h${remMins}m` : `${hours}h`;
}

/**
 * Resolves currently active background tasks/commands in the session by folding
 * chronological background-task updates per taskId and keeping only active states.
 */
export function resolveDockedBackgroundTasks(rows: readonly ChatRow[]): ChatBackgroundTaskItem[] {
  const order: string[] = [];
  const byKey: Map<string, ChatBackgroundTaskItem> = new Map();

  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (row.backgroundTasks && row.backgroundTasks.length > 0) {
      for (let j = 0; j < row.backgroundTasks.length; j++) {
        const task = row.backgroundTasks[j];
        const key = task.taskId
          ? `id:${task.taskId}`
          : `lbl:${task.kind}:${collapseBgLine(task.label)}`;
        const existing = byKey.get(key);
        if (existing) {
          byKey.set(key, mergeBackgroundTaskUpdate(existing, task));
        } else {
          order.push(key);
          byKey.set(key, task);
        }
      }
    }
    if (row.tools && row.tools.length > 0) {
      for (let j = 0; j < row.tools.length; j++) {
        const tool = row.tools[j];
        if (tool.state !== 'running') {
          continue;
        }
        const toolName = tool.name.trim().toLowerCase();
        if (toolName !== 'schedule') {
          continue;
        }
        const key = tool.callId ? `id:${tool.callId}` : `tool:${row.id}:${j}`;
        if (!byKey.has(key)) {
          order.push(key);
          byKey.set(key, {
            taskId: tool.callId || key,
            kind: 'schedule',
            label: tool.summary || tool.inputDetail || tool.name,
            state: 'working',
            summary: '',
            error: '',
            outputFile: '',
            startedAt: row.timestampMs
          });
        }
      }
    }
  }

  const active: ChatBackgroundTaskItem[] = [];
  for (let i = 0; i < order.length; i++) {
    const item = byKey.get(order[i]);
    if (item && isBackgroundTaskActive(item.state)) {
      active.push(item);
    }
  }
  return active;
}

@ComponentV2
export struct DockedBackgroundTasksView {
  @Param tasks: ChatBackgroundTaskItem[] = [];
  @Param conversationKey: string = '';
  @Param isZh: boolean = true;
  @Param maskText: (raw: string) => string = (raw: string) => raw;

  @Local private expanded: boolean = false;
  @Local private expandedItemKeys: string[] = [];
  private trackedKey: string = '';

  aboutToAppear(): void {
    this.trackedKey = this.conversationKey;
    this.expanded = getRememberedBgTrayOpen(this.conversationKey);
  }

  @Monitor('conversationKey')
  onConversationKeyChanged(): void {
    if (this.conversationKey !== this.trackedKey) {
      this.trackedKey = this.conversationKey;
      this.expanded = getRememberedBgTrayOpen(this.conversationKey);
      this.expandedItemKeys = [];
    }
  }

  private leadTitle(): string {
    const title = this.isZh ? '后台任务' : 'Background tasks';
    if (!this.expanded && this.tasks.length > 0) {
      const preview = collapseBgLine(this.maskText(this.tasks[0].label));
      if (preview.length > 0) {
        return `${title} · ${preview}`;
      }
    }
    return title;
  }

  private countBadgeLabel(): string {
    return this.isZh ? `${this.tasks.length} 运行中` : `${this.tasks.length} running`;
  }

  private isItemExpanded(key: string): boolean {
    return this.expandedItemKeys.includes(key);
  }

  private toggleItemExpanded(key: string): void {
    systemKits.haptics.impact('selection');
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        if (this.expandedItemKeys.includes(key)) {
          this.expandedItemKeys = this.expandedItemKeys.filter((item: string) => item !== key);
        } else {
          this.expandedItemKeys = this.expandedItemKeys.concat(key);
        }
      });
    } catch {
      if (this.expandedItemKeys.includes(key)) {
        this.expandedItemKeys = this.expandedItemKeys.filter((item: string) => item !== key);
      } else {
        this.expandedItemKeys = this.expandedItemKeys.concat(key);
      }
    }
  }

  private toggleExpanded(): void {
    systemKits.haptics.impact('light');
    const next = !this.expanded;
    setRememberedBgTrayOpen(this.conversationKey, next);
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.expanded = next;
      });
    } catch {
      this.expanded = next;
    }
  }

  build() {
    if (this.tasks.length > 0) {
      Column({ space: 0 }) {
        Row({ space: OrcaSpacing.SM }) {
          OrcaActivityGlyph({ state: 'working', glyphSize: 13 })

          Text(this.leadTitle())
            .layoutWeight(1)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.countBadgeLabel())
            .fontSize($r('app.float.orca_badge_size'))
            .fontColor($r('app.color.orca_blue'))
            .backgroundColor($r('app.color.orca_accent'))
            .borderRadius(OrcaRadius.PILL)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .fontFeature('"tnum" on')

          SymbolGlyph(
            $r(this.expanded ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_up')
          )
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width('100%')
        .constraintSize({ minHeight: 36 })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => this.toggleExpanded())

        if (this.expanded) {
          Divider()
            .color($r('app.color.orca_border'))
            .strokeWidth(0.5)
            .margin({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })

          Scroll() {
            Column({ space: OrcaSpacing.XSM }) {
              ForEach(this.tasks, (task: ChatBackgroundTaskItem, idx: number) => {
                Column({ space: OrcaSpacing.XS }) {
                  Row({ space: OrcaSpacing.XSM }) {
                    OrcaActivityGlyph({ state: 'working', glyphSize: 11 })

                    Text(formatDockedBgKindTag(task.kind, this.isZh))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .backgroundColor($r('app.color.orca_accent'))
                      .borderRadius(OrcaRadius.PILL)
                      .padding({ left: 6, right: 6, top: 1, bottom: 1 })

                    Text(this.maskText(collapseBgLine(task.label)))
                      .layoutWeight(1)
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontSize($r('app.float.orca_meta_size'))
                      .lineHeight($r('app.float.orca_meta_line'))
                      .fontColor($r('app.color.orca_foreground'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    if (formatElapsedShort(task.startedAt).length > 0) {
                      Text(formatElapsedShort(task.startedAt))
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                        .fontFeature('"tnum" on')
                    }

                    SymbolGlyph(
                      $r(
                        this.isItemExpanded(task.taskId || `${idx}`)
                          ? 'sys.symbol.chevron_down'
                          : 'sys.symbol.chevron_right'
                      )
                    )
                      .fontSize(12)
                      .fontColor([$r('app.color.orca_muted')])
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  if (this.isItemExpanded(task.taskId || `${idx}`)) {
                    Text(this.maskText(task.label))
                      .width('100%')
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontSize($r('app.float.orca_meta_size'))
                      .lineHeight($r('app.float.orca_meta_line'))
                      .fontColor($r('app.color.orca_muted'))
                      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                      .backgroundColor($r('app.color.orca_card'))
                      .borderRadius(OrcaRadius.TILE)
                      .copyOption(CopyOptions.LocalDevice)
                  }
                }
                .width('100%')
                .padding({ top: 3, bottom: 3 })
                .onClick(() => this.toggleItemExpanded(task.taskId || `${idx}`))
              }, (task: ChatBackgroundTaskItem, idx: number) => `dock-bg:${task.taskId || idx}:${task.state}`)
            }
            .width('100%')
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
            .alignItems(HorizontalAlign.Start)
          }
          .constraintSize({ maxHeight: 190 })
          .scrollBar(BarState.Auto)
          .width('100%')
        }
      }
      .width('100%')
      .backgroundColor($r('app.color.orca_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .clip(true)
    }
  }
}
