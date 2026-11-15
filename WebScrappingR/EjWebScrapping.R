# ejemplo de web scraping con rvest

# ------------------------------------------------------------------
# Paso 1: Instalar y cargar paquetes necesarios
# ------------------------------------------------------------------
# install.packages("rvest")  # descomenta esta línea si no tienes rvest instalado
library(rvest)  # carga el paquete rvest para web scraping

# ------------------------------------------------------------------
# Paso 2: Extraer datos de una página web (Wikipedia)
# ------------------------------------------------------------------
# Se definen varias URLs; la última asignación es la que se usa realmente.
url <- "https://es.wikipedia.org/wiki/Mapache"          # no se usa (sobrescrito)
url <- "https://es.wikipedia.org/wiki/Panthera"          # no se usa (sobrescrito)
url <- "https://es.wikipedia.org/wiki/Panthera_tigris"   # URL efectiva: tigre

# Lee el HTML de la página y lo guarda en 'pagina'
pagina <- read_html(url)

# Nota: 'Pantera' no es la URL de un animal pantera específico,
# por lo que hay que recorrer el HTML para encontrar la información correcta.
# url <- "https://es.wikipedia.org/wiki/Pantera"  # comentado porque no es el animal

# ------------------------------------------------------------------
# Paso 3: Identificar y extraer la tabla de interés (la tabla 1)
# ------------------------------------------------------------------
# html_table extrae todas las tablas HTML de la página y las devuelve como lista de data frames
tablas <- html_table(pagina)

# Selecciona la primera tabla de la lista (índice [[1]])
tabla_interes <- tablas[[1]]  # Selecciona la primera tabla

# Muestra el contenido de la tabla extraída
print(tabla_interes)

# ------------------------------------------------------------------
# Paso 4: Visualizar y manipular los datos con dplyr
# ------------------------------------------------------------------
library(dplyr)  # carga dplyr para manipulación de datos con tuberías (%>%)

# Muestra las primeras filas de la tabla
tabla_interes %>%
  head() %>%      # toma las primeras 6 filas
  print()         # imprime el resultado

# ------------------------------------------------------------------
# Paso 5: Extraer títulos de la página
# ------------------------------------------------------------------
# Se vuelven a definir las URLs (la última es la efectiva)
url <- "https://es.wikipedia.org/wiki/Mapache"          # no se usa
url <- "https://es.wikipedia.org/wiki/Panthera"          # no se usa
url <- "https://es.wikipedia.org/wiki/Panthera_tigris"   # URL efectiva

# Vuelve a leer el HTML de la página
pagina <- read_html(url)

# Extrae el texto de todos los elementos <h1> (títulos principales)
titulos <- pagina %>%
  html_elements("h1") %>%   # selecciona todos los elementos h1
  html_text()               # extrae el texto de cada elemento

print(titulos)  # muestra los títulos extraídos

# ------------------------------------------------------------------
# Contenido de las variables tras ejecutar el script
# ------------------------------------------------------------------
# url: "https://es.wikipedia.org/wiki/Panthera_tigris"  (último valor asignado; las URLs anteriores se sobrescriben)
# pagina: documento HTML parseado de la página del tigre en Wikipedia (es.wikipedia.org/wiki/Panthera_tigris)
# tablas: lista de data.frames con todas las tablas HTML extraídas de la página
# tabla_interes: tibble 28 x 3 con la taxonomía del tigre (Dominio: Eukaryota, Reino: Animalia,
#                 Filo: Chordata, Estado de conservación: En peligro (UICN 3.1), etc.)
# titulos: vector de caracter con el texto del elemento <h1>: "Panthera tigris"

