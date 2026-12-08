-- =====================================================================
-- assicurazionidb: analytical queries (MySQL 8 window functions / CTEs).
-- Meant to be run on the synthetic dataset from scripts/generate_data.py.
-- Throughout, premiums and claims are aggregated per policy before being
-- joined, to avoid double counting when a policy has several claims.
-- =====================================================================

USE assicurazionidb;

-- ---------------------------------------------------------------------
-- A. Loss ratio by product and underwriting year
--    loss ratio = claims paid / premiums collected
-- ---------------------------------------------------------------------
WITH per_polizza AS (
    SELECT p.id_polizza,
           pa.tipo                       AS prodotto,
           YEAR(p.data_inizio)           AS anno,
           COALESCE(pr.importo, 0)       AS premio,
           COALESCE(s.liquidato, 0)      AS liquidato,
           COALESCE(s.n_sinistri, 0)     AS n_sinistri
    FROM polizza p
    JOIN prodotti_assicurativi pa ON pa.codice_prodotto = p.codice_prodotto
    LEFT JOIN premio pr ON pr.id_polizza = p.id_polizza
                       AND pr.data_pagamento IS NOT NULL
    LEFT JOIN (
        SELECT id_polizza,
               COUNT(*)                                                   AS n_sinistri,
               SUM(CASE WHEN stato = 'liquidato' THEN importo_liquidato END) AS liquidato
        FROM sinistro
        GROUP BY id_polizza
    ) s ON s.id_polizza = p.id_polizza
)
SELECT prodotto,
       anno,
       COUNT(*)                                       AS n_polizze,
       SUM(premio)                                    AS premi,
       SUM(liquidato)                                 AS liquidato,
       ROUND(SUM(liquidato) / NULLIF(SUM(premio), 0), 3) AS loss_ratio,
       ROUND(SUM(n_sinistri) / COUNT(*), 4)           AS frequenza_sinistri
FROM per_polizza
GROUP BY prodotto, anno
ORDER BY prodotto, anno;

-- ---------------------------------------------------------------------
-- B. Top three agents of each office (last 12 months of premiums)
--    RANK() restarts for every office; quota = agent / office total.
-- ---------------------------------------------------------------------
WITH premi_agente AS (
    SELECT g.id_agente,
           g.id_ufficio,
           CONCAT(g.nome, ' ', g.cognome)  AS agente,
           COALESCE(SUM(pr.importo), 0)    AS premi_12m
    FROM agente g
    LEFT JOIN polizza p ON p.id_agente  = g.id_agente
    LEFT JOIN premio pr ON pr.id_polizza = p.id_polizza
                       AND pr.data_pagamento >= CURDATE() - INTERVAL 12 MONTH
    GROUP BY g.id_agente, g.id_ufficio, agente
),
classifica AS (
    SELECT u.nome AS ufficio,
           pa.agente,
           pa.premi_12m,
           RANK() OVER (PARTITION BY pa.id_ufficio ORDER BY pa.premi_12m DESC) AS rank_in_ufficio,
           ROUND(pa.premi_12m
                 / NULLIF(SUM(pa.premi_12m) OVER (PARTITION BY pa.id_ufficio), 0), 3) AS quota_ufficio
    FROM premi_agente pa
    JOIN ufficio u ON u.id_ufficio = pa.id_ufficio
)
SELECT *
FROM classifica
WHERE rank_in_ufficio <= 3
ORDER BY ufficio, rank_in_ufficio;

-- ---------------------------------------------------------------------
-- C. Monthly premium income: running total within the year and
--    3-month moving average (window frames)
-- ---------------------------------------------------------------------
WITH mensile AS (
    SELECT DATE_FORMAT(data_pagamento, '%Y-%m-01') AS mese,
           SUM(importo)                             AS premi
    FROM premio
    WHERE data_pagamento IS NOT NULL
    GROUP BY mese
)
SELECT mese,
       premi,
       SUM(premi) OVER (PARTITION BY YEAR(mese) ORDER BY mese)           AS cumulato_anno,
       ROUND(AVG(premi) OVER (ORDER BY mese
                              ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2) AS media_mobile_3m,
       ROUND(premi / LAG(premi, 12) OVER (ORDER BY mese) - 1, 3)        AS crescita_yoy
FROM mensile
ORDER BY mese;

-- ---------------------------------------------------------------------
-- D. Claim settlement lag (days from claim to payment) by product:
--    mean, median and 90th percentile computed with window functions
--    (MySQL has no PERCENTILE_CONT).
-- ---------------------------------------------------------------------
WITH lag_sinistri AS (
    SELECT pa.tipo AS prodotto,
           DATEDIFF(s.data_liquidazione, s.data_sinistro) AS giorni,
           ROW_NUMBER() OVER (PARTITION BY pa.tipo
                              ORDER BY DATEDIFF(s.data_liquidazione, s.data_sinistro)) AS rn,
           COUNT(*)     OVER (PARTITION BY pa.tipo) AS n
    FROM sinistro s
    JOIN polizza p                ON p.id_polizza = s.id_polizza
    JOIN prodotti_assicurativi pa ON pa.codice_prodotto = p.codice_prodotto
    WHERE s.stato = 'liquidato'
)
SELECT prodotto,
       MAX(n)                                                AS n_liquidati,
       ROUND(AVG(giorni), 1)                                 AS media_giorni,
       ROUND(AVG(CASE WHEN rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2))
                      THEN giorni END), 1)                   AS mediana_giorni,
       MIN(CASE WHEN rn >= CEIL(0.9 * n) THEN giorni END)    AS p90_giorni
FROM lag_sinistri
GROUP BY prodotto
ORDER BY prodotto;

-- ---------------------------------------------------------------------
-- E. Premium concentration: share of total premiums paid by each decile
--    of clients (NTILE). A strongly skewed top decile is a concentration
--    risk for the portfolio.
-- ---------------------------------------------------------------------
WITH premi_cliente AS (
    SELECT p.id_cliente, SUM(pr.importo) AS premi
    FROM polizza p
    JOIN premio pr ON pr.id_polizza = p.id_polizza
    WHERE pr.data_pagamento IS NOT NULL
    GROUP BY p.id_cliente
),
decili AS (
    SELECT premi, NTILE(10) OVER (ORDER BY premi DESC) AS decile
    FROM premi_cliente
)
SELECT decile,
       COUNT(*)                                        AS n_clienti,
       SUM(premi)                                      AS premi,
       ROUND(SUM(premi) / SUM(SUM(premi)) OVER (), 3)  AS quota_premi
FROM decili
GROUP BY decile
ORDER BY decile;

-- ---------------------------------------------------------------------
-- F. Claims still open: backlog by status and age bucket, with the
--    estimated reserve (sum of importo_stimato)
-- ---------------------------------------------------------------------
SELECT stato,
       CASE
         WHEN DATEDIFF(CURDATE(), data_sinistro) <= 30  THEN '0-30'
         WHEN DATEDIFF(CURDATE(), data_sinistro) <= 90  THEN '31-90'
         WHEN DATEDIFF(CURDATE(), data_sinistro) <= 180 THEN '91-180'
         ELSE '>180'
       END                         AS eta_giorni,
       COUNT(*)                    AS n_sinistri,
       SUM(importo_stimato)        AS riserva_stimata
FROM sinistro
WHERE stato <> 'liquidato'
GROUP BY stato, eta_giorni
ORDER BY stato, MIN(DATEDIFF(CURDATE(), data_sinistro));
