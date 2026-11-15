const BASE_URL = (
  (import.meta.env.VITE_INSFORGE_URL as string | undefined) ??
  'https://94e9iaup.us-east.insforge.app'
).replace(/\/+$/, '')

const FUNCTIONS_URL = `${BASE_URL}/functions`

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

export interface AskResult {
  answer: string
  sources: Array<{
    id: number
    source: string
    chunk_index: number
    similarity: number
    content: string
  }>
  model: string
}

async function post<T>(path: string, body: unknown): Promise<T> {
  const response = await fetch(`${FUNCTIONS_URL}/${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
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

export function askQuestion(question: string): Promise<AskResult> {
  return post<AskResult>('ask', { question })
}
