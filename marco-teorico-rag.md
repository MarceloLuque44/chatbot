# Marco Teórico: Generación Aumentada por Recuperación (RAG) y Arquitecturas de Búsqueda Semántica

## 1. Fundamentos de RAG: El Triángulo de la Generación Aumentada por Recuperación

La arquitectura **RAG** (*Retrieval-Augmented Generation* o Generación Aumentada por Recuperación) nace para resolver dos limitaciones estructurales de los Modelos de Lenguaje de Gran Escala (**LLM**): la falta de conocimiento sobre datos privados u operacionales de las organizaciones y el fenómeno de la alucinación factual. Los LLM tradicionales generan respuestas basadas exclusivamente en el conocimiento paramétrico obtenido durante su entrenamiento previa fecha de corte. RAG complementa este conocimiento incorporando información no paramétrica proveniente de bases de conocimiento externas en tiempo de ejecución.

Un sistema RAG opera formalmente a través de tres pilares interconectados que constituyen su flujo operativo continuo:

*   **Retrieval (Recuperación)**: Proceso mediante el cual, ante una consulta enviada por el usuario en lenguaje natural, el sistema convierte dicha consulta en una representación matemática y busca dentro de un almacén vectorial los fragmentos de información (*chunks*) que poseen mayor similitud semántica.
*   **Augmented (Aumento / Contextualización)**: Fase intermedia donde los fragmentos relevantes recuperados se concatenan e inyectan dentro del prompt del sistema junto con la consulta original del usuario, construyendo un contexto enriquecido y delimitado.
*   **Generation (Generación)**: Etapa final en la cual el modelo de lenguaje de gran escala procesa el prompt contextualizado para sintetizar una respuesta coherente, precisa y rigurosamente fundamentada en las fuentes proporcionadas.

La evolución teórica de RAG se clasifica en tres paradigmas principales:
1.  **Naive RAG**: Sigue el flujo lineal tradicional de indexación, recuperación y lectura (*Retrieve-Read*). Presenta limitaciones en precisión y recuperación cuando las consultas son ambiguas o los fragmentos carecen de contexto completo.
2.  **Advanced RAG**: Introduce optimizaciones antes de la recuperación (reescritura y expansión de consultas) y después de la recuperación (re-ordenamiento o *reranking*, compresión de contexto y ventanas deslizantes) para maximizar la relevancia semántica.
3.  **Modular RAG**: Otorga flexibilidad estructural incorporando módulos independientes de enrutamiento (*routing*), memoria, búsqueda híbrida y adaptadores de tareas (*task adapters*), permitiendo flujos iterativos y adaptativos.

---

## 2. Fragmentación y Representación Vectorial de la Información

Para hacer procesable el texto no estructurado en una base de datos vectorial, la información original debe transformarse mediante técnicas de fragmentación y vectorización.

### Chunks y Estrategias de Overlap
El proceso de **Chunking** consiste en dividir documentos extensos (como archivos PDF, HTML o manuales técnicos) en fragmentos o bloques de texto más pequeños. La selección del tamaño del fragmento es crítica para la precisión del sistema:
*   **Fragmentos Pequeños (p. ej., 256 tokens)**: Proporcionan una mayor concentración semántica y puntuaciones de similitud coseno elevadas, pero corren el riesgo de truncar conceptos complejos o procedimientos de múltiples pasos.
*   **Fragmentos Óptimos (p. ej., 512 tokens)**: Representan el equilibrio ideal para documentación técnica, capturando párrafos conceptuales completos sin diluir la señal vectorial.
*   **Fragmentos Grandes (p. ej., 1024 tokens)**: Reducen el tiempo de indexación, pero diluyen la precisión de la incrustación vectorial al agrupar múltiples conceptos competidores en un solo vector.

Para evitar la pérdida de continuidad gramatical y semántica en los cortes de línea o párrafos, se aplica la técnica de **Overlap** (solapamiento). El solapamiento configura una ventana deslizante donde los fragmentos consecutivos comparten un porcentaje de tokens (por ejemplo, 50 tokens de solapamiento en bloques de 512 tokens, lo que equivale aproximadamente a un 10% de solapamiento). Esto garantiza que las oraciones situadas en los bordes no queden truncadas de manera abrupta.

### Embedding y Embedding Model
Un **Embedding** es una representación numérica de un texto en un espacio vectorial multidimensional. Los textos con significados semánticos similares se ubican en posiciones matemáticamente cercanas dentro de este espacio.

El **Embedding Model** es la red neuronal especializada encargada de convertir el texto plano en vectores de punto flotante. Un ejemplo prominente en la industria es **text-embedding-3-small** de OpenAI:
*   **Dimensiones**: Genera por defecto vectores de 1,536 dimensiones. Cuenta con la capacidad técnica de reducir sus dimensiones mediante truncamiento optimizado a 768, 512 o 256 dimensiones. Reducir a 512 dimensiones conserva el 97.6% de la precisión del benchmark MTEB mientras reduce el almacenamiento requerido en un 67%.
*   **Rendimiento y Costo**: Alcanza una puntuación MTEB del 62.3%, superando a modelos legados como `text-embedding-ada-002` a una quinta parte de su costo ($0.02 por cada millón de tokens).
*   **Capacidad de Ventana**: Soporta entradas de hasta 8,191 tokens por solicitud.

---

## 3. Almacenamiento, Indexación y Métricas de Similitud con pgvector e InsForge

### La Extensión pgvector para PostgreSQL
**pgvector** es una extensión de código abierto para PostgreSQL que añade el tipo de datos `vector`, permitiendo almacenar incrustaciones numéricas directamente junto con las tablas relacionales y realizar búsquedas de vecinos más cercanos (*Nearest Neighbor Search*).

pgvector define tres operadores matemáticos fundamentales para el cálculo de distancia vectorial:
*   `<=>` (Distancia Coseno): Mide el ángulo entre dos vectores. Para vectores normalizados como los generados por `text-embedding-3-small`, la similitud coseno se calcula como `1 - (embedding <=> query_embedding)`.
*   `<->` (Distancia Euclidiana / L2): Mide la distancia en línea recta entre dos puntos vectoriales.
*   `<#>` (Producto Interno Negativo): Utilizado para cálculos de producto escalar.

### Estructura de Esquema e Índices HNSW en PostgreSQL
Para gestionar volúmenes escalables de datos, se crean tablas relacionales con columnas vectoriales etiquetadas y se aplican índices de aproximación como **HNSW** (*Hierarchical Navigable Small World*):

```sql
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE document_chunks (
  id BIGSERIAL PRIMARY KEY,
  document_id UUID NOT NULL,
  content TEXT NOT NULL,
  chunk_index INT NOT NULL,
  embedding vector(1536) NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX ON document_chunks USING hnsw (embedding vector_cosine_ops);
```

Los índices HNSW construyen grafos multicapa que permiten consultas vectoriales en tiempo sub-milisegundo (3.8 ms a P50 en servidores PostgreSQL), superando en tasa de acierto y latencia a índices basados en clústeres como IVFFlat.

### Puntuación (Score) y Funciones de Coincidencia (RPC)
El **Score** o puntuación de similitud es el valor numérico (normalmente entre 0.0 y 1.0) que cuantifica qué tan relevante es un fragmento con respecto a la consulta. En procedimientos almacenados de base de datos (`PL/pgSQL`), las búsquedas se envuelven en funciones de procedimiento remoto (RPC) como `match_documents`:

```sql
CREATE OR REPLACE FUNCTION match_documents(
  query_embedding vector(1536),
  match_threshold FLOAT DEFAULT 0.78,
  match_count INT DEFAULT 10
)
RETURNS TABLE (id BIGINT, content TEXT, similarity FLOAT)
LANGUAGE plpgsql AS $$
BEGIN
  RETURN QUERY
  SELECT d.id, d.content,
    (1 - (d.embedding <=> query_embedding)) AS similarity
  FROM document_chunks d
  WHERE (1 - (d.embedding <=> query_embedding)) > match_threshold
  ORDER BY d.embedding <=> query_embedding
  LIMIT match_count;
END;
$$;
```

### Integración en InsForge
**InsForge** es una plataforma backend de código abierto orientada al desarrollo de aplicaciones con agentes de Inteligencia Artificial. Incluye la extensión `pgvector` activada por defecto en cada proyecto PostgreSQL, proporcionando SDKs en TypeScript y Python para conectar modelos de embeddings, ejecutar migraciones de base de datos y realizar invocaciones RPC simplificadas hacia el motor relacional.

---

## 4. Capas de Middleware y Enrutamiento: LLM Gateway y OpenRouter

Conforme las aplicaciones de Inteligencia Artificial escalan en producción, la dependencia directa de la API de un único proveedor genera vulnerabilidades de disponibilidad, límites de tasa (*rate limits*) y costos imprevistos.

### Model Gateway / LLM Gateway
Un **Model Gateway** (o *LLM Gateway*) es una capa de middleware situada entre la aplicación cliente y los proveedores de modelos de lenguaje. Sus funciones primarias abarcan:
1.  **Interfaz Unificada**: Normaliza las llamadas API de múltiples proveedores bajo un formato estándar (comúnmente la especificación de OpenAI), permitiendo cambiar de modelo modificando un único parámetro.
2.  **Conmutación por Error (Failover)**: Detecta caídas de servicio o errores 503 en un proveedor primario y redirige automáticamente la solicitud a un modelo alternativo configurado en la cadena de respaldo.
3.  **Control de Costos y Límite de Gasto**: Permite establecer presupuestos por clave API o por equipo, aplicando reglas de enrutamiento inteligentes según costo o latencia.
4.  **Observabilidad y Trazabilidad**: Centraliza métricas de latencia, conteo de tokens y registros de auditoría sin necesidad de dispersar la lógica en la capa de aplicación.

### OpenRouter (OpenRoute)
**OpenRouter** es una plataforma administrada de LLM Gateway que proporciona acceso a más de 400 modelos y 70 proveedores a través de un único punto de entrada global. 

La integración mediante SDKs estándar de OpenAI se realiza ajustando el punto de enlace base (`base_url`) y la clave API del gateway:

```typescript
import OpenAI from 'openai';

const client = new OpenAI({
  baseURL: 'https://openrouter.ai/api/v1',
  apiKey: process.env.OPENROUTER_API_KEY,
});

const response = await client.chat.completions.create({
  model: 'openai/gpt-4o',
  extra_body: {
    models: ['anthropic/claude-3-5-sonnet', 'meta-llama/llama-3-70b-instruct']
  },
  messages: [{ role: 'user', content: 'Analiza este informe técnico.' }]
});
```

OpenRouter también soporta el acceso a modelos de embeddings (como `openai/text-embedding-3-small`), integrándose directamente con plataformas como InsForge y Supabase para canalizaciones RAG con soporte multimodelo.

---

## 5. Computación en el Borde: Edge Functions, Deno y Herramientas CLI

La ejecución de las etapas de recuperación e inferencia en canalizaciones RAG requiere infraestructuras distribuidas de baja latencia.

### Edge Functions
Las **Edge Functions** son funciones serverless escritas en TypeScript que se ejecutan globalmente en nodos de red distribuidos en el borde (*edge*), cerca de los usuarios finales. En arquitecturas RAG, las Edge Functions asumen la responsabilidad de:
*   Recibir la consulta del usuario mediante endpoints HTTP seguros.
*   Validar encabezados de autorización y tokens JWT de Supabase o InsForge.
*   Invocaciones síncronas a modelos de embedding y ejecución de consultas RPC en PostgreSQL.
*   Orquestar la respuesta final del LLM en tiempo real mediante *streaming* de eventos enviados por el servidor (SSE).

### Deno
**Deno** es un entorno de ejecución (*runtime*) moderno, de código abierto y seguro para JavaScript y TypeScript. Es el motor underlying que impulsa las Edge Functions en plataformas como Supabase. Sus principales características teóricas y operacionales incluyen:
*   **Soporte Nativo de TypeScript**: No requiere pasos intermedios de compilación o transpilación.
*   **Portabilidad y Compatibilidad WASM**: Permite ejecutar funciones localmente y en infraestructura autohospedada con idéntico comportamiento.
*   **Seguridad por Defecto**: Requiere permisos explícitos para acceso a red, variables de entorno y sistema de archivos.

### CLI (Command Line Interface)
La **CLI** (Interfaz de Línea de Comandos) es la herramienta de desarrollo que permite administrar el ciclo de vida completo de la infraestructura en el entorno local del desarrollador:
*   **Desarrollo Local y Paridad**: Comandos como `supabase functions serve` ejecutan un runtime de Deno local idéntico al entorno de producción.
*   **Gestión de Secretos**: Permite configurar variables de entorno para API keys (`supabase secrets set`).
*   **Migraciones de Base de Datos**: Aplica esquemas SQL, activa la extensión `pgvector` y despliega funciones almacenadas de manera automatizada.

---

## 6. Cuadro Sinóptico y Matriz de Integración de los Conceptos

Para sintetizar el marco teórico, la siguiente matriz relaciona la totalidad de los 18 conceptos en sus respectivas capas dentro de la arquitectura de un sistema RAG en producción:

| Capa Arquitectónica | Conceptos Clave | Función Teórica y Operativa |
| :--- | :--- | :--- |
| **Paradigma RAG** | `RAG`, `Retrieval`, `Augmented`, `Generation` | Marco conceptual para combinar la búsqueda de contexto no paramétrico con la síntesis del LLM. |
| **Ingesta de Datos** | `Chunks`, `Overlap` | División del texto en fragmentos (p. ej., 512 tokens) con solapamiento (p. ej., 50 tokens) para conservar contexto. |
| **Vectorización** | `Embedding`, `Embedding Model`, `text-embedding-3-small` | Transformación de texto en vectores matemáticos de 1536 o 512 dimensiones mediante modelos optimizados. |
| **Almacenamiento Vectorial** | `pgvector`, `Score`, `InsForge` | Extensión de PostgreSQL con índices HNSW y distancia coseno para filtrar por puntuación de similitud. |
| **Capa de Inferencia** | `LLM`, `Model Gateway`, `OpenRoute` (OpenRouter) | Modelos de lenguaje enrutados a través de middlewares con fallback automático y abstracción de APIs. |
| **Ejecución y Despliegue** | `Edge Functions`, `Deno`, `CLI` | Infraestructura serverless TypeScript ejecutada en el borde para orquestación RAG de baja latencia. |

---

## Conclusión

El marco teórico expuesto demuestra que el éxito de una implementación RAG en producción no depende de un componente aislado, sino de la integración coherente de su cadena tecnológica: desde una estrategia rigurosa de chunking y overlap, pasando por la eficiencia vectorial de `pgvector` y `text-embedding-3-small`, hasta la resiliencia en la capa de inferencia que proporcionan los Model Gateways como OpenRouter y la baja latencia de las Edge Functions en Deno.
