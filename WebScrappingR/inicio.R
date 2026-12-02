  # Punto de entrada: scraping de Los Tiempos + ingesta en InsForge
  #
  # Hace las dos cosas en una sola ejecución:
  #   1. Recorre todas las páginas del listado de actualidad/pais.
  #   2. Acumula todos los artículos en el data.frame `resultados`.
  #   3. Envía los documentos a /ingest en lotes de 20.
  #
  # Uso:
  #   Rscript WebScrappingR/inicio.R
  #   Rscript WebScrappingR/inicio.R   # desde WebScrappingR/ también funciona
  #
  # Variables opcionales para pruebas:
RAG_MAX_PAGINAS=2       # recorrer solo la primera página
RAG_MAX_ARTICULOS=30     # ingestar solo los primeros 2 artículos
RAG_PAUSA_SEGUNDOS=0.2  # pausa entre páginas del listado
  
  # ------------------------------------------------------------------
  # Ubicar el directorio del script para funcionar desde la raíz o
  # desde WebScrappingR/ (RStudio).
  # ------------------------------------------------------------------
  args <- commandArgs(trailingOnly = FALSE)
  archivo_arg <- grep("^--file=", args, value = TRUE)
  
  if (length(archivo_arg) > 0) {
    script_dir <- dirname(normalizePath(sub("^--file=", "", archivo_arg[1])))
  } else {
    script_dir <- getwd()
  }
  
  # Si se ejecuta desde la raíz, entrar a WebScrappingR/
  if (basename(script_dir) != "WebScrappingR" &&
      dir.exists(file.path(script_dir, "WebScrappingR"))) {
    script_dir <- file.path(script_dir, "WebScrappingR")
  }
  
  if (dir.exists(script_dir)) {
    setwd(script_dir)
  }
  
  # ------------------------------------------------------------------
  # Cargar configuración, funciones de ingesta y funciones de scraping.
  # Los bloques if (sys.nframe() == 0) de esos archivos no se ejecutan
  # al hacer source().
  # ------------------------------------------------------------------
  source("EnviarARAG.R")
  source("ScrappingLosTiempos.R")
  
  # ------------------------------------------------------------------
  # Configuración del recorrido
  # ------------------------------------------------------------------
  url_base <- "https://www.lostiempos.com/actualidad/pais"
  
  max_paginas <- RAG_MAX_PAGINAS
  if (is.na(max_paginas) || max_paginas <= 0) {
    max_paginas <- Inf
  }
  
  pausa_segundos <- RAG_PAUSA_SEGUNDOS
  if (is.na(pausa_segundos) || pausa_segundos < 0) {
    pausa_segundos <- 0.2
  }
  
  # ------------------------------------------------------------------
  # 1. Scraping de todas las páginas
  # ------------------------------------------------------------------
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
  
  # ------------------------------------------------------------------
  # 2. Preparar documentos y enviarlos a /ingest
  # ------------------------------------------------------------------
  documentos <- data.frame(
    text = normalizar_texto(resultados$texto_completo),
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
