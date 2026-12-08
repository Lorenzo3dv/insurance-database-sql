"""The synthetic dataset loads with all triggers on and the analytics run."""

from conftest import SQL, query, run_sql_file


def test_counts_match_generator(synthetic):
    conn, counts = synthetic
    for table in ("ufficio", "agente", "assicurato", "polizza", "premio", "sinistro"):
        n = query(conn, f"SELECT COUNT(*) AS n FROM {table}")[0]["n"]
        assert n == counts[table], table


def test_redundant_agent_is_consistent(synthetic):
    conn, _ = synthetic
    bad = query(conn, """SELECT COUNT(*) AS n FROM polizza p
                         JOIN assicurato a USING (id_cliente)
                         WHERE p.id_agente <> a.id_agente""")[0]["n"]
    assert bad == 0


def test_claim_rate_close_to_report(synthetic):
    """The report assumes about 7% of policies have a claim."""
    conn, _ = synthetic
    rate = query(conn, """SELECT COUNT(DISTINCT s.id_polizza) / COUNT(DISTINCT p.id_polizza) AS r
                          FROM polizza p LEFT JOIN sinistro s USING (id_polizza)""")[0]["r"]
    assert 0.03 < float(rate) < 0.12


def test_gestione_tecnica_matches_direct_totals(synthetic):
    conn, _ = synthetic
    view = query(conn, "SELECT SUM(tot_premi) AS p, SUM(tot_liquidazioni) AS l "
                       "FROM gestione_tecnica")[0]
    premi = query(conn, "SELECT SUM(importo) AS p FROM premio "
                        "WHERE data_pagamento IS NOT NULL")[0]["p"]
    liq = query(conn, "SELECT SUM(importo_liquidato) AS l FROM sinistro "
                      "WHERE stato = 'liquidato'")[0]["l"]
    assert view["p"] == premi
    assert view["l"] == liq


def test_analytics_script_runs(synthetic):
    out = run_sql_file(SQL / "05_analytics.sql")
    assert "loss_ratio" in out
    assert "rank_in_ufficio" in out
    assert "quota_premi" in out
