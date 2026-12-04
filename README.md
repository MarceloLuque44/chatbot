# Uso de los scripts de R: paso a paso

El script principal, `WebScrappingR/inicio.R`, obtiene artículos de la sección País de Los Tiempos y envía cada uno al webhook de ingesta de n8n. Necesitas R instalado, conexión a Internet y el flujo de n8n activo.

## 1. Instalar los paquetes

Una sola vez, ejecuta en la consola de R o RStudio:

```r
install.packages(c("httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr", "curl", "tibble"))
```

## 2. Configurar el webhook

En la raíz del proyecto, crea `.env` a partir de `.env.example` si aún no existe. Completa estas variables con los datos del webhook de ingesta:

```ini
N8N_INGEST_URL=https://proyectosautom.app.n8n.cloud/webhook/rag-ingest
N8N_INGEST_HEADER=chatbot
N8N_INGEST_TOKEN=<valor-secreto-de-la-credencial-en-n8n>
N8N_INGEST_TIMEOUT=300
```

El encabezado debe coincidir con el campo **Name** de la credencial del webhook y el token con **Value**. Si tu webhook usa otros datos, reemplázalos. Mantén el token privado y no subas `.env` al repositorio. Reinicia la sesión de R después de cambiar la configuración: las variables de entorno ya definidas tienen prioridad.

Para una primera prueba corta, puedes añadir al `.env`:

```ini
RAG_MAX_PAGINAS=1
RAG_MAX_ARTICULOS=3
RAG_PAUSA_SEGUNDOS=0.2
```

El recorrido se detiene al obtener el límite de artículos; si alguno falla, puede intentar otros enlaces para completar la cantidad. Sin los límites de páginas y artículos, el script intenta recorrer todas las páginas disponibles y enviar todos los artículos obtenidos.

## 3. Ejecutar desde la terminal

Abre una terminal en la raíz del proyecto y ejecuta:

```powershell
Rscript WebScrappingR/inicio.R
```

Si ya estás dentro de `WebScrappingR`, ejecuta `Rscript inicio.R`. Si no se reconoce `Rscript`, agrega R al PATH o utiliza la ruta completa a `Rscript.exe`.

## 4. Ejecutar desde RStudio

1. Abre `WebScrappingR/WebScrappingR.Rproj` en RStudio.
2. Instala los paquetes y configura `.env` siguiendo los pasos anteriores.
3. En la consola de RStudio, ejecuta:

   ```r
   source("inicio.R")
   ```

También puedes abrir `inicio.R` y pulsar **Source**. El directorio de trabajo debe ser `WebScrappingR` (como al abrir el proyecto) o la raíz del proyecto; desde esta última, usa `source("WebScrappingR/inicio.R")`. El script cambia el directorio de trabajo a `WebScrappingR` durante su ejecución.

## 5. Revisar el resultado y consultar el chat

La consola muestra el número de artículos encontrados y el envío de cada documento. Un HTTP exitoso confirma que el webhook respondió sin error, pero no garantiza por sí solo que el documento haya sido indexado. Si ocurre un timeout, revisa la ejecución en n8n y la indexación antes de reintentar.

Para consultar el chat en RStudio después de ejecutar `inicio.R`, usa:

```r
respuesta <- hacer_pregunta_rag("¿Qué noticias recientes hay?", session_id = "mi-sesion")
respuesta$output
```

Reutiliza el mismo `session_id` para conservar la conversación. En una sesión nueva, carga primero las funciones con `source("EnviarARAG.R")` desde `WebScrappingR`, o `source("WebScrappingR/EnviarARAG.R")` desde la raíz.

---

# Configuracion actual: n8n

El frontend consulta el webhook de chat de n8n. Cada conversacion conserva su propio `sessionId`. La opcion de adjuntar archivos en el frontend todavia usa InsForge; no envia archivos al nuevo webhook.

Los scripts R envian cada articulo scrapeado como archivo `.txt` multipart al webhook `N8N_INGEST_URL`. El texto incluye la URL de origen con el prefijo `Fuente:`; el webhook no garantiza que esta se conserve como metadato separado. La API no documenta una respuesta con resultados por documento, por lo que un HTTP exitoso solo confirma que el webhook respondio sin error HTTP.

Para configurar R, agrega al archivo `.env` de la raiz (o al entorno):

```ini
N8N_INGEST_URL=https://proyectosautom.app.n8n.cloud/webhook/rag-ingest
N8N_INGEST_HEADER=<nombre-exacto-del-header-configurado-en-n8n>
N8N_INGEST_TOKEN=<token-privado>
N8N_INGEST_TIMEOUT=300
```

No compartas ni subas el token al repositorio. Activa primero el flujo en n8n y confirma que acepte archivos de texto. Ejecuta `Rscript WebScrappingR/inicio.R`; opcionalmente configura `RAG_MAX_PAGINAS`, `RAG_MAX_ARTICULOS` y `RAG_PAUSA_SEGUNDOS` para limitar el recorrido. Si ocurre un timeout, verifica si el documento fue indexado antes de reintentarlo: el procesamiento puede haber continuado en n8n.

Para consultas desde R, `hacer_pregunta_rag(pregunta, session_id)` usa n8n y devuelve `output`; reutiliza el mismo `session_id` para conservar la memoria. Opcionalmente se puede configurar `N8N_CHAT_URL`. El chat del frontend permite configurar `VITE_N8N_CHAT_URL` y requiere CORS habilitado en n8n.

---

> La documentacion siguiente describe la arquitectura anterior de InsForge y se conserva como referencia historica. No describe el flujo actual de los scripts R ni las consultas del frontend.

> **Frontend actualizado:** las preguntas del chat se envían al webhook de n8n (`VITE_N8N_CHAT_URL`, opcional en `.env`). Cada conversación utiliza su propio `sessionId`, que se conserva en el historial local. El webhook debe permitir solicitudes CORS desde el dominio del frontend. La carga de archivos del frontend y los scripts R descritos abajo todavía utilizan InsForge; la API de n8n proporcionada solo cubre preguntas.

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
| `normalizar_texto(texto, quitar_comillas = TRUE)` | Normaliza el texto extraído: decodifica entidades HTML, reemplaza comillas tipográficas y otros Unicode, elimina comillas dobles/simples y colapsa espacios |
| `limpiar_espacios(texto)` | Alias de `normalizar_texto()` para el resto de las funciones |
| `obtener_enlaces(url)` | Extrae todos los enlaces `<a>` de una página (texto + href) |
| `limpiar_enlaces(df, min_caracteres)` | Filtra enlaces vacíos, anclas `#` y texto corto (< 40 chars por defecto) |
| `obtener_parrafos(url)` | Extrae todos los elementos `<p>` de una URL |
| `unir_parrafos(df_parrafos, separador)` | Une párrafos en un solo texto |
| `extraer_titulo(pagina)` | Obtiene el título desde el `<h1>` del artículo |
| `extraer_fecha_publicacion(pagina)` | Lee `.date-publish` y normaliza la fecha |
| `obtener_detalle_articulo(url)` | Extrae título, fecha y cuerpo en una sola descarga |
| `obtener_todas_las_paginas(url_base)` | Recorre todas las páginas y acumula los artículos |
| `obtener_articulos_pagina(url_listado)` | Recorre una página de listado y devuelve sus artículos |

`normalizar_texto()` se aplica al texto de los enlaces, a cada párrafo y, como red
de seguridad, antes de enviar los documentos a `/ingest`. Reglas principales:

- `“ ” « »` se convierten en comillas rectas y luego se eliminan, igual que `' '`.
- Los apóstrofes dentro de una palabra se conservan (`O'Brien`, `d'Elia`).
- `– —` pasan a `-`; `…` pasa a `...`; los espacios duros e invisibles se eliminan.
- Se decodifican entidades HTML con nombre y numéricas (`&quot;`, `&#39;`, `&nbsp;`, `&amp;`, `&eacute;`, `&#241;`, `&#x2014;`, etc.).
- Tabs, saltos redundantes y espacios múltiples se colapsan a un espacio simple.

Para conservar las comillas rectas en lugar de eliminarlas:
`normalizar_texto(texto, quitar_comillas = FALSE)`.


La variable `resultados` contiene `data.frame(titulo, fecha_publicacion, texto_completo, url)`.
El campo `texto_completo` empieza con:

```text
Título: <h1 del artículo>
Fecha de publicación: DD/MM/AAAA HH:MM

<cuerpo del artículo>
```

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

Para las preguntas, el frontend usa `VITE_N8N_CHAT_URL` o el webhook predeterminado de n8n. La carga de archivos aún lee `VITE_INSFORGE_URL` y, opcionalmente, `VITE_INSFORGE_ANON_KEY`. Los scripts R usan `INSFORGE_URL` y `INSFORGE_ANON_KEY`; si no existe el `.env` de la raíz, siguen funcionando con `WebScrappingR/.env` como fallback.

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

El punto de entrada recomendado es `inicio.R`, que scrapea **todas las páginas
disponibles** del listado y luego ingesta los artículos en InsForge:

```bash
Rscript WebScrappingR/inicio.R
```

También funciona desde RStudio:

```r
source("WebScrappingR/inicio.R")
```

Esto hará:
1. Cargar configuración desde `.env`
2. Recorrer todas las páginas de `actualidad/pais` (hoy son 36)
3. Acumular todos los artículos en el data.frame `resultados`
4. Enviar los documentos a `POST /ingest` en lotes de 20
5. InsForge genera los embeddings y guarda todo en pgvector

Para pruebas se puede limitar el recorrido y la ingesta:

```powershell
$env:RAG_MAX_PAGINAS="1"
$env:RAG_MAX_ARTICULOS="2"
$env:RAG_PAUSA_SEGUNDOS="0"
Rscript WebScrappingR/inicio.R
```

### Usar solo el scraping

```r
source("ScrappingLosTiempos.R")
# Al ejecutarlo directamente recorre todas las páginas:
# resultados: data.frame(titulo, fecha_publicacion, texto_completo, url)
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
├── inicio.R                # Punto de entrada: scraping completo + ingesta
├── EnviarARAG.R            # Funciones de ingesta y consulta RAG
├── ScrappingLosTiempos.R   # Web scraping de todas las páginas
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
