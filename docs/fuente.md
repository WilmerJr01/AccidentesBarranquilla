## Analisis de los datos
- ¿Cuántas filas hay en total? Ese es el número que bronze tiene que igualar.
28865
- ¿Qué columnas trae y qué tipo de dato parece cada una? Ojo: Socrata devuelve todo como texto, incluso números y fechas.
Son 8 columnas: 
"fecha_accidente": date,
"direccion_accidente": string,
"condicion_victima": string,
"gravedad_accidente": string,
"clase_accidente": string,
"sexo_victima": string,
"edad_victima": int,
"cantidad_victimas": int
- El grano: ¿una fila es una víctima o un accidente? ¿Hay alguna columna que identifique el accidente?
Una fila es una victima y no hay un ID explícito
- ¿Cómo vienen la fecha y la hora? ¿En una columna o en dos? ¿En qué formato?
La fecha y la hora son una columna
- ¿Qué rango de fechas cubre y cuándo se actualizó por última vez?
Del 1/1/2018 al 30/9/2026