# Informe técnico

## Sistema RAG para la explotación de noticias de Los Tiempos con InsForge, pgvector y scripts en R

**Proyecto:** CHATBOTnoticias  
**Tipo de documento:** Informe técnico consolidado  
**Versión:** 1.0  
**Fecha:** 15 de noviembre de 2026  
**Ámbito:** Web scraping, ingestión documental, recuperación semántica y generación aumentada por recuperación

---

## Resumen

El presente informe documenta el diseño, la implementación, la operación y los resultados del sistema **CHATBOTnoticias**, una arquitectura de Generación Aumentada por Recuperación (RAG) construida sobre **InsForge**, **PostgreSQL con pgvector**, funciones edge en TypeScript y scripts de web scraping en **R**. El sistema extrae artículos de la sección **actualidad/pais** del diario boliviano **Los Tiempos**, enriquece cada artículo con su título y fecha de publicación, los envía a la función edge `/ingest`, donde se fragmentan, se vectorizan con `openai/text-embedding-3-small` y se almacenan en la tabla `public.documents`. Posteriormente, la función edge `/ask` transforma una pregunta en un embedding, recupera los cinco fragmentos más similares mediante la función RPC `match_documents` y genera una respuesta con `openai/gpt-4o-mini` a través de OpenRouter.

El trabajo incluye la corrección del flujo de ingestión para usar una fuente por artículo, la incorporación de paginación dinámica en el scraper, la extracción del título desde el `<h1>` y de la fecha desde `.date-publish`, la centralización de la configuración en un archivo `.env` compartido y la validación del flujo completo con pruebas controladas. En una corrida de prueba se procesaron 28 artículos en lotes de 20 y 8, sin errores, y la consulta RAG devolvió una respuesta junto con cinco fuentes. El informe también integra el marco teórico de RAG, chunking, embeddings, pgvector, OpenRouter, edge functions y Deno, y discute las limitaciones actuales y las líneas de trabajo futuro.

**Palabras clave:** RAG, web scraping, embeddings, pgvector, InsForge, OpenRouter, Deno, R, Los Tiempos.

---

## Contenido

1. Introducción  
2. Objetivos  
3. Marco teórico  
4. Arquitectura del sistema  
5. Implementación  
6. Configuración y despliegue  
7. Operación y uso  
8. Resultados y pruebas  
9. Limitaciones y trabajo futuro  
10. Conclusiones  
11. Referencias  
12. Apéndices  

---

## 1. Introducción

### 1.1 Contexto

Los medios de comunicación producen diariamente un volumen considerable de información periodística. En el caso de Los Tiempos, la sección **actualidad/pais** publica notas sobre política, economía, seguridad, salud, educación, clima y otros temas de interés público. La consulta manual de ese archivo resulta costosa cuando se necesita responder preguntas concretas, comparar coberturas o recuperar antecedentes.

Los modelos de lenguaje de gran escala (LLM) pueden sintetizar información, pero presentan dos limitaciones estructurales para este escenario:

1. **Conocimiento paramétrico desactualizado:** su entrenamiento tiene una fecha de corte y no incluye las noticias publicadas con posterioridad.
2. **Alucinación factual:** pueden generar afirmaciones plausibles pero no respaldadas por fuentes verificables.

La arquitectura RAG aborda ambos problemas al recuperar información externa en tiempo de ejecución y entregarla al modelo como contexto explícito. De este modo, la respuesta queda anclada a documentos concretos y puede auditarse a través de las fuentes recuperadas.

### 1.2 Problema

El proyecto debía resolver un flujo completo:

- extraer artículos de un sitio web real, con paginación y cambios de estructura;
- conservar metadatos útiles, en particular título y fecha de publicación;
- enviar los documentos a un backend que generara embeddings y los almacenara;
- permitir consultas en lenguaje natural sobre el corpus;
- devolver respuestas y fuentes;
- mantener una configuración reproducible y segura.

La primera versión del flujo presentaba inconsistencias: el scraping no recorría todas las páginas, la fuente de ingestión no siempre era la URL del artículo, el chunking se documentaba como si ocurriera en R cuando en realidad se ejecuta en el backend y el título provenía del enlace del listado en lugar del `<h1>` del artículo. Este informe documenta la versión corregida y centraliza el conocimiento disperso en un único documento.

### 1.3 Solución propuesta

La solución combina cuatro capas:

| Capa | Tecnología | Responsabilidad |
| :--- | :--- | :--- |
| Extracción | R + `rvest` + `httr2` | Recorrer el listado, descargar artículos, extraer título, fecha y cuerpo |
| Ingestión | Función edge `/ingest` | Fragmentar, generar embeddings y persistir en PostgreSQL |
| Almacenamiento y búsqueda | InsForge + PostgreSQL + pgvector | Guardar vectores y ejecutar búsqueda por similitud coseno |
| Generación | Función edge `/ask` + OpenRouter | Recuperar contexto, construir el prompt y generar la respuesta |

Adicionalmente, el repositorio incluye una interfaz web en React/Vite que permite subir archivos, ingestar documentos y conversar con el corpus. Los scripts de R constituyen el flujo principal de alimentación del corpus periodístico.

### 1.4 Alcance

El informe cubre:

- el scraper de Los Tiempos y su esquema de salida;
- el flujo de ingestión por lotes;
- las funciones edge `/ingest` y `/ask`;
- el esquema de base de datos y la función RPC;
- la configuración compartida entre R, frontend y backend;
- las pruebas realizadas y sus resultados;
- las limitaciones y recomendaciones.

Quedan fuera del alcance la evaluación sistemática de calidad de respuestas con métricas formales, la implementación de autenticación de usuarios finales, el entrenamiento o fine-tuning de modelos y la cobertura de otras secciones del diario distintas de **actualidad/pais**.

---

## 2. Objetivos

### 2.1 Objetivo general

Diseñar e implementar un sistema RAG que permita consultar en lenguaje natural un corpus de noticias de Los Tiempos, utilizando InsForge como backend, pgvector como almacén vectorial y scripts en R como mecanismo de extracción e ingestión.

### 2.2 Objetivos específicos

1. Extraer artículos de la sección **actualidad/pais** de Los Tiempos recorriendo todas las páginas disponibles.
2. Obtener, para cada artículo, el título desde el `<h1>`, la fecha desde `.date-publish` y el cuerpo desde las etiquetas `<p>`.
3. Incorporar título y fecha al texto enviado al backend, sin agregar columnas nuevas a la base de datos.
4. Enviar los documentos a `/ingest` en lotes compatibles con el límite del backend.
5. Garantizar que cada artículo use su propia URL como `source`, permitiendo el reemplazo correcto de chunks.
6. Implementar la recuperación semántica de los fragmentos más relevantes para una pregunta.
7. Generar respuestas fundamentadas exclusivamente en el contexto recuperado.
8. Centralizar la configuración en `.env` y documentar las variables necesarias.
9. Validar el flujo completo con pruebas controladas y verificar la persistencia en la base de datos.

---

## 3. Marco teórico

Este capítulo integra el marco teórico de RAG y los conceptos técnicos que sustentan la implementación. El objetivo es que el informe sea autosuficiente: no requiere consultar documentos externos para comprender las decisiones arquitectónicas.

### 3.1 Fundamentos de RAG: el triángulo de la generación aumentada por recuperación

La arquitectura **RAG** (*Retrieval-Augmented Generation*) nace para resolver dos limitaciones estructurales de los LLM: la falta de conocimiento sobre datos privados u operacionales y el fenómeno de la alucinación factual. Los LLM tradicionales generan respuestas a partir del conocimiento paramétrico adquirido durante el entrenamiento. RAG complementa ese conocimiento con información no paramétrica proveniente de bases de conocimiento externas, incorporada en tiempo de ejecución.

Formalmente, un sistema RAG se apoya en tres pilares:

| Pilar | Función | En el proyecto |
| :--- | :--- | :--- |
| **Retrieval** | Convierte la consulta en una representación matemática y busca los fragmentos con mayor similitud semántica. | `/ask` genera el embedding de la pregunta y ejecuta `match_documents`. |
| **Augmented** | Concatena los fragmentos recuperados con la consulta original para construir un contexto enriquecido. | El prompt de `/ask` inserta hasta cinco fragmentos con su fuente y número de chunk. |
| **Generation** | El LLM procesa el prompt contextualizado y sintetiza una respuesta fundamentada. | OpenRouter invoca `openai/gpt-4o-mini` con temperatura baja. |

De forma conceptual:

```text
respuesta = LLM(pregunta, top-k(fragmentos similares a la pregunta))
```

La calidad del resultado no depende únicamente del modelo generador. Depende de la cadena completa: calidad del scraping, estrategia de fragmentación, modelo de embeddings, índice vectorial, criterio de recuperación y diseño del prompt.

#### 3.1.1 Paradigmas de RAG

| Paradigma | Características | Estado en el proyecto |
| :--- | :--- | :--- |
| **Naive RAG** | Flujo lineal de indexación, recuperación y lectura. Sin reescritura de consulta ni reranking. | Es el paradigma base implementado. |
| **Advanced RAG** | Optimizaciones antes de la recuperación (expansión de consulta) y después (reranking, compresión de contexto). | No implementado; se propone como trabajo futuro. |
| **Modular RAG** | Módulos independientes de enrutamiento, memoria, búsqueda híbrida y adaptadores de tarea. | No implementado; la arquitectura actual es monolítica y simple. |

### 3.2 Fragmentación y representación vectorial de la información

#### 3.2.1 Chunking

El **chunking** consiste en dividir documentos extensos en fragmentos o bloques de texto más pequeños. La selección del tamaño es crítica:

| Tamaño del fragmento | Ventajas | Riesgos |
| :--- | :--- | :--- |
| **Pequeño** (p. ej., 256 tokens) | Mayor concentración semántica y similitud coseno elevada. | Puede truncar conceptos complejos o procedimientos de varios pasos. |
| **Óptimo** (p. ej., 512 tokens) | Equilibrio entre contexto y precisión para documentación técnica y noticias. | Requiere calibración según el corpus. |
| **Grande** (p. ej., 1024 tokens) | Menor tiempo de indexación y más contexto por fragmento. | Diluye la precisión del embedding al agrupar varios conceptos. |

En el proyecto, la fragmentación efectiva ocurre en la función edge `/ingest`, no en R. El backend usa:

- `MAX_WORDS = 375` palabras por chunk;
- `OVERLAP_WORDS = 60` palabras de solapamiento;
- un paso de `375 - 60 = 315` palabras;
- normalización previa de espacios en blanco.

El comentario del código estima aproximadamente 500 tokens por chunk y 80 tokens de solapamiento, usando una relación aproximada de 1,35 tokens por palabra. El solapamiento representa cerca del 16 % del tamaño del chunk.

#### 3.2.2 Overlap

El **overlap** o solapamiento es una ventana deslizante que comparte texto entre fragmentos consecutivos. Su objetivo es evitar que una oración o idea quede cortada de forma abrupta en un borde. En el proyecto, los últimos 60 tokens de un chunk se repiten al inicio del siguiente, preservando continuidad semántica.

#### 3.2.3 Embeddings

Un **embedding** es una representación numérica de un texto en un espacio vectorial multidimensional. Textos con significados similares quedan cerca en ese espacio. El **embedding model** es la red neuronal que transforma texto plano en vectores de punto flotante.

El proyecto utiliza `openai/text-embedding-3-small`, cuyas características principales son:

| Característica | Valor |
| :--- | :--- |
| Dimensiones por defecto | 1.536 |
| Reducción dimensional | 768, 512 o 256 dimensiones mediante truncamiento optimizado |
| Precisión MTEB | 62,3 % |
| Costo de referencia | USD 0,02 por millón de tokens |
| Ventana de entrada | Hasta 8.191 tokens por solicitud |
| Uso en el proyecto | Embeddings de chunks y de preguntas, con 1.536 dimensiones |

La similitud coseno entre dos vectores se calcula como:

```text
similitud = 1 - distancia_coseno
```

Para vectores normalizados, esta métrica es adecuada para comparar significado semántico.

### 3.3 Almacenamiento, indexación y métricas de similitud con pgvector e InsForge

#### 3.3.1 pgvector

**pgvector** es una extensión de código abierto para PostgreSQL que añade el tipo de datos `vector`. Permite almacenar embeddings junto con datos relacionales y realizar búsquedas de vecinos más cercanos (*Nearest Neighbor Search*).

Los operadores principales son:

| Operador | Métrica | Uso |
| :--- | :--- | :--- |
| `<=>` | Distancia coseno | Mide el ángulo entre vectores; es el operador usado en el proyecto. |
| `<->` | Distancia euclidiana / L2 | Mide la distancia en línea recta. |
| `<#>` | Producto interno negativo | Se usa para producto escalar. |

La similitud coseno se obtiene como `1 - (embedding <=> query_embedding)`.

#### 3.3.2 Índices HNSW

Para gestionar volúmenes escalables, pgvector permite índices aproximados como **HNSW** (*Hierarchical Navigable Small World*). HNSW construye grafos multicapa que permiten consultas vectoriales de baja latencia y alta tasa de acierto. El proyecto crea un índice HNSW con `vector_cosine_ops`.

#### 3.3.3 Score y funciones RPC

El **score** o puntuación de similitud cuantifica la relevancia de un fragmento respecto de la consulta. En PostgreSQL, las búsquedas se encapsulan en funciones de procedimiento remoto (RPC). El proyecto define `public.match_documents`, que recibe un embedding, un límite y un umbral, y devuelve los fragmentos ordenados por distancia coseno.

La función real del proyecto es:

```sql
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
```

`/ask` invoca esta función con `match_count = 5` y `match_threshold = 0`.

#### 3.3.4 InsForge

**InsForge** es una plataforma backend de código abierto orientada a aplicaciones con agentes de inteligencia artificial. Incluye PostgreSQL, activa pgvector por defecto, ofrece SDKs en TypeScript y Python, permite ejecutar migraciones, desplegar funciones edge y administrar secretos.

En el proyecto, InsForge cumple cuatro funciones:

1. alojar la base de datos PostgreSQL con pgvector;
2. ejecutar las funciones edge `/ingest` y `/ask`;
3. proporcionar el cliente administrador que usan las funciones para acceder a la tabla;
4. gestionar los secretos del backend, incluida la clave de OpenRouter.

### 3.4 Capas de middleware y enrutamiento: LLM Gateway y OpenRouter

#### 3.4.1 Model Gateway

Un **Model Gateway** o **LLM Gateway** es una capa de middleware entre la aplicación y los proveedores de modelos. Sus funciones principales son:

1. **Interfaz unificada:** normaliza las llamadas de distintos proveedores bajo un formato estándar, habitualmente compatible con OpenAI.
2. **Conmutación por error:** detecta caídas o errores 503 y redirige la solicitud a un modelo alternativo.
3. **Control de costos:** permite presupuestos por clave o equipo y reglas de enrutamiento por costo o latencia.
4. **Observabilidad:** centraliza métricas de latencia, conteo de tokens y registros de auditoría.

#### 3.4.2 OpenRouter

**OpenRouter** es una plataforma administrada de LLM Gateway que ofrece acceso a numerosos modelos y proveedores mediante un único punto de entrada. La integración se realiza ajustando `base_url` y la clave API:

```typescript
import OpenAI from 'openai';

const client = new OpenAI({
  baseURL: 'https://openrouter.ai/api/v1',
  apiKey: process.env.OPENROUTER_API_KEY,
});

const response = await client.chat.completions.create({
  model: 'openai/gpt-4o',
  messages: [{ role: 'user', content: 'Analiza este informe técnico.' }],
});
```

OpenRouter también ofrece acceso a modelos de embeddings como `openai/text-embedding-3-small`. En el proyecto, las funciones edge llaman directamente a la API compatible con OpenAI usando `OPENROUTER_BASE_URL` y `OPENROUTER_API_KEY`.

### 3.5 Computación en el borde: Edge Functions, Deno y CLI

#### 3.5.1 Edge Functions

Las **Edge Functions** son funciones serverless escritas en TypeScript que se ejecutan en nodos distribuidos cerca de los usuarios. En una arquitectura RAG asumen responsabilidades como:

- recibir consultas mediante endpoints HTTP;
- validar encabezados y tokens;
- invocar modelos de embeddings;
- ejecutar consultas RPC en PostgreSQL;
- orquestar la respuesta del LLM.

En el proyecto, `/ingest` y `/ask` son funciones edge desplegadas en InsForge. Ambas incluyen manejo de CORS, validación de método y respuestas JSON.

#### 3.5.2 Deno

**Deno** es un runtime moderno y seguro para JavaScript y TypeScript. Sus características principales son:

- soporte nativo de TypeScript, sin compilación intermedia;
- portabilidad y compatibilidad con WebAssembly;
- seguridad por defecto, con permisos explícitos para red, variables de entorno y sistema de archivos.

Las funciones edge del proyecto usan Deno y el SDK `npm:@insforge/sdk`.

#### 3.5.3 CLI

La **CLI** permite administrar el ciclo de vida de la infraestructura desde el entorno local:

- aplicar migraciones y activar pgvector;
- desplegar funciones edge;
- configurar secretos;
- ejecutar consultas de verificación.

En el proyecto se usa `@insforge/cli` para migraciones, despliegue y consultas SQL.

### 3.6 Matriz de integración de conceptos

La siguiente matriz relaciona los conceptos teóricos con la implementación concreta:

| Capa arquitectónica | Conceptos clave | Implementación en CHATBOTnoticias |
| :--- | :--- | :--- |
| **Paradigma RAG** | RAG, Retrieval, Augmented, Generation | Flujo completo de scraping, ingestión, recuperación y generación. |
| **Ingesta de datos** | Chunks, Overlap | `/ingest` divide en 375 palabras con 60 de solapamiento. |
| **Vectorización** | Embedding, Embedding Model, `text-embedding-3-small` | Embeddings de 1.536 dimensiones vía OpenRouter. |
| **Almacenamiento vectorial** | pgvector, Score, InsForge | Tabla `public.documents`, índice HNSW y RPC `match_documents`. |
| **Capa de inferencia** | LLM, Model Gateway, OpenRouter | `openai/gpt-4o-mini` con temperatura 0,1 y máximo 800 tokens. |
| **Ejecución y despliegue** | Edge Functions, Deno, CLI | `/ingest` y `/ask` desplegadas en InsForge. |

### 3.7 Síntesis del marco teórico

El marco teórico muestra que el éxito de un sistema RAG en producción no depende de un componente aislado, sino de la integración coherente de toda la cadena: una estrategia rigurosa de chunking y overlap, un modelo de embeddings adecuado, un almacenamiento vectorial eficiente, una recuperación con criterios de relevancia y una capa de inferencia resiliente. La implementación de CHATBOTnoticias adopta el paradigma Naive RAG con decisiones prácticas de ingeniería y deja abiertas mejoras propias de Advanced RAG y Modular RAG.

---

## 4. Arquitectura del sistema

### 4.1 Vista general

El sistema se organiza en cinco capas:

| Capa | Componentes | Responsabilidad |
| :--- | :--- | :--- |
| **Presentación** | Frontend React/Vite; consola R | Iniciar ingestión, formular preguntas y mostrar respuestas. |
| **Extracción** | `ScrappingLosTiempos.R` | Descargar y estructurar artículos. |
| **Orquestación** | `inicio.R`, `EnviarARAG.R` | Coordinar scraping, lotes, ingestión y consultas. |
| **Backend** | `/ingest`, `/ask` | Fragmentar, vectorizar, recuperar y generar. |
| **Datos e IA** | PostgreSQL, pgvector, OpenRouter | Persistir vectores y producir embeddings y respuestas. |

### 4.2 Diagrama de componentes

```mermaid
flowchart LR
    A[Los Tiempos<br/>actualidad/pais] --> B[ScrappingLosTiempos.R]
    B --> C[resultados<br/>titulo, fecha_publicacion,<br/>texto_completo, url]
    C --> D[inicio.R / EnviarARAG.R]
    D -->|POST /functions/ingest| E[Edge Function /ingest]
    E --> F[Chunking<br/>375 palabras / 60 overlap]
    F --> G[OpenRouter<br/>text-embedding-3-small]
    G --> H[(PostgreSQL + pgvector<br/>public.documents)]
    I[Frontend React] -->|POST /functions/ask| J[Edge Function /ask]
    K[R: hacer_pregunta_rag] -->|POST /functions/ask| J
    J --> L[Embedding de la pregunta]
    L --> M[RPC match_documents<br/>top 5]
    M --> H
    J --> N[OpenRouter<br/>gpt-4o-mini]
    N --> O[answer + sources]
```

### 4.3 Flujo de datos

#### 4.3.1 Flujo de ingestión

```mermaid
sequenceDiagram
    participant R as Script R
    participant S as Scraper
    participant I as /ingest
    participant O as OpenRouter
    participant DB as PostgreSQL

    R->>S: obtener_todas_las_paginas()
    S->>S: recorrer paginación y artículos
    S->>S: extraer h1, .date-publish y <p>
    S-->>R: resultados (titulo, fecha, texto, url)
    R->>R: filtrar vacíos y duplicados
    R->>R: dividir en lotes de 20
    R->>I: POST { documents: [{text, source}] }
    I->>I: chunkText(375, 60)
    I->>O: embeddings por lotes de 64
    O-->>I: vectores de 1536 dimensiones
    I->>DB: borrar chunks previos por source
    I->>DB: insertar nuevos chunks
    I-->>R: { ok, results, embedding_model }
```

#### 4.3.2 Flujo de consulta

```mermaid
sequenceDiagram
    participant U as Usuario
    participant A as /ask
    participant O as OpenRouter
    participant DB as PostgreSQL

    U->>A: POST { question }
    A->>O: embedding de la pregunta
    O-->>A: vector de 1536 dimensiones
    A->>DB: RPC match_documents(query_embedding, 5, 0)
    DB-->>A: chunks ordenados por similitud
    A->>A: construir contexto con fuente y chunk_index
    A->>O: chat.completions (gpt-4o-mini)
    O-->>A: respuesta
    A-->>U: { answer, sources, model }
```

### 4.4 Decisiones de diseño

| Decisión | Justificación |
| :--- | :--- |
| **Fragmentar en el backend** | Centraliza la lógica, permite cambiar el chunking sin modificar los clientes y evita duplicar reglas en R y en el frontend. |
| **Una fuente por artículo** | Permite reemplazar los chunks de un artículo sin afectar a los demás y facilita la trazabilidad de fuentes. |
| **`source` = URL del artículo** | La URL es un identificador natural, estable y visible para el usuario. |
| **Reemplazo por `source`** | Reingestar el mismo artículo elimina los chunks antiguos y evita duplicados. |
| **RLS sin políticas** | La tabla solo debe ser accedida por las funciones edge con clave administrativa; los clientes anon/authenticated no tienen permisos. |
| **Configuración en `.env`** | Evita hardcodear claves y unifica la configuración de R y del frontend. |
| **Metadatos dentro del texto** | Evita migraciones y mantiene título y fecha disponibles para el embedding y la generación. |

---

## 5. Implementación

### 5.1 Estructura del proyecto

```text
.
├── .env                        # Configuración compartida (no commitear)
├── .env.example                # Plantilla de variables
├── functions/
│   ├── ingest.ts               # Edge Function de ingestión
│   └── ask.ts                  # Edge Function de consulta
├── migrations/
│   └── 20261103192245_rag-documents.sql
├── src/
│   ├── App.tsx                 # Interfaz de chat e ingestión
│   ├── components/
│   └── lib/
│       ├── api.ts              # Cliente de /ingest y /ask
│       ├── conversations.ts    # Agrupación y persistencia local
│       └── files.ts            # Extracción de texto de archivos
├── WebScrappingR/
│   ├── inicio.R                # Punto de entrada: scraping + ingestión
│   ├── EnviarARAG.R            # Configuración, ingestión y consulta
│   ├── ScrappingLosTiempos.R   # Scraper de Los Tiempos
│   ├── EjWebScrapping.R        # Ejemplo básico de scraping
│   ├── EjWebCrawling.R         # Ejemplo básico de crawling
│   └── EjEnlacesLosTiempos.R   # Ejemplo de extracción de enlaces
├── package.json
└── README.md
```

### 5.2 Scraper de Los Tiempos

#### 5.2.1 Paginación

El scraper comienza en:

```text
https://www.lostiempos.com/actualidad/pais?page=0
```

Luego:

1. lee `.pager-current` para detectar el total de páginas, por ejemplo `1 de 36`;
2. extrae los artículos de la página;
3. obtiene la siguiente URL desde `.pager-next a`;
4. resuelve URLs relativas contra el dominio;
5. detecta bucles mediante un conjunto de URLs visitadas;
6. respeta el límite `max_paginas` y la pausa entre páginas.

El total de páginas se detecta dinámicamente, de modo que el scraper se adapta si el diario agrega o quita páginas.

#### 5.2.2 Extracción de artículos

Para cada enlace de artículo:

- se filtran enlaces vacíos, anclas y enlaces que no contienen `/actualidad/`;
- se descartan textos de enlace de menos de 40 caracteres;
- se deduplican los `href`;
- se descarga el artículo una sola vez con `leer_html_con_reintentos`;
- se extrae el título con `h1`;
- se extrae la fecha con `.date-publish`;
- se extraen todos los `<p>`;
- se unen los párrafos con saltos de línea;
- se antepone un encabezado con título y fecha.

La estructura del texto resultante es:

```text
Título: <h1 del artículo>
Fecha de publicación: DD/MM/AAAA HH:MM

<cuerpo del artículo>
```

Ejemplo real verificado:

```text
Título: Saucedo asegura que “jamás” se “involucró en narcotráfico”
Fecha de publicación: 15/11/2026 10:21

Diez días después de su declaratoria de “autoexilio”...
```

#### 5.2.3 Normalización de la fecha

El bloque HTML de origen tiene una forma similar a:

```html
<div class="date-publish">
  Publicado el 15/11/2026 a las 11h36
</div>
```

La función `extraer_fecha_publicacion()` aplica una expresión regular y normaliza el valor a:

```text
15/11/2026 11:36
```

Si el texto no coincide con el patrón, se conserva el texto limpio sin el prefijo `Publicado el`. Si no existe el nodo, se devuelve `NA` y se omite la línea de fecha.

#### 5.2.4 Esquema de `resultados`

| Columna | Tipo | Descripción |
| :--- | :--- | :--- |
| `titulo` | character | Título del `<h1>`; si falta, usa el texto del enlace; si tampoco existe, `"Sin titulo"`. |
| `fecha_publicacion` | character | Fecha normalizada `DD/MM/AAAA HH:MM` o `NA`. |
| `texto_completo` | character | Encabezado con título y fecha, más el cuerpo. |
| `url` | character | URL absoluta del artículo; se usa como `source` en `/ingest`. |

#### 5.2.5 Funciones principales

| Función | Responsabilidad |
| :--- | :--- |
| `leer_html_con_reintentos(url)` | Descarga HTML con hasta tres intentos y pausa entre fallos. |
| `limpiar_espacios(texto)` | Normaliza espacios, tabs y saltos de línea. |
| `extraer_titulo(pagina)` | Extrae el `<h1>` y aplica fallback. |
| `extraer_fecha_publicacion(pagina)` | Lee `.date-publish` y normaliza la fecha. |
| `obtener_enlaces_de_html(pagina)` | Extrae texto y `href` de todos los `<a>`. |
| `obtener_enlaces(url)` | Descarga una página y extrae sus enlaces. |
| `limpiar_enlaces(df, min_caracteres)` | Filtra enlaces vacíos, anclas y textos cortos. |
| `obtener_parrafos_de_html(pagina)` | Extrae los `<p>` de una página ya descargada. |
| `obtener_parrafos(url)` | Descarga y extrae párrafos. |
| `unir_parrafos(df, separador)` | Une párrafos válidos. |
| `obtener_detalle_articulo(url, fallback)` | Descarga una vez y devuelve título, fecha y texto completo. |
| `obtener_articulos_de_html(pagina)` | Recorre los enlaces de una página de listado. |
| `obtener_articulos_pagina(url)` | Descarga una página de listado y devuelve sus artículos. |
| `obtener_total_paginas(pagina)` | Parsea el paginador `1 de N`. |
| `obtener_siguiente_url(pagina, url_actual)` | Obtiene y resuelve la URL siguiente. |
| `obtener_todas_las_paginas(url_base, ...)` | Recorre todas las páginas y acumula resultados. |

#### 5.2.6 Código R del scraper

A continuación se documenta el código R que implementa el scraper. Los bloques reproducen la lógica de `WebScrappingR/ScrappingLosTiempos.R` y pueden usarse como referencia para mantenimiento o para reutilizar funciones en otros medios.

##### 5.2.6.1 Dependencias y carga

```r
# WebScrappingR/ScrappingLosTiempos.R

# Instalación inicial (ejecutar una sola vez)
# install.packages(c("rvest", "dplyr"))

library(rvest)   # lectura y extracción de HTML
library(dplyr)   # manipulación de datos

url_base <- "https://www.lostiempos.com/actualidad/pais"
```

##### 5.2.6.2 Descarga con reintentos

```r
leer_html_con_reintentos <- function(url, intentos = 3, pausa_segundos = 2) {
  ultimo_error <- NULL

  for (intento in seq_len(intentos)) {
    resultado <- tryCatch(
      read_html(url),
      error = function(e) {
        ultimo_error <<- conditionMessage(e)
        NULL
      }
    )

    if (!is.null(resultado)) return(resultado)
    if (intento < intentos) Sys.sleep(pausa_segundos)
  }

  stop(
    "No se pudo leer ", url,
    " despues de ", intentos, " intentos: ", ultimo_error
  )
}
```

Esta función evita que un fallo transitorio de red aborte todo el scraping. El parámetro `intentos` controla cuántas veces se reintenta y `pausa_segundos` define la espera entre intentos.

##### 5.2.6.3 Limpieza y extracción de metadatos

```r
limpiar_espacios <- function(texto) {
  if (length(texto) == 0 || is.na(texto)) return(NA_character_)

  texto <- gsub("\\h+", " ", texto, perl = TRUE)
  trimws(texto)
}

extraer_titulo <- function(pagina, titulo_fallback = NA_character_) {
  titulo <- pagina %>%
    html_element("h1") %>%
    html_text(trim = TRUE) %>%
    limpiar_espacios()

  if (is.na(titulo) || !nzchar(titulo)) {
    titulo <- limpiar_espacios(titulo_fallback)
  }

  if (is.na(titulo) || !nzchar(titulo)) {
    titulo <- "Sin titulo"
  }

  titulo
}

extraer_fecha_publicacion <- function(pagina) {
  texto <- pagina %>%
    html_element(".date-publish") %>%
    html_text(trim = TRUE) %>%
    limpiar_espacios()

  if (is.na(texto) || !nzchar(texto)) return(NA_character_)

  coincidencia <- regmatches(
    texto,
    regexec(
      "Publicado el\\s+([0-9]{2}/[0-9]{2}/[0-9]{4})\\s+a las\\s+([0-9]{1,2})\\s*[h:]\\s*([0-9]{2})",
      texto
    )
  )[[1]]

  if (length(coincidencia) >= 4) {
    return(paste0(coincidencia[2], " ", coincidencia[3], ":", coincidencia[4]))
  }

  # Fallback: conservar el texto limpio sin el prefijo "Publicado el"
  sub("^Publicado el\\s+", "", texto, ignore.case = TRUE)
}
```

La expresión regular acepta tanto `11h36` como `11:36` y normaliza el resultado a `DD/MM/AAAA HH:MM`. Si el título no existe en el `<h1>`, se usa el texto del enlace del listado; si tampoco hay texto, se usa `"Sin titulo"`.

##### 5.2.6.4 Extracción de enlaces y párrafos

```r
obtener_enlaces_de_html <- function(pagina) {
  enlaces <- pagina %>%
    html_elements("a") %>%
    html_attr("href")

  textos <- pagina %>%
    html_elements("a") %>%
    html_text()

  data.frame(
    texto = textos,
    href  = enlaces,
    stringsAsFactors = FALSE
  )
}

obtener_enlaces <- function(url) {
  obtener_enlaces_de_html(leer_html_con_reintentos(url))
}

limpiar_enlaces <- function(df, min_caracteres = 40) {
  df_limpio <- df %>%
    filter(!is.na(texto) & texto != "" & !is.na(href) & href != "")

  df_limpio <- df_limpio %>%
    filter(!grepl("^#", href))

  df_filtrado <- df_limpio %>%
    filter(nchar(texto) > min_caracteres)

  return(df_filtrado)
}

obtener_parrafos_de_html <- function(pagina) {
  parrafos <- pagina %>%
    html_elements("p") %>%
    html_text()

  data.frame(
    parrafo = parrafos,
    stringsAsFactors = FALSE
  )
}

obtener_parrafos <- function(url) {
  obtener_parrafos_de_html(leer_html_con_reintentos(url))
}

unir_parrafos <- function(df_parrafos, separador = "\n") {
  parrafos_validos <- df_parrafos %>%
    filter(!is.na(parrafo) & parrafo != "")

  texto_unido <- paste(parrafos_validos$parrafo, collapse = separador)

  return(texto_unido)
}
```

##### 5.2.6.5 Detalle de un artículo con título y fecha

```r
obtener_detalle_articulo <- function(url, titulo_fallback = NA_character_) {
  pagina <- leer_html_con_reintentos(url)

  titulo <- extraer_titulo(pagina, titulo_fallback)
  fecha_publicacion <- extraer_fecha_publicacion(pagina)
  cuerpo <- unir_parrafos(obtener_parrafos_de_html(pagina))

  encabezado <- paste0("Título: ", titulo)
  if (!is.na(fecha_publicacion) && nzchar(fecha_publicacion)) {
    encabezado <- c(
      encabezado,
      paste0("Fecha de publicación: ", fecha_publicacion)
    )
  }

  list(
    titulo = titulo,
    fecha_publicacion = fecha_publicacion,
    texto_completo = paste(c(encabezado, "", cuerpo), collapse = "\n")
  )
}
```

Ejemplo de uso directo:

```r
detalle <- obtener_detalle_articulo(
  "https://www.lostiempos.com/actualidad/pais/20261115/super-nino-pone-prueba-capacidad-reaccion-bolivia",
  "Título de respaldo"
)

cat("Título:", detalle$titulo, "\n")
cat("Fecha:", detalle$fecha_publicacion, "\n")
cat(substr(detalle$texto_completo, 1, 500), "\n")
```

##### 5.2.6.6 Recorrido de una página de listado

```r
obtener_articulos_de_html <- function(pagina) {
  enlaces_df <- obtener_enlaces_de_html(pagina)

  enlaces_articulos <- enlaces_df %>%
    filter(!is.na(href) & href != "" & !grepl("^#", href)) %>%
    filter(grepl("/actualidad/", href))

  enlaces_articulos <- limpiar_enlaces(enlaces_articulos)
  enlaces_articulos <- enlaces_articulos %>%
    distinct(href, .keep_all = TRUE)

  resultados <- data.frame(
    titulo = character(),
    fecha_publicacion = character(),
    texto_completo = character(),
    url = character(),
    stringsAsFactors = FALSE
  )

  for (i in seq_len(nrow(enlaces_articulos))) {
    href <- enlaces_articulos$href[i]

    if (grepl("^/", href)) {
      url_articulo <- paste0("https://www.lostiempos.com", href)
    } else {
      url_articulo <- href
    }

    titulo_enlace <- enlaces_articulos$texto[i]

    detalle <- tryCatch(
      obtener_detalle_articulo(url_articulo, titulo_enlace),
      error = function(e) {
        warning(
          "No se pudo procesar ", url_articulo, ": ",
          conditionMessage(e),
          call. = FALSE
        )
        NULL
      }
    )

    if (is.null(detalle)) next

    resultados <- rbind(resultados, data.frame(
      titulo = detalle$titulo,
      fecha_publicacion = detalle$fecha_publicacion,
      texto_completo = detalle$texto_completo,
      url = url_articulo,
      stringsAsFactors = FALSE
    ))

    cat(
      "Procesado:", i, "de", nrow(enlaces_articulos), "-",
      substr(detalle$titulo, 1, 60),
      if (!is.na(detalle$fecha_publicacion)) {
        paste0(" [", detalle$fecha_publicacion, "]")
      } else {
        ""
      },
      "\n"
    )
  }

  return(resultados)
}

obtener_articulos_pagina <- function(url_listado) {
  obtener_articulos_de_html(leer_html_con_reintentos(url_listado))
}
```

##### 5.2.6.7 Paginación dinámica

```r
obtener_total_paginas <- function(pagina) {
  actual <- pagina %>%
    html_element(".pager-current") %>%
    html_text(trim = TRUE)

  if (length(actual) == 0 || is.na(actual) || !nzchar(actual)) {
    return(NA_integer_)
  }

  coincidencia <- regmatches(
    actual,
    regexec("([0-9]+)\\s+de\\s+([0-9]+)", actual)
  )[[1]]

  if (length(coincidencia) < 3) return(NA_integer_)

  as.integer(coincidencia[3])
}

obtener_siguiente_url <- function(pagina, url_actual) {
  nodo <- pagina %>% html_element(".pager-next a")
  if (length(nodo) == 0) return(NA_character_)

  href <- html_attr(nodo, "href")
  if (length(href) == 0 || is.na(href) || !nzchar(href)) {
    return(NA_character_)
  }

  if (grepl("^https?://", href)) return(href)
  if (grepl("^/", href)) {
    return(paste0("https://www.lostiempos.com", href))
  }

  base <- sub("\\?.*$", "", url_actual)
  base <- sub("/[^/]*$", "/", base)
  paste0(base, href)
}
```

##### 5.2.6.8 Recorrido completo con control de bucles

```r
obtener_todas_las_paginas <- function(url_base,
                                      max_paginas = Inf,
                                      pausa_segundos = 0.2) {
  url_base <- sub("\\?.*$", "", url_base)
  url_actual <- paste0(url_base, "?page=0")

  resultados <- data.frame(
    titulo = character(),
    fecha_publicacion = character(),
    texto_completo = character(),
    url = character(),
    stringsAsFactors = FALSE
  )

  visitadas <- character()
  total_paginas <- NA_integer_
  numero_pagina <- 1

  repeat {
    if (url_actual %in% visitadas) {
      warning(
        "Se detecto un bucle en la paginacion; se detiene el recorrido.",
        call. = FALSE
      )
      break
    }

    if (!is.na(max_paginas) &&
        is.finite(max_paginas) &&
        numero_pagina > max_paginas) {
      message("Limite de paginas alcanzado (", max_paginas, ").")
      break
    }

    visitadas <- c(visitadas, url_actual)
    message(
      "Pagina ", numero_pagina,
      if (!is.na(total_paginas)) paste0(" de ", total_paginas) else "",
      ": ", url_actual
    )

    pagina <- tryCatch(
      leer_html_con_reintentos(url_actual),
      error = function(e) {
        warning(
          "No se pudo leer la pagina ", url_actual, ": ",
          conditionMessage(e),
          call. = FALSE
        )
        NULL
      }
    )
    if (is.null(pagina)) break

    if (is.na(total_paginas)) {
      total_paginas <- obtener_total_paginas(pagina)
    }

    articulos_pagina <- tryCatch(
      obtener_articulos_de_html(pagina),
      error = function(e) {
        warning(
          "No se pudieron extraer articulos de ", url_actual, ": ",
          conditionMessage(e),
          call. = FALSE
        )
        NULL
      }
    )

    if (!is.null(articulos_pagina)) {
      resultados <- bind_rows(resultados, articulos_pagina)
      resultados <- resultados %>%
        filter(!is.na(url) & nzchar(url)) %>%
        distinct(url, .keep_all = TRUE)
    }

    siguiente <- obtener_siguiente_url(pagina, url_actual)
    if (is.na(siguiente)) break

    url_actual <- siguiente
    numero_pagina <- numero_pagina + 1

    if (pausa_segundos > 0) Sys.sleep(pausa_segundos)
  }

  rownames(resultados) <- NULL
  resultados
}
```

Ejemplo de uso para una sola página:

```r
resultados <- obtener_todas_las_paginas(
  url_base,
  max_paginas = 1,
  pausa_segundos = 0
)

cat("Artículos obtenidos:", nrow(resultados), "\n")
print(head(resultados[, c("titulo", "fecha_publicacion", "url")], 5))
```

#### 5.2.7 Estado actual de `inicio.R`

`inicio.R` es el punto de entrada recomendado. Ubica el directorio del script, carga `EnviarARAG.R` y `ScrappingLosTiempos.R`, ejecuta el scraping, prepara los documentos y los envía en lotes de 20.

**Importante:** en la versión actual del repositorio, `inicio.R` fija valores de prueba al inicio del archivo:

```r
RAG_MAX_PAGINAS=2
RAG_MAX_ARTICULOS=30
RAG_PAUSA_SEGUNDOS=0.2
```

Estos valores limitan el recorrido a dos páginas y la ingestión a treinta artículos. Para un recorrido completo deben ajustarse manualmente. `EnviarARAG.R`, en cambio, sí lee `RAG_MAX_PAGINAS`, `RAG_MAX_ARTICULOS` y `RAG_PAUSA_SEGUNDOS` desde el entorno cuando se ejecuta directamente. Esta diferencia se registra como limitación y mejora pendiente.

### 5.3 Ingestión desde R

`EnviarARAG.R` contiene la configuración y las funciones de comunicación con el backend.

#### 5.3.1 Carga de configuración

`cargar_config()` busca `.env` en dos ubicaciones:

- si se ejecuta desde la raíz: `.env` y `WebScrappingR/.env`;
- si se ejecuta desde `WebScrappingR/`: `../.env` y `.env`.

El archivo de la raíz tiene prioridad. Las variables ya definidas en el entorno no se sobrescriben. Si falta `INSFORGE_URL` o `INSFORGE_ANON_KEY`, el script se detiene con un error explícito.

```r
# EnviarARAG.R
library(httr2)
library(rvest)
library(dplyr)
library(jsonlite)
library(stringr)
library(readr)

localizar_archivo <- function(nombre) {
  candidatos <- c(nombre, file.path("WebScrappingR", nombre))
  encontrado <- candidatos[file.exists(candidatos)][1]

  if (is.na(encontrado)) {
    stop(
      "No se encontró ", nombre,
      ". Ejecutá el script desde la raíz del proyecto o desde WebScrappingR/."
    )
  }

  encontrado
}

cargar_config <- function() {
  # El .env de la raíz tiene prioridad; WebScrappingR/.env queda como fallback.
  if (file.exists(file.path("WebScrappingR", "EnviarARAG.R"))) {
    # Ejecutando desde la raíz del proyecto
    archivos_env <- c(".env", file.path("WebScrappingR", ".env"))
  } else {
    # Ejecutando desde WebScrappingR/ (por ejemplo, en RStudio)
    archivos_env <- c(file.path("..", ".env"), ".env")
  }

  archivos_env <- unique(archivos_env)

  for (env_file in archivos_env[file.exists(archivos_env)]) {
    lineas <- read_lines(env_file, skip_empty = TRUE)

    for (linea in lineas) {
      linea <- str_trim(linea)
      if (startsWith(linea, "#") || !str_detect(linea, "=")) next

      partes <- str_split(linea, "=", n = 2, simplify = TRUE)[1, ]
      clave <- str_trim(partes[1])
      valor <- str_trim(partes[2])
      valor <- gsub('^"|"$', "", valor)

      if (Sys.getenv(clave) == "") {
        do.call(Sys.setenv, setNames(list(valor), clave))
      }
    }
  }

  config <- list(
    insforge_url = Sys.getenv("INSFORGE_URL"),
    insforge_anon_key = Sys.getenv("INSFORGE_ANON_KEY")
  )

  faltantes <- names(config)[!nzchar(config)]
  if (length(faltantes) > 0) {
    stop(
      "Faltan variables de entorno obligatorias: ",
      paste(faltantes, collapse = ", "),
      "\nDefiní INSFORGE_URL y INSFORGE_ANON_KEY (en .env o entorno)."
    )
  }

  message("Config cargada: URL=", config$insforge_url)
  invisible(config)
}

config <- cargar_config()
```

El objeto `config` queda disponible para el resto del script. Al hacer `source("EnviarARAG.R")`, la configuración se carga inmediatamente; por eso el archivo `.env` debe existir antes de ejecutar cualquier función de ingestión o consulta.

#### 5.3.2 Construcción de URLs

La URL base de funciones se obtiene de:

```text
INSFORGE_FUNCTIONS_BASE_URL
```

Si no está definida, se usa:

```text
${INSFORGE_URL}/functions
```

Luego se construyen candidatos para `/ingest` y `/ask`. Las variables `INSFORGE_INGEST_URL` e `INSFORGE_ASK_URL` permiten sobrescribir los endpoints. La función intenta los candidatos en orden y registra el último error si todos fallan.

```r
functions_base <- Sys.getenv("INSFORGE_FUNCTIONS_BASE_URL")
if (!nzchar(functions_base)) {
  functions_base <- paste0(sub("/+$", "", config$insforge_url), "/functions")
}
functions_base <- sub("/+$", "", functions_base)

ingest_url_candidates <- unique(c(
  Sys.getenv("INSFORGE_INGEST_URL"),
  paste0(functions_base, "/ingest")
))
ingest_url_candidates <- ingest_url_candidates[nzchar(ingest_url_candidates)]

ask_url_candidates <- unique(c(
  Sys.getenv("INSFORGE_ASK_URL"),
  paste0(functions_base, "/ask")
))
ask_url_candidates <- ask_url_candidates[nzchar(ask_url_candidates)]

cat("Endpoints de ingestión:\n")
print(ingest_url_candidates)
cat("Endpoints de consulta:\n")
print(ask_url_candidates)
```

La lista de candidatos permite migrar de un endpoint a otro sin cambiar el código. Si el primero falla, se prueba el siguiente.

#### 5.3.3 Autenticación

Si `INSFORGE_ANON_KEY` está definida y no es el placeholder, se agrega:

```http
Authorization: Bearer <anon_key>
```

Si no está configurada, se emite una advertencia. Las funciones edge usan su propia clave administrativa para acceder a la base de datos; la clave anon solo autentica la llamada al endpoint.

```r
headers_base <- list(
  `Content-Type` = "application/json"
)

if (nzchar(config$insforge_anon_key) &&
    config$insforge_anon_key != "TU_ANON_KEY_AQUI") {
  headers_base$Authorization <- paste("Bearer", config$insforge_anon_key)
} else {
  warning(
    "INSFORGE_ANON_KEY no esta configurada (todavia es el placeholder). ",
    "Las funciones pueden rechazar la peticion."
  )
}
```

#### 5.3.4 Ingestión por lotes

`ingestar_documentos(documentos)` espera un `data.frame` con columnas `text` y `source`. Construye:

```json
{
  "documents": [
    {
      "text": "Título: ...\nFecha de publicación: ...\n\n...",
      "source": "https://www.lostiempos.com/actualidad/pais/..."
    }
  ]
}
```

El backend acepta como máximo 20 documentos por solicitud. Por eso `inicio.R` y la ejecución directa de `EnviarARAG.R` dividen en lotes de 20.

La respuesta se inspecciona para separar documentos exitosos y fallidos. Si hay fallos, se emite una advertencia por cada uno.

```r
`%||%` <- function(a, b) {
  if (!is.null(a) && length(a) > 0 && !all(is.na(a))) a else b
}

ingestar_documentos <- function(documentos,
                                urls_ingest = ingest_url_candidates,
                                headers = headers_base) {
  if (length(documentos) == 0) {
    warning("No hay documentos para ingestar.")
    return(invisible(NULL))
  }

  # documentos es un data.frame con columnas: text y source
  docs_list <- lapply(seq_len(nrow(documentos)), function(i) {
    list(
      text = documentos$text[[i]],
      source = documentos$source[[i]]
    )
  })

  cuerpo <- list(documents = docs_list)
  ultimo_error <- NULL

  for (url_ingest in urls_ingest) {
    message("Probando URL: ", url_ingest)

    resp <- tryCatch({
      req <- request(url_ingest) %>%
        req_method("POST") %>%
        req_headers(!!!headers) %>%
        req_body_json(cuerpo) %>%
        req_timeout(120)
      req_perform(req)
    }, error = function(e) {
      ultimo_error <<- conditionMessage(e)
      NULL
    })

    if (is.null(resp)) next

    if (resp_status(resp) >= 400) {
      cuerpo_error <- tryCatch(
        resp_body_string(resp),
        error = function(e) "<no se pudo leer el body>"
      )
      ultimo_error <<- paste("HTTP", resp_status(resp), ":", cuerpo_error)
      message("URL fallo (", resp_status(resp), "): ", cuerpo_error)
      next
    }

    resultado <- resp_body_json(resp)
    exitos <- Filter(function(r) isTRUE(r$ok), resultado$results)
    fallidos <- Filter(function(r) !isTRUE(r$ok), resultado$results)

    message(
      "Ingesta completada en ", url_ingest, ": ",
      length(exitos), " documento(s) OK, ",
      length(fallidos), " con error."
    )

    if (length(fallidos) > 0) {
      for (fallido in fallidos) {
        warning(
          "No se pudo indexar ", fallido$source, ": ",
          fallido$error %||% "error desconocido",
          call. = FALSE
        )
      }
    }

    return(invisible(resultado))
  }

  stop("Todos los URLs de /ingest fallaron. Ultimo error: ", ultimo_error)
}
```

Ejemplo de ingestión de un único documento:

```r
documento <- data.frame(
  text = detalle$texto_completo,
  source = "https://www.lostiempos.com/actualidad/pais/20261115/super-nino-pone-prueba-capacidad-reaccion-bolivia",
  stringsAsFactors = FALSE
)

respuesta_ingest <- ingestar_documentos(documento)
str(respuesta_ingest)
```

#### 5.3.5 `dividir_en_chunks()`: utilidad legada

`EnviarARAG.R` define `dividir_en_chunks(texto, tamano = 800, solapamiento = 150)`, que divide por caracteres. **Esta función no se usa en el flujo principal.** La fragmentación efectiva ocurre en `/ingest`, que divide por palabras con `MAX_WORDS = 375` y `OVERLAP_WORDS = 60`.

La función se conserva como utilidad, pero puede inducir a error si se interpreta como parte de la arquitectura. Se recomienda eliminarla o marcarla explícitamente como obsoleta.

```r
# Utilidad legada: divide por caracteres, NO se usa en el flujo principal.
dividir_en_chunks <- function(texto, tamano = 800, solapamiento = 150) {
  if (str_length(texto) == 0) return(character(0))

  chunks <- character()
  inicio <- 1
  largo <- str_length(texto)

  while (inicio <= largo) {
    fin <- min(inicio + tamano - 1, largo)
    chunk <- str_sub(texto, inicio, fin)
    chunks <- c(chunks, chunk)

    if (fin >= largo) break

    inicio <- fin - solapamiento + 1
    if (inicio < 1) inicio <- 1
  }

  chunks
}

# Ejemplo: inspeccionar cuántos fragmentos generaría (solo demostrativo)
# length(dividir_en_chunks(detalle$texto_completo))
```

#### 5.3.6 Consulta RAG desde R

`hacer_pregunta_rag(pregunta)` envía:

```json
{ "question": "¿Cuáles son las noticias principales del país?" }
```

y devuelve la respuesta del backend. La ejecución directa de `EnviarARAG.R` incluye, al final, una consulta de ejemplo e imprime respuesta y fuentes. `inicio.R` **no** realiza esa consulta: solo scrapea e ingesta.

```r
hacer_pregunta_rag <- function(pregunta,
                               urls_ask = ask_url_candidates,
                               headers = headers_base) {
  cuerpo <- list(question = pregunta)
  ultimo_error <- NULL

  for (url_ask in urls_ask) {
    message("Probando URL: ", url_ask)

    resp <- tryCatch({
      req <- request(url_ask) %>%
        req_method("POST") %>%
        req_headers(!!!headers) %>%
        req_body_json(cuerpo) %>%
        req_timeout(120)
      req_perform(req)
    }, error = function(e) {
      ultimo_error <<- conditionMessage(e)
      NULL
    })

    if (is.null(resp)) next

    if (resp_status(resp) >= 400) {
      cuerpo_error <- tryCatch(
        resp_body_string(resp),
        error = function(e) "<no se pudo leer el body>"
      )
      ultimo_error <<- paste("HTTP", resp_status(resp), ":", cuerpo_error)
      message("URL fallo (", resp_status(resp), "): ", cuerpo_error)
      next
    }

    return(resp_body_json(resp))
  }

  stop("Todos los URLs de /ask fallaron. Ultimo error: ", ultimo_error)
}

# Ejemplo de consulta y salida formateada
respuesta <- hacer_pregunta_rag(
  "¿Cuáles son las noticias principales del país?"
)

cat("\n--- Respuesta RAG ---\n")
cat(respuesta$answer, "\n")

cat("\n--- Fuentes ---\n")
if (!is.null(respuesta$sources) && length(respuesta$sources) > 0) {
  for (s in respuesta$sources) {
    cat(
      "- [", round(s$similarity, 3), "] ",
      s$source,
      " (chunk ", s$chunk_index, "): ",
      substr(s$content, 1, 200),
      "...\n",
      sep = ""
    )
  }
} else {
  cat("(sin fuentes)\n")
}
```

### 5.4 Función edge `/ingest`

#### 5.4.1 Contrato

| Elemento | Valor |
| :--- | :--- |
| Método | `POST` |
| Ruta | `/functions/ingest` |
| Formatos aceptados | Un documento `{text, source}` o `{documents: [...]}` |
| Máximo de documentos | 20 |
| Máximo de caracteres por documento | 100.000 |
| `source` máximo | 240 caracteres |
| `replace` | `true` por defecto |

#### 5.4.2 Fragmentación

El algoritmo normaliza espacios y divide por palabras:

```ts
const words = text.replace(/\s+/g, ' ').trim().split(' ').filter(Boolean);
const step = MAX_WORDS - OVERLAP_WORDS;

for (let start = 0; start < words.length; start += step) {
  const chunk = words.slice(start, start + MAX_WORDS).join(' ');
  if (chunk) chunks.push(chunk);
  if (start + MAX_WORDS >= words.length) break;
}
```

Con `MAX_WORDS = 375` y `OVERLAP_WORDS = 60`, cada chunk comparte 60 palabras con el siguiente.

#### 5.4.3 Embeddings

Los chunks de todos los documentos se aplanan y se envían a OpenRouter en lotes de 64:

```text
model: openai/text-embedding-3-small
encoding_format: float
```

El backend verifica que la cantidad de embeddings recibidos coincida con la cantidad de entradas.

#### 5.4.4 Persistencia y reemplazo

Por defecto, cada documento tiene `replace = true`. Antes de insertar, el backend:

1. obtiene las fuentes únicas que deben reemplazarse;
2. elimina todos los chunks existentes con ese `source`;
3. inserta los nuevos chunks con `chunk_index` consecutivo.

Esto evita duplicados al reingestar el mismo artículo. La operación no está envuelta en una transacción explícita: si la inserción falla después del borrado, el artículo puede quedar sin chunks hasta una nueva ejecución.

#### 5.4.5 Respuesta

Ejemplo:

```json
{
  "ok": true,
  "embedding_model": "openai/text-embedding-3-small",
  "results": [
    {
      "source": "https://www.lostiempos.com/actualidad/pais/...",
      "ok": true,
      "chunks": 4,
      "inserted": 4,
      "replaced": true
    }
  ]
}
```

Si algún documento falla, `ok` es `false` y el resultado fallido incluye `error`.

### 5.5 Función edge `/ask`

#### 5.5.1 Contrato

| Elemento | Valor |
| :--- | :--- |
| Método | `POST` |
| Ruta | `/functions/ask` |
| Body | `{ "question": "..." }` |
| Pregunta vacía | Error 400 |
| Longitud máxima | 2.000 caracteres |
| Recuperación | Top 5, umbral 0 |
| Modelo de chat | `openai/gpt-4o-mini` por defecto |
| Temperatura | 0,1 |
| Máximo de tokens | 800 |

#### 5.5.2 Recuperación

1. Genera el embedding de la pregunta con `text-embedding-3-small`.
2. Crea un cliente administrativo de InsForge.
3. Ejecuta `match_documents` con `match_count = 5` y `match_threshold = 0`.
4. Si no hay resultados, devuelve exactamente:

```text
no tengo esa información en mis documentos
```

#### 5.5.3 Construcción del contexto

Cada fragmento se etiqueta con su número, fuente y `chunk_index`:

```text
[Fragmento 1] Fuente: https://... (chunk 0)
<contenido>

[Fragmento 2] Fuente: https://... (chunk 1)
<contenido>
```

#### 5.5.4 Prompt del sistema

El prompt establece reglas estrictas:

1. responder solo con información presente en el contexto;
2. no inventar datos, cifras, nombres ni fechas;
3. si la respuesta no está en el contexto, responder exactamente con la frase de fallback;
4. responder en español, de forma clara y breve;
5. no mencionar los fragmentos ni el contexto de forma técnica.

#### 5.5.5 Respuesta

```json
{
  "answer": "...",
  "sources": [
    {
      "id": 123,
      "source": "https://www.lostiempos.com/actualidad/pais/...",
      "chunk_index": 0,
      "similarity": 0.82,
      "content": "..."
    }
  ],
  "model": "openai/gpt-4o-mini"
}
```

### 5.6 Base de datos

#### 5.6.1 Tabla `public.documents`

| Columna | Tipo | Restricciones |
| :--- | :--- | :--- |
| `id` | `BIGSERIAL` | Clave primaria |
| `content` | `TEXT` | Not null |
| `source` | `TEXT` | Not null |
| `chunk_index` | `INTEGER` | Not null, default 0 |
| `embedding` | `vector(1536)` | Not null |
| `embedding_model` | `TEXT` | Not null, default `openai/text-embedding-3-small` |
| `created_at` | `TIMESTAMPTZ` | Not null, default `NOW()` |

#### 5.6.2 Índices

- `documents_source_idx` sobre `source`;
- `documents_source_chunk_idx` sobre `(source, chunk_index)`;
- `documents_embedding_hnsw_idx` con `hnsw (embedding vector_cosine_ops)`.

#### 5.6.3 Seguridad

La tabla tiene RLS habilitado y no define políticas. Además, se revocan todos los permisos para `anon` y `authenticated`:

```sql
ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.documents FROM anon, authenticated;
```

La función `match_documents` también revoca permisos para `anon` y `authenticated`. El acceso se realiza exclusivamente desde las funciones edge con el cliente administrativo.

### 5.7 Frontend

El frontend es una aplicación React 19 + Vite 7 + TypeScript. Ofrece una interfaz de chat con barra lateral de conversaciones y carga de archivos.

#### 5.7.1 Funcionalidades

- conversaciones persistidas en `localStorage` con la clave `chatbotnoticias.conversations.v2`;
- agrupación de conversaciones por fecha: Hoy, Ayer, Últimos 7 días, Anterior;
- carga de archivos y extracción de texto;
- envío de documentos a `/ingest`;
- envío de preguntas a `/ask`;
- visualización de respuesta y fuentes.

#### 5.7.2 Formatos soportados

| Tipo | Extensiones | Procesamiento |
| :--- | :--- | :--- |
| Texto plano | `.txt`, `.md`, `.markdown`, `.csv`, `.json`, `.log`, `.xml`, `.yml`, `.yaml` | Lectura directa |
| HTML | `.html`, `.htm` | Eliminación de `script`, `style` y `noscript` |
| PDF | `.pdf` | Extracción con `pdfjs-dist` |
| DOCX | `.docx` | Extracción con `mammoth` |

El límite de tamaño es de 20 MB por archivo. Si el archivo no contiene texto legible, se rechaza.

#### 5.7.3 Cliente API

`src/lib/api.ts`:

- lee `VITE_INSFORGE_URL`;
- construye `${BASE_URL}/functions`;
- agrega `Authorization: Bearer <VITE_INSFORGE_ANON_KEY>` si la clave está definida;
- expone `ingestDocuments()` y `askQuestion()`.

Si falta `VITE_INSFORGE_URL`, la aplicación lanza un error al iniciar.

### 5.8 Configuración

#### 5.8.1 Variables del frontend

| Variable | Obligatoria | Descripción |
| :--- | :--- | :--- |
| `VITE_INSFORGE_URL` | Sí | URL base del proyecto InsForge. |
| `VITE_INSFORGE_ANON_KEY` | No | Clave anon para el encabezado Authorization. |

#### 5.8.2 Variables de R

| Variable | Obligatoria | Descripción |
| :--- | :--- | :--- |
| `INSFORGE_URL` | Sí | URL base del proyecto. |
| `INSFORGE_ANON_KEY` | Sí | Clave anon del proyecto. |
| `INSFORGE_FUNCTIONS_BASE_URL` | No | Sobrescribe la base de funciones. |
| `INSFORGE_INGEST_URL` | No | Sobrescribe el endpoint de ingestión. |
| `INSFORGE_ASK_URL` | No | Sobrescribe el endpoint de consulta. |
| `RAG_MAX_PAGINAS` | No | Límite de páginas para pruebas. |
| `RAG_MAX_ARTICULOS` | No | Límite de artículos para pruebas. |
| `RAG_PAUSA_SEGUNDOS` | No | Pausa entre páginas. |

#### 5.8.3 Secretos del backend

| Secreto | Uso |
| :--- | :--- |
| `OPENROUTER_API_KEY` | Autenticación con OpenRouter para embeddings y chat. |
| `INSFORGE_BASE_URL` | URL interna usada por el cliente administrativo. |
| `API_KEY` | Clave administrativa del proyecto InsForge. |
| `RAG_CHAT_MODEL` | Opcional; modelo de chat, por defecto `openai/gpt-4o-mini`. |
| `OPENROUTER_BASE_URL` | Opcional; por defecto `https://openrouter.ai/api/v1`. |

#### 5.8.4 Paquetes de R

```r
install.packages(c("httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr"))
```

---

## 6. Configuración y despliegue

### 6.1 Crear el archivo `.env`

En la raíz del proyecto:

```ini
# Frontend (Vite)
VITE_INSFORGE_URL=https://94e9iaup.us-east.insforge.app
VITE_INSFORGE_ANON_KEY=anon_<tu-clave>

# Scripts R
INSFORGE_URL=https://94e9iaup.us-east.insforge.app
INSFORGE_ANON_KEY=anon_<tu-clave>

# Opcional: sobrescribir endpoints
# INSFORGE_FUNCTIONS_BASE_URL=https://94e9iaup.us-east.insforge.app/functions
# INSFORGE_INGEST_URL=https://94e9iaup.function2.insforge.app/ingest
# INSFORGE_ASK_URL=https://94e9iaup.function2.insforge.app/ask

# Opcional: límites de prueba
# RAG_MAX_PAGINAS=1
# RAG_MAX_ARTICULOS=2
# RAG_PAUSA_SEGUNDOS=0
```

Obtener la clave anon:

```bash
npx -y @insforge/cli secrets get ANON_KEY
```

No commitear `.env`. El archivo ya está incluido en `.gitignore`.

### 6.2 Backend

Aplicar migraciones y desplegar funciones:

```bash
npx -y @insforge/cli db migrations up --all
npx -y @insforge/cli functions deploy ingest --file functions/ingest.ts
npx -y @insforge/cli functions deploy ask --file functions/ask.ts
```

Verificar que los secretos `OPENROUTER_API_KEY`, `INSFORGE_BASE_URL` y `API_KEY` estén configurados en InsForge.

### 6.3 Frontend

```bash
npm install
npm run dev
```

Para producción:

```bash
npm run build
npm run preview
```

### 6.4 Scripts de R

Desde la raíz:

```bash
Rscript WebScrappingR/inicio.R
```

Desde `WebScrappingR/`:

```bash
Rscript inicio.R
```

En RStudio:

```r
source("WebScrappingR/inicio.R")
```

---

## 7. Operación y uso

### 7.1 Flujo completo de scraping e ingestión

`inicio.R` ejecuta:

1. carga de configuración;
2. scraping de todas las páginas habilitadas;
3. filtrado de documentos vacíos y duplicados;
4. división en lotes de 20;
5. envío a `/ingest`;
6. impresión del progreso.

No realiza consultas RAG al final.

Código de referencia de `inicio.R`:

```r
# Punto de entrada: scraping de Los Tiempos + ingesta en InsForge

# Variables de prueba (en la versión actual están fijas en el archivo)
RAG_MAX_PAGINAS <- 2
RAG_MAX_ARTICULOS <- 30
RAG_PAUSA_SEGUNDOS <- 0.2

# Ubicar el directorio del script para funcionar desde la raíz o desde
# WebScrappingR/ (RStudio).
args <- commandArgs(trailingOnly = FALSE)
archivo_arg <- grep("^--file=", args, value = TRUE)

if (length(archivo_arg) > 0) {
  script_dir <- dirname(normalizePath(sub("^--file=", "", archivo_arg[1])))
} else {
  script_dir <- getwd()
}

if (basename(script_dir) != "WebScrappingR" &&
    dir.exists(file.path(script_dir, "WebScrappingR"))) {
  script_dir <- file.path(script_dir, "WebScrappingR")
}

if (dir.exists(script_dir)) {
  setwd(script_dir)
}

# Cargar configuración y funciones
source("EnviarARAG.R")
source("ScrappingLosTiempos.R")

# Configuración del recorrido
url_base <- "https://www.lostiempos.com/actualidad/pais"

max_paginas <- RAG_MAX_PAGINAS
if (is.na(max_paginas) || max_paginas <= 0) {
  max_paginas <- Inf
}

pausa_segundos <- RAG_PAUSA_SEGUNDOS
if (is.na(pausa_segundos) || pausa_segundos < 0) {
  pausa_segundos <- 0.2
}

# 1. Scraping de todas las páginas
message("Iniciando scraping de ", url_base, "...")
resultados <- obtener_todas_las_paginas(
  url_base,
  max_paginas = max_paginas,
  pausa_segundos = pausa_segundos
)

message("Artículos scrapeados: ", nrow(resultados))

if (nrow(resultados) == 0) {
  stop("No se obtuvieron artículos para ingestar.")
}

# 2. Preparar documentos y enviarlos a /ingest
documentos <- data.frame(
  text = resultados$texto_completo,
  source = resultados$url,
  stringsAsFactors = FALSE
)

documentos <- documentos[
  nzchar(documentos$text) & nzchar(documentos$source), ,
  drop = FALSE
]
documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]

limite_articulos <- RAG_MAX_ARTICULOS
if (!is.na(limite_articulos) && limite_articulos > 0) {
  documentos <- head(documentos, limite_articulos)
}

if (nrow(documentos) == 0) {
  stop("No hay documentos con texto para ingestar.")
}

message("Documentos listos para ingestar: ", nrow(documentos))

tamano_lote <- 20
for (inicio in seq(1, nrow(documentos), by = tamano_lote)) {
  fin <- min(inicio + tamano_lote - 1, nrow(documentos))
  lote <- documentos[inicio:fin, , drop = FALSE]

  message(
    "Ingestando lote ", ceiling(inicio / tamano_lote),
    " (", nrow(lote), " documentos)..."
  )
  ingestar_documentos(lote)
}

message("Proceso finalizado. Documentos ingestados: ", nrow(documentos))
```

### 7.2 Ejecución directa de `EnviarARAG.R`

Al ejecutar directamente:

```bash
Rscript WebScrappingR/EnviarARAG.R
```

se realiza el scraping, la ingestión y, al final, una consulta de ejemplo con `/ask`. Esta es la diferencia principal con `inicio.R`.

El bloque de ejecución directa de `EnviarARAG.R` es:

```r
if (sys.nframe() == 0) {
  # Cargar funciones de scraping y recorrer todas las páginas disponibles
  source(localizar_archivo("ScrappingLosTiempos.R"))

  url_base <- "https://www.lostiempos.com/actualidad/pais"

  max_paginas <- suppressWarnings(as.integer(Sys.getenv("RAG_MAX_PAGINAS")))
  if (is.na(max_paginas) || max_paginas <= 0) max_paginas <- Inf

  pausa_segundos <- suppressWarnings(as.numeric(Sys.getenv("RAG_PAUSA_SEGUNDOS")))
  if (is.na(pausa_segundos) || pausa_segundos < 0) pausa_segundos <- 0.2

  resultados <- obtener_todas_las_paginas(
    url_base,
    max_paginas = max_paginas,
    pausa_segundos = pausa_segundos
  )

  if (nrow(resultados) == 0) {
    stop("No se obtuvieron resultados del scraping de Los Tiempos")
  }

  if (!"url" %in% names(resultados)) {
    stop("ScrappingLosTiempos.R debe devolver una columna 'url' por articulo.")
  }

  # Preparar documentos (uno por artículo, source = URL del artículo)
  documentos <- data.frame(
    text = resultados$texto_completo,
    source = resultados$url,
    stringsAsFactors = FALSE
  )

  documentos <- documentos[
    nzchar(documentos$text) & nzchar(documentos$source), ,
    drop = FALSE
  ]
  documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]

  limite <- suppressWarnings(as.integer(Sys.getenv("RAG_MAX_ARTICULOS")))
  if (!is.na(limite) && limite > 0) {
    documentos <- head(documentos, limite)
  }

  if (nrow(documentos) == 0) {
    stop("No hay documentos con texto para ingestar.")
  }

  # El backend acepta como máximo 20 documentos por request
  tamano_lote <- 20
  for (inicio in seq(1, nrow(documentos), by = tamano_lote)) {
    fin <- min(inicio + tamano_lote - 1, nrow(documentos))
    lote <- documentos[inicio:fin, , drop = FALSE]

    message(
      "Ingestando lote ", ceiling(inicio / tamano_lote),
      " (", nrow(lote), " documentos)..."
    )
    ingestar_documentos(lote)
  }

  message("Total ingestado: ", nrow(documentos), " documentos.")

  # Consulta RAG de ejemplo
  message("\nConsultando RAG con /ask...")
  respuesta <- hacer_pregunta_rag(
    "¿Cuáles son las noticias principales del país?"
  )

  cat("\n--- Respuesta RAG ---\n")
  cat(respuesta$answer, "\n")

  cat("\n--- Fuentes ---\n")
  if (!is.null(respuesta$sources) && length(respuesta$sources) > 0) {
    for (s in respuesta$sources) {
      cat(
        "- [", round(s$similarity, 3), "] ",
        s$source, " (chunk ", s$chunk_index, "): ",
        substr(s$content, 1, 200), "...\n",
        sep = ""
      )
    }
  } else {
    cat("(sin fuentes)\n")
  }

  message("\nProceso finalizado. Los datos ya están en InsForge para el RAG.")
}
```

### 7.3 Consulta RAG aislada

Si el corpus ya está ingestado:

```r
source("WebScrappingR/EnviarARAG.R")

respuesta <- hacer_pregunta_rag("¿Cuáles son las noticias principales del país?")
cat(respuesta$answer, "\n")
```

Ejemplo ampliado para imprimir fuentes y guardar la respuesta:

```r
source("WebScrappingR/EnviarARAG.R")

respuesta <- hacer_pregunta_rag(
  "¿Qué noticias hay sobre el Súper Niño en Bolivia?"
)

cat("Respuesta:\n")
cat(respuesta$answer, "\n\n")

cat("Modelo:", respuesta$model, "\n")
cat("Fuentes recuperadas:", length(respuesta$sources), "\n\n")

for (s in respuesta$sources) {
  cat("----------------------------------------\n")
  cat("Fuente:", s$source, "\n")
  cat("Chunk:", s$chunk_index, "\n")
  cat("Similitud:", round(s$similarity, 4), "\n")
  cat("Contenido:\n")
  cat(substr(s$content, 1, 500), "...\n\n")
}

# Guardar la respuesta completa en JSON
jsonlite::write_json(
  respuesta,
  path = "respuesta_rag.json",
  pretty = TRUE,
  auto_unbox = TRUE
)
```

Consulta por lote de preguntas:

```r
preguntas <- c(
  "¿Cuáles son las noticias principales del país?",
  "¿Qué se sabe sobre el Súper Niño?",
  "¿Qué noticias hay sobre educación?"
)

respuestas <- lapply(preguntas, function(pregunta) {
  message("Consultando: ", pregunta)
  hacer_pregunta_rag(pregunta)
})

names(respuestas) <- preguntas

for (pregunta in names(respuestas)) {
  cat("\n### ", pregunta, "\n", sep = "")
  cat(respuestas[[pregunta]]$answer, "\n")
}
```

### 7.4 Pruebas controladas

Windows PowerShell:

```powershell
$env:RAG_MAX_PAGINAS="1"
$env:RAG_MAX_ARTICULOS="2"
$env:RAG_PAUSA_SEGUNDOS="0"
Rscript WebScrappingR/EnviarARAG.R
```

Bash/Linux/macOS:

```bash
export RAG_MAX_PAGINAS=1
export RAG_MAX_ARTICULOS=2
export RAG_PAUSA_SEGUNDOS=0
Rscript WebScrappingR/EnviarARAG.R
```

Para `inicio.R`, recordar que la versión actual fija los límites en el código. Si se desea usar variables de entorno, deben modificarse esas líneas o usar `EnviarARAG.R`.

#### 7.4.1 Validación de sintaxis desde R

```r
archivos_r <- c(
  "WebScrappingR/ScrappingLosTiempos.R",
  "WebScrappingR/EnviarARAG.R",
  "WebScrappingR/inicio.R"
)

for (archivo in archivos_r) {
  cat("Validando:", archivo, "\n")
  parse(file = archivo)
}

cat("Sintaxis R válida en todos los archivos.\n")
```

#### 7.4.2 Prueba de extracción de un artículo

```r
source("WebScrappingR/ScrappingLosTiempos.R")

url_prueba <- paste0(
  "https://www.lostiempos.com/actualidad/pais/20261115/",
  "super-nino-pone-prueba-capacidad-reaccion-bolivia"
)

detalle <- obtener_detalle_articulo(url_prueba, "Título de respaldo")

stopifnot(
  is.character(detalle$titulo),
  nzchar(detalle$titulo),
  is.character(detalle$texto_completo),
  nzchar(detalle$texto_completo)
)

cat("Título:", detalle$titulo, "\n")
cat("Fecha:", detalle$fecha_publicacion, "\n")
cat("Primeros 400 caracteres:\n")
cat(substr(detalle$texto_completo, 1, 400), "\n")
```

#### 7.4.3 Prueba de paginación limitada

```r
source("WebScrappingR/ScrappingLosTiempos.R")

resultados <- obtener_todas_las_paginas(
  "https://www.lostiempos.com/actualidad/pais",
  max_paginas = 1,
  pausa_segundos = 0
)

stopifnot(nrow(resultados) > 0)
stopifnot(all(c("titulo", "fecha_publicacion", "texto_completo", "url") %in% names(resultados)))

cat("Artículos en la primera página:", nrow(resultados), "\n")
print(head(resultados[, c("titulo", "fecha_publicacion")], 5))
```

#### 7.4.4 Prueba de ingestión controlada

```r
Sys.setenv(RAG_MAX_PAGINAS = "1")
Sys.setenv(RAG_MAX_ARTICULOS = "1")
Sys.setenv(RAG_PAUSA_SEGUNDOS = "0")

source("WebScrappingR/EnviarARAG.R")

resultados <- obtener_todas_las_paginas(
  "https://www.lostiempos.com/actualidad/pais",
  max_paginas = 1,
  pausa_segundos = 0
)

documentos <- data.frame(
  text = resultados$texto_completo,
  source = resultados$url,
  stringsAsFactors = FALSE
)

documentos <- documentos[
  nzchar(documentos$text) & nzchar(documentos$source), ,
  drop = FALSE
]
documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]
documentos <- head(documentos, 1)

respuesta_ingest <- ingestar_documentos(documentos)
print(respuesta_ingest)
```

#### 7.4.5 Prueba de consulta y fuentes

```r
respuesta <- hacer_pregunta_rag(
  "¿Cuáles son las noticias principales del país?"
)

stopifnot(is.character(respuesta$answer), nzchar(respuesta$answer))
stopifnot(length(respuesta$sources) <= 5)

cat("Respuesta:", respuesta$answer, "\n")
cat("Cantidad de fuentes:", length(respuesta$sources), "\n")

for (s in respuesta$sources) {
  cat(
    "- similitud=", round(s$similarity, 4),
    " chunk=", s$chunk_index,
    " fuente=", s$source,
    "\n",
    sep = ""
  )
}
```

### 7.5 Verificación en base de datos

Ejemplo de consulta:

```sql
SELECT source, chunk_index, left(content, 220) AS inicio
FROM public.documents
WHERE source = 'https://www.lostiempos.com/actualidad/pais/20261115/saucedo-asegura-que-jamas-se-involucro-narcotrafico'
ORDER BY chunk_index
LIMIT 2;
```

El primer chunk debe comenzar con `Título:` y `Fecha de publicación:`.

### 7.6 Uso del frontend

1. configurar `.env`;
2. ejecutar `npm run dev`;
3. abrir la interfaz;
4. subir archivos o usar el flujo de ingestión;
5. formular preguntas;
6. revisar respuesta y fuentes.

---

## 8. Resultados y pruebas

### 8.1 Resumen de pruebas

| Prueba | Configuración | Resultado |
| :--- | :--- | :--- |
| Validación de sintaxis R | `parse()` sobre scraper, `inicio.R` y `EnviarARAG.R` | Correcta |
| Paginación | Recorrido del listado | Se detectaron 36 páginas y se verificó el avance con `.pager-next` |
| Extracción de metadatos | Artículo de prueba | Título desde `<h1>` y fecha `15/11/2026 10:24` |
| Ingestión controlada | `RAG_MAX_PAGINAS=1`, `RAG_MAX_ARTICULOS=1` | 21 artículos scrapeados, 1 ingestado, 0 errores |
| Ingestión por lotes | 28 artículos | Lotes de 20 y 8, 0 errores |
| Consulta RAG | Pregunta de prueba | Respuesta generada y 5 fuentes recuperadas |
| Verificación en base | Artículo `saucedo...` | `content` con título y fecha `15/11/2026 10:21` |

### 8.2 Evidencia de metadatos

El contenido almacenado en la base de datos incluye el encabezado:

```text
Título: Saucedo asegura que “jamás” se “involucró en narcotráfico”
Fecha de publicación: 15/11/2026 10:21
```

Esto confirma que los metadatos se incorporaron al texto enviado a `/ingest` y que el backend los conserva en el primer chunk del artículo.

### 8.3 Evidencia de consulta

La consulta de prueba devolvió una respuesta y cinco fuentes. El formato de salida en consola es:

```text
--- Respuesta RAG ---
<respuesta generada>

--- Fuentes ---
- [0.xxx] https://www.lostiempos.com/actualidad/pais/... (chunk 0): ...
- [0.xxx] https://www.lostiempos.com/actualidad/pais/... (chunk 1): ...
```

La respuesta se genera exclusivamente a partir de los fragmentos recuperados. Si no hay coincidencias, el backend devuelve la frase de fallback.

### 8.4 Observaciones

- La paginación dinámica permite adaptarse a cambios en el número de páginas.
- La extracción de título y fecha mejora la trazabilidad y la calidad del contexto.
- El uso de una URL por artículo permite reemplazos correctos y fuentes verificables.
- La fragmentación en el backend simplifica el cliente R y mantiene una única fuente de verdad.
- El límite de 20 documentos por solicitud obliga a lotear la ingestión.

---

## 9. Limitaciones y trabajo futuro

### 9.1 Limitaciones actuales

| Limitación | Impacto | Mitigación propuesta |
| :--- | :--- | :--- |
| `inicio.R` fija límites de prueba en el código | Una ejecución normal no recorre todo el sitio. | Leer `RAG_MAX_PAGINAS`, `RAG_MAX_ARTICULOS` y `RAG_PAUSA_SEGUNDOS` desde el entorno, con valores por defecto seguros. |
| Título y fecha solo en el primer chunk | Los chunks posteriores no contienen metadatos; una fuente recuperada puede mostrarlos solo parcialmente. | Repetir el encabezado en cada chunk o agregar columnas `title` y `published_at` a la tabla. |
| `dividir_en_chunks()` no se usa | Puede confundir a quien lea el código y creer que el chunking es de 800 caracteres. | Eliminar la función o marcarla como obsoleta. |
| Recuperación sin reranking | El top 5 puede incluir fragmentos poco relevantes. | Agregar reranking, búsqueda híbrida o expansión de consulta. |
| Umbral de similitud 0 | Se recuperan fragmentos aunque sean débiles. | Calibrar `match_threshold` con un conjunto de evaluación. |
| Sin autenticación explícita en las funciones | CORS abierto y endpoints públicos; cualquiera que conozca la URL puede invocarlos. | Validar JWT, agregar rate limiting y restringir orígenes. |
| Borrado e inserción no transaccionales | Si falla la inserción, el artículo puede quedar sin chunks. | Usar una transacción o un patrón de staging. |
| `source` truncado a 240 caracteres | URLs largas pueden colisionar. | Guardar un hash o una clave estable. |
| Sin deduplicación por contenido | El mismo artículo puede repetirse con URLs distintas. | Calcular hash del contenido normalizado. |
| Extracción de todos los `<p>` | Puede incluir texto de navegación, avisos o pie de página. | Limitar la extracción al contenedor del artículo. |
| Dependencia de selectores CSS | Cambios en el sitio pueden romper el scraper. | Agregar pruebas de contrato y selectores alternativos. |
| Sin métricas de calidad RAG | No se mide precisión, recall ni fidelidad. | Construir un conjunto de preguntas y respuestas de referencia. |
| Historial solo en `localStorage` | No hay sincronización ni persistencia centralizada. | Mover conversaciones a una tabla con autenticación. |
| Plan gratuito de InsForge | El Model Gateway puede no estar disponible. | Usar clave directa de OpenRouter en secretos del backend. |

### 9.2 Trabajo futuro

1. **Corregir la configuración de `inicio.R`:** eliminar valores hardcodeados y leer variables de entorno.
2. **Metadatos por chunk:** decidir si el título y la fecha deben repetirse en cada fragmento.
3. **Autenticación y cuotas:** proteger `/ingest` y `/ask` con JWT, rate limiting y CORS restringido.
4. **Búsqueda híbrida:** combinar similitud vectorial con BM25 o búsqueda por palabras clave.
5. **Reranking:** incorporar un modelo de reordenamiento después de la recuperación.
6. **Evaluación:** crear un conjunto de preguntas, respuestas esperadas y fuentes para medir calidad.
7. **Ingestión incremental:** usar hashes de contenido para evitar reindexar artículos sin cambios.
8. **Observabilidad:** registrar latencia, tokens, errores y cantidad de chunks por ejecución.
9. **Mejor extracción:** limitar el cuerpo al contenedor del artículo y eliminar boilerplate.
10. **Cumplimiento:** revisar robots.txt, términos de uso y políticas de scraping.

---

## 10. Conclusiones

El proyecto demostró que es posible construir un sistema RAG funcional sobre InsForge con un esfuerzo de ingeniería acotado. La combinación de scripts en R para la extracción, funciones edge para la ingestión y la consulta, PostgreSQL con pgvector para el almacenamiento vectorial y OpenRouter para los modelos de embeddings y chat permite cubrir el ciclo completo de un corpus periodístico.

La incorporación del título y la fecha de publicación dentro del texto mejoró la trazabilidad de los documentos sin requerir migraciones. La paginación dinámica y el uso de una URL por artículo corrigieron problemas estructurales del flujo anterior. Las pruebas controladas confirmaron que el scraper extrae artículos, que la ingestión por lotes funciona y que la consulta RAG devuelve respuestas con fuentes.

El sistema se encuentra en un estado de **prototipo avanzado**: cumple el objetivo funcional, pero requiere mejoras de seguridad, evaluación, robustez y experiencia de usuario antes de un despliegue productivo. Las limitaciones identificadas no invalidan la arquitectura; delimitan el camino de evolución hacia Advanced RAG y Modular RAG.

La principal lección es que la calidad de un sistema RAG no depende solo del modelo generador. Depende de la calidad del corpus, de la estrategia de fragmentación, de la recuperación y del diseño del prompt. Documentar y medir cada eslabón es tan importante como elegir un buen LLM.

---

## 11. Referencias

1. InsForge. Documentación oficial. https://insforge.dev/
2. pgvector. Open-source vector similarity search for PostgreSQL. https://github.com/pgvector/pgvector
3. OpenRouter. Documentación de API y modelos. https://openrouter.ai/docs
4. OpenAI. Embeddings guide. https://platform.openai.com/docs/guides/embeddings
5. Deno. Runtime documentation. https://deno.com/
6. rvest. Web scraping for R. https://rvest.tidyverse.org/
7. httr2. HTTP requests for R. https://httr2.r-lib.org/
8. Los Tiempos. Sección actualidad/pais. https://www.lostiempos.com/actualidad/pais
9. Documento interno: `marco-teorico-rag.md`, marco teórico de RAG y arquitecturas de búsqueda semántica.

---

## 12. Apéndices

### Apéndice A. Contratos de API

#### A.1 `POST /functions/ingest`

Solicitud:

```json
{
  "documents": [
    {
      "text": "Título: ...\nFecha de publicación: ...\n\n...",
      "source": "https://www.lostiempos.com/actualidad/pais/..."
    }
  ]
}
```

También acepta un documento único:

```json
{
  "text": "...",
  "source": "https://...",
  "replace": true
}
```

Respuesta:

```json
{
  "ok": true,
  "embedding_model": "openai/text-embedding-3-small",
  "results": [
    {
      "source": "https://...",
      "ok": true,
      "chunks": 3,
      "inserted": 3,
      "replaced": true
    }
  ]
}
```

#### A.2 `POST /functions/ask`

Solicitud:

```json
{
  "question": "¿Cuáles son las noticias principales del país?"
}
```

Respuesta:

```json
{
  "answer": "...",
  "sources": [
    {
      "id": 1,
      "source": "https://...",
      "chunk_index": 0,
      "similarity": 0.82,
      "content": "..."
    }
  ],
  "model": "openai/gpt-4o-mini"
}
```

### Apéndice B. Esquema SQL

```sql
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

ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.documents FROM anon, authenticated;

CREATE INDEX IF NOT EXISTS documents_source_idx
  ON public.documents (source);

CREATE INDEX IF NOT EXISTS documents_source_chunk_idx
  ON public.documents (source, chunk_index);

CREATE INDEX IF NOT EXISTS documents_embedding_hnsw_idx
  ON public.documents
  USING hnsw (embedding vector_cosine_ops);
```

### Apéndice C. Inventario de funciones

#### C.1 Scripts R

| Archivo | Función | Responsabilidad |
| :--- | :--- | :--- |
| `ScrappingLosTiempos.R` | `leer_html_con_reintentos` | Descarga con reintentos. |
| `ScrappingLosTiempos.R` | `extraer_titulo` | Extrae el `<h1>`. |
| `ScrappingLosTiempos.R` | `extraer_fecha_publicacion` | Normaliza `.date-publish`. |
| `ScrappingLosTiempos.R` | `obtener_detalle_articulo` | Descarga y estructura un artículo. |
| `ScrappingLosTiempos.R` | `obtener_todas_las_paginas` | Recorre la paginación. |
| `EnviarARAG.R` | `cargar_config` | Carga `.env` y valida variables. |
| `EnviarARAG.R` | `ingestar_documentos` | Envía lotes a `/ingest`. |
| `EnviarARAG.R` | `hacer_pregunta_rag` | Envía una pregunta a `/ask`. |
| `inicio.R` | — | Orquesta scraping e ingestión. |

#### C.2 Backend

| Archivo | Función | Responsabilidad |
| :--- | :--- | :--- |
| `functions/ingest.ts` | `chunkText` | Divide por palabras con overlap. |
| `functions/ingest.ts` | `createEmbeddings` | Genera embeddings en lotes. |
| `functions/ingest.ts` | `handler` | Valida, reemplaza e inserta. |
| `functions/ask.ts` | `createEmbedding` | Embedding de la pregunta. |
| `functions/ask.ts` | `chat` | Invoca el modelo generador. |
| `functions/ask.ts` | `handler` | Recupera contexto y responde. |

#### C.3 Frontend

| Archivo | Función | Responsabilidad |
| :--- | :--- | :--- |
| `src/lib/api.ts` | `ingestDocuments` | Llama a `/ingest`. |
| `src/lib/api.ts` | `askQuestion` | Llama a `/ask`. |
| `src/lib/files.ts` | `extractTextFromFile` | Extrae texto de PDF, DOCX y texto plano. |
| `src/lib/conversations.ts` | `groupConversations` | Agrupa conversaciones por fecha. |

### Apéndice D. Glosario

| Término | Definición |
| :--- | :--- |
| **RAG** | Generación Aumentada por Recuperación; combina búsqueda de contexto con generación de lenguaje. |
| **Chunk** | Fragmento de texto indexado de forma independiente. |
| **Overlap** | Solapamiento de texto entre chunks consecutivos. |
| **Embedding** | Representación vectorial de un texto. |
| **pgvector** | Extensión de PostgreSQL para almacenar y buscar vectores. |
| **HNSW** | Índice aproximado de vecinos más cercanos basado en grafos. |
| **RPC** | Función remota de base de datos; en el proyecto, `match_documents`. |
| **Edge Function** | Función serverless ejecutada en el borde de la red. |
| **LLM Gateway** | Middleware que abstrae y enruta llamadas a modelos. |
| **RLS** | Row Level Security de PostgreSQL. |
| **Source** | Identificador del documento original; en el proyecto, la URL del artículo. |

### Apéndice E. Recetario de código R

Este apéndice reúne ejemplos adicionales de R para operar el sistema, inspeccionar resultados, exportar datos, reingestar artículos y ejecutar consultas.

#### E.1 Preparación del entorno

```r
# Instalar paquetes si todavía no están disponibles
install.packages(c(
  "httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr"
))

# Cargar configuración y funciones
source("WebScrappingR/EnviarARAG.R")
source("WebScrappingR/ScrappingLosTiempos.R")

# Verificar configuración
config
```

#### E.2 Scraping de una página y exploración básica

```r
resultados <- obtener_todas_las_paginas(
  "https://www.lostiempos.com/actualidad/pais",
  max_paginas = 1,
  pausa_segundos = 0
)

cat("Filas:", nrow(resultados), "\n")
cat("Columnas:", paste(names(resultados), collapse = ", "), "\n")

str(resultados)

cat("Largo mínimo:", min(nchar(resultados$texto_completo)), "\n")
cat("Largo máximo:", max(nchar(resultados$texto_completo)), "\n")
cat("Largo promedio:", mean(nchar(resultados$texto_completo)), "\n")
```

#### E.3 Ver los primeros artículos

```r
print(
  head(
    resultados[, c("titulo", "fecha_publicacion", "url")],
    10
  )
)
```

#### E.4 Convertir la fecha y ordenar cronológicamente

```r
resultados$fecha_posix <- as.POSIXct(
  resultados$fecha_publicacion,
  format = "%d/%m/%Y %H:%M",
  tz = "America/La_Paz"
)

resultados_ordenados <- resultados[order(resultados$fecha_posix, decreasing = TRUE), ]

print(
  head(
    resultados_ordenados[, c("titulo", "fecha_publicacion")],
    10
  )
)
```

#### E.5 Filtrar por texto o por fecha

```r
# Artículos cuyo título o cuerpo mencionan una palabra clave
menciones <- resultados[
  grepl("Súper Niño", resultados$texto_completo, ignore.case = TRUE),
  c("titulo", "fecha_publicacion", "url")
]

print(menciones)

# Artículos publicados después de una fecha
desde <- as.POSIXct("2026-11-14 00:00:00", tz = "America/La_Paz")

recientes <- resultados[
  !is.na(resultados$fecha_posix) & resultados$fecha_posix >= desde,
  c("titulo", "fecha_publicacion", "url")
]

print(recientes)
```

#### E.6 Exportar resultados a CSV y JSON

```r
write.csv(
  resultados,
  file = "resultados_lostiempos.csv",
  row.names = FALSE,
  fileEncoding = "UTF-8"
)

jsonlite::write_json(
  resultados,
  path = "resultados_lostiempos.json",
  pretty = TRUE,
  auto_unbox = TRUE
)
```

#### E.7 Reingestar un único artículo

```r
fila <- resultados[1, ]

documento <- data.frame(
  text = fila$texto_completo,
  source = fila$url,
  stringsAsFactors = FALSE
)

respuesta <- ingestar_documentos(documento)
print(respuesta)
```

Al usar la misma URL como `source`, el backend elimina los chunks anteriores de ese artículo y los reemplaza por los nuevos.

#### E.8 Ingestión manual por lotes de 20

```r
documentos <- data.frame(
  text = resultados$texto_completo,
  source = resultados$url,
  stringsAsFactors = FALSE
)

documentos <- documentos[
  nzchar(documentos$text) & nzchar(documentos$source), ,
  drop = FALSE
]
documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]

tamano_lote <- 20
for (inicio in seq(1, nrow(documentos), by = tamano_lote)) {
  fin <- min(inicio + tamano_lote - 1, nrow(documentos))
  lote <- documentos[inicio:fin, , drop = FALSE]

  message(
    "Lote ", ceiling(inicio / tamano_lote),
    ": ", nrow(lote), " documentos"
  )

  ingestar_documentos(lote)
}
```

#### E.9 Consultar y guardar la respuesta

```r
respuesta <- hacer_pregunta_rag(
  "¿Qué noticias hay sobre el Súper Niño en Bolivia?"
)

cat(respuesta$answer, "\n")

jsonlite::write_json(
  respuesta,
  path = "respuesta_rag.json",
  pretty = TRUE,
  auto_unbox = TRUE
)
```

#### E.10 Consultar varias preguntas

```r
preguntas <- c(
  "¿Cuáles son las noticias principales del país?",
  "¿Qué se sabe sobre el Súper Niño?",
  "¿Qué noticias hay sobre educación?",
  "¿Qué ocurrió con el caso Hotel Las Américas?"
)

respuestas <- lapply(preguntas, function(pregunta) {
  message("Consultando: ", pregunta)
  hacer_pregunta_rag(pregunta)
})

names(respuestas) <- preguntas

for (pregunta in names(respuestas)) {
  cat("\n### ", pregunta, "\n", sep = "")
  cat(respuestas[[pregunta]]$answer, "\n")
}
```

#### E.11 Medir latencia de una consulta

```r
inicio <- Sys.time()

respuesta <- hacer_pregunta_rag(
  "¿Cuáles son las noticias principales del país?"
)

fin <- Sys.time()
segundos <- as.numeric(difftime(fin, inicio, units = "secs"))

cat("Latencia:", round(segundos, 3), "segundos\n")
cat("Fuentes:", length(respuesta$sources), "\n")
```

#### E.12 Función envoltorio para pruebas

```r
ejecutar_prueba_rag <- function(max_paginas = 1,
                                max_articulos = 3,
                                pregunta = "¿Cuáles son las noticias principales del país?") {
  resultados <- obtener_todas_las_paginas(
    "https://www.lostiempos.com/actualidad/pais",
    max_paginas = max_paginas,
    pausa_segundos = 0
  )

  documentos <- data.frame(
    text = resultados$texto_completo,
    source = resultados$url,
    stringsAsFactors = FALSE
  )

  documentos <- documentos[
    nzchar(documentos$text) & nzchar(documentos$source), ,
    drop = FALSE
  ]
  documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]
  documentos <- head(documentos, max_articulos)

  for (inicio in seq(1, nrow(documentos), by = 20)) {
    fin <- min(inicio + 19, nrow(documentos))
    ingestar_documentos(documentos[inicio:fin, , drop = FALSE])
  }

  respuesta <- hacer_pregunta_rag(pregunta)

  list(
    articulos_scrapeados = nrow(resultados),
    documentos_ingestados = nrow(documentos),
    respuesta = respuesta
  )
}

prueba <- ejecutar_prueba_rag(
  max_paginas = 1,
  max_articulos = 3,
  pregunta = "¿Qué noticias hay sobre el Súper Niño?"
)

str(prueba$respuesta)
```

#### E.13 Validaciones rápidas con `stopifnot`

```r
stopifnot(
  is.data.frame(resultados),
  all(c("titulo", "fecha_publicacion", "texto_completo", "url") %in% names(resultados)),
  nrow(resultados) > 0,
  all(nzchar(resultados$url))
)

stopifnot(
  is.character(respuesta$answer),
  nzchar(respuesta$answer),
  length(respuesta$sources) <= 5
)

cat("Validaciones básicas superadas.\n")
```

#### E.14 Limpieza de archivos generados

```r
archivos_generados <- c(
  "resultados_lostiempos.csv",
  "resultados_lostiempos.json",
  "respuesta_rag.json"
)

existentes <- archivos_generados[file.exists(archivos_generados)]
if (length(existentes) > 0) {
  file.remove(existentes)
}
```

---

**Fin del informe.**
