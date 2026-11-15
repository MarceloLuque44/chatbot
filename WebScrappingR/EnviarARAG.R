# Enviar información scrapeada a InsForge para que el RAG funcione con los datos de R
#
# Este script:
#   1. Lee configuración de InsForge y OpenRouter desde variables de entorno
#   2. Extrae texto de una página web (rvest, igual que los ejemplos del proyecto)
#   3. Divide el texto en fragmentos (chunks)
#   4. Genera embeddings de cada fragmento con OpenRouter
#   5. Inserta fragmentos + embeddings en la tabla `documentos` de InsForge (REST/PostgREST)
#   6. Incluye una función de consulta (match_documentos) para recuperar contexto de RAG
#
# Requisitos previos en el backend de InsForge (ejecutar una sola vez con insforge-cli):
#   - Extensión pgvector habilitada
#   - Tabla `documentos` con columna `embedding vector(1536)`
#   - Función RPC `match_documentos(query_embedding, match_count, match_threshold)`
#   - RLS y permisos otorgados a `anon`/`authenticated` sobre la tabla
#
# Variables de entorno necesarias:
#   INSFORGE_URL        -> https://94e9iaup.us-east.insforge.app
#   INSFORGE_ANON_KEY   -> anon key del proyecto (npx -y @insforge/cli secrets get ANON_KEY)
#   OPENROUTER_API_KEY  -> clave de OpenRouter para embeddings
#   OPENROUTER_EMBED_MODEL (opcional, default: openai/text-embedding-3-small, 1536 dims)

# ------------------------------------------------------------------
# Paso 1: Instalar y cargar paquetes necesarios
# ------------------------------------------------------------------
# install.packages(c("httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr"))
library(httr2)      # peticiones HTTP a InsForge y OpenRouter
library(rvest)      # web scraping (igual que EjWebScrapping.R / EjEnlacesLosTiempos.R)
library(dplyr)      # manipulación de datos con tuberías
library(jsonlite)   # serialización JSON
library(stringr)    # manejo de strings
library(readr)      # lectura de .env si existe

# ------------------------------------------------------------------
# Paso 2: Cargar configuración desde entorno o archivo .env
# ------------------------------------------------------------------
cargar_config <- function() {
  env_file <- file.path(".env")
  if (file.exists(env_file)) {
    lineas <- read_lines(env_file, skip_empty = TRUE)
    for (linea in lineas) {
      linea <- str_trim(linea)
      if (startsWith(linea, "#") || !str_detect(linea, "=")) next
      partes <- str_split(linea, "=", n = 2, simplify = TRUE)[1, ]
      clave <- str_trim(partes[1])
      valor <- str_trim(partes[2])
      valor <- gsub('^"|"$', "", valor)
      if (Sys.getenv(clave) == "") do.call(Sys.setenv, setNames(list(valor), clave))
    }
  }

  config <- list(
    insforge_url     = Sys.getenv("INSFORGE_URL"),
    insforge_anon_key = Sys.getenv("INSFORGE_ANON_KEY"),
    openrouter_key   = Sys.getenv("OPENROUTER_API_KEY"),
    embed_model      = Sys.getenv("OPENROUTER_EMBED_MODEL")
  )
  if (is.null(config$embed_model) || config$embed_model == "") {
    config$embed_model <- "openai/text-embedding-3-small"
  }

  faltantes <- names(config)[!nzchar(config)]
  if (length(faltantes) > 0) {
    stop("Faltan variables de entorno obligatorias: ", paste(faltantes, collapse = ", "),
         "\nDefiní INSFORGE_URL, INSFORGE_ANON_KEY y OPENROUTER_API_KEY (en .env o entorno).")
  }

  message("Config cargada: URL=", config$insforge_url, " | modelo embeddings=", config$embed_model)
  invisible(config)
}

config <- cargar_config()

# ------------------------------------------------------------------
# Paso 3: Construir clientes HTTP base
# ------------------------------------------------------------------
insforge_base <- request(config$insforge_url) %>%
  req_url_path("rest/v1") %>%
  req_headers(
    apikey = config$insforge_anon_key,
    Authorization = paste("Bearer", config$insforge_anon_key),
    `Content-Type` = "application/json",
    Accept = "application/json"
  )

openrouter_base <- request("https://openrouter.ai/api/v1") %>%
  req_headers(
    Authorization = paste("Bearer", config$openrouter_key),
    `Content-Type` = "application/json"
  )

# ------------------------------------------------------------------
# Paso 4: Función para extraer texto de una página web
# ------------------------------------------------------------------
extraer_texto_pagina <- function(url, selectores = c("article", "main", "p", "h1", "h2", "h3")) {
  message("Extrayendo texto de: ", url)
  pagina <- tryCatch(
    read_html(url),
    error = function(e) stop("No se pudo leer la URL ", url, ": ", e$message)
  )

  partes <- pagina %>%
    html_elements(paste(selectores, collapse = ",")) %>%
    html_text(trim = TRUE) %>%
    str_squash()

  texto <- paste(partes, collapse = "\n") %>%
    str_squash()

  if (str_length(texto) == 0) {
    warning("No se extrajo texto de ", url)
  }

  tibble::tibble(
    url = url,
    contenido = texto,
    extraido_en = Sys.time()
  )
}

# ------------------------------------------------------------------
# Paso 5: Dividir texto en fragmentos (chunks) por caracteres
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# Paso 6: Generar embeddings con OpenRouter (uno o varios textos)
# ------------------------------------------------------------------
generar_embeddings <- function(textos, modelo = config$embed_model) {
  if (length(textos) == 0) return(list())

  cuerpo <- list(
    model = modelo,
    input = as.list(textos),
    encoding_format = "float"
  )

  resp <- tryCatch({
    req <- openrouter_base %>%
      req_url_path("embeddings") %>%
      req_body_json(cuerpo) %>%
      req_timeout(120)
    req_perform(req)
  }, error = function(e) stop("Error llamando a OpenRouter embeddings: ", e$message))

  if (resp_status(resp) >= 400) {
    stop("OpenRouter respondió ", resp_status(resp), ": ", resp_body_string(resp))
  }

  body <- resp_body_json(resp)
  datos <- body$data
  embeddings <- lapply(datos, function(d) d$embedding)
  nombres <- vapply(datos, function(d) d$index, integer(1))
  names(embeddings) <- as.character(nombres)
  embeddings[order(as.integer(names(embeddings)))]
}

# ------------------------------------------------------------------
# Paso 7: Insertar documentos + embeddings en InsForge (tabla `documentos`)
# ------------------------------------------------------------------
insertar_documentos <- function(df_documentos, tabla = "documentos") {
  if (nrow(df_documentos) == 0) {
    warning("No hay documentos para insertar.")
    return(invisible(NULL))
  }

  filas <- lapply(seq_len(nrow(df_documentos)), function(i) {
    fila <- df_documentos[i, , drop = FALSE]
    list(
      contenido = fila$contenido[[1]],
      embedding = fila$embedding[[1]],
      source_url = fila$url[[1]],
      chunk_index = as.integer(fila$chunk_index[[1]]),
      embed_model = config$embed_model,
      created_at = format(fila$extraido_en[[1]], "%Y-%m-%dT%H:%M:%S%z")
    )
  })

  cuerpo <- toJSON(filas, auto_unbox = TRUE, null = "null")

  resp <- tryCatch({
    req <- insforge_base %>%
      req_url_path(tabla) %>%
      req_body_raw(cuerpo, type = "application/json") %>%
      req_headers(Prefer = "return=representation") %>%
      req_timeout(120)
    req_perform(req)
  }, error = function(e) stop("Error insertando en InsForge: ", e$message))

  if (resp_status(resp) >= 400) {
    stop("InsForge respondió ", resp_status(resp), ": ", resp_body_string(resp))
  }

  message("Insertados ", nrow(df_documentos), " fragmentos en la tabla '", tabla, "'.")
  invisible(resp_body_json(resp))
}

# ------------------------------------------------------------------
# Paso 8: Función de consulta RAG (recuperar contexto con match_documentos)
# ------------------------------------------------------------------
buscar_contexto <- function(pregunta, tabla_rpc = "match_documentos", match_count = 5, match_threshold = 0.78) {
  emb <- generar_embeddings(pregunta, config$embed_model)
  query_embedding <- emb[[1]]

  cuerpo <- list(
    query_embedding = query_embedding,
    match_count = match_count,
    match_threshold = match_threshold
  )

  resp <- tryCatch({
    req <- insforge_base %>%
      req_url_path("rpc", tabla_rpc) %>%
      req_body_json(cuerpo) %>%
      req_timeout(120)
    req_perform(req)
  }, error = function(e) stop("Error consultando match_documentos: ", e$message))

  if (resp_status(resp) >= 400) {
    stop("InsForge respondió ", resp_status(resp), ": ", resp_body_string(resp))
  }

  docs <- resp_body_json(resp)
  if (length(docs) == 0) return(character(0))

  vapply(docs, function(d) d$contenido %||% d$content %||% "", character(1))
}

`%||%` <- function(a, b) if (!is.null(a) && length(a) > 0 && !all(is.na(a))) a else b

# ------------------------------------------------------------------
# Paso 9: Ejemplo de uso completo (ejecutar al correr el script)
# ------------------------------------------------------------------
if (sys.nframe() == 0) {
  url_objetivo <- "https://www.lostiempos.com/actualidad/pais"

  datos <- extraer_texto_pagina(url_objetivo)

  chunks <- dividir_en_chunks(datos$contenido[[1]], tamano = 800, solapamiento = 150)

  message("Generando embeddings para ", length(chunks), " fragmentos...")
  embeddings <- generar_embeddings(chunks)

  df_insert <- tibble::tibble(
    url = datos$url[[1]],
    contenido = chunks,
    embedding = embeddings,
    chunk_index = seq_along(chunks) - 1L,
    extraido_en = datos$extraido_en[[1]]
  )

  insertar_documentos(df_insert, tabla = "documentos")

  # Ejemplo de consulta RAG
  contexto <- buscar_contexto("¿Cuáles son las noticias principales del país?")
  if (length(contexto) > 0) {
    message("\nContexto recuperado para RAG:\n", paste(contexto, collapse = "\n\n---\n\n"))
  } else {
    message("\nNo se recuperó contexto relevante.")
  }

  message("\nProceso finalizado. Los datos ya están en InsForge para el RAG.")
}
