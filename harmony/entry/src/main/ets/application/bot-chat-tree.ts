export type InlineBotChatEntry = {
  id: string
  title: string
  lastActivityAt: number
  age: string
  lastAsked: string
  lastSaid: string
  home: boolean
  closed: boolean
}

export type InlineBotChatSelection<T extends InlineBotChatEntry> = {
  visible: T[]
  hiddenCount: number
  hasClosedOnly: boolean
}

export function botChatsCacheKey(hostId: string, botId: string): string {
  return `${hostId}:${botId}`
}

export function selectInlineBotChats<T extends InlineBotChatEntry>(
  chats: T[],
  maxVisible: number = 5
): InlineBotChatSelection<T> {
  const limit = maxVisible > 0 ? maxVisible : 5
  const openChats = chats
    .filter((chat: T) => !chat.closed && !!chat.id)
    .sort((a: T, b: T) => {
      if (b.lastActivityAt !== a.lastActivityAt) {
        return b.lastActivityAt - a.lastActivityAt
      }
      if (a.home !== b.home) {
        return a.home ? -1 : 1
      }
      return a.id.localeCompare(b.id)
    })
  if (openChats.length > 0) {
    const visible = openChats.slice(0, limit)
    return {
      visible,
      hiddenCount: Math.max(0, chats.length - visible.length),
      hasClosedOnly: false
    }
  }
  const closedChats = chats
    .filter((chat: T) => !!chat.id)
    .sort((a: T, b: T) => b.lastActivityAt - a.lastActivityAt)
  const visible = closedChats.slice(0, limit)
  return {
    visible,
    hiddenCount: Math.max(0, chats.length - visible.length),
    hasClosedOnly: closedChats.length > 0
  }
}
