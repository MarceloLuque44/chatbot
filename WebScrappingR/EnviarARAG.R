# Enviar información scrapeada a InsForge para que el RAG funcione con los datos de R
#
# Este script:
#   1. Lee configuración de InsForge desde variables de entorno
#   2. Extrae texto de páginas web (rvest)
#   3. Divide el texto en fragmentos (chunks)
#   4. Envía fragmentos a la función edge /ingest de InsForge (genera embeddings + guarda en pgvector)
#   5. Consulta RAG a través de la función edge /ask de InsForge
#
# Requisitos previos en el backend de InsForge (ejecutar una sola vez):
#   - Funciones edge desplegadas: /ingest y /ask
#   - Tabla `documentos` con pgvector accesible desde las funciones
#
# Variables de entorno necesarias:
#   INSFORGE_URL        -> https://94e9iaup.us-east.insforge.app
#   INSFORGE_ANON_KEY   -> anon key del proyecto (npx -y @insforge/cli secrets get ANON_KEY)
#   (OPENROUTER_API_KEY ya no se usa aquí: /ingest genera los embeddings internamente)

# ------------------------------------------------------------------
# Paso 1: Instalar y cargar paquetes necesarios
# ------------------------------------------------------------------
# install.packages(c("httr2", "rvest", "dplyr", "jsonlite", "stringr", "readr"))
library(httr2)      # peticiones HTTP a InsForge functions
library(rvest)      # web scraping (igual que EjWebScrapping.R / EjEnlacesLosTiempos.R)
library(dplyr)      # manipulación de datos con tuberías
library(jsonlite)   # serialización JSON
library(stringr)    # manejo de strings
library(readr)      # lectura de .env si existe

# ------------------------------------------------------------------
# Paso 2: Cargar configuración desde entorno o archivo .env
# ------------------------------------------------------------------
# Busca archivos tanto en el directorio actual como en WebScrappingR/
localizar_archivo <- function(nombre) {
  candidatos <- c(nombre, file.path("WebScrappingR", nombre))
  encontrado <- candidatos[file.exists(candidatos)][1]
  if (is.na(encontrado)) {
    stop("No se encontró ", nombre, ". Ejecutá el script desde la raíz del proyecto o desde WebScrappingR/.")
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
      if (Sys.getenv(clave) == "") do.call(Sys.setenv, setNames(list(valor), clave))
    }
  }

  config <- list(
    insforge_url = Sys.getenv("INSFORGE_URL"),
    insforge_anon_key = Sys.getenv("INSFORGE_ANON_KEY")
  )

  faltantes <- names(config)[!nzchar(config)]
  if (length(faltantes) > 0) {
    stop("Faltan variables de entorno obligatorias: ", paste(faltantes, collapse = ", "),
         "\nDefiní INSFORGE_URL y INSFORGE_ANON_KEY (en .env o entorno).")
  }

  message("Config cargada: URL=", config$insforge_url)
  invisible(config)
}

config <- cargar_config()

# ------------------------------------------------------------------
# Paso 3: Construir clientes HTTP base para las funciones edge
# ------------------------------------------------------------------
# URLs de las funciones edge derivadas de INSFORGE_URL.
# Opcionalmente se pueden sobreescribir con INSFORGE_FUNCTIONS_BASE_URL,
# INSFORGE_INGEST_URL o INSFORGE_ASK_URL.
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

headers_base <- list(
  `Content-Type` = "application/json"
)

# Agregar Authorization si hay anon key disponible y no es placeholder
if (nzchar(config$insforge_anon_key) && config$insforge_anon_key != "TU_ANON_KEY_AQUI") {
  headers_base$Authorization <- paste("Bearer", config$insforge_anon_key)
} else {
  warning("INSFORGE_ANON_KEY no esta configurada (todavia es el placeholder). Las funciones pueden rechazar la peticion.")
}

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
# Paso 6: Enviar documentos a la función edge /ingest de InsForge
# ------------------------------------------------------------------
# /ingest espera: { documents: [{ text: string, source: string }] }
# Respuesta: { ok: boolean, results: [{source, ok, chunks?, inserted?, error?}], ... }
ingestar_documentos <- function(documentos, urls_ingest = ingest_url_candidates, headers = headers_base) {
  if (length(documentos) == 0) {
    warning("No hay documentos para ingestar.")
    return(invisible(NULL))
  }

  # documentos es un data.frame con columnas: text (text) y source (source)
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
      cuerpo_error <- tryCatch(resp_body_string(resp), error = function(e) "<no se pudo leer el body>")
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
        warning("No se pudo indexar ", fallido$source, ": ",
                fallido$error %||% "error desconocido", call. = FALSE)
      }
    }
    return(invisible(resultado))
  }

  stop("Todos los URLs de /ingest fallaron. Ultimo error: ", ultimo_error)
}

`%||%` <- function(a, b) if (!is.null(a) && length(a) > 0 && !all(is.na(a))) a else b

# ------------------------------------------------------------------
# Paso 7: Hacer una pregunta RAG a través de la función edge /ask
# ------------------------------------------------------------------
# /ask espera: { question: string }
# Respuesta: { answer: string, sources: [{id, source, chunk_index, similarity, content}], model: string }
hacer_pregunta_rag <- function(pregunta, urls_ask = ask_url_candidates, headers = headers_base) {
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
      cuerpo_error <- tryCatch(resp_body_string(resp), error = function(e) "<no se pudo leer el body>")
      ultimo_error <<- paste("HTTP", resp_status(resp), ":", cuerpo_error)
      message("URL fallo (", resp_status(resp), "): ", cuerpo_error)
      next
    }

    return(resp_body_json(resp))
  }

  stop("Todos los URLs de /ask fallaron. Ultimo error: ", ultimo_error)
}

# ------------------------------------------------------------------
# Paso 8: Ejemplo de uso completo (ejecutar al correr el script)
# ------------------------------------------------------------------
if (sys.nframe() == 0) {
  # Cargar funciones de scraping y recorrer todas las paginas disponibles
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

  # Preparar documentos para ingestar (uno por articulo, source = URL del articulo)
  # normalizar_texto() se aplica de nuevo como red de seguridad.
  documentos <- data.frame(
    text = normalizar_texto(resultados$texto_completo),
    source = resultados$url,
    stringsAsFactors = FALSE
  )

  # Filtrar documentos vacios y duplicados
  documentos <- documentos[nzchar(documentos$text) & nzchar(documentos$source), , drop = FALSE]
  documentos <- documentos[!duplicated(documentos$source), , drop = FALSE]

  # Permite limitar la ingesta para pruebas: RAG_MAX_ARTICULOS=3
  limite <- suppressWarnings(as.integer(Sys.getenv("RAG_MAX_ARTICULOS")))
  if (!is.na(limite) && limite > 0) {
    documentos <- head(documentos, limite)
  }

  if (nrow(documentos) == 0) {
    stop("No hay documentos con texto para ingestar.")
  }

  # El backend acepta como maximo 20 documentos por request
  tamano_lote <- 20
  for (inicio in seq(1, nrow(documentos), by = tamano_lote)) {
    fin <- min(inicio + tamano_lote - 1, nrow(documentos))
    lote <- documentos[inicio:fin, , drop = FALSE]
    message("Ingestando lote ", ceiling(inicio / tamano_lote), " (",
            nrow(lote), " documentos)...")
    ingestar_documentos(lote)
  }

  message("Total ingestado: ", nrow(documentos), " documentos.")

  # Ejemplo de consulta RAG
  message("\nConsultando RAG con /ask...")
  respuesta <- hacer_pregunta_rag("¿Cuáles son las noticias principales del país?")

  cat("\n--- Respuesta RAG ---\n")
  cat(respuesta$answer, "\n")
  cat("\n--- Fuentes ---\n")
  if (!is.null(respuesta$sources) && length(respuesta$sources) > 0) {
    for (s in respuesta$sources) {
      cat("- [", round(s$similarity, 3), "] ", s$source, " (chunk ", s$chunk_index, "): ",
          substr(s$content, 1, 200), "...\n", sep = "")
    }
  } else {
    cat("(sin fuentes)\n")
  }

  message("\nProceso finalizado. Los datos ya están en InsForge para el RAG.")
}
