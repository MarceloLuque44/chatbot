import { useEffect, useRef } from 'react'
import type { Attachment, Message, Source } from '../types'
import { formatFileSize } from '../lib/files'
import { Composer } from './Composer'
import {
  AlertIcon,
  CheckIcon,
  FileTextIcon,
  LoaderIcon,
  PanelLeftIcon,
  SparkleIcon,
} from './Icons'

interface ChatViewProps {
  messages: Message[]
  draft: string
  onDraftChange: (value: string) => void
  onSend: () => void
  files: File[]
  onAddFiles: (files: File[]) => void
  onRemoveFile: (index: number) => void
  busy: boolean
  onToggleSidebar: () => void
  sidebarOpen: boolean
}

function renderInline(text: string) {
  return text.split(/(\*\*[^*]+\*\*)/g).map((part, index) => {
    if (part.startsWith('**') && part.endsWith('**')) {
      return <strong key={index}>{part.slice(2, -2)}</strong>
    }
    return <span key={index}>{part}</span>
  })
}

function RichText({ content }: { content: string }) {
  const blocks = content.split(/\n{2,}/)

  return (
    <>
      {blocks.map((block, blockIndex) => {
        const lines = block.split('\n')
        const isBulletList = lines.every((line) => /^[-*]\s/.test(line))
        const isOrderedList = lines.every((line) => /^\d+\.\s/.test(line))

        if (isBulletList) {
          return (
            <ul key={blockIndex} className="message__list">
              {lines.map((line, lineIndex) => (
                <li key={lineIndex}>{renderInline(line.replace(/^[-*]\s/, ''))}</li>
              ))}
            </ul>
          )
        }

        if (isOrderedList) {
          return (
            <ol key={blockIndex} className="message__list message__list--ordered">
              {lines.map((line, lineIndex) => (
                <li key={lineIndex}>{renderInline(line.replace(/^\d+\.\s/, ''))}</li>
              ))}
            </ol>
          )
        }

        return (
          <p key={blockIndex} className="message__paragraph">
            {lines.map((line, lineIndex) => (
              <span key={lineIndex}>
                {renderInline(line)}
                {lineIndex < lines.length - 1 ? <br /> : null}
              </span>
            ))}
          </p>
        )
      })}
    </>
  )
}

function attachmentMeta(attachment: Attachment): string {
  switch (attachment.status) {
    case 'uploading':
      return 'Indexando…'
    case 'done':
      return `${attachment.chunks ?? 1} ${(attachment.chunks ?? 1) === 1 ? 'fragmento' : 'fragmentos'}`
    case 'error':
      return attachment.error ?? 'Error al indexar'
    default:
      return 'En espera'
  }
}

function AttachmentStatusIcon({ attachment }: { attachment: Attachment }) {
  if (attachment.status === 'uploading') {
    return <LoaderIcon size={15} className="attachment__spinner" />
  }
  if (attachment.status === 'done') return <CheckIcon size={15} />
  if (attachment.status === 'error') return <AlertIcon size={15} />
  return <FileTextIcon size={15} />
}

function AttachmentList({ items }: { items: Attachment[] }) {
  return (
    <ul className="attachments">
      {items.map((attachment) => (
        <li
          key={attachment.id}
          className={`attachment attachment--${attachment.status}`}
          title={attachment.status === 'error' ? attachment.error : attachment.name}
        >
          <span className="attachment__icon">
            <AttachmentStatusIcon attachment={attachment} />
          </span>
          <span className="attachment__name">{attachment.name}</span>
          <span className="attachment__meta">{attachmentMeta(attachment)}</span>
        </li>
      ))}
    </ul>
  )
}

function UserFiles({ items }: { items: Attachment[] }) {
  return (
    <ul className="attachments attachments--plain">
      {items.map((attachment) => (
        <li key={attachment.id} className="attachment">
          <span className="attachment__icon">
            <FileTextIcon size={15} />
          </span>
          <span className="attachment__name">{attachment.name}</span>
          <span className="attachment__meta">{formatFileSize(attachment.size)}</span>
        </li>
      ))}
    </ul>
  )
}

function Sources({ sources }: { sources: Source[] }) {
  return (
    <details className="sources">
      <summary>
        Fuentes ({sources.length})
        <span className="sources__hint">ver fragmentos recuperados</span>
      </summary>
      <ul className="sources__list">
        {sources.map((source) => (
          <li className="source" key={`${source.source}-${source.id}`}>
            <div className="source__head">
              <span className="source__name">{source.source}</span>
              <span className="source__meta">
                fragmento {source.chunk_index + 1} · {Math.round(source.similarity * 100)}%
              </span>
            </div>
            <p className="source__preview">{source.content}</p>
          </li>
        ))}
      </ul>
    </details>
  )
}

export function ChatView({
  messages,
  draft,
  onDraftChange,
  onSend,
  files,
  onAddFiles,
  onRemoveFile,
  busy,
  onToggleSidebar,
  sidebarOpen,
}: ChatViewProps) {
  const scrollRef = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const container = scrollRef.current
    if (!container) return
    container.scrollTo({ top: container.scrollHeight, behavior: 'smooth' })
  }, [messages])

  const empty = messages.length === 0

  const composer = (
    <Composer
      value={draft}
      onChange={onDraftChange}
      onSend={onSend}
      files={files}
      onAddFiles={onAddFiles}
      onRemoveFile={onRemoveFile}
      busy={busy}
    />
  )

  return (
    <main className="chat">
      <header className="topbar">
        {!sidebarOpen && (
          <button
            type="button"
            className="icon-button topbar__toggle"
            onClick={onToggleSidebar}
            aria-label="Abrir barra lateral"
            title="Abrir barra lateral"
          >
            <PanelLeftIcon size={19} />
          </button>
        )}
        <div className="model-select model-select--static">
          <span className="model-select__name">GPT-4o mini</span>
          <span className="model-badge">RAG</span>
        </div>
      </header>

      <div className={`chat__scroll${empty ? ' chat__scroll--empty' : ''}`} ref={scrollRef}>
        {empty ? (
          <div className="empty">
            <div className="empty__greeting">
              <span className="empty__mark">
                <SparkleIcon size={22} />
              </span>
              <h1>¿En qué puedo ayudarte?</h1>
              <p className="empty__subtitle">
                Adjunta uno o varios archivos para indexarlos y luego pregunta lo que
                necesites sobre su contenido.
              </p>
            </div>
            <div className="empty__composer">{composer}</div>
          </div>
        ) : (
          <div className="messages">
            {messages.map((message) =>
              message.role === 'user' ? (
                <div className="message message--user" key={message.id}>
                  <div className="message__user-body">
                    {message.content && <div className="bubble">{message.content}</div>}
                    {message.attachments && message.attachments.length > 0 && (
                      <UserFiles items={message.attachments} />
                    )}
                  </div>
                </div>
              ) : (
                <div className="message message--assistant" key={message.id}>
                  <span className="message__avatar" aria-hidden="true">
                    <SparkleIcon size={16} />
                  </span>
                  <div className="message__body">
                    {message.pending ? (
                      <div className="typing" aria-label="Buscando en tus documentos">
                        <span />
                        <span />
                        <span />
                      </div>
                    ) : (
                      <>
                        {message.content && (
                          <div className={message.error ? 'message__error' : undefined}>
                            <RichText content={message.content} />
                          </div>
                        )}
                        {message.attachments && message.attachments.length > 0 && (
                          <AttachmentList items={message.attachments} />
                        )}
                        {message.sources && message.sources.length > 0 && (
                          <Sources sources={message.sources} />
                        )}
                      </>
                    )}
                  </div>
                </div>
              ),
            )}
          </div>
        )}
      </div>

      {!empty && <div className="chat__dock">{composer}</div>}
    </main>
  )
}
