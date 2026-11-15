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
