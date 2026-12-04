# Ingesta de articulos scrapeados mediante el webhook de n8n.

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

  invisible(NULL)
}

cargar_config()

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
# Paso 6: Enviar cada articulo como archivo de texto al webhook de n8n
# La URL de origen se incluye en el texto; no se garantiza como metadato.
ingestar_documentos <- function(documentos) {
  if (!is.data.frame(documentos) || !all(c("text", "source") %in% names(documentos))) {
    stop("Se requiere un data.frame con columnas text y source.")
  }
  if (nrow(documentos) == 0) return(invisible(NULL))

  url <- Sys.getenv("N8N_INGEST_URL", "https://proyectosautom.app.n8n.cloud/webhook/rag-ingest")
  header <- Sys.getenv("N8N_INGEST_HEADER")
  token <- Sys.getenv("N8N_INGEST_TOKEN")
  if (!nzchar(header) || !nzchar(token)) {
    stop("Configura N8N_INGEST_HEADER y N8N_INGEST_TOKEN en .env antes de ingestar.")
  }
  timeout <- suppressWarnings(as.numeric(Sys.getenv("N8N_INGEST_TIMEOUT", "300")))
  if (is.na(timeout) || timeout <= 0) stop("N8N_INGEST_TIMEOUT debe ser un numero positivo.")

  for (i in seq_len(nrow(documentos))) {
    archivo <- tempfile(pattern = "articulo-", fileext = ".txt")
    tryCatch({
      writeLines(enc2utf8(paste0("Fuente: ", documentos$source[[i]], "\n\n", documentos$text[[i]])),
                 archivo, useBytes = TRUE)
      message("Enviando documento ", i, "/", nrow(documentos), ": ", documentos$source[[i]])
      req <- request(url) %>%
        req_headers(!!!setNames(list(token), header)) %>%
        req_body_multipart(file = curl::form_file(archivo, type = "text/plain")) %>%
        req_timeout(timeout) %>%
        req_error(is_error = function(resp) FALSE)
      resp <- tryCatch(req_perform(req), error = function(e) {
        stop("Fallo o timeout para ", documentos$source[[i]],
             ". El servidor podria haber indexado el archivo; verifica antes de reintentar. Detalle: ",
             conditionMessage(e), call. = FALSE)
      })
      if (resp_status(resp) >= 400) {
        stop("La ingesta de ", documentos$source[[i]], " devolvio HTTP ", resp_status(resp),
             ". Verifica el webhook y la configuracion antes de reintentar.", call. = FALSE)
      }
      message("Webhook completado para ", documentos$source[[i]], " (HTTP ", resp_status(resp), ").")
    }, finally = unlink(archivo))
  }
  invisible(NULL)
}

# Paso 7: Consultar el webhook de chat de n8n.
hacer_pregunta_rag <- function(pregunta, session_id = paste0("r-", format(Sys.time(), "%Y%m%d%H%M%S"))) {
  url <- Sys.getenv("N8N_CHAT_URL", "https://proyectosautom.app.n8n.cloud/webhook/e27ba34f-ea05-48b1-8524-9a112e357560/chat")
  resp <- request(url) %>%
    req_body_json(list(action = "sendMessage", sessionId = session_id, chatInput = pregunta)) %>%
    req_timeout(120) %>%
    req_perform()
  resultado <- resp_body_json(resp)
  if (!is.character(resultado$output) || length(resultado$output) != 1) {
    stop("La respuesta del chat no contiene output valido.")
  }
  resultado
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

  ingestar_documentos(documentos)
  message("Proceso finalizado. Webhook completado para ", nrow(documentos), " documentos.")
}
