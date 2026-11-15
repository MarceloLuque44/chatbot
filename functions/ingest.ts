import { createAdminClient } from 'npm:@insforge/sdk';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};

const EMBEDDING_MODEL = 'openai/text-embedding-3-small';
const AI_BASE_URL = Deno.env.get('OPENROUTER_BASE_URL') ?? 'https://openrouter.ai/api/v1';

// ~500 tokens per chunk and ~80 tokens of overlap (approx. 1.35 tokens per word).
const MAX_WORDS = 375;
const OVERLAP_WORDS = 60;
const MAX_INPUT_CHARS = 100_000;
const MAX_DOCUMENTS = 20;
const EMBEDDING_BATCH_SIZE = 64;

interface DocumentInput {
  text?: unknown;
  source?: unknown;
  replace?: unknown;
}

interface IngestBody extends DocumentInput {
  documents?: unknown;
}

interface PreparedDocument {
  source: string;
  replace: boolean;
  chunks: string[];
}

interface DocumentResult {
  source: string;
  ok: boolean;
  chunks?: number;
  inserted?: number;
  replaced?: boolean;
  error?: string;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function chunkText(text: string): string[] {
  const words = text.replace(/\s+/g, ' ').trim().split(' ').filter(Boolean);
  if (words.length === 0) return [];

  const chunks: string[] = [];
  const step = MAX_WORDS - OVERLAP_WORDS;

  for (let start = 0; start < words.length; start += step) {
    const chunk = words.slice(start, start + MAX_WORDS).join(' ');
    if (chunk) chunks.push(chunk);
    if (start + MAX_WORDS >= words.length) break;
  }

  return chunks;
}

function readDocuments(body: IngestBody): DocumentInput[] | { error: string; status: number } {
  if (Array.isArray(body.documents)) {
    if (body.documents.length === 0) {
      return { error: 'Field "documents" must contain at least one file.', status: 400 };
    }
    if (body.documents.length > MAX_DOCUMENTS) {
      return {
        error: `Too many files (${body.documents.length}). Maximum is ${MAX_DOCUMENTS}.`,
        status: 400,
      };
    }
    return body.documents.map((item) =>
      item && typeof item === 'object' ? (item as DocumentInput) : {},
    );
  }

  if (body.text !== undefined || body.source !== undefined) {
    return [{ text: body.text, source: body.source, replace: body.replace }];
  }

  return { error: 'Send "text" or a "documents" array.', status: 400 };
}

function prepareDocument(input: DocumentInput, index: number): PreparedDocument | DocumentResult {
  const text = typeof input.text === 'string' ? input.text.trim() : '';
  const source = typeof input.source === 'string' && input.source.trim()
    ? input.source.trim().slice(0, 240)
    : `archivo-${index + 1}`;

  if (!text) {
    return { source, ok: false, error: 'El archivo no tiene texto.' };
  }
  if (text.length > MAX_INPUT_CHARS) {
    return {
      source,
      ok: false,
      error: `El texto tiene ${text.length} caracteres y el máximo es ${MAX_INPUT_CHARS}.`,
    };
  }

  const chunks = chunkText(text);
  if (chunks.length === 0) {
    return { source, ok: false, error: 'No se pudieron generar fragmentos.' };
  }

  return {
    source,
    replace: input.replace !== false,
    chunks,
  };
}

async function createEmbeddings(inputs: string[]): Promise<number[][]> {
  const apiKey = Deno.env.get('OPENROUTER_API_KEY');
  if (!apiKey) {
    throw new Error('OPENROUTER_API_KEY secret is not configured');
  }

  const response = await fetch(`${AI_BASE_URL}/embeddings`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      model: EMBEDDING_MODEL,
      input: inputs,
      encoding_format: 'float',
    }),
  });

  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`Embedding request failed (${response.status}): ${detail}`);
  }

  const payload = await response.json();
  const embeddings: number[][] = (payload.data ?? [])
    .sort((a: { index: number }, b: { index: number }) => a.index - b.index)
    .map((item: { embedding: number[] }) => item.embedding);

  if (embeddings.length !== inputs.length) {
    throw new Error(
      `Expected ${inputs.length} embeddings, received ${embeddings.length}`,
    );
  }

  return embeddings;
}

export default async function handler(req: Request): Promise<Response> {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  if (req.method !== 'POST') {
    return json({ error: 'Method not allowed. Use POST.' }, 405);
  }

  try {
    const body = (await req.json().catch(() => ({}))) as IngestBody;
    const documents = readDocuments(body);
    if (!Array.isArray(documents)) {
      return json({ error: documents.error }, documents.status);
    }

    const failures: DocumentResult[] = [];
    const ready: PreparedDocument[] = [];

    documents.forEach((document, index) => {
      const prepared = prepareDocument(document, index);
      if ('ok' in prepared) failures.push(prepared);
      else ready.push(prepared);
    });

    if (ready.length === 0) {
      return json({
        ok: false,
        embedding_model: EMBEDDING_MODEL,
        results: failures,
        error: failures[0]?.error ?? 'No se pudo indexar ningún archivo.',
      }, 400);
    }

    const flatChunks = ready.flatMap((document) => document.chunks);
    const embeddings: number[][] = [];
    for (let i = 0; i < flatChunks.length; i += EMBEDDING_BATCH_SIZE) {
      const batch = flatChunks.slice(i, i + EMBEDDING_BATCH_SIZE);
      embeddings.push(...await createEmbeddings(batch));
    }

    const db = createAdminClient({
      baseUrl: Deno.env.get('INSFORGE_BASE_URL')!,
      apiKey: Deno.env.get('API_KEY')!,
    });

    const sourcesToReplace = [...new Set(ready.filter((document) => document.replace).map((document) => document.source))];
    for (const source of sourcesToReplace) {
      const { error: deleteError } = await db.database
        .from('documents')
        .delete()
        .eq('source', source);
      if (deleteError) {
        throw new Error(`Failed to clear previous chunks for ${source}: ${deleteError.message}`);
      }
    }

    let cursor = 0;
    const rows = ready.flatMap((document) => {
      const documentRows = document.chunks.map((content, chunkIndex) => ({
        content,
        source: document.source,
        chunk_index: chunkIndex,
        embedding: embeddings[cursor + chunkIndex],
        embedding_model: EMBEDDING_MODEL,
      }));
      cursor += document.chunks.length;
      return documentRows;
    });

    const { error } = await db.database.from('documents').insert(rows).select('id');
    if (error) {
      throw new Error(`Failed to insert chunks: ${error.message}`);
    }

    const successes: DocumentResult[] = ready.map((document) => ({
      source: document.source,
      ok: true,
      chunks: document.chunks.length,
      inserted: document.chunks.length,
      replaced: document.replace,
    }));

    const single = !Array.isArray(body.documents) && successes.length === 1
      ? successes[0]
      : null;

    return json({
      ok: failures.length === 0,
      embedding_model: EMBEDDING_MODEL,
      results: [...successes, ...failures],
      ...(single
        ? {
            source: single.source,
            chunks: single.chunks,
            inserted: single.inserted,
            replaced: single.replaced,
          }
        : {}),
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error';
    return json({ error: message }, 500);
  }
}
