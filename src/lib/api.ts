const BASE_URL = (import.meta.env.VITE_INSFORGE_URL ?? '').trim().replace(/\/+$/, '')
const ANON_KEY = (import.meta.env.VITE_INSFORGE_ANON_KEY ?? '').trim()

const CHAT_URL = (import.meta.env.VITE_N8N_CHAT_URL ?? 'https://proyectosautom.app.n8n.cloud/webhook/e27ba34f-ea05-48b1-8524-9a112e357560/chat').trim()

function authHeaders(): Record<string, string> {
  return ANON_KEY ? { Authorization: `Bearer ${ANON_KEY}` } : {}
}

export interface IngestFileResult {
  source: string
  ok: boolean
  chunks?: number
  inserted?: number
  replaced?: boolean
  error?: string
}

export interface IngestResult {
  ok: boolean
  embedding_model: string
  results: IngestFileResult[]
  source?: string
  chunks?: number
  inserted?: number
  replaced?: boolean
  error?: string
}

async function post<T>(path: string, body: unknown): Promise<T> {
  if (!BASE_URL) {
    throw new Error('La carga de archivos requiere configurar VITE_INSFORGE_URL.')
  }

  const response = await fetch(`${BASE_URL}/functions/${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...authHeaders() },
    body: JSON.stringify(body),
  })

  const payload = await response.json().catch(() => null)

  if (!response.ok) {
    const message =
      payload && typeof payload.error === 'string'
        ? payload.error
        : `La solicitud falló (${response.status})`
    throw new Error(message)
  }

  return payload as T
}

export function ingestDocuments(
  documents: Array<{ text: string; source: string }>,
): Promise<IngestResult> {
  return post<IngestResult>('ingest', { documents })
}

export async function askQuestion(question: string, sessionId: string): Promise<string> {
  const response = await fetch(CHAT_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ action: 'sendMessage', sessionId, chatInput: question }),
  })

  const payload: unknown = await response.json().catch(() => null)
  if (!response.ok) {
    const message = payload && typeof payload === 'object' && 'error' in payload && typeof payload.error === 'string'
      ? payload.error
      : `La solicitud falló (${response.status})`
    throw new Error(message)
  }
  if (!payload || typeof payload !== 'object' || !('output' in payload) || typeof payload.output !== 'string') {
    throw new Error('La respuesta del servicio no contiene un texto válido.')
  }
  return payload.output
}
