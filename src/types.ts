export type Role = 'user' | 'assistant'

export type AttachmentStatus = 'pending' | 'uploading' | 'done' | 'error'

export interface Attachment {
  id: string
  name: string
  size: number
  status: AttachmentStatus
  chunks?: number
  error?: string
}

export interface Source {
  id: number
  source: string
  chunk_index: number
  similarity: number
  content: string
}

export interface Message {
  id: string
  role: Role
  content: string
  attachments?: Attachment[]
  sources?: Source[]
  pending?: boolean
  error?: boolean
}

export interface Conversation {
  id: string
  title: string
  messages: Message[]
  createdAt: number
  updatedAt: number
}

export interface ChatGroup {
  label: string
  conversations: Conversation[]
}
