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
# Funcion 1: obtener_enlaces
# Obtiene todos los enlaces <a> de una URL dada
# ------------------------------------------------------------------
obtener_enlaces <- function(url) {
  # Lee el HTML de la pagina
  pagina <- read_html(url)

  # Extrae el atributo href de todas las etiquetas <a>
  enlaces <- pagina %>%
    html_elements("a") %>%
    html_attr("href")

  # Extrae el texto visible de todas las etiquetas <a>
  textos <- pagina %>%
    html_elements("a") %>%
    html_text()

  # Crea un data frame con texto y href
  datos <- data.frame(
    texto = textos,
    href  = enlaces,
    stringsAsFactors = FALSE
  )

  return(datos)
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
obtener_parrafos <- function(url) {
  # Lee el HTML de la pagina
  pagina <- read_html(url)

  # Extrae el texto de todas las etiquetas <p>
  parrafos <- pagina %>%
    html_elements("p") %>%
    html_text()

  # Crea un data frame con los parrafos
  datos <- data.frame(
    parrafo = parrafos,
    stringsAsFactors = FALSE
  )

  return(datos)
}

# ------------------------------------------------------------------
# Funcion 4: unir_parrafos
# Une todos los parrafos de un data frame en un solo texto
# ------------------------------------------------------------------
unir_parrafos <- function(df_parrafos, separador = "\n") {
  # Filtrar parrafos vacíos o NA
  parrafos_validos <- df_parrafos %>%
    filter(!is.na(parrafo) & parrafo != "")

  # Unir todos los parrafos en un solo texto con saltos de linea
  texto_unido <- paste(parrafos_validos$parrafo, collapse = separador)

  return(texto_unido)
}

# ------------------------------------------------------------------
# Paso 2: Definir la URL objetivo
# ------------------------------------------------------------------
url <- "https://www.lostiempos.com/actualidad/pais"

# ------------------------------------------------------------------
# Paso 3: Ejecutar la funcion 1 - obtener todos los datos
# ------------------------------------------------------------------
enlaces_df <- obtener_enlaces(url)

cat("Total de enlaces <a> obtenidos:", nrow(enlaces_df), "\n")

# ------------------------------------------------------------------
# Paso 4: Ejecutar la funcion 2 - limpiar y filtrar por longitud de texto
min_carac <- 60
# ------------------------------------------------------------------
enlaces_filtrados <- limpiar_enlaces(enlaces_df, min_caracteres = min_carac)

cat("Enlaces con texto mayor a ",min_carac," caracteres:", nrow(enlaces_filtrados), "\n")

# ------------------------------------------------------------------
# Paso 5: Mostrar resultados
# ------------------------------------------------------------------
print(head(enlaces_filtrados, 10))

parrafos <- obtener_parrafos("https://www.lostiempos.com/actualidad/pais/20261115/super-nino-pone-prueba-capacidad-reaccion-bolivia")

# ------------------------------------------------------------------
# Paso 7: Ejecutar la funcion 4 - unir parrafos en un solo texto
# ------------------------------------------------------------------
texto_completo <- unir_parrafos(parrafos)

cat("Total de parrafos obtenidos:", nrow(parrafos), "\n")
cat("Longitud del texto unido:", nchar(texto_completo), "caracteres\n")
cat("--- Primeros 500 caracteres del texto unido ---\n")
cat(substr(texto_completo, 1, 500), "\n")

# ------------------------------------------------------------------
# Funcion 5: obtener_articulos_pagina
# Recorre una pagina de listado y obtiene todos los articulos
# con su titulo (texto del enlace) y texto completo (parrafos unidos)
# ------------------------------------------------------------------
obtener_articulos_pagina <- function(url_listado) {
  # Obtener todos los enlaces de la pagina de listado
  enlaces_df <- obtener_enlaces(url_listado)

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
    texto_completo = character(),
    url = character(),
    stringsAsFactors = FALSE
  )

  # Recorrer cada enlace de articulo
  for (i in 1:nrow(enlaces_articulos)) {
    href <- enlaces_articulos$href[i]

    # Construir URL absoluta si es relativa
    if (grepl("^/", href)) {
      url_articulo <- paste0("https://www.lostiempos.com", href)
    } else {
      url_articulo <- href
    }

    # Obtener parrafos y unirlos en texto completo
    parrafos <- tryCatch({
      obtener_parrafos(url_articulo)
    }, error = function(e) {
      return(data.frame(parrafo = character(), stringsAsFactors = FALSE))
    })

    texto_completo <- unir_parrafos(parrafos)

    # Usar el texto del enlace como titulo
    titulo <- enlaces_articulos$texto[i]

    # Agregar al resultado
    resultados <- rbind(resultados, data.frame(
      titulo = titulo,
      texto_completo = texto_completo,
      url = url_articulo,
      stringsAsFactors = FALSE
    ))

    cat("Procesado:", i, "de", nrow(enlaces_articulos), "-",
        substr(titulo, 1, 60), "\n")
  }

  return(resultados)
}

# ------------------------------------------------------------------
# Ejemplo de uso: procesar pagina 1 de actualidad/pais
# ------------------------------------------------------------------
url_pagina1 <- "https://www.lostiempos.com/actualidad/pais?page=1"

resultados <- obtener_articulos_pagina(url_pagina1)
articulos <- resultados

cat("\n--- Resumen de articulos obtenidos ---\n")
cat("Total de articulos:", nrow(articulos), "\n")
print(head(articulos, 5))
