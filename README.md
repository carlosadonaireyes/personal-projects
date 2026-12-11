# Portafolio de Data Engineering y BI · Carlos Adonai Reyes Barrientos

Selección de casos prácticos que resolví como ejercicios técnicos en procesos de selección para posiciones de **Data Engineer** y **BI / Data Analytics**. Como la mayor parte de mi trabajo profesional se desarrolló en entornos laborales que no puedo publicar, estos casos son la muestra más representativa de cómo abordo un problema de datos: desde la ingesta y la transformación hasta el análisis y la recomendación de negocio.

> **Sobre la confidencialidad:** en este repositorio **se omitieron los nombres de las empresas** y los **datos que no se pueden compartir** por temas de privacidad y confidencialidad. Las empresas se mencionan de forma genérica (empresa bancaria, empresa comercializadora, empresa financiera) y los datasets en CSV no se incluyen. Se conservan el código, el análisis, los entregables y, cuando aplica, el enunciado anonimizado como contexto del ejercicio.

## Proyectos

| # | Proyecto | Contexto | Stack | Resultado principal |
|---|----------|----------|-------|---------------------|
| 01 | [Pipeline de órdenes judiciales](01_pipeline_ordenes_judiciales/) | Empresa bancaria · Operaciones | Python, Polars, RapidFuzz, Regex/NLP | Pipeline ETL que extrae órdenes judiciales no estructuradas, las vincula con clientes y genera un audit trail con disposiciones y alertas PLD |
| 02 | [Análisis BI · Customer Office](02_analisis_bi_customer_office/) | Empresa comercializadora (retail) | Python (pandas), SQL, Looker Studio | Demostré que 4 KPIs "exitosos" eran sesgos de composición o fuga de datos, por ejemplo un NPS de +21.7 pts que en realidad era de +2.0 |
| 03 | [Modelo de datos en Power BI](03_modelo_datos_power_bi/) | Ventas y cuotas comerciales | Power BI, DAX, modelo estrella | Modelo semántico con medidas de cumplimiento de cuota, YoY/MoM/YTD, Pareto y margen |
| 04 | [ETL y tablero de microcréditos](04_etl_tablero_microcreditos/) | Empresa financiera | Python (pandas), Power BI | ETL de Excel + JSON a un modelo estrella y tablero de control por distribuidor, con KPIs y propuesta de alertas automáticas |

## Detalle

### 01 · Pipeline de órdenes judiciales (empresa bancaria)
MVP de un pipeline *serverless-ready* que procesa oficios de autoridades (texto libre), extrae los datos del sujeto con una estrategia en cascada (regex → NLP), resuelve la identidad contra la base de clientes con *fuzzy matching* (umbral 0.95 justificado empíricamente en el EDA) y genera un audit trail con la disposición de cada orden y alertas de estructuración (PLD). Prioriza evitar falsos positivos (*asymmetric risk governance*) y la eficiencia de cómputo (evaluación *lazy* con Polars).
- **Ver primero:** [`architecture_diagram.svg`](01_pipeline_ordenes_judiciales/architecture_diagram.svg) y [`src/pipeline.py`](01_pipeline_ordenes_judiciales/src/pipeline.py)
- **Análisis:** [`notebooks/eda_exploratory_data_analysis.ipynb`](01_pipeline_ordenes_judiciales/notebooks/eda_exploratory_data_analysis.ipynb)

### 02 · Análisis BI · Customer Office (empresa comercializadora)
Auditoría de cuatro indicadores reportados como éxitos. La tesis: *una métrica correctamente calculada que conduce a una decisión equivocada*.
- **NPS:** +21.7 pts reportados contra **+2.0 pts reales**, porque cambió la composición de la muestra (normalización por estandarización directa).
- **AHT:** +7.0 min reportados contra **+1.0 min reales**, porque el bot absorbió los casos simples y cambió la mezcla de la cola.
- **CPO:** el estado que parecía el benchmark de eficiencia (0.010) en realidad tenía un problema de acceso al canal; ajustado queda en 0.033.
- **Churn:** un AUC de 0.98 inflado por *data leakage* (variable contaminada con correlación de 0.98). Se recomienda no desplegarlo y reconstruirlo con corte temporal.
- **Ver primero:** [`resultados/informe_ejecutivo.pdf`](02_analisis_bi_customer_office/resultados/informe_ejecutivo.pdf) y [`resultados/dashboard_resumen.pdf`](02_analisis_bi_customer_office/resultados/dashboard_resumen.pdf)
- **Análisis:** [`analisis/analisis_final.ipynb`](02_analisis_bi_customer_office/analisis/analisis_final.ipynb), [`analisis/analisis_detallado.ipynb`](02_analisis_bi_customer_office/analisis/analisis_detallado.ipynb) y [`analisis/queries.sql`](02_analisis_bi_customer_office/analisis/queries.sql)

### 03 · Modelo de datos en Power BI
Modelo estrella con hechos de ventas (`fVentas`) y cuotas (`fCuotas`) y dimensiones de cliente, producto, región, categoría y tiempo. Incluye una tabla de medidas DAX: ingresos, volumen, utilidad y margen bruto, % de cumplimiento de cuota, brecha contra cuota, variaciones MoM/YoY/YTD, clientes activos (ventana de 90 días) y ranking Pareto.
- **Ver:** [`modelo_ventas_power_bi.pbix`](03_modelo_datos_power_bi/modelo_ventas_power_bi.pbix) (requiere Power BI Desktop)

### 04 · ETL y tablero de microcréditos (empresa financiera)
Solución de BI para dar seguimiento a distribuidores y a sus clientes recomendados: ETL en Python que integra Excel (varias hojas) y JSON, separa catálogos, enriquece clientes con recomendaciones y exporta a un modelo estrella; tablero en Power BI con KPIs (fee/revenue, ticket promedio, volumen transaccional) y una arquitectura propuesta de alertas diarias por WhatsApp Business.
- **Ver primero:** [`resultados/presentacion_caso.pdf`](04_etl_tablero_microcreditos/resultados/presentacion_caso.pdf)
- **ETL:** [`etl/script_ETL.py`](04_etl_tablero_microcreditos/etl/script_ETL.py) y [`etl/notebook_analisis_ETL.ipynb`](04_etl_tablero_microcreditos/etl/notebook_analisis_ETL.ipynb)
- **Tablero:** [`resultados/tablero_control.pbix`](04_etl_tablero_microcreditos/resultados/tablero_control.pbix)

## Estructura

```text
01_pipeline_ordenes_judiciales/   código productivo (src/), EDA (notebooks/), diccionario de datos
02_analisis_bi_customer_office/   resultados/ → analisis/ → enunciado/
03_modelo_datos_power_bi/         archivo .pbix
04_etl_tablero_microcreditos/     resultados/ → etl/ → enunciado/
```

En cada caso, la carpeta `resultados/` contiene el entregable final y `analisis/` o `etl/` contiene el trabajo con el que se llegó a él.
