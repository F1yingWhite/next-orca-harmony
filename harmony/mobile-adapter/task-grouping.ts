import { taskTime } from '../../mobile/src/tasks/item-detail/mobile-tasks-item-mapping'
import {
  getLinearPriorityLabel,
  getLinearPriorityRank
} from '../../mobile/src/tasks/hosted-review/mobile-tasks-hosted-review'
import { translate } from '../../mobile/src/i18n/mobile-i18n'
import type { TaskItemEntry } from './tasks-adapter'

export const sortTaskItems = (items: TaskItemEntry[], sortBy: 'updated' | 'repository') =>
  [...items].sort(
    (a, b) =>
      (sortBy === 'repository' ? a.repoName.localeCompare(b.repoName) : 0) ||
      taskTime(b.updatedAt) - taskTime(a.updatedAt)
  )

export function groupLinearTaskItems(items: TaskItemEntry[], groupBy: string, orderBy: string) {
  const col = orderBy === 'identifier' ? new Intl.Collator(undefined, { numeric: true }) : null
  const rank = (x: TaskItemEntry) => (orderBy === 'updated' ? 0 : getLinearPriorityRank(x.priority))
  const ordered = items
    .filter((i) => i.provider === 'linear')
    .sort(
      (a, b) =>
        (col ? col.compare(a.identifier, b.identifier) : rank(a) - rank(b)) ||
        taskTime(b.updatedAt) - taskTime(a.updatedAt)
    )
  const sections: Record<
    string,
    { key: string; label: string; color: string; items: TaskItemEntry[] }
  > = {}
  const un = translate('tasks.reviewerLinear.unassigned', 'Unassigned')
  const all = translate('tasks.reviewerLinear.issues', 'Issues')
  for (const i of ordered) {
    const [key, label, color] =
      groupBy === 'none'
        ? ['all', all, '#58a6ff']
        : groupBy === 'status'
          ? [`status:${i.status}`, i.status, i.statusColor]
          : groupBy === 'assignee'
            ? [`assignee:${i.assigneeName || 'unassigned'}`, i.assigneeName || un, '#58a6ff']
            : groupBy === 'priority'
              ? [
                  `priority:${i.priority}`,
                  getLinearPriorityLabel(translate, i.priority),
                  i.priority === 1 ? '#f85149' : '#58a6ff'
                ]
              : [`team:${i.repoId}`, i.repoName, i.statusColor]
    sections[key] = sections[key] ?? { key, label, color, items: [] }
    sections[key].items.push(i)
  }
  return Object.values(sections)
}
