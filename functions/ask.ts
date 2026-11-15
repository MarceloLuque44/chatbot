import { createAdminClient } from 'npm:@insforge/sdk';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};

const EMBEDDING_MODEL = 'openai/text-embedding-3-small';
const CHAT_MODEL = Deno.env.get('RAG_CHAT_MODEL') ?? 'openai/gpt-4o-mini';
const AI_BASE_URL = Deno.env.get('OPENROUTER_BASE_URL') ?? 'https://openrouter.ai/api/v1';
const MATCH_COUNT = 5;
const NOT_FOUND_ANSWER = 'no tengo esa información en mis documentos';

interface AskBody {
  question?: unknown;
}

interface MatchRow {
  id: number;
  content: string;
  source: string;
  chunk_index: number;
  similarity: number;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function createEmbedding(input: string): Promise<number[]> {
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
      input: [input],
      encoding_format: 'float',
    }),
  });

  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`Embedding request failed (${response.status}): ${detail}`);
  }

  const payload = await response.json();
  const embedding = payload.data?.[0]?.embedding;
  if (!Array.isArray(embedding)) {
    throw new Error('The embedding provider returned an invalid response');
  }
  return embedding;
}

async function chat(messages: Array<{ role: string; content: string }>): Promise<string> {
  const apiKey = Deno.env.get('OPENROUTER_API_KEY');
  if (!apiKey) {
    throw new Error('OPENROUTER_API_KEY secret is not configured');
  }

  const response = await fetch(`${AI_BASE_URL}/chat/completions`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      model: CHAT_MODEL,
      messages,
      temperature: 0.1,
      max_tokens: 800,
    }),
  });

  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`Chat request failed (${response.status}): ${detail}`);
  }

  const payload = await response.json();
  const answer = payload.choices?.[0]?.message?.content;
  if (typeof answer !== 'string') {
    throw new Error('The chat provider returned an invalid response');
  }
  return answer.trim();
}

export default async function handler(req: Request): Promise<Response> {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  if (req.method !== 'POST') {
    return json({ error: 'Method not allowed. Use POST.' }, 405);
  }

  try {
    const body = (await req.json().catch(() => ({}))) as AskBody;
    const question = typeof body.question === 'string' ? body.question.trim() : '';

    if (!question) {
      return json({ error: 'Field "question" is required and must be a non-empty string.' }, 400);
    }
    if (question.length > 2000) {
      return json({ error: 'Question is too long (max 2000 characters).' }, 400);
    }

    const queryEmbedding = await createEmbedding(question);

    const db = createAdminClient({
      baseUrl: Deno.env.get('INSFORGE_BASE_URL')!,
      apiKey: Deno.env.get('API_KEY')!,
    });

    const { data: matches, error } = await db.database.rpc('match_documents', {
      query_embedding: queryEmbedding,
      match_count: MATCH_COUNT,
      match_threshold: 0,
    });

    if (error) {
      throw new Error(`Vector search failed: ${error.message}`);
    }

    const chunks = (matches ?? []) as MatchRow[];

    if (chunks.length === 0) {
      return json({
        answer: NOT_FOUND_ANSWER,
        sources: [],
        model: CHAT_MODEL,
      });
    }

    const context = chunks
      .map(
        (chunk, index) =>
          `[Fragmento ${index + 1}] Fuente: ${chunk.source} (chunk ${chunk.chunk_index})\n${chunk.content}`,
      )
      .join('\n\n');

    const answer = await chat([
      {
        role: 'system',
        content: [
          'Eres un asistente que responde preguntas usando únicamente el contexto proporcionado.',
          'Reglas:',
          `1. Responde solo con información presente en el contexto.`,
          '2. No inventes datos, cifras, nombres ni fechas.',
          `3. Si la respuesta no está en el contexto, responde exactamente: "${NOT_FOUND_ANSWER}".`,
          '4. Responde en español, de forma clara y breve.',
          '5. No menciones los fragmentos ni el contexto de forma técnica.',
        ].join('\n'),
      },
      {
        role: 'user',
        content: `Contexto:\n${context}\n\nPregunta: ${question}`,
      },
    ]);

    return json({
      answer,
      sources: chunks.map((chunk) => ({
        id: chunk.id,
        source: chunk.source,
        chunk_index: chunk.chunk_index,
        similarity: Number(chunk.similarity),
        content: chunk.content,
      })),
      model: CHAT_MODEL,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error';
    return json({ error: message }, 500);
  }
}
