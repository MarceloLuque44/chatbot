# ejemplo de web crawling estructurado en funciones
# extrae enlaces <a> de Los Tiempos (actualidad/pais) y filtra por longitud de texto

# ------------------------------------------------------------------
# Paso 1: Instalar y cargar paquetes necesarios
# ------------------------------------------------------------------
# install.packages("rvest")  # descomenta si no tienes rvest instalado
# install.packages("dplyr")  # descomenta si no tienes dplyr instalado
library(rvest)   # web scraping/crawling
library(dplyr)   # manipulacion de datos

# ------------------------------------------------------------------
# Funcion auxiliar: leer_html_con_reintentos
# Reintenta la descarga ante errores transitorios de conexion
# ------------------------------------------------------------------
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

  stop("No se pudo leer ", url, " despues de ", intentos, " intentos: ", ultimo_error)
}

# ------------------------------------------------------------------
# Funcion auxiliar: normalizar_texto
# Normaliza el texto extraido del HTML:
#   - decodifica entidades HTML remanentes
#   - reemplaza comillas tipograficas, guiones y otros Unicode
#   - elimina comillas dobles y simples (conserva apostrofes internos)
#   - colapsa espacios, tabs y saltos de linea redundantes
# El parametro quitar_comillas = FALSE conserva las comillas rectas.
# ------------------------------------------------------------------
normalizar_texto <- function(texto, quitar_comillas = TRUE) {
  if (length(texto) == 0) return(character(0))

  texto <- enc2utf8(as.character(texto))

  # 1. Entidades HTML que html_text() no siempre decodifica
  entidades <- c(
    "&quot;" = "\"", "&#34;" = "\"", "&#39;" = "'", "&apos;" = "'",
    "&nbsp;" = " ", "&lt;" = "<", "&gt;" = ">", "&amp;" = "&",
    "&aacute;" = "\u00E1", "&eacute;" = "\u00E9", "&iacute;" = "\u00ED",
    "&oacute;" = "\u00F3", "&uacute;" = "\u00FA", "&ntilde;" = "\u00F1",
    "&Aacute;" = "\u00C1", "&Eacute;" = "\u00C9", "&Iacute;" = "\u00CD",
    "&Oacute;" = "\u00D3", "&Uacute;" = "\u00DA", "&Ntilde;" = "\u00D1",
    "&uuml;" = "\u00FC", "&Uuml;" = "\u00DC",
    "&iquest;" = "\u00BF", "&iexcl;" = "\u00A1",
    "&laquo;" = "\u00AB", "&raquo;" = "\u00BB",
    "&ndash;" = "\u2013", "&mdash;" = "\u2014", "&hellip;" = "\u2026",
    "&deg;" = "\u00B0", "&euro;" = "\u20AC"
  )
  for (entidad in names(entidades)) {
    texto <- gsub(entidad, entidades[[entidad]], texto, fixed = TRUE)
  }
  # Segunda pasada para entidades escapadas dos veces (p. ej. &amp;quot;)
  for (entidad in names(entidades)) {
    texto <- gsub(entidad, entidades[[entidad]], texto, fixed = TRUE)
  }

  # 1b. Entidades numericas: &#233; y &#xE9;
  texto <- vapply(texto, function(valor) {
    if (is.na(valor)) return(NA_character_)
    coincidencias <- regmatches(
      valor,
      gregexpr("&#(?:[0-9]+|[xX][0-9A-Fa-f]+);", valor, perl = TRUE)
    )[[1]]
    if (length(coincidencias) == 0) return(valor)
    for (coincidencia in coincidencias) {
      codigo <- sub("^&#([xX]?)([0-9A-Fa-f]+);$", "\\1\\2", coincidencia)
      base <- if (grepl("^[xX]", codigo)) 16L else 10L
      numero <- suppressWarnings(strtoi(sub("^[xX]", "", codigo), base = base))
      reemplazo <- if (!is.na(numero) && numero > 0 && numero <= 0x10FFFF) {
        intToUtf8(numero)
      } else {
        ""
      }
      valor <- sub(coincidencia, reemplazo, valor, fixed = TRUE)
    }
    valor
  }, character(1), USE.NAMES = FALSE)

  # 2. Caracteres Unicode tipograficos e invisibles
  reemplazos <- c(
    "\u00A0" = " ", "\u2007" = " ", "\u2009" = " ", "\u202F" = " ",
    "\u201C" = "\"", "\u201D" = "\"", "\u201E" = "\"", "\u201F" = "\"",
    "\u00AB" = "\"", "\u00BB" = "\"", "\u2033" = "\"",
    "\u2018" = "'", "\u2019" = "'", "\u201A" = "'", "\u201B" = "'",
    "\u2032" = "'", "\u00B4" = "'", "`" = "'",
    "\u2013" = "-", "\u2014" = "-", "\u2212" = "-",
    "\u2026" = "...",
    "\u00AD" = "", "\u200B" = "", "\u200C" = "", "\u200D" = "",
    "\uFEFF" = ""
  )
  for (caracter in names(reemplazos)) {
    texto <- gsub(caracter, reemplazos[[caracter]], texto, fixed = TRUE)
  }

  # 3. Caracteres de control (se conservan \n y \t)
  texto <- gsub("[\\x01-\\x08\\x0B\\x0C\\x0E-\\x1F\\x7F]", "", texto, perl = TRUE)

  # 4. Tratamiento de comillas. Se quitan las comillas de citacion y se
  #    conservan los apostrofes dentro de una palabra (O'Brien, d'Elia).
  if (isTRUE(quitar_comillas)) {
    texto <- gsub("(?<=\\p{L})'(?=\\p{L})", "__APOSTROFE__", texto, perl = TRUE)
    texto <- gsub("\"", " ", texto, fixed = TRUE)
    texto <- gsub("'", " ", texto, fixed = TRUE)
    texto <- gsub("__APOSTROFE__", "'", texto, fixed = TRUE)
  }

  # 5. Espacios: tabs y espacios multiples pasan a un espacio simple
  texto <- gsub("\\h+", " ", texto, perl = TRUE)
  texto <- gsub(" {2,}", " ", texto, perl = TRUE)
  texto <- gsub(" *\n *", "\n", texto, perl = TRUE)
  texto <- gsub("\n{3,}", "\n\n", texto, perl = TRUE)

  # 6. Quitar el espacio que queda antes de un signo de puntuacion
  texto <- gsub(" +([,.;:!?])", "\\1", texto, perl = TRUE)

  trimws(texto)
}

# ------------------------------------------------------------------
# Funcion auxiliar: limpiar_espacios
# Se mantiene como alias de normalizar_texto para el resto de las
# funciones del scraper.
# ------------------------------------------------------------------
limpiar_espacios <- function(texto, quitar_comillas = TRUE) {
  normalizar_texto(texto, quitar_comillas = quitar_comillas)
}

# ------------------------------------------------------------------
# Funcion auxiliar: extraer_titulo
# Obtiene el titulo desde el <h1> de la pagina del articulo
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# Funcion auxiliar: extraer_fecha_publicacion
# Lee .date-publish y normaliza "Publicado el DD/MM/AAAA a las HHhMM"
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# Funcion 1: obtener_enlaces
# Obtiene todos los enlaces <a> de una URL dada
# ------------------------------------------------------------------
obtener_enlaces_de_html <- function(pagina) {
  # Extrae el atributo href de todas las etiquetas <a> (sin espacios ni entidades)
  enlaces <- pagina %>%
    html_elements("a") %>%
    html_attr("href") %>%
    trimws() %>%
    gsub("&amp;", "&", ., fixed = TRUE)

  # Extrae y normaliza el texto visible de todas las etiquetas <a>
  textos <- pagina %>%
    html_elements("a") %>%
    html_text() %>%
    normalizar_texto()

  # Crea un data frame con texto y href
  data.frame(
    texto = textos,
    href  = enlaces,
    stringsAsFactors = FALSE
  )
}

obtener_enlaces <- function(url) {
  # Lee el HTML de la pagina y extrae sus enlaces
  obtener_enlaces_de_html(leer_html_con_reintentos(url))
}

# ------------------------------------------------------------------
# Funcion 2: limpiar_enlaces
# Filtra los enlaces seleccionando solo los que tengan texto
# con longitud mayor a 40 caracteres
# ------------------------------------------------------------------
limpiar_enlaces <- function(df, min_caracteres = 40) {
  # Quitar filas con NA o texto vacio
  df_limpio <- df %>%
    filter(!is.na(texto) & texto != "" & !is.na(href) & href != "")

  # Quitar anclas internas que empiezan con #
  df_limpio <- df_limpio %>%
    filter(!grepl("^#", href))

  # Seleccionar solo enlaces cuyo texto tenga mas de min_caracteres caracteres
  df_filtrado <- df_limpio %>%
    filter(nchar(texto) > min_caracteres)

  return(df_filtrado)
}

# ------------------------------------------------------------------
# Funcion 3: obtener_parrafos
# Obtiene todos los elementos <p> de una pagina dada su URL
# ------------------------------------------------------------------
obtener_parrafos_de_html <- function(pagina) {
  # Extrae y normaliza el texto de todas las etiquetas <p>
  parrafos <- pagina %>%
    html_elements("p") %>%
    html_text() %>%
    normalizar_texto()

  # Crea un data frame con los parrafos
  data.frame(
    parrafo = parrafos,
    stringsAsFactors = FALSE
  )
}

obtener_parrafos <- function(url) {
  # Lee el HTML de la pagina y extrae sus parrafos
  obtener_parrafos_de_html(leer_html_con_reintentos(url))
}

# ------------------------------------------------------------------
# Funcion 4: unir_parrafos
# Une todos los parrafos de un data frame en un solo texto
# ------------------------------------------------------------------
unir_parrafos <- function(df_parrafos, separador = "\n") {
  # Filtrar parrafos vacios o NA (incluye los que quedan vacios al normalizar)
  parrafos_validos <- df_parrafos %>%
    filter(!is.na(parrafo) & nzchar(trimws(parrafo)))

  # Normalizar de nuevo por si el data.frame llego sin pasar por el scraper
  parrafos_validos$parrafo <- normalizar_texto(parrafos_validos$parrafo)

  # Unir todos los parrafos en un solo texto con saltos de linea
  texto_unido <- paste(parrafos_validos$parrafo, collapse = separador)

  return(texto_unido)
}

# ------------------------------------------------------------------
# Funcion 5: obtener_detalle_articulo
# Descarga una sola vez el articulo y extrae titulo (h1), fecha de
# publicacion y cuerpo. Devuelve el texto con ambos metadatos.
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# Funcion 6: obtener_articulos_de_html
# Recorre una pagina de listado ya descargada y obtiene todos los
# articulos con titulo (h1), fecha de publicacion y texto completo
# ------------------------------------------------------------------
obtener_articulos_de_html <- function(pagina, max_articulos = Inf, urls_excluidas = character()) {
  # Obtener todos los enlaces de la pagina de listado ya descargada
  enlaces_df <- obtener_enlaces_de_html(pagina)

  # Filtrar solo enlaces validos que parezcan articulos
  enlaces_articulos <- enlaces_df %>%
    filter(!is.na(href) & href != "" & !grepl("^#", href)) %>%
    filter(grepl("/actualidad/", href))
  enlaces_articulos <- limpiar_enlaces(enlaces_articulos)

  # Evitar procesar dos veces el mismo articulo
  enlaces_articulos <- enlaces_articulos %>%
    distinct(href, .keep_all = TRUE)

  # Preparar data frame de resultados
  resultados <- data.frame(
    titulo = character(),
    fecha_publicacion = character(),
    texto_completo = character(),
    url = character(),
    stringsAsFactors = FALSE
  )

  # Recorrer cada enlace de articulo
  for (i in seq_len(nrow(enlaces_articulos))) {
    if (nrow(resultados) >= max_articulos) break
    href <- enlaces_articulos$href[i]

    # Construir URL absoluta si es relativa
    if (grepl("^/", href)) {
      url_articulo <- paste0("https://www.lostiempos.com", href)
    } else {
      url_articulo <- href
    }

    if (url_articulo %in% urls_excluidas) next

    titulo_enlace <- enlaces_articulos$texto[i]

    # Descargar el articulo una sola vez y extraer titulo, fecha y cuerpo
    detalle <- tryCatch(
      obtener_detalle_articulo(url_articulo, titulo_enlace),
      error = function(e) {
        warning("No se pudo procesar ", url_articulo, ": ",
                conditionMessage(e), call. = FALSE)
        NULL
      }
    )

    if (is.null(detalle)) next

    # Agregar al resultado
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

# ------------------------------------------------------------------
# Funcion 7: obtener_articulos_pagina
# Descarga una pagina de listado y devuelve sus articulos
# ------------------------------------------------------------------
obtener_articulos_pagina <- function(url_listado) {
  obtener_articulos_de_html(leer_html_con_reintentos(url_listado))
}

# ------------------------------------------------------------------
# Funcion 8: obtener_total_paginas
# Lee el paginador ("1 de 36") para conocer el total de paginas
# ------------------------------------------------------------------
obtener_total_paginas <- function(pagina) {
  actual <- pagina %>%
    html_element(".pager-current") %>%
    html_text(trim = TRUE)

  if (length(actual) == 0 || is.na(actual) || !nzchar(actual)) return(NA_integer_)

  coincidencia <- regmatches(actual, regexec("([0-9]+)\\s+de\\s+([0-9]+)", actual))[[1]]
  if (length(coincidencia) < 3) return(NA_integer_)

  as.integer(coincidencia[3])
}

# ------------------------------------------------------------------
# Funcion 9: obtener_siguiente_url
# Devuelve la URL de la pagina siguiente o NA si es la ultima
# ------------------------------------------------------------------
obtener_siguiente_url <- function(pagina, url_actual) {
  nodo <- pagina %>% html_element(".pager-next a")
  if (length(nodo) == 0) return(NA_character_)

  href <- html_attr(nodo, "href")
  if (length(href) == 0 || is.na(href) || !nzchar(href)) return(NA_character_)

  if (grepl("^https?://", href)) return(href)
  if (grepl("^/", href)) return(paste0("https://www.lostiempos.com", href))

  # Resolver un enlace relativo contra la URL actual
  base <- sub("\\?.*$", "", url_actual)
  base <- sub("/[^/]*$", "/", base)
  paste0(base, href)
}

# ------------------------------------------------------------------
# Funcion 10: obtener_todas_las_paginas
# Recorre todas las paginas del listado y acumula los resultados
# ------------------------------------------------------------------
obtener_todas_las_paginas <- function(url_base,
                                      max_paginas = Inf,
                                      pausa_segundos = 0.2,
                                      max_articulos = suppressWarnings(as.integer(Sys.getenv("RAG_MAX_ARTICULOS")))) {
  if (length(max_articulos) != 1 || is.na(max_articulos) || max_articulos <= 0) max_articulos <- Inf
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
      warning("Se detecto un bucle en la paginacion; se detiene el recorrido.", call. = FALSE)
      break
    }

    if (!is.na(max_paginas) && is.finite(max_paginas) && numero_pagina > max_paginas) {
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
        warning("No se pudo leer la pagina ", url_actual, ": ",
                conditionMessage(e), call. = FALSE)
        NULL
      }
    )
    if (is.null(pagina)) break

    if (is.na(total_paginas)) {
      total_paginas <- obtener_total_paginas(pagina)
    }

    articulos_pagina <- tryCatch(
      obtener_articulos_de_html(pagina, max_articulos = max_articulos - nrow(resultados),
                               urls_excluidas = resultados$url),
      error = function(e) {
        warning("No se pudieron extraer articulos de ", url_actual, ": ",
                conditionMessage(e), call. = FALSE)
        NULL
      }
    )

    if (!is.null(articulos_pagina)) {
      resultados <- bind_rows(resultados, articulos_pagina)
      resultados <- resultados %>%
        filter(!is.na(url) & nzchar(url)) %>%
        distinct(url, .keep_all = TRUE)
    }

    if (nrow(resultados) >= max_articulos) {
      message("Limite de articulos alcanzado (", max_articulos, ").")
      break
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

# ------------------------------------------------------------------
# Ejecucion directa: recorrer todas las paginas disponibles
# ------------------------------------------------------------------
if (sys.nframe() == 0) {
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
  articulos <- resultados

  cat("\n--- Resumen de articulos obtenidos ---\n")
  cat("Total de articulos:", nrow(articulos), "\n")
  print(head(articulos, 5))
}
