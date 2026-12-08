-- =====================================================================
-- assicurazionidb: the five operations of interest from the report,
-- implemented as stored procedures (when a time window is a parameter)
-- or views (when the result is always computed on the whole history).
-- =====================================================================

USE assicurazionidb;

DROP PROCEDURE IF EXISTS polizze_in_scadenza;
DROP PROCEDURE IF EXISTS uffici_vendite;
DROP PROCEDURE IF EXISTS val_agenti;
DROP VIEW IF EXISTS gestione_tecnica;
DROP VIEW IF EXISTS polizze_negative;

DELIMITER $$

-- 1. Controllo scadenza polizze (batch, mensile)
-- Polizze che scadono in [data_1, data_2) con i contatti dell'assicurato.
-- Con parametri NULL: il mese solare successivo a quello corrente.
CREATE PROCEDURE polizze_in_scadenza(IN data_1 DATE, IN data_2 DATE)
BEGIN
  IF data_1 IS NULL THEN
    SET data_1 = DATE_FORMAT(CURDATE() + INTERVAL 1 MONTH, '%Y-%m-01');
  END IF;
  IF data_2 IS NULL THEN
    SET data_2 = DATE_FORMAT(data_1 + INTERVAL 1 MONTH, '%Y-%m-01');
  END IF;

  SELECT p.id_polizza, a.id_cliente, a.nome, a.cognome,
         d.mail, d.tel, d.via, d.civico, d.cap, p.data_fine
  FROM polizza p
  JOIN assicurato a ON a.id_cliente = p.id_cliente
  JOIN dati d       ON d.id_cliente = p.id_cliente
  WHERE p.data_fine >= data_1
    AND p.data_fine <  data_2
  ORDER BY p.data_fine, p.id_polizza;
END$$

-- 2. Ordinamento uffici per polizze vendute (batch, settimanale)
-- Polizze emesse negli ultimi `giorni` giorni (default 7). Gli uffici che
-- non hanno venduto nulla compaiono con 0.
CREATE PROCEDURE uffici_vendite(IN giorni INT)
BEGIN
  IF giorni IS NULL THEN
    SET giorni = 7;
  END IF;

  SELECT u.id_ufficio, u.nome AS nome_ufficio,
         COUNT(p.id_polizza) AS tot_vendute
  FROM ufficio u
  LEFT JOIN agente a  ON a.id_ufficio = u.id_ufficio
  LEFT JOIN polizza p ON p.id_agente  = a.id_agente
                     AND p.data_inizio >= CURDATE() - INTERVAL giorni DAY
  GROUP BY u.id_ufficio, u.nome
  ORDER BY tot_vendute DESC, u.id_ufficio;
END$$

-- 3. Valutazione performance agenti (batch, mensile)
-- Premi incassati e polizze vendute negli ultimi `giorni` giorni
-- (default 30). Le due misure sono aggregate separatamente: un premio
-- incassato nel periodo conta anche se la polizza e' stata emessa prima.
-- Gli agenti senza vendite compaiono con 0.
CREATE PROCEDURE val_agenti(IN giorni INT)
BEGIN
  IF giorni IS NULL THEN
    SET giorni = 30;
  END IF;

  SELECT g.id_agente,
         CONCAT(g.nome, ' ', g.cognome)  AS agente,
         COALESCE(v.polizze_vendute, 0)  AS polizze_vendute,
         COALESCE(i.tot_premi, 0)        AS tot_premi
  FROM agente g
  LEFT JOIN (
      SELECT id_agente, COUNT(*) AS polizze_vendute
      FROM polizza
      WHERE data_inizio >= CURDATE() - INTERVAL giorni DAY
      GROUP BY id_agente
  ) v ON v.id_agente = g.id_agente
  LEFT JOIN (
      SELECT p.id_agente, SUM(pr.importo) AS tot_premi
      FROM premio pr
      JOIN polizza p ON p.id_polizza = pr.id_polizza
      WHERE pr.data_pagamento >= CURDATE() - INTERVAL giorni DAY
      GROUP BY p.id_agente
  ) i ON i.id_agente = g.id_agente
  ORDER BY tot_premi DESC, polizze_vendute DESC, g.id_agente;
END$$

DELIMITER ;

-- 4. Valutazione gestione tecnica uffici (interattiva, giornaliera)
-- Premi incassati meno sinistri liquidati per ufficio.
-- Premi e liquidazioni sono aggregati per polizza PRIMA del join:
-- un join diretto premio-sinistro ripeterebbe il premio una volta per
-- ogni sinistro della polizza, gonfiando i premi.
CREATE VIEW gestione_tecnica AS
SELECT u.id_ufficio,
       u.nome,
       COALESCE(SUM(pr.premi), 0)                                AS tot_premi,
       COALESCE(SUM(s.liquidato), 0)                             AS tot_liquidazioni,
       COALESCE(SUM(pr.premi), 0) - COALESCE(SUM(s.liquidato), 0) AS differenza
FROM ufficio u
LEFT JOIN agente a  ON a.id_ufficio = u.id_ufficio
LEFT JOIN polizza p ON p.id_agente  = a.id_agente
LEFT JOIN (
    SELECT id_polizza, SUM(importo) AS premi
    FROM premio
    WHERE data_pagamento IS NOT NULL          -- solo premi incassati
    GROUP BY id_polizza
) pr ON pr.id_polizza = p.id_polizza
LEFT JOIN (
    SELECT id_polizza, SUM(importo_liquidato) AS liquidato
    FROM sinistro
    WHERE stato = 'liquidato'
    GROUP BY id_polizza
) s ON s.id_polizza = p.id_polizza
GROUP BY u.id_ufficio, u.nome;

-- 5. Ricerca polizze negative (interattiva, giornaliera)
-- Polizze per cui il totale liquidato supera il premio incassato.
CREATE VIEW polizze_negative AS
SELECT p.id_polizza,
       p.id_cliente,
       pr.importo                      AS premio_polizza,
       SUM(s.importo_liquidato)        AS liquidato_tot,
       SUM(s.importo_liquidato) - pr.importo AS differenza
FROM polizza p
JOIN premio   pr ON pr.id_polizza = p.id_polizza
JOIN sinistro s  ON s.id_polizza  = p.id_polizza AND s.stato = 'liquidato'
WHERE pr.data_pagamento IS NOT NULL
GROUP BY p.id_polizza, p.id_cliente, pr.importo
HAVING SUM(s.importo_liquidato) > pr.importo;

-- Esempi d'uso:
--   CALL polizze_in_scadenza(NULL, NULL);
--   CALL uffici_vendite(NULL);
--   CALL val_agenti(NULL);
--   SELECT * FROM gestione_tecnica ORDER BY differenza DESC;
--   SELECT * FROM polizze_negative ORDER BY differenza DESC;
