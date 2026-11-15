import { useEffect, useMemo, useRef, useState } from 'react'
import type { ChatGroup } from '../types'
import {
  MoreHorizontalIcon,
  PanelLeftIcon,
  PlusIcon,
  SearchIcon,
  SparkleIcon,
  TrashIcon,
} from './Icons'

interface SidebarProps {
  groups: ChatGroup[]
  activeId: string | null
  open: boolean
  onToggle: () => void
  onNewChat: () => void
  onSelect: (id: string) => void
  onDelete: (id: string) => void
}

export function Sidebar({
  groups,
  activeId,
  open,
  onToggle,
  onNewChat,
  onSelect,
  onDelete,
}: SidebarProps) {
  const [searchOpen, setSearchOpen] = useState(false)
  const [query, setQuery] = useState('')
  const [menuId, setMenuId] = useState<string | null>(null)
  const searchRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    if (searchOpen) searchRef.current?.focus()
  }, [searchOpen])

  useEffect(() => {
    if (!menuId) return
    const close = () => setMenuId(null)
    document.addEventListener('pointerdown', close)
    return () => document.removeEventListener('pointerdown', close)
  }, [menuId])

  const filteredGroups = useMemo(() => {
    const term = query.trim().toLowerCase()
    if (!term) return groups
    return groups
      .map((group) => ({
        ...group,
        conversations: group.conversations.filter((conversation) =>
          conversation.title.toLowerCase().includes(term),
        ),
      }))
      .filter((group) => group.conversations.length > 0)
  }, [groups, query])

  const hasConversations = groups.length > 0

  const closeSearch = () => {
    setSearchOpen(false)
    setQuery('')
  }

  return (
    <aside className={`sidebar${open ? ' sidebar--open' : ''}`} aria-label="Barra lateral">
      <div className="sidebar__inner">
        <div className="sidebar__top">
          <div className="sidebar__brand">
            <span className="brand-mark">
              <SparkleIcon size={18} />
            </span>
            <span className="brand-name">CHATBOTnoticias</span>
            <button
              type="button"
              className="icon-button sidebar__collapse"
              onClick={onToggle}
              aria-label="Cerrar barra lateral"
              title="Cerrar barra lateral"
            >
              <PanelLeftIcon size={18} />
            </button>
          </div>

          <button type="button" className="sidebar__action" onClick={onNewChat}>
            <span className="sidebar__action-icon">
              <PlusIcon size={19} />
            </span>
            <span className="sidebar__action-label">Nuevo chat</span>
          </button>

          {searchOpen ? (
            <div className="sidebar__search">
              <SearchIcon size={17} className="sidebar__search-icon" />
              <input
                ref={searchRef}
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                onKeyDown={(event) => {
                  if (event.key === 'Escape') closeSearch()
                }}
                placeholder="Buscar chats"
                aria-label="Buscar chats"
              />
              <button
                type="button"
                className="sidebar__search-cancel"
                onClick={closeSearch}
              >
                Cancelar
              </button>
            </div>
          ) : (
            <button type="button" className="sidebar__action" onClick={() => setSearchOpen(true)}>
              <span className="sidebar__action-icon">
                <SearchIcon size={18} />
              </span>
              <span className="sidebar__action-label">Buscar chats</span>
            </button>
          )}
        </div>

        <nav className="sidebar__scroll" aria-label="Historial de chats">
          {!hasConversations && (
            <p className="sidebar__empty">
              Aún no hay conversaciones. Adjunta archivos o haz una pregunta para empezar.
            </p>
          )}

          {hasConversations && filteredGroups.length === 0 && (
            <p className="sidebar__empty">No se encontraron chats con «{query.trim()}».</p>
          )}

          {filteredGroups.map((group) => (
            <div className="sidebar__group" key={group.label}>
              <div className="sidebar__group-label">{group.label}</div>
              <ul className="sidebar__list">
                {group.conversations.map((conversation) => {
                  const active = conversation.id === activeId
                  const menuOpen = conversation.id === menuId
                  return (
                    <li key={conversation.id} className="sidebar__item">
                      <button
                        type="button"
                        className={`sidebar__link${active ? ' is-active' : ''}`}
                        onClick={() => onSelect(conversation.id)}
                        title={conversation.title}
                      >
                        <span className="sidebar__link-text">{conversation.title}</span>
                      </button>
                      <button
                        type="button"
                        className={`icon-button sidebar__more${menuOpen ? ' is-open' : ''}`}
                        aria-label={`Opciones de ${conversation.title}`}
                        aria-expanded={menuOpen}
                        onPointerDown={(event) => event.stopPropagation()}
                        onClick={() => setMenuId(menuOpen ? null : conversation.id)}
                      >
                        <MoreHorizontalIcon size={17} />
                      </button>

                      {menuOpen && (
                        <div
                          className="sidebar__menu"
                          onPointerDown={(event) => event.stopPropagation()}
                        >
                          <button
                            type="button"
                            className="sidebar__menu-item sidebar__menu-item--danger"
                            onClick={() => {
                              setMenuId(null)
                              onDelete(conversation.id)
                            }}
                          >
                            <TrashIcon size={16} />
                            Eliminar chat
                          </button>
                        </div>
                      )}
                    </li>
                  )
                })}
              </ul>
            </div>
          ))}
        </nav>

      </div>
    </aside>
  )
}
