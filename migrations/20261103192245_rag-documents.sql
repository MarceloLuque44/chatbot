-- RAG schema: pgvector, documents table and similarity search
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS public.documents (
  id BIGSERIAL PRIMARY KEY,
  content TEXT NOT NULL,
  source TEXT NOT NULL,
  chunk_index INTEGER NOT NULL DEFAULT 0,
  embedding vector(1536) NOT NULL,
  embedding_model TEXT NOT NULL DEFAULT 'openai/text-embedding-3-small',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Backend-only knowledge base: the edge functions use the project API key.
-- No policies are created, so anon/authenticated clients cannot read or write.
ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.documents FROM anon, authenticated;

CREATE INDEX IF NOT EXISTS documents_source_idx
  ON public.documents (source);

CREATE INDEX IF NOT EXISTS documents_source_chunk_idx
  ON public.documents (source, chunk_index);

CREATE INDEX IF NOT EXISTS documents_embedding_hnsw_idx
  ON public.documents
  USING hnsw (embedding vector_cosine_ops);

CREATE OR REPLACE FUNCTION public.match_documents(
  query_embedding vector(1536),
  match_count INTEGER DEFAULT 5,
  match_threshold DOUBLE PRECISION DEFAULT 0.0
)
RETURNS TABLE (
  id BIGINT,
  content TEXT,
  source TEXT,
  chunk_index INTEGER,
  similarity DOUBLE PRECISION
)
LANGUAGE sql
STABLE
AS $$
  SELECT
    d.id,
    d.content,
    d.source,
    d.chunk_index,
    1 - (d.embedding <=> query_embedding) AS similarity
  FROM public.documents AS d
  WHERE 1 - (d.embedding <=> query_embedding) >= match_threshold
  ORDER BY d.embedding <=> query_embedding
  LIMIT LEAST(GREATEST(match_count, 1), 50);
$$;

REVOKE ALL ON FUNCTION public.match_documents(vector, INTEGER, DOUBLE PRECISION)
  FROM anon, authenticated;
