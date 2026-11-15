# RAG con InsForge (CHATBOTnoticias)

Sistema RAG mínimo sobre InsForge: pgvector + dos edge functions (`ingest` y `ask`) que usan
`openai/text-embedding-3-small` para embeddings y `openai/gpt-4o-mini` para responder.

## Componentes

| Pieza | Detalle |
| --- | --- |
| Proyecto | `CHATBOTnoticias` (`4569aaaf-3577-4724-b755-490fa1eeb90e`), región `us-east` |
| Tabla | `public.documents` (`id`, `content`, `source`, `chunk_index`, `embedding vector(1536)`, `embedding_model`, `created_at`) |
| Búsqueda | RPC `public.match_documents(query_embedding, match_count, match_threshold)` → `id, content, source, chunk_index, similarity` |
| Índice | HNSW `documents_embedding_hnsw_idx` (`vector_cosine_ops`) |
| Ingesta | `functions/ingest.ts` |
| Preguntas | `functions/ask.ts` |
| Migración | `migrations/20261103192245_rag-documents.sql` |

Los chunks usan ~375 palabras (≈500 tokens) con 60 palabras de solape (~80 tokens).

## Endpoints desplegados

- Ingesta: `https://94e9iaup.us-east.insforge.app/functions/ingest`
- Preguntas: `https://94e9iaup.us-east.insforge.app/functions/ask`

Alias directo de funciones: `https://94e9iaup.function2.insforge.app/<slug>`.

### Ingesta

```bash
curl -X POST "https://94e9iaup.us-east.insforge.app/functions/ingest" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Texto completo del documento...",
    "source": "informe-rio-verde"
  }'
```

Respuesta:

```json
{ "ok": true, "source": "informe-rio-verde", "chunks": 2, "inserted": 2,
  "embedding_model": "openai/text-embedding-3-small", "replaced": true }
```

`source` es opcional (por defecto `manual`). `replace` es `true` por defecto: reingestar el
mismo `source` borra los chunks anteriores. Enviar `"replace": false` para añadir sin borrar.

### Preguntas

```bash
curl -X POST "https://94e9iaup.us-east.insforge.app/functions/ask" \
  -H "Content-Type: application/json" \
  -d '{ "question": "¿Cuál es el presupuesto del programa Río Verde?" }'
```

Respuesta:

```json
{
  "answer": "El presupuesto total es de 48 millones de dólares.",
  "sources": [
    { "id": 3, "source": "informe-rio-verde", "chunk_index": 0,
      "similarity": 0.7649, "content": "..." }
  ],
  "model": "openai/gpt-4o-mini"
}
```

Si la respuesta no está en los documentos, `answer` es
`"no tengo esa información en mis documentos."`.

## Interfaz de chat

La UI (React + Vite) está conectada directamente a las dos funciones, sin datos de ejemplo:

- Adjunta **varios archivos a la vez** con el botón `+` o arrastrándolos al composer.
- Formatos: PDF, DOCX, TXT, MD, CSV, JSON, HTML, XML, YAML y LOG (máx. 20 MB por archivo).
- El texto se extrae en el navegador (pdfjs para PDF, mammoth para DOCX) y se envía a `ingest` usando el nombre del archivo como `source`.
- Cada archivo muestra su progreso: en espera, indexando, fragmentos generados o error.
- Si escribes una pregunta junto con los archivos, primero se indexan y luego se consulta `ask`.
- Las respuestas muestran las **fuentes** recuperadas con su score y fragmento.
- El historial de conversaciones se guarda en `localStorage`; incluye buscador y eliminación.
- No hay conversaciones, mensajes ni sugerencias precargadas.

Configura el backend con `VITE_INSFORGE_URL` (por defecto la URL del proyecto):

```bash
copy .env.example .env.local
npm install
npm run dev
```

## Proveedor de IA

El proyecto está en plan `free`, donde el Model Gateway de InsForge no está disponible.
Las funciones usan la clave de OpenRouter guardada como secreto de backend `OPENROUTER_API_KEY`
y la variable opcional `OPENROUTER_BASE_URL` (por defecto `https://openrouter.ai/api/v1`).
`RAG_CHAT_MODEL` permite cambiar el modelo de chat sin redeployar.

Al pasar a un plan pago, se puede apuntar `OPENROUTER_BASE_URL` al gateway de InsForge.

## Reproducir

```bash
npx -y @insforge/cli db migrations up --all
npx -y @insforge/cli functions deploy ingest --file functions/ingest.ts
npx -y @insforge/cli functions deploy ask --file functions/ask.ts
```
