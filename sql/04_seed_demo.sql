-- =====================================================================
-- assicurazionidb: small hand-written demo dataset.
-- Dates are relative to CURDATE() so that the time-window procedures
-- always return something, whenever the script is run.
-- For a realistic volume of data use scripts/generate_data.py instead.
-- =====================================================================

USE assicurazionidb;

SET @oggi = CURDATE();

INSERT INTO ufficio (nome, tel, cap, via, civico) VALUES
('Ufficio Milano Centro', '021234567', '20121', 'Via Roma',      '10'),
('Ufficio Torino Nord',   '011765432', '10138', 'Corso Francia', '55'),
('Ufficio Trieste Est',   '040987654', '34121', 'Piazza Unita',  '1');

INSERT INTO agente (id_ufficio, nome, cognome, tel, mail) VALUES
(1, 'Luca',   'Rossi',    '3201111111', 'l.rossi@assicurazioni.example'),
(1, 'Anna',   'Verdi',    '3202222222', 'a.verdi@assicurazioni.example'),
(2, 'Marco',  'Bianchi',  '3203333333', 'm.bianchi@assicurazioni.example'),
(3, 'Sara',   'Neri',     '3204444444', 's.neri@assicurazioni.example'),
(3, 'Davide', 'Colombo',  '3205555555', 'd.colombo@assicurazioni.example'); -- nessuna vendita

INSERT INTO assicurato (id_agente, nome, cognome, sesso, tipo, partita_iva, CF) VALUES
(1, 'Mario',   'Bianchi',      'M',  'persona', NULL,          'BNCMRA80A01F205X'),
(2, 'Giulia',  'Rossi',        'F',  'persona', NULL,          'RSSGLI85C41F205Z'),
(3, 'Alfa',    'Alfa S.r.l.',  NULL, 'azienda', '12345678901', NULL),
(4, 'Beta',    'Beta S.p.A.',  NULL, 'azienda', '98765432109', NULL),
(1, 'Paolo',   'Ferrari',      'M',  'persona', NULL,          'FRRPLA92D15L219K');

INSERT INTO dati (id_cliente, mail, tel, cap, via, civico) VALUES
(1, 'mario.bianchi@example.com',  '3331111111', '20121', 'Via Milano',   '12'),
(2, 'giulia.rossi@example.com',   '3332222222', '10138', 'Corso Torino', '8'),
(3, 'info@alfa.example',          '040111222',  '34121', 'Via Trieste',  '99'),
(4, 'info@beta.example',          '040333444',  '34121', 'Via Trieste',  '100'),
(5, 'paolo.ferrari@example.com',  '3335555555', '20121', 'Via Torino',   '3');

-- codice_prodotto: 1 = RCA, 2 = VITA, 3 = CATASTROFALE
INSERT INTO polizza (id_agente, id_cliente, codice_prodotto, data_inizio, data_fine, importo_tot) VALUES
(1, 1, 1, @oggi - INTERVAL 340 DAY, @oggi - INTERVAL 340 DAY + INTERVAL 1 YEAR,   1200.00),
(2, 2, 2, @oggi - INTERVAL 200 DAY, @oggi - INTERVAL 200 DAY + INTERVAL 10 YEAR,  8000.00),
(3, 3, 3, @oggi - INTERVAL 300 DAY, @oggi - INTERVAL 300 DAY + INTERVAL 1 YEAR,   5000.00),
(4, 4, 1, @oggi - INTERVAL 20 DAY,  @oggi - INTERVAL 20 DAY  + INTERVAL 1 YEAR,   1500.00),
(1, 5, 1, @oggi - INTERVAL 3 DAY,   @oggi - INTERVAL 3 DAY   + INTERVAL 1 YEAR,    900.00),
(1, 1, 3, @oggi - INTERVAL 25 DAY,  @oggi - INTERVAL 25 DAY  + INTERVAL 1 YEAR,    600.00);

-- premio unico per polizza; la polizza 4 non e' ancora stata pagata
INSERT INTO premio (id_polizza, data_pagamento, importo) VALUES
(1, @oggi - INTERVAL 339 DAY, 1200.00),
(2, @oggi - INTERVAL 195 DAY, 8000.00),
(3, @oggi - INTERVAL 290 DAY, 5000.00),
(4, NULL,                     1500.00),
(5, @oggi - INTERVAL 2 DAY,    900.00),
(6, @oggi - INTERVAL 25 DAY,   600.00);

-- la polizza 3 ha due sinistri liquidati: il totale (7000) supera il premio (5000)
INSERT INTO sinistro (id_polizza, data_sinistro, importo_stimato, importo_liquidato, stato, descrizione, data_liquidazione) VALUES
(1, @oggi - INTERVAL 40 DAY,  2000.00,  NULL,    'in elaborazione',    'Tamponamento in citta',  NULL),
(2, @oggi - INTERVAL 120 DAY,  500.00,  400.00,  'liquidato',          'Piccolo danno',          @oggi - INTERVAL 100 DAY),
(3, @oggi - INTERVAL 250 DAY, 4500.00,  4000.00, 'liquidato',          'Alluvione magazzino',    @oggi - INTERVAL 200 DAY),
(3, @oggi - INTERVAL 90 DAY,  3000.00,  3000.00, 'liquidato',          'Grandinata sul tetto',   @oggi - INTERVAL 60 DAY),
(6, @oggi - INTERVAL 10 DAY,  1000.00,  NULL,    'perizia effettuata', 'Allagamento cantina',    NULL);
