# Diseño v2: Pipeline de accidentalidad de Barranquilla en AWS (arquitectura Medallion)

Dec 9, 2026 · @Wilmer Junior Santiago · Reemplaza al diseño del Dec 1, 2026 (que sigue en la carpeta como referencia)

## Qué cambió respecto a la v1

La v1 tenía dos capas (`raw` y `curated`) y los agregados vivían solo en Redshift. La v2 adopta la **arquitectura Medallion**: tres capas con un contrato claro entre ellas, cada salto es un job independiente y un orquestador los encadena.

| v1 | v2 (Medallion) |
| --- | --- |
| `raw/` | `bronze/`: crudo, tal cual llega, particionado por fecha de carga |
| `curated/` | `silver/`: limpio, tipado, validado, en Parquet |
| Marts solo en Redshift | `gold/`: agregados en Parquet en S3, consultables con Athena; Redshift los copia para servir la API |
| Jobs disparados a mano | Un orquestador (Step Functions) corre bronze → silver → gold y se detiene si falla un chequeo de calidad |
| Validación al final con Athena | Una **compuerta de calidad** entre cada par de capas |

Todo lo demás se mantiene: la fuente (datos.gov.co), el emulador de AWS en Docker, la API en NestJS y el dashboard en Next.js.

## Resumen

En unas 10 a 11 horas repartidas en 3 días construyes un pipeline de punta a punta: toma los reportes de accidentes de tránsito de Barranquilla, los aterriza en un data lake de tres capas, los limpia, los agrega, los carga a un data warehouse y los muestra en un dashboard. Todo corre en tu PC sobre el emulador oficial de AWS en Docker. Yo pongo el diseño; tú escribes el código.

**Fuente de datos.** El dataset [Accidentalidad en Barranquilla (víctimas)](https://www.datos.gov.co/Transporte/Accidentalidad-en-Barranquilla-victimas/y628-5q9a) de datos.gov.co. Como complemento opcional existe [Accidentalidad Barranquilla, detalle de vehículos](https://www.datos.gov.co/Transporte/Accidentalidad-Barranquilla-detalle-de-Veh-culos/nfa3-wgxy). Se consumen con la API de Socrata: `https://www.datos.gov.co/resource/<id>.json`, paginando con `$limit` y `$offset`.

**Preguntas que el sistema debe responder al final:**

- ¿En qué barrios hay más accidentes y más víctimas?
- ¿A qué horas y qué días de la semana se concentran?
- ¿Cómo cambia la cantidad mes a mes?
- ¿Qué proporción son heridos y cuántos son muertes?

**Qué practicas y dónde:**

| Habilidad | Dónde la usas |
| --- | --- |
| TypeScript + AWS SDK v3 | Lambda de ingesta (bronze) y API en NestJS |
| Python + PySpark o pandas | Jobs de Glue: bronze → silver y silver → gold |
| Arquitectura Medallion | S3: `bronze`, `silver`, `gold` |
| Orquestación | Step Functions (plan B: script orquestador o Airflow) |
| Calidad de datos | Compuertas entre capas y reportes por corrida |
| Idempotencia y particiones | Cada job recibe una `ingest_date` y sobrescribe solo lo suyo |
| Catálogo y SQL sobre archivos | Glue Data Catalog + Athena |
| Data warehouse | Redshift |
| Permisos mínimos | IAM, un rol por job |
| Backend y frontend | NestJS y Next.js |

**Fuera de alcance:** machine learning y SageMaker (fase 2), despliegue en una cuenta real de AWS, autenticación de usuarios y streaming en tiempo real.

## Medallion en una página

La idea es simple: los datos mejoran de calidad a medida que bajan de capa, y **cada capa tiene un solo dueño** (el job que la escribe) y un **contrato** (qué promete a quien la lee).

| Capa | Qué contiene | Formato | Partición | Promesa al siguiente | La escribe |
| --- | --- | --- | --- | --- | --- |
| **Bronze** | Copia fiel de la API, sin tocar | JSON Lines | `ingest_date=AAAA-MM-DD` | "Esto es exactamente lo que dio la fuente ese día" | Lambda de ingesta |
| **Silver** | Una fila por víctima, limpia, tipada y deduplicada | Parquet | `anio=/mes=` | "Cada fila cumple el esquema y las reglas de calidad" | Job `bronze_to_silver` |
| **Gold** | Agregados listos para responder las 4 preguntas | Parquet | Sin partición (o `anio=` en la mensual) | "Los totales cuadran con silver" | Job `silver_to_gold` |

**¿Por qué guardar bronze si ya tengo silver?** Porque si mañana descubres un error en la limpieza, corriges el job y reprocesas desde bronze sin volver a llamar a la API. Bronze es tu seguro: nunca se modifica, solo se agregan fechas nuevas.

**¿Por qué gold en S3 y no solo en Redshift?** Porque así gold es la fuente de verdad de los agregados y cualquier motor lo puede leer: Athena para explorar, Redshift para servir la API rápido. Si mañana cambias Redshift por otra cosa, gold no cambia.

## Arquitectura

```
                datos.gov.co (API Socrata)
                          │
   ┌──────────────── Step Functions: pipeline-accidentes ────────────────┐
   │                                                                     │
   │  1. Lambda ingesta (TS) ──► s3://accidentes-lake/bronze/            │
   │                                │                                    │
   │  2. Compuerta bronze  (conteo = API, manifest completo)             │
   │                                │                                    │
   │  3. Glue job bronze_to_silver ─► s3://accidentes-lake/silver/       │
   │                                │                                    │
   │  4. Compuerta silver  (esquema, nulos, rangos, leídas = escritas+   │
   │                        descartadas)                                 │
   │                                │                                    │
   │  5. Glue job silver_to_gold ──► s3://accidentes-lake/gold/          │
   │                                │                                    │
   │  6. Compuerta gold    (suma de cada agregado = total de silver)     │
   │                                │                                    │
   │  7. Carga a Redshift (COPY de gold y silver)                        │
   └─────────────────────────────────────────────────────────────────────┘
                          │
        Glue Data Catalog + Athena (explorar cualquier capa)
                          │
              Redshift ──► API NestJS ──► Dashboard Next.js
```

Solo la fuente, la API y el dashboard quedan fuera del emulador. Si un servicio falla en el emulador, su plan B ocupa el mismo lugar del diagrama (ver Riesgos).

## Componentes

Cada pieza lee de la anterior y deja algo verificable para la siguiente. Si una pieza cumple su criterio de "listo", puedes pasar a la otra sin miedo.

| # | Componente | Qué hace | Lee → Escribe | Listo cuando |
| --- | --- | --- | --- | --- |
| 1 | Infra local | Levanta el emulador y crea bucket, roles, base de Glue, máquina de estados y Redshift con un script idempotente | — → recursos | Correr el script dos veces no da error |
| 2 | Lambda de ingesta (TS) | Pagina la API y guarda cada página tal cual | API → `bronze/` | Filas en bronze = conteo que da la API |
| 3 | Job `bronze_to_silver` (Python) | Limpia, tipa, deduplica, deriva columnas | `bronze/` → `silver/` | Reporte de calidad: leídas = escritas + descartadas |
| 4 | Job `silver_to_gold` (Python) | Calcula los agregados | `silver/` → `gold/` | Suma de cada agregado = total de silver |
| 5 | Compuertas de calidad | Validan cada capa antes de seguir | Capa → reporte `_quality/` + OK/FALLA | Un dato malo a propósito detiene el pipeline |
| 6 | Orquestador | Encadena 2 → 5 → 3 → 5 → 4 → 5 → 7 con reintentos | Evento → ejecución | Una ejecución en verde de punta a punta |
| 7 | Catálogo + Athena | Registra tablas de las 3 capas | S3 → tablas | Athena consulta bronze, silver y gold |
| 8 | Carga a Redshift | `COPY` de silver (hechos) y gold (marts) | S3 → `analytics.*` | Conteos de Redshift = conteos de S3 |
| 9 | API en NestJS | Expone las métricas como JSON | Redshift → HTTP | Cada endpoint = su consulta en Redshift |
| 10 | Dashboard en Next.js | KPIs y gráficas con filtro de fechas | API → página | Cambiar el rango cambia las gráficas |

**IAM atraviesa todo:** un rol por pieza, con lo mínimo. La Lambda solo escribe en `bronze/`. `bronze_to_silver` lee `bronze/` y escribe `silver/`. `silver_to_gold` lee `silver/` y escribe `gold/`. Redshift solo lee `silver/` y `gold/`. El rol de Step Functions solo puede invocar la Lambda y arrancar los dos jobs. Fíjate que con Medallion **los permisos siguen las flechas**: ningún job puede escribir en una capa que no es suya.

## Los tres principios que hacen que esto funcione

### 1. Idempotencia: correrlo dos veces da lo mismo que correrlo una

Todo el pipeline recibe un solo parámetro, `ingest_date`, y cada job lo usa para saber qué leer y qué sobrescribir. Si una corrida falla a la mitad, la vuelves a lanzar con la misma fecha y el resultado es idéntico, sin duplicados.

| Job | Qué hace con `ingest_date` | Cómo logra ser idempotente |
| --- | --- | --- |
| Ingesta | Escribe en `bronze/.../ingest_date=X/` | Borra el prefijo `ingest_date=X/` antes de escribir; el `_manifest.json` se escribe **al final**, así una carpeta sin manifest se considera incompleta |
| `bronze_to_silver` | Lee solo `bronze/.../ingest_date=X/` | El dataset de la API es un snapshot completo, así que silver se **reconstruye entero** desde ese snapshot: escribe en una carpeta temporal y, si la compuerta pasa, reemplaza la anterior |
| `silver_to_gold` | Lee silver completo | Gold se reconstruye entero en cada corrida (modo `overwrite`); con este volumen es lo más simple y lo más seguro |
| Carga a Redshift | — | `TRUNCATE` + `COPY` dentro de una transacción |

Reglas prácticas que vale la pena memorizar:

- **Nunca uses `datetime.now()` dentro de un job** para decidir qué procesar; usa el parámetro. Así puedes reprocesar cualquier día del pasado ("backfill").
- **Escribe y luego publica.** Primero a un lugar temporal, después un paso pequeño que hace visible el resultado (mover, escribir el manifest o el marcador `_SUCCESS`).
- **`append` es el enemigo de la idempotencia.** Si un job hace `mode("append")`, pregúntate qué pasa si corre dos veces.

> **Nota para crecer:** si algún día la API permitiera traer solo lo nuevo (por ejemplo, filtrando por fecha de actualización), silver pasaría a ser incremental: procesas solo el nuevo `ingest_date` y haces *upsert* por clave natural (en AWS real, con Apache Iceberg y `MERGE`). Para este proyecto, reconstruir es suficiente y más fácil de razonar.

### 2. Particionado por fecha: dos fechas distintas, dos propósitos

Hay dos fechas en juego y es fácil confundirlas:

- **`ingest_date`** (cuándo *cargaste* el dato). Particiona **bronze**. Sirve para operar: reprocesar, auditar, saber de qué corrida salió una fila.
- **`anio` / `mes`** (cuándo *ocurrió* el accidente). Particiona **silver**. Sirve para consultar: el dashboard filtra por fecha del accidente, y Athena solo lee las carpetas de los meses pedidos.

La convención `clave=valor` en el prefijo es la de Hive: Glue y Athena la entienden solas. Después de escribir, registra las particiones nuevas (`MSCK REPAIR TABLE` o `ALTER TABLE ADD PARTITION`) o usa *partition projection* en Athena para no tener que registrarlas.

Una advertencia: no particiones de más. Con unas decenas de miles de filas, particionar silver por día crearía miles de archivos diminutos y sería más lento. Año y mes es el punto justo.

### 3. Compuertas de calidad: ningún dato malo baja de capa

Entre cada par de capas hay una compuerta. Si falla, el orquestador **se detiene** y la capa siguiente queda como estaba (por eso escribir a temporal y publicar al final es importante).

| Compuerta | Chequeos | Severidad |
| --- | --- | --- |
| **Bronze** | Filas escritas = `count(*)` de la API · `_manifest.json` existe y lista todas las páginas · cada línea es JSON válido | Falla si no cuadra |
| **Silver: esquema** | Las columnas y tipos coinciden con el contrato `contracts/silver.yaml` · no apareció ni desapareció ninguna columna en bronze | Falla si cambia el esquema |
| **Silver: datos** | Sin nulos en `fecha_hora`, `barrio`, `gravedad` · `hora` entre 0 y 23 · `fecha_hora` en un rango razonable (no futura, no antes de 2010) · sin duplicados por clave natural · leídas = escritas + descartadas | Falla en los duros; advierte si descartadas > 5 % |
| **Gold** | La suma de víctimas en cada agregado = filas de silver · ningún agregado vacío · los 7 días de la semana y las 24 horas presentes en `hora_dia` | Falla si no cuadra |

Cada compuerta escribe un reporte en `_quality/` con la fecha de corrida, los chequeos, el resultado y los números. Con el tiempo esos reportes son tu historial: si un día las descartadas saltan del 1 % al 30 %, algo cambió en la fuente.

**¿Cómo implementarlas?** Empieza con funciones propias en Python (unas 60 líneas, y aprendes más). Si después quieres algo de la industria, mira [Great Expectations](https://greatexpectations.io/) o [pydeequ](https://github.com/awslabs/python-deequ). La compuerta puede ser parte del mismo job (al final, antes de publicar) o un paso aparte en Step Functions; recomiendo dentro del job para empezar, con el reporte como salida, y que el job termine con error si un chequeo duro falla.

**El contrato de esquema** es un archivo versionado en el repo que dice qué columnas tiene cada capa, su tipo, si aceptan nulos y sus reglas. El job lo lee y lo valida. Cuando la fuente cambie una columna, el pipeline falla con un mensaje claro en vez de llenar silver de nulos en silencio.

## Detalles de cada job

**Lambda de ingesta (bronze).** Pagina la API en bloques de 1.000 y escribe JSON Lines sin transformar nada (ni renombrar, ni tipar; si la fuente trae basura, bronze guarda basura). Agrega solo metadatos de la carga: `_ingest_date`, `_source_url`, `_page`. Al final escribe `_manifest.json` con páginas, filas y el conteo de la API. La disparas con Step Functions; si sobra tiempo, Step Functions recibe un horario de EventBridge.

**Job `bronze_to_silver`.** Su trabajo, en orden:

1. Leer solo `bronze/.../ingest_date=X/` y comprobar que el manifest existe.
2. Validar el esquema de bronze contra lo esperado (columnas nuevas o faltantes).
3. Renombrar columnas a `snake_case`.
4. Convertir fecha y hora a un solo `timestamp`; mandar filas sin fecha válida a descartadas con su motivo.
5. Normalizar barrio: mayúsculas, sin tildes, sin espacios dobles.
6. Deduplicar por la clave natural del registro.
7. Derivar `anio`, `mes`, `dia_semana`, `hora`.
8. Correr la compuerta silver; si pasa, publicar Parquet particionado por `anio` y `mes` y escribir el reporte.

Las filas descartadas no se tiran: van a `silver/_rejected/ingest_date=X/` con una columna `motivo`. Así puedes revisarlas y decidir si una regla es demasiado estricta.

**Job `silver_to_gold`.** Lee silver completo y escribe tres tablas, una por pregunta del dashboard:

- `gold/por_barrio/`: barrio, accidentes, víctimas, heridos, muertes.
- `gold/hora_dia/`: día de la semana, hora, accidentes.
- `gold/mensual/`: año, mes, accidentes, víctimas, heridos, muertes.

Corre la compuerta gold y publica. Es el job más corto del proyecto; si usas pandas en vez de Spark aquí está perfecto.

**Orquestador (Step Functions).** Una máquina de estados con este flujo:

```
Ingesta ─► BronzeToSilver ─► SilverToGold ─► CargaRedshift ─► Éxito
   │             │                │               │
   └─────────────┴──── Catch ─────┴───────────────┴──► Falla (con el reporte)
```

- La entrada de la ejecución es `{"ingest_date": "2026-12-09"}` y cada estado se la pasa al siguiente.
- Usa la integración `glue:startJobRun.sync` para que Step Functions espere a que el job termine.
- Ponle `Retry` a la Lambda (errores de red con la API) con 2 reintentos y *backoff*; a los jobs de Glue no, porque si fallan por calidad, reintentar no arregla nada.
- La definición en ASL (JSON) vive en el repo, en `orchestration/state_machine.asl.json`.

**¿Step Functions o Airflow?** Para este proyecto, Step Functions: es nativo de AWS, no necesitas levantar nada más y su modelo (estados, reintentos, `Catch`) es exactamente lo que hay que aprender. Airflow es el estándar en muchas empresas y vale la pena conocerlo, pero levantarlo en Docker consume varios GB de RAM y una tarde de configuración. Si el emulador no soporta Step Functions bien, cae al plan B de Riesgos.

**Carga a Redshift, API y dashboard.** Igual que en la v1, con una diferencia: los marts ya no se calculan en Redshift, se copian de gold. `fact_accidente` sale de silver. La API usa la Redshift Data API (`@aws-sdk/client-redshift-data`), DTOs validados, consultas parametrizadas y caché de 5 minutos. El dashboard en Next.js hace el `fetch` desde Server Components y deja los filtros en la URL.

### Opcional: Clean Architecture dentro de cada job

Medallion organiza **el flujo de datos entre jobs**. Clean Architecture organiza **el código dentro de un job**. No compiten; puedes usar las dos. Si quieres practicarla, separa cada job en tres partes:

- **`domain/`**: las reglas puras (normalizar barrio, derivar hora, chequeos de calidad). Funciones que reciben un DataFrame y devuelven otro, sin saber nada de S3 ni de Glue. Son las que más pruebas unitarias merecen.
- **`adapters/`**: leer y escribir S3, leer el contrato, escribir el reporte.
- **`main.py`**: el punto de entrada que lee los parámetros (`ingest_date`), arma los adaptadores y llama al dominio.

La ganancia concreta: pruebas la limpieza con 20 filas en memoria en milisegundos, sin emulador. Si te parece demasiada ceremonia para un job de 150 líneas, está bien empezar con un solo archivo y separar cuando duela.

## Modelo de datos

La decisión más importante sigue siendo el **grano**: el dataset de víctimas trae una fila por persona, no por accidente. Si el registro trae un identificador del siniestro, los accidentes se cuentan con `COUNT(DISTINCT ...)` sobre ese id; si no, el dashboard debe decir que cuenta víctimas. Confírmalo el día 1, antes de escribir el job de silver.

### Keys en S3

Un solo bucket, `accidentes-lake`, con las capas como prefijos:

```
s3://accidentes-lake/
  bronze/accidentes_victimas/ingest_date=2026-12-09/part-0001.jsonl
  bronze/accidentes_victimas/ingest_date=2026-12-09/_manifest.json
  silver/accidentes/anio=2022/mes=07/part-00000.parquet
  silver/_rejected/ingest_date=2026-12-09/part-00000.parquet
  gold/por_barrio/part-00000.parquet
  gold/hora_dia/part-00000.parquet
  gold/mensual/part-00000.parquet
  _quality/bronze/ingest_date=2026-12-09.json
  _quality/silver/ingest_date=2026-12-09.json
  _quality/gold/ingest_date=2026-12-09.json
  _tmp/                       (escrituras antes de publicar)
```

En Glue Data Catalog crea tres bases: `bronze`, `silver` y `gold`. Así en Athena escribes `SELECT * FROM silver.accidentes` y queda claro de qué capa lees.

### Esquema de silver

Esquema objetivo; los nombres finales se ajustan a las columnas reales que veas en bronze. Este es el contenido de `contracts/silver.yaml`.

| Columna | Tipo | Nulos | De dónde sale |
| --- | --- | --- | --- |
| `id_siniestro` | string | sí | Id del accidente, si el dataset lo trae |
| `fecha_hora` | timestamp | no | Fecha + hora del reporte |
| `anio`, `mes` | int | no | Derivadas; también son la partición |
| `dia_semana` | string | no | Derivada de `fecha_hora` |
| `hora` | int | no | Derivada, de 0 a 23 |
| `barrio` | string | no | Normalizado: mayúsculas, sin tildes |
| `gravedad` | string | no | Herido, muerto o solo daños, según venga |
| `ingest_date` | date | no | De qué corrida salió la fila (linaje) |

### Tablas en Redshift

Schema `analytics`. Los marts son copia directa de gold.

| Tabla | Viene de | Grano | Endpoint que la usa |
| --- | --- | --- | --- |
| `fact_accidente` | `silver/accidentes` | Una fila por víctima | — |
| `mart_por_barrio` | `gold/por_barrio` | Barrio | `GET /metrics/barrios` |
| `mart_hora_dia` | `gold/hora_dia` | Día de la semana × hora | `GET /metrics/hora-dia` |
| `mart_mensual` | `gold/mensual` | Año × mes | `GET /metrics/mensual` |

## Estructura sugerida del repositorio

```
accidentes-pipeline/
  infra/
    docker-compose.yml
    bootstrap.sh                 bucket, bases de Glue, roles, máquina de estados
    iam/                         un JSON de política por rol
  contracts/
    bronze.yaml                  columnas esperadas de la fuente
    silver.yaml                  esquema y reglas de silver
    gold.yaml                    esquema de cada tabla gold
  ingestion/                     Lambda TS → bronze
    src/handler.ts
    src/socrata-client.ts
    src/s3-writer.ts
  jobs/
    common/                      lectura de contratos, compuertas, reporte de calidad
      quality.py
      contracts.py
      s3_io.py
    bronze_to_silver/
      main.py                    entrypoint: lee --ingest_date
      transforms.py              reglas puras (o domain/ si usas Clean Architecture)
      tests/test_transforms.py
    silver_to_gold/
      main.py
      aggregates.py
      tests/test_aggregates.py
  orchestration/
    state_machine.asl.json       definición de Step Functions
    run_pipeline.sh              plan B: mismo flujo en un script
  sql/
    athena/                      ddl de las tablas y consultas de exploración
    redshift/                    ddl de analytics.* y COPY
  api/                           NestJS
  web/                           Next.js
  docs/
    diseño.md
    decisiones.md                por qué Medallion, por qué Step Functions, el grano
```

## Plan día por día

Son unas 10:30 horas en 3 días: 3:30 cada uno. Cada día termina con algo que corre de punta a punta hasta donde vas.

### Día 1 · Fundaciones y bronze (3:30)

Al terminar: los datos crudos están en bronze, particionados por fecha, y correr la ingesta dos veces no duplica nada.

- [ ] **0:30** Revisar en los releases del emulador la fidelidad de S3, Lambda, IAM, Glue, Athena, Step Functions y Redshift. Decidir el plan B de cada uno.
- [ ] **0:30** `docker-compose.yml` con el emulador; AWS CLI apuntando a él con `AWS_ENDPOINT_URL` y credenciales de prueba.
- [ ] **0:30** `bootstrap.sh`: bucket, bases `bronze`/`silver`/`gold` en Glue, roles y políticas. Correrlo dos veces sin error.
- [ ] **0:20** Explorar la API: 5 filas, total con `$select=count(*)`, anotar columnas y grano. Escribir `contracts/bronze.yaml`.
- [ ] **1:20** Lambda: paginar, escribir JSON Lines en `bronze/.../ingest_date=X/`, manifest al final. Empaquetar con esbuild, desplegar, invocar con `{"ingest_date": "..."}`.
- [ ] **0:20** Compuerta bronze y prueba de idempotencia: invocar dos veces con la misma fecha y confirmar que el conteo no cambia.

### Día 2 · Silver y gold (3:30)

Al terminar: las tres capas existen, cada una con su reporte de calidad, y Athena las consulta.

- [ ] **0:20** Tabla de bronze en el catálogo y primer `SELECT count(*)` en Athena.
- [ ] **0:15** `contracts/silver.yaml` y `jobs/common/quality.py` con los chequeos.
- [ ] **1:30** Job `bronze_to_silver` con los 8 pasos. Primero con una muestra local de 500 filas, después contra todo bronze.
- [ ] **0:15** Probar la compuerta: meter a mano una fila con hora 27 y confirmar que va a `_rejected`; quitar una columna y confirmar que el job falla.
- [ ] **0:50** Job `silver_to_gold` con las tres tablas y su compuerta.
- [ ] **0:20** Registrar silver y gold en el catálogo; consultas de exploración en `sql/athena/`.

### Día 3 · Orquestar y servir (3:30)

Al terminar: un solo comando corre todo el pipeline y abres el navegador para ver el dashboard.

- [ ] **0:50** Máquina de estados: Ingesta → BronzeToSilver → SilverToGold → CargaRedshift, con `Retry` y `Catch`. Una ejecución en verde. Una ejecución con dato roto que se detenga en la compuerta.
- [ ] **0:30** Redshift: schema `analytics`, `COPY` de silver y gold, chequeo de conteos.
- [ ] **0:50** NestJS: módulo `metrics` con los 3 endpoints, DTOs y caché.
- [ ] **1:00** Next.js: 3 gráficas (barrios, mapa de calor hora × día, serie mensual) y filtro de fechas en la URL.
- [ ] **0:20** README con el diagrama y `docs/decisiones.md`. Prueba final: borrar todo y levantarlo desde cero.

**Si vas atrasado, recorta en este orden:** horario con EventBridge, caché de la API, filtro de fechas, Step Functions (usa `run_pipeline.sh`), y por último el dashboard. **Nunca recortes las compuertas de calidad ni la idempotencia:** son el corazón de este diseño.

## Riesgos y planes B

El riesgo grande sigue siendo el emulador: Glue, Athena, Step Functions y Redshift son lo más difícil de simular. La página del [AWS Emulator](https://github.com/aws/aws-emulator) no lista qué tan bien funciona cada uno; eso está en las puntuaciones de fidelidad de sus releases. Cada plan B mantiene las tres capas y solo cambia el motor.

| Riesgo | Cómo lo notas | Plan B |
| --- | --- | --- |
| Los jobs de Glue no corren | Fidelidad baja o el job no arranca | Los mismos scripts en Python con pandas y pyarrow, en un contenedor, contra el S3 del emulador. O [Floci](https://floci.io/aws/) solo para Glue y Athena |
| Step Functions no está o no soporta `glue:startJobRun.sync` | La ejecución falla al crear o se queda colgada | `orchestration/run_pipeline.sh`: el mismo flujo en un script que corre cada paso, revisa el código de salida y se detiene si falla. Si quieres practicar Airflow, un DAG con 4 tareas `PythonOperator` es el equivalente directo |
| Athena no responde | `start-query-execution` falla | DuckDB leyendo el Parquet directo de S3; las compuertas en Python no dependen de Athena |
| Redshift o su `COPY` no funcionan | No se crea el cluster o falla el `COPY` | Postgres en Docker como warehouse; cargas el Parquet de silver y gold con un script |
| Prisma no habla con Redshift | `prisma db pull` falla | Ya resuelto: la API usa la Redshift Data API. Prisma no soporta Redshift ([falta `information_schema.sequences`](https://lightrun.com/answers/prisma-prisma-no-such-table-information_schemasequence-error-on-npx-prisma-db-pull-for-amazon-redshift)). Con el plan B de Postgres sí puedes usarlo |
| La Lambda no se ejecuta en el emulador | `aws lambda invoke` da error de runtime | Correr el mismo handler en local con `tsx` |
| El emulador no aplica IAM | Una acción prohibida igual funciona | Escribe las políticas en `infra/iam/` igual y documéntalo; en AWS real sí se aplican |
| El dataset está viejo o cambió columnas | Fechas recientes vacías, o la compuerta de esquema falla | Sirve igual para aprender. Si cambió el esquema, la compuerta hizo su trabajo: actualiza el contrato y anótalo en `decisiones.md` |

Una nota sobre el dataset: un catálogo externo registra la última actualización de su copia en [abril de 2023](https://hub.tumidata.org/dataset/accident_rate_in_barranquilla_victims_barranquilla). Verifica en datos.gov.co qué tan reciente es la fuente original.

## Glosario y checklist final

Como vienes de GCP, cada servicio va con su equivalente allá.

| Concepto o servicio | Qué es | En este proyecto | Equivalente en GCP |
| --- | --- | --- | --- |
| Medallion | Lake en capas bronze/silver/gold | Prefijos del bucket | Mismo patrón (datasets por capa en BigQuery) |
| S3 | Almacenamiento de objetos | Las tres capas | Cloud Storage |
| Lambda | Funciones por evento | Ingesta a bronze | Cloud Run functions |
| Glue (jobs) | ETL con Spark o Python | `bronze_to_silver`, `silver_to_gold` | Dataflow o Dataproc |
| Glue Data Catalog | Registro de esquemas | Bases `bronze`, `silver`, `gold` | Dataplex Catalog |
| Athena | SQL serverless sobre S3 | Explorar cualquier capa | BigQuery con tablas externas |
| Step Functions | Orquestador por estados | Encadena los jobs | Workflows (o Cloud Composer si es Airflow) |
| Redshift | Data warehouse columnar | Sirve hechos y marts a la API | BigQuery |
| IAM | Roles y permisos | Un rol por job | IAM |
| EventBridge | Eventos y horarios | Dispara el pipeline (opcional) | Cloud Scheduler |
| Idempotencia | Repetir da el mismo resultado | `ingest_date` + sobrescribir | — |
| Compuerta de calidad | Chequeo que detiene el flujo | Entre cada capa | — |

### El proyecto está terminado cuando

- [ ] Se levanta desde cero siguiendo el README, sin pasos manuales escondidos.
- [ ] Una sola ejecución del orquestador (o de `run_pipeline.sh`) lleva los datos de la API a Redshift.
- [ ] Correr el pipeline dos veces con la misma `ingest_date` deja exactamente los mismos conteos en las tres capas y en Redshift.
- [ ] Los conteos cuadran en cada salto: API → bronze → silver (+ rechazadas) → gold → Redshift.
- [ ] Existe un reporte de calidad por capa y por corrida en `_quality/`.
- [ ] Un dato roto a propósito detiene el pipeline en la compuerta correcta, y la capa siguiente no cambia.
- [ ] Los 3 endpoints responden y coinciden con sus consultas en Redshift.
- [ ] El dashboard muestra las 3 gráficas y el filtro de fechas funciona.
- [ ] `docs/decisiones.md` explica por qué Medallion, cuál es el grano, por qué silver se reconstruye en vez de ser incremental y qué planes B usaste.
