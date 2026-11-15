import { useEffect, useRef, useState } from 'react'
import { ACCEPTED_FILE_TYPES, formatFileSize } from '../lib/files'
import { ArrowUpIcon, CloseIcon, FileTextIcon, LoaderIcon, PlusIcon } from './Icons'

interface ComposerProps {
  value: string
  onChange: (value: string) => void
  onSend: () => void
  files: File[]
  onAddFiles: (files: File[]) => void
  onRemoveFile: (index: number) => void
  busy?: boolean
}

export function Composer({
  value,
  onChange,
  onSend,
  files,
  onAddFiles,
  onRemoveFile,
  busy = false,
}: ComposerProps) {
  const textareaRef = useRef<HTMLTextAreaElement>(null)
  const inputRef = useRef<HTMLInputElement>(null)
  const [dragging, setDragging] = useState(false)

  useEffect(() => {
    const textarea = textareaRef.current
    if (!textarea) return
    textarea.style.height = 'auto'
    textarea.style.height = `${Math.min(textarea.scrollHeight, 200)}px`
  }, [value])

  const canSend = (value.trim().length > 0 || files.length > 0) && !busy

  const handleKeyDown = (event: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault()
      if (canSend) onSend()
    }
  }

  const handlePicked = (event: React.ChangeEvent<HTMLInputElement>) => {
    if (event.target.files) onAddFiles(Array.from(event.target.files))
    event.target.value = ''
  }

  return (
    <div className="composer">
      <input
        ref={inputRef}
        className="composer__file-input"
        type="file"
        accept={ACCEPTED_FILE_TYPES}
        multiple
        onChange={handlePicked}
        tabIndex={-1}
        aria-hidden="true"
      />

      <div
        className={`composer__box${dragging ? ' is-dragging' : ''}`}
        onDragOver={(event) => {
          event.preventDefault()
          setDragging(true)
        }}
        onDragLeave={() => setDragging(false)}
        onDrop={(event) => {
          event.preventDefault()
          setDragging(false)
          if (event.dataTransfer.files.length > 0) {
            onAddFiles(Array.from(event.dataTransfer.files))
          }
        }}
      >
        {files.length > 0 && (
          <ul className="composer__files">
            {files.map((file, index) => (
              <li className="file-chip" key={`${file.name}-${file.lastModified}-${index}`}>
                <FileTextIcon size={15} className="file-chip__icon" />
                <span className="file-chip__name" title={file.name}>
                  {file.name}
                </span>
                <span className="file-chip__size">{formatFileSize(file.size)}</span>
                <button
                  type="button"
                  className="file-chip__remove"
                  onClick={() => onRemoveFile(index)}
                  aria-label={`Quitar ${file.name}`}
                  title="Quitar archivo"
                >
                  <CloseIcon size={13} />
                </button>
              </li>
            ))}
          </ul>
        )}

        <textarea
          ref={textareaRef}
          className="composer__input"
          value={value}
          onChange={(event) => onChange(event.target.value)}
          onKeyDown={handleKeyDown}
          placeholder="Pregunta sobre tus documentos o adjunta archivos…"
          rows={1}
          aria-label="Escribe un mensaje"
        />
        <div className="composer__actions">
          <div className="composer__actions-left">
            <button
              type="button"
              className="icon-button composer__button"
              onClick={() => inputRef.current?.click()}
              aria-label="Adjuntar archivos"
              title="Adjuntar archivos"
            >
              <PlusIcon size={20} />
            </button>
          </div>
          <div className="composer__actions-right">
            <button
              type="button"
              className={`composer__send${busy ? ' is-busy' : ''}`}
              onClick={onSend}
              disabled={!canSend}
              aria-label={busy ? 'Procesando' : 'Enviar mensaje'}
              title={busy ? 'Procesando' : 'Enviar'}
            >
              {busy ? <LoaderIcon size={18} /> : <ArrowUpIcon size={18} />}
            </button>
          </div>
        </div>
      </div>
      <p className="composer__hint">
        PDF, DOCX, TXT, MD, CSV, JSON o HTML · máx. 20 MB por archivo
      </p>
    </div>
  )
}
