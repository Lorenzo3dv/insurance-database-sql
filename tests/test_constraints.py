"""CHECK constraints and triggers reject inconsistent data."""

import pymysql
import pytest

from conftest import query


def fails(conn, sql, message=None):
    with pytest.raises(pymysql.MySQLError) as err:
        query(conn, sql)
    if message:
        assert message in str(err.value)


# ------------------------------------------------------------ CHECK

def test_persona_requires_cf(demo):
    fails(demo, "INSERT INTO assicurato (id_agente, nome, cognome, sesso, tipo) "
                "VALUES (1, 'A', 'B', 'M', 'persona')", "chk_assicurato_tipo")


def test_azienda_has_no_sesso_or_cf(demo):
    fails(demo, "INSERT INTO assicurato (id_agente, nome, cognome, sesso, tipo, partita_iva) "
                "VALUES (1, 'A', 'B S.r.l.', 'M', 'azienda', '11111111111')",
          "chk_assicurato_tipo")


def test_polizza_dates_ordered(demo):
    fails(demo, "INSERT INTO polizza (id_agente, id_cliente, codice_prodotto, data_inizio, "
                "data_fine, importo_tot) VALUES (1, 1, 1, CURDATE(), CURDATE() - INTERVAL 1 DAY, 100)",
          "chk_polizza_date")


# --------------------------------------------------------- triggers

def test_polizza_must_be_sold_by_client_agent(demo):
    # cliente 1 is managed by agente 1
    fails(demo, "INSERT INTO polizza (id_agente, id_cliente, codice_prodotto, data_inizio, "
                "data_fine, importo_tot) VALUES (2, 1, 1, CURDATE(), CURDATE() + INTERVAL 1 YEAR, 100)",
          "agente che gestisce il cliente")


def test_premio_must_match_polizza(demo):
    query(demo, "DELETE FROM premio WHERE id_polizza = 4")
    fails(demo, "INSERT INTO premio VALUES (4, CURDATE(), 1499.99)", "uguale all'importo")


def test_premio_paid_within_validity(demo):
    fails(demo, "UPDATE premio SET data_pagamento = CURDATE() - INTERVAL 5 YEAR "
                "WHERE id_polizza = 4", "periodo di validita")


def test_premio_paid_later_is_accepted(demo):
    query(demo, "UPDATE premio SET data_pagamento = CURDATE() WHERE id_polizza = 4")
    row = query(demo, "SELECT data_pagamento FROM premio WHERE id_polizza = 4")[0]
    assert row["data_pagamento"] is not None


def test_polizza_amount_locked_once_premio_exists(demo):
    fails(demo, "UPDATE polizza SET importo_tot = 1 WHERE id_polizza = 1", "non modificabile")


def test_sinistro_outside_coverage(demo):
    fails(demo, "INSERT INTO sinistro (id_polizza, data_sinistro, descrizione) "
                "VALUES (5, CURDATE() - INTERVAL 30 DAY, 'prima della polizza')",
          "periodo di copertura")


def test_sinistro_in_future(demo):
    fails(demo, "INSERT INTO sinistro (id_polizza, data_sinistro, descrizione) "
                "VALUES (2, CURDATE() + INTERVAL 1 DAY, 'futuro')", "futuro")


def test_liquidato_needs_amount(demo):
    fails(demo, "UPDATE sinistro SET stato = 'liquidato' WHERE id_sinistro = 1",
          "Importo liquidato mancante")


def test_liquidato_defaults_to_today(demo):
    query(demo, "UPDATE sinistro SET stato = 'liquidato', importo_liquidato = 1500 "
                "WHERE id_sinistro = 1")
    row = query(demo, "SELECT data_liquidazione = CURDATE() AS oggi FROM sinistro "
                      "WHERE id_sinistro = 1")[0]
    assert row["oggi"] == 1


def test_open_claim_has_no_payment(demo):
    query(demo, "INSERT INTO sinistro (id_polizza, data_sinistro, importo_liquidato, stato, "
                "descrizione, data_liquidazione) VALUES (2, CURDATE(), 999, 'in elaborazione', "
                "'aperto', CURDATE())")
    row = query(demo, "SELECT importo_liquidato, data_liquidazione FROM sinistro "
                      "ORDER BY id_sinistro DESC LIMIT 1")[0]
    assert row == {"importo_liquidato": None, "data_liquidazione": None}
