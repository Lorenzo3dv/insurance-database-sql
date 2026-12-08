-- =====================================================================
-- assicurazionidb: triggers for the constraints that a CHECK cannot
-- express (they involve more than one table) plus clear error messages.
-- The validation logic lives in helper procedures so that the INSERT and
-- UPDATE triggers share exactly the same rules.
-- =====================================================================

USE assicurazionidb;

DROP PROCEDURE IF EXISTS chk_polizza;
DROP PROCEDURE IF EXISTS chk_premio;
DROP PROCEDURE IF EXISTS chk_sinistro;

DELIMITER $$

-- La polizza deve essere sottoscritta dall'agente che gestisce il cliente
-- (coerenza della ridondanza polizza.id_agente).
CREATE PROCEDURE chk_polizza(IN p_id_agente INT, IN p_id_cliente INT)
BEGIN
  DECLARE agente_cliente INT;

  SELECT id_agente INTO agente_cliente
  FROM assicurato
  WHERE id_cliente = p_id_cliente;

  IF agente_cliente IS NOT NULL AND agente_cliente <> p_id_agente THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'La polizza deve essere sottoscritta dall''agente che gestisce il cliente';
  END IF;
END$$

-- Il premio (unico) deve essere pari all'importo della polizza e pagato
-- durante il periodo di validita' della polizza.
CREATE PROCEDURE chk_premio(IN p_id_polizza INT, IN p_importo DECIMAL(14,2), IN p_data DATE)
BEGIN
  DECLARE tot_polizza DECIMAL(14,2);
  DECLARE di, df DATE;

  SELECT importo_tot, data_inizio, data_fine INTO tot_polizza, di, df
  FROM polizza
  WHERE id_polizza = p_id_polizza;

  IF p_importo <> tot_polizza THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Il premio pagato deve essere uguale all''importo totale della polizza';
  END IF;

  IF p_data IS NOT NULL AND (p_data < di OR p_data > df) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Data di pagamento fuori dal periodo di validita'' della polizza';
  END IF;
END$$

-- Il sinistro deve avvenire durante la copertura e non nel futuro; se e'
-- liquidato servono importo liquidato e data di liquidazione coerente.
CREATE PROCEDURE chk_sinistro(
  IN p_id_polizza INT, IN p_data_sinistro DATE, IN p_stato VARCHAR(20),
  IN p_importo_liquidato DECIMAL(14,2), IN p_data_liquidazione DATE)
BEGIN
  DECLARE di, df DATE;

  SELECT data_inizio, data_fine INTO di, df
  FROM polizza
  WHERE id_polizza = p_id_polizza;

  IF p_data_sinistro < di OR p_data_sinistro > df THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Data del sinistro fuori dal periodo di copertura della polizza';
  END IF;

  IF p_data_sinistro > CURDATE() THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Data del sinistro nel futuro';
  END IF;

  IF p_stato = 'liquidato' THEN
    IF p_importo_liquidato IS NULL OR p_importo_liquidato < 0 THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Importo liquidato mancante o negativo';
    END IF;
    IF p_data_liquidazione < p_data_sinistro THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Data di liquidazione precedente alla data del sinistro';
    END IF;
  END IF;
END$$

-- ------------------------------------------------------------- polizza

DROP TRIGGER IF EXISTS trg_polizza_insert$$
CREATE TRIGGER trg_polizza_insert
BEFORE INSERT ON polizza
FOR EACH ROW
BEGIN
  CALL chk_polizza(NEW.id_agente, NEW.id_cliente);
END$$

DROP TRIGGER IF EXISTS trg_polizza_update$$
CREATE TRIGGER trg_polizza_update
BEFORE UPDATE ON polizza
FOR EACH ROW
BEGIN
  CALL chk_polizza(NEW.id_agente, NEW.id_cliente);

  -- non si puo' cambiare l'importo di una polizza il cui premio e' gia' registrato
  IF NEW.importo_tot <> OLD.importo_tot
     AND EXISTS (SELECT 1 FROM premio WHERE id_polizza = NEW.id_polizza) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Importo non modificabile: premio gia'' registrato per la polizza';
  END IF;
END$$

-- -------------------------------------------------------------- premio

DROP TRIGGER IF EXISTS trg_premio_insert$$
CREATE TRIGGER trg_premio_insert
BEFORE INSERT ON premio
FOR EACH ROW
BEGIN
  CALL chk_premio(NEW.id_polizza, NEW.importo, NEW.data_pagamento);
END$$

-- usato quando il pagamento viene registrato dopo l'emissione della polizza
DROP TRIGGER IF EXISTS trg_premio_update$$
CREATE TRIGGER trg_premio_update
BEFORE UPDATE ON premio
FOR EACH ROW
BEGIN
  CALL chk_premio(NEW.id_polizza, NEW.importo, NEW.data_pagamento);
END$$

-- ------------------------------------------------------------ sinistro

DROP TRIGGER IF EXISTS trg_sinistro_insert$$
CREATE TRIGGER trg_sinistro_insert
BEFORE INSERT ON sinistro
FOR EACH ROW
BEGIN
  IF NEW.stato = 'liquidato' THEN
    -- default: la liquidazione avviene il giorno della registrazione
    IF NEW.data_liquidazione IS NULL THEN
      SET NEW.data_liquidazione = CURDATE();
    END IF;
  ELSE
    -- un sinistro non liquidato non ha importo ne' data di liquidazione
    SET NEW.importo_liquidato = NULL;
    SET NEW.data_liquidazione = NULL;
  END IF;

  CALL chk_sinistro(NEW.id_polizza, NEW.data_sinistro, NEW.stato,
                    NEW.importo_liquidato, NEW.data_liquidazione);
END$$

DROP TRIGGER IF EXISTS trg_sinistro_update$$
CREATE TRIGGER trg_sinistro_update
BEFORE UPDATE ON sinistro
FOR EACH ROW
BEGIN
  IF NEW.stato = 'liquidato' THEN
    IF NEW.data_liquidazione IS NULL THEN
      SET NEW.data_liquidazione = CURDATE();
    END IF;
  ELSE
    SET NEW.importo_liquidato = NULL;
    SET NEW.data_liquidazione = NULL;
  END IF;

  CALL chk_sinistro(NEW.id_polizza, NEW.data_sinistro, NEW.stato,
                    NEW.importo_liquidato, NEW.data_liquidazione);
END$$

DELIMITER ;
