-- ============================================================================
--  Caso Práctico — Empresa comercializadora (retail)
--  BI Data & Analytics — Resolución en BigQuery Standard SQL
--
--  Autor : Carlos Adonai Reyes
--  Fecha : Septiembre 2026
--
--  Equivalente en SQL de la lógica analítica de `analisis_caso.ipynb`.
--  Los resultados numéricos son idénticos a los de pandas; la diferencia es
--  que estas consultas se ejecutan donde vive el dato, sin extraerlo.
--
--  Sustituir `proyecto.dataset` por el destino real. Las tablas fuente se
--  asumen en capa bronze con los mismos nombres y tipos que los CSV.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- NOTA DE INGESTA (capa bronze)
--
-- El CSV `nps_segmentos` contiene la cadena literal 'None' en `campania_mkt`
-- con el significado "sin campaña activa". Varios cargadores (pandas incluido)
-- la interpretan como NULL por estar en su lista de na_values por defecto.
-- Es una conversión silenciosa: no falla ningún proceso, pero un
-- COUNT(campania_mkt) devuelve distinto en origen y destino.
--
-- Normalizar en ingesta, antes de que el valor llegue a capa silver:
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW `proyecto.dataset.silver_nps_segmentos` AS
SELECT
    region_id,
    -- 'None' es información ("sin campaña"), no ausencia de información
    IFNULL(campania_mkt, 'Sin campaña')        AS campania_mkt,
    total_encues,
    clima_vta,
    nps_score,
    dispositivo,
    segmento_client,
    gasto_prome,
    antiguedad_media_meses,
    canal_pago,
    mes
FROM `proyecto.dataset.bronze_nps_segmentos`;


-- ============================================================================
--  SECCIÓN 1 — NPS: estandarización directa por composición de muestra
--
--  Problema: el NPS Global subió de 48 a 70 puntos entre el Mes 1 y el Mes 2.
--  Hipótesis: el salto proviene de un cambio en la mezcla de segmentos
--  encuestados, no de una mejora de servicio.
--
--  Método: estandarización directa. Se aplican los resultados del mes objetivo
--  sobre la estructura de muestra del mes base. El INNER JOIN contra los pesos
--  base es deliberado — restringe el cálculo a los segmentos presentes en
--  ambos periodos, que son los únicos comparables.
-- ============================================================================

-- ---- 1.1  Desglose por segmento y mes (entregable: punto 1) -----------------
SELECT
    mes,
    region_id,
    total_encues,
    nps_score,
    ROUND(SAFE_DIVIDE(total_encues,
                      SUM(total_encues) OVER (PARTITION BY mes)) * 100, 1)
        AS pct_de_muestra_del_mes
FROM `proyecto.dataset.silver_nps_segmentos`
ORDER BY mes, region_id;


-- ---- 1.2  NPS reportado vs. normalizado (entregable: punto 2) ---------------
DECLARE mes_base INT64 DEFAULT 1;   -- composición de referencia

WITH pesos_base AS (
    -- Estructura de muestra del mes de referencia
    SELECT region_id, total_encues AS peso_base
    FROM `proyecto.dataset.silver_nps_segmentos`
    WHERE mes = mes_base
),

comparables AS (
    -- INNER JOIN: solo segmentos presentes en el mes base.
    -- Excluye OCCIDENTE, que aparece únicamente en el Mes 3 con n=10.
    SELECT
        n.mes,
        n.region_id,
        n.nps_score,
        n.total_encues,
        p.peso_base
    FROM `proyecto.dataset.silver_nps_segmentos` n
    INNER JOIN pesos_base p USING (region_id)
),

reportado AS (
    -- Sobre TODOS los segmentos: reproduce el reporte oficial tal como se
    -- publica, sin restricción de comparabilidad.
    SELECT
        mes,
        SAFE_DIVIDE(SUM(nps_score * total_encues), SUM(total_encues))
            AS nps_reportado,
        SUM(total_encues) AS encuestas
    FROM `proyecto.dataset.silver_nps_segmentos`
    GROUP BY mes
),

normalizado AS (
    -- Solo sobre segmentos comparables, ponderado por la muestra del mes base:
    -- aísla el cambio operativo del cambio de composición.
    SELECT
        mes,
        SAFE_DIVIDE(SUM(nps_score * peso_base), SUM(peso_base))
            AS nps_normalizado
    FROM comparables
    GROUP BY mes
),

nps_por_mes AS (
    SELECT r.mes, r.nps_reportado, n.nps_normalizado, r.encuestas
    FROM reportado r
    INNER JOIN normalizado n USING (mes)
)

SELECT
    mes,
    ROUND(nps_reportado, 2)   AS nps_reportado,
    ROUND(nps_normalizado, 2) AS nps_normalizado,
    encuestas,
    -- Deltas contra el mes base, usando LAG sobre el orden de mes
    ROUND(nps_reportado
          - FIRST_VALUE(nps_reportado) OVER (ORDER BY mes), 2)
        AS delta_reportado,
    ROUND(nps_normalizado
          - FIRST_VALUE(nps_reportado) OVER (ORDER BY mes), 2)
        AS delta_real,
    -- Porción del movimiento atribuible a composición de muestra
    ROUND(SAFE_DIVIDE(nps_reportado - nps_normalizado,
                      NULLIF(nps_reportado
                             - FIRST_VALUE(nps_reportado) OVER (ORDER BY mes), 0))
          * 100, 1)
        AS pct_efecto_composicion
FROM nps_por_mes
ORDER BY mes;

-- Resultado esperado (Mes 2):
--   nps_reportado 70.32 | nps_normalizado 50.61
--   delta_reportado +21.73 | delta_real +2.02 | pct_efecto_composicion 90.7%


-- ---- 1.3  Prueba de refutación: el NPS sigue a la muestra, no al servicio ---
WITH serie AS (
    SELECT
        mes,
        SAFE_DIVIDE(SUM(nps_score * total_encues), SUM(total_encues))
            AS nps_global,
        SAFE_DIVIDE(SUM(IF(region_id = 'CENTRO', total_encues, 0)),
                    SUM(total_encues)) * 100
            AS pct_muestra_centro
    FROM `proyecto.dataset.silver_nps_segmentos`
    GROUP BY mes
)
SELECT
    ARRAY_AGG(STRUCT(mes,
                     ROUND(nps_global, 1)        AS nps,
                     ROUND(pct_muestra_centro, 1) AS pct_centro)
              ORDER BY mes)                       AS serie_mensual,
    ROUND(CORR(nps_global, pct_muestra_centro), 3) AS corr_nps_vs_mezcla
FROM serie;

-- Resultado esperado: corr_nps_vs_mezcla = 0.999
-- El NPS oscila 48.6 -> 70.3 -> 46.6 -> 69.5 siguiendo el % de muestra CENTRO.


-- ============================================================================
--  SECCIÓN 2 — AHT: estandarización por mezcla de complejidad
--
--  Problema: el AHT humano subió de 10 a 17 minutos tras implementar el Bot.
--  Hipótesis: el Bot absorbió los tickets simples, dejando una cola humana
--  más compleja. El promedio se mueve sin que cambie el desempeño por estrato.
--
--  Método: descomposición del promedio ponderado.
--      AHT_t = p_t * AHT_complejo_t + (1 - p_t) * AHT_simple_t
--  Fijando p en el valor del periodo base se aísla el cambio real.
-- ============================================================================

DECLARE periodo_base INT64 DEFAULT 2024;

WITH estratos AS (
    -- AHT por periodo y complejidad + mezcla real de cada periodo
    SELECT
        periodo,
        AVG(IF(es_complejo = 0, duracion_minutos, NULL)) AS aht_simple,
        AVG(IF(es_complejo = 1, duracion_minutos, NULL)) AS aht_complejo,
        AVG(es_complejo)                                 AS p_complejos,
        COUNT(*)                                         AS tickets
    FROM `proyecto.dataset.eficiencia_bot`
    WHERE Agente = 'Human'
    GROUP BY periodo
),

mezcla_referencia AS (
    SELECT p_complejos AS p_base
    FROM estratos
    WHERE periodo = periodo_base
)

SELECT
    e.periodo,
    e.tickets,
    ROUND(e.aht_simple, 2)          AS aht_simples,
    ROUND(e.aht_complejo, 2)        AS aht_complejos,
    ROUND(e.p_complejos * 100, 0)   AS pct_complejos_real,
    -- Observado: ponderado por la mezcla real del periodo
    ROUND(e.p_complejos * e.aht_complejo
          + (1 - e.p_complejos) * e.aht_simple, 2)      AS aht_observado,
    -- Estandarizado: ponderado por la mezcla del periodo base
    ROUND(m.p_base * e.aht_complejo
          + (1 - m.p_base) * e.aht_simple, 2)           AS aht_estandarizado
FROM estratos e
CROSS JOIN mezcla_referencia m
ORDER BY e.periodo;

-- Resultado esperado:
--   2024: observado 10.00 | estandarizado 10.00 | 40% complejos
--   2025: observado 17.00 | estandarizado 11.00 | 80% complejos
--   El AHT de tickets simples es 5.00 en AMBOS periodos -> no hay pérdida
--   de productividad. 6 de los 7 minutos de alza (86%) son composición.


-- ---- 2.1  Visión de sistema: capacidad, no promedio por agente --------------
WITH volumen AS (
    SELECT
        periodo,
        Agente,
        COUNT(*)                  AS tickets,
        SUM(duracion_minutos)     AS minutos,
        AVG(duracion_minutos)     AS aht,
        SUM(pausas_agente_min)    AS pausas
    FROM `proyecto.dataset.eficiencia_bot`
    GROUP BY periodo, Agente
)
SELECT
    periodo,
    Agente,
    tickets,
    ROUND(SAFE_DIVIDE(tickets, SUM(tickets) OVER (PARTITION BY periodo)) * 100, 1)
        AS pct_del_volumen,
    minutos,
    ROUND(aht, 2) AS aht,
    pausas
FROM volumen
ORDER BY periodo, Agente;


-- ---- 2.2  Detección de outliers en pausas (método IQR) ---------------------
WITH humanos AS (
    SELECT * FROM `proyecto.dataset.eficiencia_bot` WHERE Agente = 'Human'
),
cuartiles AS (
    SELECT
        APPROX_QUANTILES(pausas_agente_min, 4)[OFFSET(1)] AS q1,
        APPROX_QUANTILES(pausas_agente_min, 4)[OFFSET(3)] AS q3
    FROM humanos
)
SELECT
    h.periodo,
    h.ticket_id,
    h.es_complejo,
    h.duracion_minutos,
    h.pausas_agente_min,
    h.re_contactos_previos,
    ROUND(c.q3 + 1.5 * (c.q3 - c.q1), 2) AS umbral_outlier
FROM humanos h
CROSS JOIN cuartiles c
WHERE h.pausas_agente_min > c.q3 + 1.5 * (c.q3 - c.q1)
ORDER BY h.pausas_agente_min DESC;

-- Resultado esperado: T010 (2025), 10 min de pausa sobre 25 de duración,
-- con 3 re-contactos previos. Caso escalado, no patrón de productividad.


-- ============================================================================
--  SECCIÓN 3 — CPO ajustado por alcance digital
--
--  Problema: Chiapas reporta CPO de 0.01 vs 0.10 de CDMX, y se propone como
--  Benchmark de Eficiencia nacional.
--  Hipótesis: el CPO mide capacidad de queja, no calidad de servicio.
--
--  Método: corregir el denominador a la población que puede contactar.
--      CPO_ajustado = Contactos / (Órdenes * Penetración_smartphone)
-- ============================================================================

-- ---- 3.1  La prueba de que el CPO no mide eficiencia -----------------------
SELECT
    COUNT(*) AS n_estados,
    ROUND(CORR(SAFE_DIVIDE(contactos, ordenes), tiempo_entrega_dias), 3)
        AS corr_cpo_vs_tiempo_entrega,
    ROUND(CORR(SAFE_DIVIDE(contactos, ordenes), penetracion_smartphone_pct), 3)
        AS corr_cpo_vs_penetracion
FROM `proyecto.dataset.cpo_regional`;

-- Resultado esperado:
--   corr_cpo_vs_tiempo_entrega  = -0.771  (peor servicio -> MENOS quejas)
--   corr_cpo_vs_penetracion     = +0.933  (el CPO mide acceso al canal)
--
-- Con n=6 el coeficiente puntual no es concluyente por sí solo. El argumento
-- descansa en el SIGNO negativo combinado con la evidencia directa de 3.2:
-- Chiapas y Oaxaca tienen el peor servicio medible y el menor contacto.


-- ---- 3.2  Fórmula ajustada (entregable: punto 1) ---------------------------
WITH ajuste AS (
    SELECT
        estado,
        ordenes,
        contactos,
        penetracion_smartphone_pct,
        tiempo_entrega_dias,
        distancia_cedis_km,
        pavement_quality_index,
        SAFE_DIVIDE(contactos, ordenes) AS cpo_crudo,
        -- Denominador corregido: órdenes de clientes que PUEDEN contactar
        SAFE_DIVIDE(contactos, ordenes * penetracion_smartphone_pct)
            AS cpo_ajustado
    FROM `proyecto.dataset.cpo_regional`
)
SELECT
    estado,
    ordenes,
    contactos,
    penetracion_smartphone_pct,
    ROUND(cpo_crudo, 4)    AS cpo_crudo,
    ROUND(cpo_ajustado, 4) AS cpo_ajustado,
    ROUND(SAFE_DIVIDE(cpo_ajustado, cpo_crudo), 2) AS factor_correccion,
    RANK() OVER (ORDER BY cpo_crudo)    AS rank_crudo,
    RANK() OVER (ORDER BY cpo_ajustado) AS rank_ajustado,
    -- Agrupamiento estructural que revela el ajuste
    IF(penetracion_smartphone_pct >= 0.75, 'Alta conectividad', 'Baja conectividad')
        AS grupo_estructural
FROM ajuste
ORDER BY cpo_ajustado;

-- Resultado esperado: Chiapas 0.0100 -> 0.0333 (factor 3.33x).
-- La dispersión nacional se comprime de 11.2x a 3.5x, y emergen dos grupos:
--   Alta conectividad (CDMX, NL, Jalisco) ~0.10
--   Baja conectividad (Chiapas, Oaxaca, Yucatán) ~0.033
-- La brecha residual de 3x NO la explica la penetración: requiere medición
-- activa (SMS/IVR saliente), no más inferencia sobre el silencio.


-- ---- 3.3  Outliers logísticos: comparación pareada, sin modelo -------------
--
--  NOTA METODOLÓGICA: con n=6 y una correlación de -0.998 entre distancia y
--  calidad de pavimento, una regresión no es identificable — produce un
--  coeficiente NEGATIVO para la distancia (más lejos = más rápido), que es
--  físicamente imposible. Se descarta el modelo y se usa comparación directa
--  contra el estado de infraestructura más parecida.
--
WITH base AS (
    SELECT
        estado,
        ordenes,
        tiempo_entrega_dias,
        distancia_cedis_km,
        pavement_quality_index
    FROM `proyecto.dataset.cpo_regional`
),
pares AS (
    -- Cada estado contra todos los demás con pavimento comparable (±0.10)
    -- y distancia igual o mayor: si el par está MÁS lejos y tarda MENOS,
    -- la geografía no explica la diferencia.
    SELECT
        a.estado                              AS estado,
        a.ordenes,
        a.tiempo_entrega_dias                 AS dias,
        a.distancia_cedis_km                  AS km,
        b.estado                              AS estado_par,
        b.tiempo_entrega_dias                 AS dias_par,
        b.distancia_cedis_km                  AS km_par,
        a.tiempo_entrega_dias - b.tiempo_entrega_dias AS exceso_dias
    FROM base a
    CROSS JOIN base b
    WHERE a.estado != b.estado
      AND b.distancia_cedis_km >= a.distancia_cedis_km   -- el par está más lejos
      AND b.tiempo_entrega_dias <= a.tiempo_entrega_dias -- y tarda lo mismo o menos
)
SELECT
    estado,
    ordenes,
    km,
    dias,
    estado_par,
    km_par,
    dias_par,
    exceso_dias,
    ordenes * GREATEST(exceso_dias, 0) AS dias_orden_perdidos
FROM pares
QUALIFY ROW_NUMBER() OVER (PARTITION BY estado ORDER BY exceso_dias DESC) = 1
ORDER BY dias_orden_perdidos DESC;

-- Resultado esperado (el par elegido es el de mayor exceso por estado):
--   Jalisco  15,000 órdenes | 40 km -> 5 días   vs  Nuevo León 45 km -> 3 días
--            exceso 2 días  ->  30,000 días-orden perdidos
--   Yucatán   9,000 órdenes | 120 km -> 6 días  vs  Chiapas   280 km -> 5 días
--            exceso 1 día   ->   9,000 días-orden perdidos
--
-- Solo estos dos estados tienen algún par que esté MÁS LEJOS y entregue MÁS
-- RÁPIDO; los demás quedan fuera, que es el comportamiento buscado.
-- Lectura: Jalisco tarda 5 días para mover un pedido 40 km sobre buen
-- pavimento — lo mismo que Chiapas recorriendo 280 km sobre pavimento 0.35.
-- Ninguna de las dos anomalías aparece en el ranking de CPO, porque ambas
-- generan pocas quejas. Jalisco es el mayor volumen del dataset.


-- ============================================================================
--  SECCIÓN 4 — Test automatizado de target leakage
--
--  Problema: un modelo reporta AUC-ROC 0.98 para predecir cancelaciones.
--  Hipótesis: variables generadas DURANTE el trámite de baja están
--  contaminando el entrenamiento.
--
--  Este bloque es el entregable de mayor valor operativo de la sección: no
--  diagnostica un modelo, instala un control que impide que el error se
--  repita. Se ejecuta como paso previo a cualquier entrenamiento.
-- ============================================================================

-- ---- 4.1  Diagnóstico genérico de features (entregable: punto 1) -----------
--
--  ADVERTENCIA DE DISEÑO — leída de los propios datos.
--
--  La prueba de "separación perfecta de clases" es intuitiva pero NO es
--  utilizable a bajo volumen. Sobre este dataset (n=20) marcan separación
--  perfecta CUATRO variables, incluidas `uso_app_min_mes` y
--  `notificaciones_open`, que son precisamente las señales legítimas que el
--  modelo corregido debe conservar. Un test ingenuo bloquearía las variables
--  buenas junto con las contaminadas.
--
--  Por eso la compuerta combina tres criterios independientes, en este orden
--  de confiabilidad:
--    1. DENY-LIST TEMPORAL (determinista) — variables que por definición de
--       negocio se generan durante o después del evento. No depende del
--       volumen y es el criterio que realmente decide.
--    2. CORRELACIÓN >= 0.95 (requiere n >= 200 para ser informativa).
--    3. SEPARACIÓN PERFECTA (requiere n >= 500; por debajo, es ruido).
--
--  La lección de fondo: el leakage se diagnostica razonando sobre CUÁNDO se
--  conoce cada variable respecto del evento, no mirando métricas. Las métricas
--  solo confirman lo que el razonamiento temporal ya identificó.
--
DECLARE n_min_correlacion INT64 DEFAULT 200;
DECLARE n_min_separacion  INT64 DEFAULT 500;

CREATE OR REPLACE VIEW `proyecto.dataset.qa_leakage_churn` AS
WITH features_largo AS (
    -- UNPIVOT: una fila por (cliente, feature) para diagnosticar todas
    -- las variables numéricas con una sola consulta.
    SELECT cliente_id, cancelo_suscripcion, feature, valor
    FROM `proyecto.dataset.churn_leakage`
    UNPIVOT (valor FOR feature IN (
        monto_gastado,
        uso_app_min_mes,
        faq_busqueda_cancelar,
        score_felicidad_bot,
        notificaciones_open,
        antiguedad_meses
    ))
),

deny_list AS (
    -- Criterio 1: variables posteriores al evento, por definición de negocio.
    -- Determinista, independiente del volumen. Es el criterio que decide.
    SELECT feature, motivo FROM UNNEST([
        STRUCT('faq_busqueda_cancelar' AS feature,
               'Buscar "cómo cancelar" 45-65 veces ES el acto de cancelar' AS motivo),
        STRUCT('score_felicidad_bot',
               'Se mide EN la llamada de cancelación: consecuencia, no antecedente'),
        STRUCT('motivo_ultima_llamada',
               'Registro administrativo del trámite de baja')
    ])
),

diagnostico AS (
    SELECT
        feature,
        COUNT(*)                                           AS n_obs,
        CORR(valor, cancelo_suscripcion)                   AS corr_target,
        MIN(IF(cancelo_suscripcion = 0, valor, NULL))      AS min_clase_0,
        MAX(IF(cancelo_suscripcion = 0, valor, NULL))      AS max_clase_0,
        MIN(IF(cancelo_suscripcion = 1, valor, NULL))      AS min_clase_1,
        MAX(IF(cancelo_suscripcion = 1, valor, NULL))      AS max_clase_1
    FROM features_largo
    GROUP BY feature
)

SELECT
    d.feature,
    d.n_obs,
    ROUND(d.corr_target, 3) AS corr_target,
    d.min_clase_0, d.max_clase_0, d.min_clase_1, d.max_clase_1,

    dl.feature IS NOT NULL AS en_deny_list,

    -- Los dos criterios estadísticos solo se activan con volumen suficiente
    (d.n_obs >= n_min_correlacion AND ABS(d.corr_target) >= 0.95)
        AS correlacion_sospechosa,
    (d.n_obs >= n_min_separacion
     AND (d.max_clase_0 < d.min_clase_1 OR d.max_clase_1 < d.min_clase_0))
        AS separacion_perfecta,

    CASE
        WHEN dl.feature IS NOT NULL
            THEN CONCAT('BLOQUEAR (temporal) — ', dl.motivo)
        WHEN d.n_obs >= n_min_correlacion AND ABS(d.corr_target) >= 0.95
            THEN 'BLOQUEAR (estadístico) — correlación >= 0.95 con el target'
        WHEN d.n_obs >= n_min_separacion
             AND (d.max_clase_0 < d.min_clase_1 OR d.max_clase_1 < d.min_clase_0)
            THEN 'BLOQUEAR (estadístico) — separación perfecta de clases'
        WHEN d.n_obs < n_min_correlacion
            THEN 'OK — volumen insuficiente para prueba estadística'
        ELSE 'OK'
    END AS veredicto

FROM diagnostico d
LEFT JOIN deny_list dl USING (feature)
ORDER BY ABS(d.corr_target) DESC;

-- Resultado esperado sobre este dataset (n=20 por feature):
--   faq_busqueda_cancelar  corr +0.981  -> BLOQUEAR (deny-list temporal)
--   score_felicidad_bot    corr -0.802  -> BLOQUEAR (deny-list temporal)
--   notificaciones_open    corr -0.707  -> OK  (separa perfecto, pero n=20)
--   uso_app_min_mes        corr -0.628  -> OK  (separa perfecto, pero n=20)
--   antiguedad_meses       corr +0.595  -> OK
--   monto_gastado          corr +0.396  -> OK
--
-- Nótese que `notificaciones_open` y `uso_app_min_mes` separan perfectamente
-- las clases y AUN ASÍ pasan: a n=20 esa señal no es evidencia de nada. Son
-- las features legítimas del modelo corregido.


-- ---- 4.2  Variable categórica: el motivo de la última llamada --------------
--  Misma advertencia que en 4.1: con 1-4 clientes por categoría, TODAS las
--  tasas salen 0.000 o 1.000, así que "determinista" no discrimina nada. Lo
--  que sí discrimina es la semántica del valor: el motivo describe un trámite
--  de baja, o no. Esa clasificación es la que se usa.
--
SELECT
    motivo_ultima_llamada,
    COUNT(*)                            AS clientes,
    SUM(cancelo_suscripcion)            AS cancelaron,
    ROUND(AVG(cancelo_suscripcion), 3)  AS tasa_churn,

    -- Criterio semántico: ¿el valor describe el trámite de cancelación?
    REGEXP_CONTAINS(LOWER(motivo_ultima_llamada), r'baja|cancelaci')
        AS describe_el_evento,

    CASE
        WHEN REGEXP_CONTAINS(LOWER(motivo_ultima_llamada), r'baja|cancelaci')
            THEN 'LEAKAGE — el motivo ES el evento a predecir'
        WHEN COUNT(*) < 30
            THEN 'OK — soporte insuficiente para juzgar estadísticamente'
        ELSE 'OK'
    END AS veredicto

FROM `proyecto.dataset.churn_leakage`
GROUP BY motivo_ultima_llamada
ORDER BY describe_el_evento DESC, clientes DESC;

-- Resultado esperado: 'Solicitar Baja' (4), 'Tramite Cancelacion' (2) y
-- 'Tramite Baja' (2) -> tasa 1.000, 8 de 8. Los otros seis motivos -> 0.000.
--
-- Una regla de un solo IF sobre esta columna alcanza 100% de exactitud,
-- superando al modelo de AUC 0.98. Cuando una regla trivial gana, el modelo
-- no está aprendiendo un patrón: está leyendo la respuesta.


-- ---- 4.3  Compuerta de pipeline: falla el build si hay leakage -------------
--
--  Se ejecuta antes del entrenamiento. Si alguna feature queda marcada,
--  el job aborta y el modelo no llega a producción.
--
ASSERT (
    SELECT COUNT(*) = 0
    FROM `proyecto.dataset.qa_leakage_churn`
    WHERE STARTS_WITH(veredicto, 'BLOQUEAR')
) AS 'LEAKAGE DETECTADO: hay features en la deny-list temporal o que superan los umbrales estadísticos. Revisar qa_leakage_churn antes de entrenar.';

-- Sobre el dataset del caso, este ASSERT FALLA — que es el comportamiento
-- correcto: `faq_busqueda_cancelar` y `score_felicidad_bot` están en la
-- deny-list. El modelo de AUC 0.98 nunca habría llegado a producción con
-- esta compuerta instalada.


-- ---- 4.4  Dataset depurado con corte temporal (entregable: punto 2) --------
--
--  Corrección estructural. Tres cambios:
--    1. Se eliminan las variables posteriores a la decisión.
--    2. Se impone un gap de 30 días entre la ventana de features y la de
--       etiqueta — es lo que garantiza que el modelo prediga con la
--       anticipación que el negocio necesita para actuar.
--    3. Las features se construyen como TENDENCIAS, no como niveles: es el
--       deterioro lo que antecede a la cancelación, no el estado absoluto.
--
--      ventana de features        corte         ventana de etiqueta
--      [T-90d ......... T-30d]      |      [T-30d ............. T]
--                                   ^
--                         "hoy" simulado en entrenamiento
--
DECLARE fecha_corte DATE DEFAULT DATE '2025-11-01';
DECLARE gap_dias    INT64 DEFAULT 30;

CREATE OR REPLACE VIEW `proyecto.dataset.ml_churn_features` AS
WITH eventos AS (
    SELECT
        cliente_id,
        DATE(last_event_timestamp) AS fecha_evento,
        cancelo_suscripcion,
        monto_gastado,
        uso_app_min_mes,
        notificaciones_open,
        antiguedad_meses,
        zona_geo,
        metodo_pago
    FROM `proyecto.dataset.churn_leakage`
),

ventana_features AS (
    -- Solo comportamiento observable ANTES del corte menos el gap
    SELECT *
    FROM eventos
    WHERE fecha_evento < DATE_SUB(fecha_corte, INTERVAL gap_dias DAY)
),

ventana_etiqueta AS (
    -- La etiqueta se observa DESPUÉS del corte
    SELECT cliente_id, MAX(cancelo_suscripcion) AS label_churn
    FROM eventos
    WHERE fecha_evento >= DATE_SUB(fecha_corte, INTERVAL gap_dias DAY)
    GROUP BY cliente_id
)

SELECT
    f.cliente_id,

    -- Features de NIVEL (referencia)
    f.monto_gastado,
    f.antiguedad_meses,
    f.zona_geo,
    f.metodo_pago,

    -- Features de TENDENCIA — las que realmente anteceden a la decisión.
    -- Desviación del cliente respecto de su cohorte de antigüedad.
    f.uso_app_min_mes,
    ROUND(SAFE_DIVIDE(
        f.uso_app_min_mes
          - AVG(f.uso_app_min_mes) OVER (
                PARTITION BY CAST(f.antiguedad_meses / 6 AS INT64)),
        NULLIF(AVG(f.uso_app_min_mes) OVER (
                PARTITION BY CAST(f.antiguedad_meses / 6 AS INT64)), 0)
    ), 3) AS uso_app_vs_cohorte,

    f.notificaciones_open,
    ROUND(SAFE_DIVIDE(f.notificaciones_open,
                      NULLIF(f.uso_app_min_mes, 0)), 4)
        AS tasa_engagement,

    e.label_churn

    -- EXCLUIDAS DELIBERADAMENTE (posteriores al evento):
    --   faq_busqueda_cancelar  — buscar "cómo cancelar" 45-65 veces ES cancelar
    --   motivo_ultima_llamada  — registro administrativo del trámite de baja
    --   score_felicidad_bot    — se mide EN la llamada de cancelación

FROM ventana_features f
INNER JOIN ventana_etiqueta e USING (cliente_id);


-- ---- 4.5  Control de volumen antes de desplegar ----------------------------
--
--  Con n=20 ninguna métrica de desempeño es informativa: el dataset es
--  separable por casi cualquier variable, y un AUC de 0.98 no distingue
--  aprendizaje de memorización. Este control impide el despliegue prematuro.
--
SELECT
    COUNT(*)                                        AS n_total,
    SUM(label_churn)                                AS n_positivos,
    ROUND(AVG(label_churn), 3)                      AS tasa_base,
    CASE
        WHEN COUNT(*) < 1000 OR SUM(label_churn) < 100
            THEN 'NO DESPLEGAR — volumen insuficiente para estimar desempeño'
        ELSE 'Volumen suficiente'
    END                                             AS veredicto_volumen
FROM `proyecto.dataset.ml_churn_features`;


-- ============================================================================
--  CAPA GOLD — tabla de salida para Looker Studio
--
--  Formato largo (tidy). Cada tile del reporte se construye filtrando por
--  `seccion`, sin joins y sin modelo semántico. Equivale a `gold_hallazgos.csv`
--  generado por el notebook.
-- ============================================================================

CREATE OR REPLACE TABLE `proyecto.dataset.gold_hallazgos` AS

-- S1 — NPS reportado vs normalizado
WITH pesos_base AS (
    SELECT region_id, total_encues AS peso_base
    FROM `proyecto.dataset.silver_nps_segmentos`
    WHERE mes = 1
),
s1 AS (
    SELECT
        'S1'                              AS seccion,
        'NPS: composición de muestra'     AS titulo_seccion,
        'NPS Global'                      AS metrica,
        CONCAT('Mes ', CAST(n.mes AS STRING)) AS dimension,
        version,
        valor,
        'puntos'                          AS unidad,
        'Mejora real de 2 pts, no de 22'  AS veredicto
    FROM (
        SELECT
            mes,
            SAFE_DIVIDE(SUM(nps_score * total_encues), SUM(total_encues)) AS reportado,
            SAFE_DIVIDE(SUM(nps_score * peso_base), SUM(peso_base))       AS normalizado
        FROM `proyecto.dataset.silver_nps_segmentos`
        INNER JOIN pesos_base USING (region_id)
        GROUP BY mes
    ) n,
    UNNEST([STRUCT('Reportado' AS version, n.reportado AS valor),
            STRUCT('Normalizado',          n.normalizado)])
),

-- S3 — CPO crudo vs ajustado
s3 AS (
    SELECT
        'S3'                                AS seccion,
        'CPO: sesgo de supervivencia'       AS titulo_seccion,
        'CPO'                               AS metrica,
        estado                              AS dimension,
        version,
        valor,
        'ratio'                             AS unidad,
        'El CPO mide alcance digital, no eficiencia' AS veredicto
    FROM (
        SELECT
            estado,
            SAFE_DIVIDE(contactos, ordenes) AS crudo,
            SAFE_DIVIDE(contactos, ordenes * penetracion_smartphone_pct) AS ajustado
        FROM `proyecto.dataset.cpo_regional`
    ) c,
    UNNEST([STRUCT('Crudo' AS version, c.crudo AS valor),
            STRUCT('Ajustado',         c.ajustado)])
)

SELECT * FROM s1
UNION ALL
SELECT * FROM s3;

-- (El notebook genera las 77 filas completas de las cuatro secciones;
--  aquí se muestran S1 y S3 como patrón de construcción.)


-- ============================================================================
--  FIN
-- ============================================================================
