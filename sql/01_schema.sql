-- =====================================================================
-- assicurazionidb: schema
-- Database for an (ideal) insurance company: offices, agents, clients,
-- policies, single premiums and claims.
-- Requires MySQL >= 8.0.16 (CHECK constraints are enforced).
-- =====================================================================

DROP DATABASE IF EXISTS assicurazionidb;
CREATE DATABASE assicurazionidb
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_ai_ci;
USE assicurazionidb;

-- Uffici (agenzie) a cui fanno riferimento gli agenti
CREATE TABLE ufficio (
  id_ufficio      INT AUTO_INCREMENT PRIMARY KEY,
  nome            VARCHAR(60) NOT NULL UNIQUE,
  tel             VARCHAR(20) NOT NULL UNIQUE,
  cap             CHAR(5)     NOT NULL,
  via             VARCHAR(80) NOT NULL,
  civico          VARCHAR(10) NOT NULL
);

CREATE TABLE agente (
  id_agente       INT AUTO_INCREMENT PRIMARY KEY,
  id_ufficio      INT NOT NULL,
  nome            VARCHAR(40) NOT NULL,
  cognome         VARCHAR(40) NOT NULL,
  tel             VARCHAR(20) NOT NULL UNIQUE,
  mail            VARCHAR(120) NOT NULL UNIQUE,
  CONSTRAINT fk_agente_ufficio
    FOREIGN KEY (id_ufficio) REFERENCES ufficio(id_ufficio)
    ON UPDATE CASCADE ON DELETE RESTRICT
);

-- Generalizzazione persona fisica / azienda accorpata nel genitore:
-- l'attributo "tipo" decide quale identificativo fiscale e' obbligatorio.
CREATE TABLE assicurato (
  id_cliente      INT AUTO_INCREMENT PRIMARY KEY,
  id_agente       INT NOT NULL,
  nome            VARCHAR(40) NOT NULL,
  cognome         VARCHAR(40) NOT NULL,   -- per le aziende: ragione sociale
  sesso           ENUM('M','F'),          -- NULL per le aziende
  tipo            ENUM('persona','azienda') NOT NULL,
  partita_iva     CHAR(11) UNIQUE,
  CF              CHAR(16) UNIQUE,
  CONSTRAINT fk_assicurato_agente
    FOREIGN KEY (id_agente) REFERENCES agente(id_agente)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  -- persona => CF e sesso obbligatori, PI NULL; azienda => PI obbligatoria, CF e sesso NULL
  CONSTRAINT chk_assicurato_tipo CHECK (
    (tipo = 'persona' AND CF IS NOT NULL AND partita_iva IS NULL AND sesso IS NOT NULL)
    OR
    (tipo = 'azienda' AND partita_iva IS NOT NULL AND CF IS NULL AND sesso IS NULL)
  )
);

-- Partizione verticale di assicurato: dati di contatto
CREATE TABLE dati (
  id_cliente      INT PRIMARY KEY,
  mail            VARCHAR(120) NOT NULL UNIQUE,
  tel             VARCHAR(20)  NOT NULL UNIQUE,
  cap             CHAR(5)      NOT NULL,
  via             VARCHAR(80)  NOT NULL,
  civico          VARCHAR(10)  NOT NULL,
  CONSTRAINT fk_dati_cliente
    FOREIGN KEY (id_cliente) REFERENCES assicurato(id_cliente)
    ON UPDATE CASCADE ON DELETE CASCADE
);

-- Catalogo prodotti (generalizzazione RCA / vita / catastrofale accorpata)
CREATE TABLE prodotti_assicurativi (
  codice_prodotto INT AUTO_INCREMENT PRIMARY KEY,
  tipo            ENUM('RCA','VITA','CATASTROFALE') NOT NULL UNIQUE
);

-- id_agente e' ridondante (ricavabile da assicurato): la ridondanza e'
-- mantenuta per le operazioni sugli agenti e resa coerente da un trigger.
CREATE TABLE polizza (
  id_polizza      INT AUTO_INCREMENT PRIMARY KEY,
  id_agente       INT NOT NULL,
  id_cliente      INT NOT NULL,
  codice_prodotto INT NOT NULL,
  data_inizio     DATE NOT NULL,
  data_fine       DATE NOT NULL,
  importo_tot     DECIMAL(14,2) NOT NULL,
  CONSTRAINT fk_polizza_agente
    FOREIGN KEY (id_agente) REFERENCES agente(id_agente)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_polizza_cliente
    FOREIGN KEY (id_cliente) REFERENCES assicurato(id_cliente)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_polizza_prodotto
    FOREIGN KEY (codice_prodotto) REFERENCES prodotti_assicurativi(codice_prodotto)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_polizza_date    CHECK (data_fine > data_inizio),
  CONSTRAINT chk_polizza_importo CHECK (importo_tot > 0),
  INDEX idx_polizza_data_inizio (data_inizio),
  INDEX idx_polizza_data_fine   (data_fine)
);

-- Premio unico: al massimo un pagamento per polizza.
-- data_pagamento NULL = premio non ancora incassato.
CREATE TABLE premio (
  id_polizza      INT PRIMARY KEY,
  data_pagamento  DATE,
  importo         DECIMAL(14,2) NOT NULL,
  CONSTRAINT fk_premio_polizza
    FOREIGN KEY (id_polizza) REFERENCES polizza(id_polizza)
    ON UPDATE CASCADE ON DELETE CASCADE,
  CONSTRAINT chk_premio_importo CHECK (importo > 0),
  INDEX idx_premio_data (data_pagamento)
);

CREATE TABLE sinistro (
  id_sinistro       INT AUTO_INCREMENT PRIMARY KEY,
  id_polizza        INT NOT NULL,
  data_sinistro     DATE NOT NULL,
  importo_stimato   DECIMAL(14,2),
  importo_liquidato DECIMAL(14,2),
  stato             ENUM('liquidato','perizia effettuata','in elaborazione')
                    NOT NULL DEFAULT 'in elaborazione',
  descrizione       TEXT NOT NULL,
  data_liquidazione DATE NULL,
  CONSTRAINT fk_sinistro_polizza
    FOREIGN KEY (id_polizza) REFERENCES polizza(id_polizza)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_sinistro_importi CHECK (
    (importo_stimato   IS NULL OR importo_stimato   >= 0)
    AND
    (importo_liquidato IS NULL OR importo_liquidato >= 0)
  ),
  -- liquidato <=> importo e data di liquidazione presenti
  CONSTRAINT chk_sinistro_liquidato CHECK (
    (stato =  'liquidato' AND importo_liquidato IS NOT NULL AND data_liquidazione IS NOT NULL)
    OR
    (stato <> 'liquidato' AND importo_liquidato IS NULL     AND data_liquidazione IS NULL)
  ),
  CONSTRAINT chk_sinistro_date CHECK (
    data_liquidazione IS NULL OR data_liquidazione >= data_sinistro
  ),
  INDEX idx_sinistro_data (data_sinistro)
);

INSERT INTO prodotti_assicurativi (tipo) VALUES ('RCA'), ('VITA'), ('CATASTROFALE');
