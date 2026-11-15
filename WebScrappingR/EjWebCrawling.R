# ejemplo de web crawling con rvest

# ------------------------------------------------------------------
# Paso 1: Activar paquetes y librerías
# ------------------------------------------------------------------
# install.packages("rvest")  # descomenta si no tienes rvest instalado
library(rvest)  # carga rvest para web scraping/crawling

# ------------------------------------------------------------------
# Paso 2: Revisar la URL de Wikipedia (Portada)
# ------------------------------------------------------------------
url <- "https://es.wikipedia.org/wiki/Wikipedia:Portada"  # portada de Wikipedia en español

# Lee el HTML de la página de portada
pagina <- read_html(url)

# ------------------------------------------------------------------
# Paso 3: Extraer enlaces de la página
# ------------------------------------------------------------------
# html_nodes("a") selecciona todos los elementos de ancla <a>
# html_attr("href") extrae el valor del atributo href (la URL del enlace) de cada uno
enlaces <- pagina %>%
  html_nodes("a") %>%    # todos los enlaces <a>
  html_attr("href")      # atributo href de cada enlace

print(enlaces)  # muestra todos los enlaces extraídos

# ------------------------------------------------------------------
# Paso 4: Extraer tablas
# ------------------------------------------------------------------
# html_table extrae todas las tablas HTML como lista de data frames
tablas <- html_table(pagina)

# Selecciona la primera tabla (índice [[1]])
tabla_interes <- tablas[[1]]  # Selecciona la primera tabla

print(tabla_interes)  # muestra el contenido de la tabla extraída

# ------------------------------------------------------------------
# Paso 5: Guardar los enlaces en un data frame para visualizar y manipular
# ------------------------------------------------------------------
library(dplyr)  # carga dplyr para manipulación de datos

# Crea un data frame con una columna llamada "enlaces" que contiene todas las URLs
enlaces_df <- data.frame(enlaces = enlaces)

# Muestra las primeras filas del data frame de enlaces
enlaces_df %>%
  head() %>%     # primeras 6 filas
  print()        # imprime el resultado

# ------------------------------------------------------------------
# Contenido de las variables tras ejecutar el script
# ------------------------------------------------------------------
# url: "https://es.wikipedia.org/wiki/Wikipedia:Portada"  (portada de Wikipedia en español)
# pagina: documento HTML parseado de la portada de Wikipedia
# enlaces: vector de caracter con ~357 URLs extraídas de todos los elementos <a>
#          (incluye enlaces internos /wiki/..., externos https://..., y referencias ancla #)
# tablas: lista de data.frames con las tablas HTML de la portada
# tabla_interes: tibble 5 x 6 con los proyectos hermanos de Wikipedia
#                (Wikimedia Commons, Wikcionario, Wikilibros, Wikispecies, etc.)
# enlaces_df: data.frame con una columna "enlaces" que contiene las URLs extraídas

