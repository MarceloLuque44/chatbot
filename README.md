# RAG con InsForge (CHATBOTnoticias) — Scripts R

Sistema RAG mínimo sobre InsForge (pgvector + edge functions `ingest` y `ask`) con scripts en **R** para hacer web scraping de [Los Tiempos](https://www.lostiempos.com/) y enviar los datos al backend para que el RAG pueda responder preguntas sobre ellos.

## Arquitectura del proyecto

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         BACKEND (InsForge / Postgres)                       │
│  ┌─────────────┐    ┌─────────────────────────────────────────────────┐   │
│  │  public.    │    │  Funciones Edge                                 │   │
│  │  documents  │    │  ┌──────────────┐  ┌─────────────────────────┐  │   │
│  │             │    │  │ /ingest      │  │ /ask                    │  │   │
│  │ id, content │    │  │ POST JSON    │  │ POST JSON               │  │   │
│  │ source      │    │  │ { documents: │  │ { question: string }    │  │   │
│  │ chunk_index │    │  │    [{text,   │  │ → devuelve answer +     │  │   │
│  │ embedding   │    │  │     source} ]│  │   sources               │  │   │
│  │ vector(1536)│    │  └──────────────┘  └─────────────────────────┘  │   │
│  │ embedding_model│  │      │                   │                     │   │
│  │ created_at  │    │      ▼                   ▼                     │   │
│  └─────────────┘    │  pgvector         RPC match_documents          │   │
│        ▲            │  (embeddings)    (semantic search)             │   │
│        │            └─────────────────────────────────────────────────┘   │
│  InsForge / REST   │                                                      │   │
│  (PostgREST)       └───────────────────────────────────────────────────────┘
└─────────────────────────────────────────────────────────────────────────────┘
        ▲
        │ HTTP POST (R / httr2)
        │
┌─────────────────────────────────────────────────────────────────────────────┐
│                         FRONTEND / SCRIPTS R                                │
│                                                                             │
│  ScrappingLosTiempos.R          EnviarARAG.R                                │
│  ┌─────────────────┐            ┌─────────────────────────────────┐        │
│  │ obtener_enlaces │            │ cargar_config                   │        │
│  │ limpiar_enlaces │            │ extraer_texto_pagina            │        │
│  │ obtener_parrafos│            │ dividir_en_chunks               │        │
│  │ unir_parrafos   │            │ ingestar_documentos  → /ingest  │        │
│  │ obtener_articulos│           │ hacer_pregunta_rag   → /ask     │        │
│  │ _pagina         │            └─────────────────────────────────┘        │
│  └─────────────────┘                                                        │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Flujo de procesamiento de datos (Mermaid)

### Flujo completo: scraping → ingest → consulta RAG

```mermaid
flowchart TD
    A[Inicio: ejecutar EnviarARAG.R] --> B[Cargar .env: INSFORGE_URL, INSFORGE_ANON_KEY]
    B --> C[source('ScrappingLosTiempos.R')]
    C --> D[obtener_enlaces('https://www.lostiempos.com/actualidad/pais')]
    D --> E[limpiar_enlaces: filtra texto > 60 chars, quita # y vacíos]
    E --> F[obtener_articulos_pagina: recorre cada artículo]
    F --> G[obtener_parrafos: extrae <p> de cada artículo]
    G --> H[unir_parrafos: texto completo por artículo]
    H --> I{resultados vacíos?}
    I -->|Sí| J[Error: no hay documentos]
    I -->|No| K[Crear data.frame: text, source]
    K --> L[dividir_en_chunks: 800 chars, solapamiento 150]
    L --> M[ingestar_documentos → POST /ingest]
    M --> N[InsForge genera embeddings con OpenRouter]
    N --> O[Guarda en pgvector: tabla documents]
    O --> P[hacer_pregunta_rag → POST /ask]
    P --> Q[InsForge busca chunks similares con match_documents]
    Q --> R[Devuelve answer + sources]
    R --> S[Imprimir respuesta y fuentes en consola R]
    S --> T[Fin]

    style A fill:#e1f5e1,stroke:#333
    style J fill:#ffcccc,stroke:#333
    style T fill:#e1f5e1,stroke:#333
    style M fill:#fff4dd,stroke:#333
    style P fill:#fff4dd,stroke:#333
```

### Detalle de la función edge `/ingest`

```mermaid
flowchart LR
    A[R envía POST /ingest] --> B[Body: { documents: [{text, source}] }]
    B --> C[InsForge /ingest]
    C --> D[Divide texto en chunks ~375 palabras]
    D --> E[OpenRouter: text-embedding-3-small (1536 dims)]
    E --> F[Guarda vectores en pgvector]
    F --> G[Respuesta: {ok, chunks, inserted, embedding_model}]
    G --> A
```

### Detalle de la función edge `/ask`

```mermaid
flowchart LR
    A[R envía POST /ask] --> B[Body: { question: string }]
    B --> C[InsForge /ask]
    C --> D[OpenRouter: embeddings de la pregunta]
    D --> E[RPC match_documents: búsqueda semántica en pgvector]
    E --> F[Recupera chunks más similares]
    F --> G[OpenRouter: gpt-4o-mini responde con contexto]
    G --> H[Respuesta: {answer, sources[], model}]
    H --> A
```

## Scripts de R

### 1. `ScrappingLosTiempos.R`

Extrae artículos de la sección **actualidad/pais** de Los Tiempos.

| Función | Qué hace |
|---------|----------|
| `obtener_enlaces(url)` | Extrae todos los enlaces `<a>` de una página (texto + href) |
| `limpiar_enlaces(df, min_caracteres)` | Filtra enlaces vacíos, anclas `#` y texto corto (< 40 chars por defecto) |
| `obtener_parrafos(url)` | Extrae todos los elementos `<p>` de una URL |
| `unir_parrafos(df_parrafos, separador)` | Une párrafos en un solo texto |
| `obtener_articulos_pagina(url_listado)` | Recorre una página de listado y devuelve `data.frame(titulo, texto_completo)` |

La variable `resultados` contiene los artículos listos para ingestar.

### 2. `EnviarARAG.R`

Toma los artículos scrapeados y los envía a InsForge para el RAG.

| Función | Qué hace |
|---------|----------|
| `cargar_config()` | Lee `INSFORGE_URL` y `INSFORGE_ANON_KEY` desde `.env` o entorno |
| `extraer_texto_pagina(url, selectores)` | Extrae texto de una página web con selectores CSS |
| `dividir_en_chunks(texto, tamano, solapamiento)` | Divide texto en fragmentos con solapamiento |
| `ingestar_documentos(documentos)` | Envía `{ documents: [{text, source}] }` a `POST /ingest` |
| `hacer_pregunta_rag(pregunta)` | Envía `{ question }` a `POST /ask` y devuelve respuesta + fuentes |

## Endpoints de InsForge usados

| Función | URL | Método | Body |
|---------|-----|--------|------|
| Ingesta | `https://94e9iaup.us-east.insforge.app/functions/ingest` | POST | `{ documents: [{ text, source }] }` |
| Preguntas | `https://94e9iaup.us-east.insforge.app/functions/ask` | POST | `{ question: string }` |

Alias directo de funciones: `https://94e9iaup.function2.insforge.app/<slug>`.

## Configuración

### 1. Clonar / abrir el proyecto

```bash
# Abrir en RStudio: WebScrappingR.Rproj
# O trabajar desde la carpeta WebScrappingR/
```

### 2. Variables de entorno (`.env`)

Crear un `.env` en la **raíz del proyecto** a partir de `.env.example`:

```ini
# Frontend (Vite)
VITE_INSFORGE_URL=https://94e9iaup.us-east.insforge.app
VITE_INSFORGE_ANON_KEY=anon_<tu-clave-aqui>

# Scripts R / edge functions
INSFORGE_URL=https://94e9iaup.us-east.insforge.app
INSFORGE_ANON_KEY=anon_<tu-clave-aqui>
INSFORGE_FUNCTIONS_BASE_URL=https://94e9iaup.us-east.insforge.app/functions

# Backend / OpenRouter
OPENROUTER_API_KEY=sk-or-<tu-clave-openrouter>
OPENROUTER_BASE_URL=https://openrouter.ai/api/v1
OPENROUTER_EMBED_MODEL=openai/text-embedding-3-small
RAG_CHAT_MODEL=openai/gpt-4o-mini
```

El frontend lee `VITE_INSFORGE_URL` y, opcionalmente, `VITE_INSFORGE_ANON_KEY`. Los scripts R usan `INSFORGE_URL` y `INSFORGE_ANON_KEY`; si no existe el `.env` de la raíz, siguen funcionando con `WebScrappingR/.env` como fallback.

Obtener la clave anon:

```bash
npx -y @insforge/cli secrets get ANON_KEY
```

> ⚠️ Nunca commitear `.env`. Ya está incluido en `.gitignore`. Las claves de OpenRouter usadas por las edge functions se configuran como secretos en InsForge, no en el frontend.

### 3. Paquetes de R necesarios

```r
install.packages(c("httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr"))
```

### 4. Backend (una sola vez)

Desplegar las funciones edge y migrar la base de datos:

```bash
npx -y @insforge/cli db migrations up --all
npx -y @insforge/cli functions deploy ingest --file functions/ingest.ts
npx -y @insforge/cli functions deploy ask --file functions/ask.ts
```

## Uso

### Ejecutar el flujo completo

Desde RStudio o consola R, dentro de `WebScrappingR/`:

```r
source("EnviarARAG.R")
```

Esto hará:
1. Cargar configuración desde `.env`
2. Ejecutar `ScrappingLosTiempos.R` para obtener `resultados`
3. Dividir cada artículo en chunks
4. Enviar a `POST /ingest` (InsForge genera embeddings y guarda en pgvector)
5. Hacer una pregunta de ejemplo a `POST /ask`
6. Imprimir la respuesta y las fuentes en consola

### Usar solo el scraping

```r
source("ScrappingLosTiempos.R")
# La variable 'resultados' tiene data.frame(titulo, texto_completo, url)
head(resultados)
```

### Usar solo el envío a RAG

```r
source("EnviarARAG.R")
# El bloque if (sys.nframe() == 0) se ejecuta al correr con Rscript
```

## Estructura de archivos

```
.env                        # Configuración compartida frontend + R (no commitear)
WebScrappingR/
├── .env                    # Fallback opcional (no commitear)
├── .gitignore
├── EnviarARAG.R            # Script principal: envía datos a InsForge RAG
├── ScrappingLosTiempos.R   # Web scraping de Los Tiempos
├── EjWebScrapping.R        # Ejemplo básico de scraping con rvest
├── EjWebCrawling.R         # Ejemplo básico de crawling con rvest
├── EjEnlacesLosTiempos.R   # Ejemplo: extraer enlaces de Los Tiempos
└── WebScrappingR.Rproj     # Proyecto de RStudio
```

## Notas importantes

- **`INSFORGE_ANON_KEY`**: Debe ser la clave real del proyecto InsForge, no el placeholder. Obtenerla con `npx -y @insforge/cli secrets get ANON_KEY`.
- **Embeddings**: La función edge `/ingest` genera los embeddings internamente usando OpenRouter (`text-embedding-3-small`, 1536 dimensiones). No necesitas enviar embeddings desde R.
- **Chunks**: El texto se divide en fragmentos de ~800 caracteres con 150 de solapamiento antes de enviar a `/ingest`.
- **Reemplazo de fuente**: Reingestar el mismo `source` borra los chunks anteriores y los vuelve a insertar.
- **Plan gratuito**: En el plan free de InsForge, el Model Gateway no está disponible; las funciones usan la clave de OpenRouter guardada como secreto de backend.

## Ejemplo de respuesta del RAG

```text
--- Respuesta RAG ---
El presidente anunció nuevas medidas para el sector productivo...

--- Fuentes ---
- [0.765] https://www.lostiempos.com/actualidad/pais/... (chunk 0): El gobierno ...
- [0.712] https://www.lostiempos.com/actualidad/pais/... (chunk 1): Otra noticia ...
```
