import type { ChatGroup, Conversation } from '../types'

const DAY_MS = 24 * 60 * 60 * 1000

function startOfDay(timestamp: number): number {
  const date = new Date(timestamp)
  date.setHours(0, 0, 0, 0)
  return date.getTime()
}

function groupLabel(timestamp: number, now: number): string {
  const today = startOfDay(now)
  const day = startOfDay(timestamp)
  const diff = Math.round((today - day) / DAY_MS)

  if (diff <= 0) return 'Hoy'
  if (diff === 1) return 'Ayer'
  if (diff < 7) return 'Últimos 7 días'
  return 'Anterior'
}

export function groupConversations(conversations: Conversation[], now = Date.now()): ChatGroup[] {
  const sorted = [...conversations].sort((a, b) => b.updatedAt - a.updatedAt)
  const order = ['Hoy', 'Ayer', 'Últimos 7 días', 'Anterior']
  const groups = new Map<string, Conversation[]>()

  for (const conversation of sorted) {
    const label = groupLabel(conversation.updatedAt, now)
    const list = groups.get(label) ?? []
    list.push(conversation)
    groups.set(label, list)
  }

  return order
    .filter((label) => groups.has(label))
    .map((label) => ({ label, conversations: groups.get(label) ?? [] }))
}

export function buildTitle(text: string, fileNames: string[]): string {
  const base = text.trim() || fileNames[0] || 'Nueva conversación'
  const clean = base.replace(/\s+/g, ' ')
  return clean.length > 52 ? `${clean.slice(0, 52).trimEnd()}…` : clean
}
