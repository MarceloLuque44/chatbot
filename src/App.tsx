import { useEffect, useMemo, useState } from 'react'
import { ChatView } from './components/ChatView'
import { Sidebar } from './components/Sidebar'
import { askQuestion, ingestDocuments } from './lib/api'
import { buildTitle, groupConversations } from './lib/conversations'
import { extractTextFromFile } from './lib/files'
import type { Attachment, Conversation, Message } from './types'

const STORAGE_KEY = 'chatbotnoticias.conversations.v2'
const MAX_INGEST_CHARS = 100_000

function createId(): string {
  if (typeof crypto !== 'undefined' && 'randomUUID' in crypto) return crypto.randomUUID()
  return `${Date.now()}-${Math.random().toString(16).slice(2)}`
}

function loadConversations(): Conversation[] {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) return []
    const parsed: unknown = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return (parsed as Conversation[])
      .filter((item) => item && typeof item.id === 'string' && Array.isArray(item.messages))
      .map((item) => ({
        ...item,
        messages: item.messages.map((message) =>
          message.pending
            ? {
                ...message,
                pending: false,
                error: true,
                content: 'La consulta se interrumpió al recargar la página. Vuelve a intentarlo.',
              }
            : message,
        ),
      }))
  } catch {
    return []
  }
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : 'Error inesperado'
}

export default function App() {
  const [conversations, setConversations] = useState<Conversation[]>(loadConversations)
  const [activeId, setActiveId] = useState<string | null>(null)
  const [draft, setDraft] = useState('')
  const [files, setFiles] = useState<File[]>([])
  const [busy, setBusy] = useState(false)
  const [sidebarOpen, setSidebarOpen] = useState(() => window.innerWidth > 900)

  useEffect(() => {
    try {
      const compact = conversations.map((conversation) => ({
        ...conversation,
        messages: conversation.messages.map(({ pending: _pending, ...message }) => ({
          ...message,
          sources: message.sources?.map((source) => ({
            ...source,
            content: source.content.slice(0, 300),
          })),
        })),
      }))
      localStorage.setItem(STORAGE_KEY, JSON.stringify(compact))
    } catch {
      // Si el almacenamiento está lleno o no disponible, la sesión sigue en memoria.
    }
  }, [conversations])

  const groups = useMemo(() => groupConversations(conversations), [conversations])
  const activeConversation = conversations.find((item) => item.id === activeId) ?? null
  const messages = activeConversation?.messages ?? []

  const appendMessage = (conversationId: string, message: Message) => {
    setConversations((current) =>
      current.map((conversation) =>
        conversation.id === conversationId
          ? {
              ...conversation,
              messages: [...conversation.messages, message],
              updatedAt: Date.now(),
            }
          : conversation,
      ),
    )
  }

  const updateMessage = (
    conversationId: string,
    messageId: string,
    updater: (message: Message) => Message,
  ) => {
    setConversations((current) =>
      current.map((conversation) =>
        conversation.id === conversationId
          ? {
              ...conversation,
              messages: conversation.messages.map((message) =>
                message.id === messageId ? updater(message) : message,
              ),
              updatedAt: Date.now(),
            }
          : conversation,
      ),
    )
  }

  const patchAttachment = (
    conversationId: string,
    messageId: string,
    attachmentId: string,
    patch: Partial<Attachment>,
  ) => {
    updateMessage(conversationId, messageId, (message) => ({
      ...message,
      attachments: message.attachments?.map((attachment) =>
        attachment.id === attachmentId ? { ...attachment, ...patch } : attachment,
      ),
    }))
  }

  const ingestFiles = async (conversationId: string, selected: File[]) => {
    const messageId = createId()
    const usedNames = new Map<string, number>()
    const attachments: Attachment[] = selected.map((file) => {
      const seen = (usedNames.get(file.name) ?? 0) + 1
      usedNames.set(file.name, seen)
      const name = seen === 1 ? file.name : `${file.name} (${seen})`
      return {
        id: createId(),
        name,
        size: file.size,
        status: 'pending' as const,
      }
    })

    appendMessage(conversationId, {
      id: messageId,
      role: 'assistant',
      content: `Leyendo ${selected.length} ${selected.length === 1 ? 'archivo' : 'archivos'}…`,
      attachments,
    })

    const ready: Array<{ attachmentId: string; source: string; text: string }> = []

    for (let index = 0; index < selected.length; index += 1) {
      const file = selected[index]
      const attachment = attachments[index]
      patchAttachment(conversationId, messageId, attachment.id, { status: 'uploading' })

      try {
        const text = await extractTextFromFile(file)
        if (text.length > MAX_INGEST_CHARS) {
          throw new Error(
            `El texto tiene ${text.length.toLocaleString('es')} caracteres y el máximo es ${MAX_INGEST_CHARS.toLocaleString('es')}`,
          )
        }
        ready.push({ attachmentId: attachment.id, source: attachment.name, text })
      } catch (error) {
        patchAttachment(conversationId, messageId, attachment.id, {
          status: 'error',
          error: errorMessage(error),
        })
      }
    }

    let completed = 0

    if (ready.length > 0) {
      updateMessage(conversationId, messageId, (message) => ({
        ...message,
        content: `Generando embeddings de ${ready.length} ${ready.length === 1 ? 'archivo' : 'archivos'}…`,
      }))

      try {
        const result = await ingestDocuments(
          ready.map((item) => ({ text: item.text, source: item.source })),
        )
        const bySource = new Map(result.results.map((item) => [item.source, item]))

        for (const item of ready) {
          const outcome = bySource.get(item.source)
          if (outcome?.ok) {
            completed += 1
            patchAttachment(conversationId, messageId, item.attachmentId, {
              status: 'done',
              chunks: outcome.chunks,
            })
          } else {
            patchAttachment(conversationId, messageId, item.attachmentId, {
              status: 'error',
              error: outcome?.error ?? 'No se pudo indexar',
            })
          }
        }
      } catch (error) {
        for (const item of ready) {
          patchAttachment(conversationId, messageId, item.attachmentId, {
            status: 'error',
            error: errorMessage(error),
          })
        }
      }
    }

    const summary =
      completed === selected.length
        ? `Listo. Indexé ${completed} ${completed === 1 ? 'archivo' : 'archivos'} en la base de conocimiento.`
        : completed > 0
          ? `Indexé ${completed} de ${selected.length} archivos. Revisa los errores en el detalle.`
          : 'No se pudo indexar ningún archivo. Revisa el detalle de los errores.'

    updateMessage(conversationId, messageId, (message) => ({ ...message, content: summary }))
  }

  const answerQuestion = async (conversationId: string, question: string) => {
    const messageId = createId()
    appendMessage(conversationId, {
      id: messageId,
      role: 'assistant',
      content: '',
      pending: true,
    })

    try {
      const result = await askQuestion(question)
      updateMessage(conversationId, messageId, (message) => ({
        ...message,
        pending: false,
        content: result.answer,
        sources: result.sources,
      }))
    } catch (error) {
      updateMessage(conversationId, messageId, (message) => ({
        ...message,
        pending: false,
        error: true,
        content: `No pude obtener una respuesta: ${errorMessage(error)}`,
      }))
    }
  }

  const handleSend = async () => {
    const text = draft.trim()
    const selected = files

    if (busy || (!text && selected.length === 0)) return

    setBusy(true)

    const conversationId = activeId ?? createId()

    if (!activeId) {
      const now = Date.now()
      const conversation: Conversation = {
        id: conversationId,
        title: buildTitle(text, selected.map((file) => file.name)),
        messages: [],
        createdAt: now,
        updatedAt: now,
      }
      setConversations((current) => [conversation, ...current])
      setActiveId(conversationId)
    }

    setDraft('')
    setFiles([])

    appendMessage(conversationId, {
      id: createId(),
      role: 'user',
      content: text,
      attachments:
        selected.length > 0
          ? selected.map((file) => ({
              id: createId(),
              name: file.name,
              size: file.size,
              status: 'pending',
            }))
          : undefined,
    })

    try {
      if (selected.length > 0) await ingestFiles(conversationId, selected)
      if (text) await answerQuestion(conversationId, text)
    } finally {
      setBusy(false)
    }
  }

  const handleNewChat = () => {
    setActiveId(null)
    setDraft('')
    setFiles([])
    if (window.innerWidth <= 900) setSidebarOpen(false)
  }

  const handleSelect = (id: string) => {
    setActiveId(id)
    setDraft('')
    setFiles([])
    if (window.innerWidth <= 900) setSidebarOpen(false)
  }

  const handleDelete = (id: string) => {
    setConversations((current) => current.filter((conversation) => conversation.id !== id))
    if (activeId === id) setActiveId(null)
  }

  const handleAddFiles = (incoming: File[]) => {
    setFiles((current) => {
      const seen = new Set(current.map((file) => `${file.name}-${file.lastModified}-${file.size}`))
      const next = incoming.filter((file) => {
        const key = `${file.name}-${file.lastModified}-${file.size}`
        if (seen.has(key)) return false
        seen.add(key)
        return true
      })
      return [...current, ...next]
    })
  }

  return (
    <div className={`app${sidebarOpen ? '' : ' app--collapsed'}`}>
      <Sidebar
        groups={groups}
        activeId={activeId}
        open={sidebarOpen}
        onToggle={() => setSidebarOpen((value) => !value)}
        onNewChat={handleNewChat}
        onSelect={handleSelect}
        onDelete={handleDelete}
      />
      {sidebarOpen && (
        <button
          type="button"
          className="scrim"
          aria-label="Cerrar barra lateral"
          onClick={() => setSidebarOpen(false)}
        />
      )}
      <ChatView
        messages={messages}
        draft={draft}
        onDraftChange={setDraft}
        onSend={handleSend}
        files={files}
        onAddFiles={handleAddFiles}
        onRemoveFile={(index) =>
          setFiles((current) => current.filter((_, itemIndex) => itemIndex !== index))
        }
        busy={busy}
        onToggleSidebar={() => setSidebarOpen(true)}
        sidebarOpen={sidebarOpen}
      />
    </div>
  )
}
