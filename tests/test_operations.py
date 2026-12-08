"""The five operations of interest, checked against the demo data.

Demo data (dates relative to today = T), see sql/04_seed_demo.sql:
  office 1: agents 1, 2   office 2: agent 3   office 3: agents 4, 5
  policy 1: agent 1, start T-340, premium 1200, open claim
  policy 2: agent 2, start T-200, premium 8000, claim paid 400
  policy 3: agent 3, start T-300, premium 5000, two claims paid 4000 + 3000
  policy 4: agent 4, start T-20,  premium 1500 NOT paid
  policy 5: agent 1, start T-3,   premium 900 paid T-2
  policy 6: agent 1, start T-25,  premium 600 paid T-25, claim under appraisal
"""

from decimal import Decimal

from conftest import call, query


def by(rows, key):
    return {r[key]: r for r in rows}


def test_gestione_tecnica_counts_each_premium_once(demo):
    uffici = by(query(demo, "SELECT * FROM gestione_tecnica"), "id_ufficio")
    # office 2: policy 3 has two claims, its premium must be counted once
    assert uffici[2]["tot_premi"] == Decimal("5000.00")
    assert uffici[2]["tot_liquidazioni"] == Decimal("7000.00")
    assert uffici[2]["differenza"] == Decimal("-2000.00")
    # office 1: 1200 + 8000 + 900 + 600 collected, 400 paid out
    assert uffici[1]["tot_premi"] == Decimal("10700.00")
    assert uffici[1]["differenza"] == Decimal("10300.00")
    # office 3: only an unpaid premium
    assert uffici[3]["tot_premi"] == Decimal("0")


def test_polizze_negative(demo):
    rows = query(demo, "SELECT * FROM polizze_negative")
    assert [r["id_polizza"] for r in rows] == [3]
    assert rows[0]["differenza"] == Decimal("2000.00")


def test_val_agenti_includes_agents_without_sales(demo):
    rows = call(demo, "val_agenti", (None,))
    agenti = by(rows, "id_agente")
    assert set(agenti) == {1, 2, 3, 4, 5}
    assert rows[0]["id_agente"] == 1
    assert agenti[1]["polizze_vendute"] == 2
    assert agenti[1]["tot_premi"] == Decimal("1500.00")
    assert agenti[4]["polizze_vendute"] == 1      # sold, premium not yet paid
    assert agenti[4]["tot_premi"] == Decimal("0")
    assert agenti[5]["polizze_vendute"] == 0


def test_uffici_vendite(demo):
    week = by(call(demo, "uffici_vendite", (None,)), "id_ufficio")
    assert {k: v["tot_vendute"] for k, v in week.items()} == {1: 1, 2: 0, 3: 0}
    month = by(call(demo, "uffici_vendite", (30,)), "id_ufficio")
    assert {k: v["tot_vendute"] for k, v in month.items()} == {1: 2, 2: 0, 3: 1}


def test_polizze_in_scadenza_explicit_window(demo):
    rows = call(demo, "polizze_in_scadenza", ("2000-01-01", "2100-01-01"))
    assert len(rows) == 6
    oggi = query(demo, "SELECT CURDATE() AS d")[0]["d"]
    rows = call(demo, "polizze_in_scadenza", (oggi, oggi.replace(year=oggi.year + 1)))
    assert [r["id_polizza"] for r in rows][0] == 1
    assert rows[0]["mail"] == "mario.bianchi@example.com"


def test_polizze_in_scadenza_default_is_next_month(demo):
    rows = call(demo, "polizze_in_scadenza", (None, None))
    expected = query(demo, """
        SELECT id_polizza FROM polizza
        WHERE DATE_FORMAT(data_fine, '%Y-%m') =
              DATE_FORMAT(CURDATE() + INTERVAL 1 MONTH, '%Y-%m')
        ORDER BY data_fine, id_polizza""")
    assert [r["id_polizza"] for r in rows] == [r["id_polizza"] for r in expected]
