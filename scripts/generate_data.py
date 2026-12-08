"""Generate a synthetic, internally consistent dataset for assicurazionidb.

The volumes follow the "tavola dei volumi" of the project report
(150 offices, 1500 agents, ~120 clients per agent, ~2 policies per client,
product mix 45% RCA / 40% life / 15% catastrophe) and can be scaled down
with --scale. The output is a plain SQL file of batched INSERT statements
that satisfies every CHECK constraint and trigger of the schema, so it can
be loaded with the triggers enabled:

    python scripts/generate_data.py --scale 0.1 --out data/synthetic.sql
    mysql -u root -p < data/synthetic.sql

Only the standard library is used. All people, companies and contact
details are fake.
"""

from __future__ import annotations

import argparse
import math
import random
import string
from datetime import date, timedelta
from pathlib import Path

# --------------------------------------------------------------- vocabularies

NOMI_M = ["Marco", "Luca", "Giuseppe", "Andrea", "Francesco", "Alessandro",
          "Matteo", "Lorenzo", "Davide", "Simone", "Paolo", "Stefano",
          "Giovanni", "Antonio", "Riccardo", "Federico", "Nicola", "Fabio"]
NOMI_F = ["Giulia", "Sara", "Francesca", "Chiara", "Laura", "Anna", "Elena",
          "Valentina", "Martina", "Alessia", "Silvia", "Federica", "Elisa",
          "Paola", "Marta", "Ilaria", "Roberta", "Beatrice"]
COGNOMI = ["Rossi", "Russo", "Ferrari", "Esposito", "Bianchi", "Romano",
           "Colombo", "Ricci", "Marino", "Greco", "Bruno", "Gallo", "Conti",
           "De Luca", "Mancini", "Costa", "Giordano", "Rizzo", "Lombardi",
           "Moretti", "Barbieri", "Fontana", "Santoro", "Mariani", "Rinaldi",
           "Caruso", "Ferrara", "Galli", "Martini", "Leone", "Longo",
           "Gentile", "Martinelli", "Vitale", "Lombardo", "Serra", "D'Angelo"]
SETTORI = ["Logistica", "Costruzioni", "Meccanica", "Alimentare", "Tessile",
           "Trasporti", "Impianti", "Servizi", "Commercio", "Edilizia",
           "Agricola", "Informatica", "Energia", "Turismo", "Arredamenti"]
FORME = ["S.r.l.", "S.p.A.", "S.n.c.", "S.a.s."]
CITTA = [("Milano", "201"), ("Roma", "001"), ("Torino", "101"),
         ("Napoli", "801"), ("Bologna", "401"), ("Firenze", "501"),
         ("Genova", "161"), ("Venezia", "301"), ("Trieste", "341"),
         ("Padova", "351"), ("Verona", "371"), ("Bari", "701"),
         ("Palermo", "901"), ("Brescia", "251"), ("Bergamo", "241")]
VIE = ["Via Roma", "Via Garibaldi", "Via Mazzini", "Corso Italia",
       "Via Dante", "Via Verdi", "Viale Europa", "Via Cavour",
       "Piazza della Liberta", "Via XX Settembre", "Via Manzoni",
       "Corso Vittorio Emanuele", "Via Marconi", "Via Carducci"]
DESCRIZIONI = {
    "RCA": ["Tamponamento", "Urto in parcheggio", "Incidente con terzi",
            "Collisione in incrocio", "Danno a veicolo di terzi"],
    "VITA": ["Decesso dell'assicurato", "Invalidita permanente"],
    "CATASTROFALE": ["Alluvione", "Grandinata", "Terremoto",
                     "Frana", "Allagamento"],
}
MESI_CF = "ABCDEHLMPRST"

# Product parameters. Premiums are single premiums for the whole policy.
#   premio: (median, log-sd) of a log-normal, for a person
#   freq:   expected claims per year of exposure
#   lag:    mean settlement delay in days (exponential)
PRODOTTI = {
    1: dict(tipo="RCA", quota=0.45, premio=(550, 0.35), freq=0.14, lag=45),
    2: dict(tipo="VITA", quota=0.40, premio=(8000, 0.70), freq=0.012, lag=90),
    3: dict(tipo="CATASTROFALE", quota=0.15, premio=(450, 0.50), freq=0.10, lag=120),
}
MOLT_AZIENDA = {1: 2.5, 2: 4.0, 3: 6.0}  # companies insure larger risks


def q(value) -> str:
    """Render a Python value as a SQL literal."""
    if value is None:
        return "NULL"
    if isinstance(value, (int,)):
        return str(value)
    if isinstance(value, float):
        return f"{value:.2f}"
    if isinstance(value, date):
        return f"'{value.isoformat()}'"
    return "'" + str(value).replace("'", "''") + "'"


class SqlWriter:
    """Write rows as multi-row INSERT statements of `batch` rows each."""

    def __init__(self, fh, batch: int = 1000):
        self.fh = fh
        self.batch = batch

    def insert(self, table: str, columns: list[str], rows: list[tuple]) -> None:
        head = f"INSERT INTO {table} ({', '.join(columns)}) VALUES\n"
        for i in range(0, len(rows), self.batch):
            chunk = rows[i:i + self.batch]
            body = ",\n".join("(" + ", ".join(q(v) for v in r) + ")" for r in chunk)
            self.fh.write(head + body + ";\n")
        self.fh.write("\n")


def lognormal(rng: random.Random, median: float, sd: float) -> float:
    return median * math.exp(rng.gauss(0.0, sd))


def poisson(rng: random.Random, lam: float) -> int:
    # Knuth's algorithm; lam is always small here.
    limit, k, p = math.exp(-lam), 0, 1.0
    while True:
        p *= rng.random()
        if p <= limit:
            return k
        k += 1


def add_years(d: date, years: int) -> date:
    try:
        return d.replace(year=d.year + years)
    except ValueError:  # 29 February
        return d.replace(year=d.year + years, day=28)


def fake_cf(rng: random.Random, nome: str, cognome: str, sesso: str, nascita: date) -> str:
    """Codice-fiscale-shaped string (format only, not a valid CF)."""
    def cons(s: str) -> str:
        s = "".join(c for c in s.upper() if c.isalpha())
        c = [ch for ch in s if ch not in "AEIOU"] + [ch for ch in s if ch in "AEIOU"]
        return ("".join(c) + "XXX")[:3]
    giorno = nascita.day + (40 if sesso == "F" else 0)
    comune = rng.choice("ABCDEFGHILM") + f"{rng.randint(0, 999):03d}"
    return (cons(cognome) + cons(nome) + f"{nascita.year % 100:02d}"
            + MESI_CF[nascita.month - 1] + f"{giorno:02d}" + comune
            + rng.choice(string.ascii_uppercase))


def generate(scale: float, seed: int, today: date, out: Path) -> dict[str, int]:
    rng = random.Random(seed)
    n_uffici = max(3, round(150 * scale))
    n_agenti = max(n_uffici, round(1500 * scale))
    n_clienti = round(120 * n_agenti)
    orizzonte = 3 * 365  # policies issued over the last three years

    # ----------------------------------------------------------- offices
    uffici = []
    for i in range(1, n_uffici + 1):
        citta, cap = CITTA[(i - 1) % len(CITTA)]
        uffici.append((i, f"Ufficio {citta} {i:03d}", f"0{100000000 + i}",
                       cap + f"{rng.randint(0, 99):02d}", rng.choice(VIE),
                       str(rng.randint(1, 200))))

    # ------------------------------------------------------------ agents
    agenti, produttivita = [], []
    for i in range(1, n_agenti + 1):
        ufficio = i if i <= n_uffici else rng.randint(1, n_uffici)  # every office staffed
        sesso = rng.random() < 0.5
        nome = rng.choice(NOMI_M if sesso else NOMI_F)
        cognome = rng.choice(COGNOMI)
        slug = "".join(c for c in cognome.lower() if c.isalpha())
        agenti.append((i, ufficio, nome, cognome, f"32{i:08d}",
                       f"{nome[0].lower()}.{slug}.{i}@assicurazioni.example"))
        produttivita.append(lognormal(rng, 1.0, 0.5))  # some agents sell much more

    # ----------------------------------------------- clients and contacts
    assicurati, dati, cf_usati = [], [], set()
    agente_di = rng.choices(range(1, n_agenti + 1), weights=produttivita, k=n_clienti)
    for i in range(1, n_clienti + 1):
        citta, cap = rng.choice(CITTA)
        if rng.random() < 0.35:
            settore = rng.choice(SETTORI)
            nome = f"{rng.choice(COGNOMI)} {settore}"
            ragione = f"{nome} {rng.choice(FORME)}"
            assicurati.append((i, agente_di[i - 1], nome[:40], ragione[:40], None,
                               "azienda", f"{10_000_000_000 + i:011d}", None))
            mail = f"info.{i}@azienda.example"
        else:
            sesso = rng.choice("MF")
            nome = rng.choice(NOMI_M if sesso == "M" else NOMI_F)
            cognome = rng.choice(COGNOMI)
            while True:
                nascita = today - timedelta(days=rng.randint(18 * 365, 85 * 365))
                cf = fake_cf(rng, nome, cognome, sesso, nascita)
                if cf not in cf_usati:
                    cf_usati.add(cf)
                    break
            assicurati.append((i, agente_di[i - 1], nome, cognome, sesso,
                               "persona", None, cf))
            mail = f"cliente.{i}@mail.example"
        dati.append((i, mail, f"33{i:08d}", cap + f"{rng.randint(0, 99):02d}",
                     rng.choice(VIE), str(rng.randint(1, 250))))

    # ---------------------------------------- policies, premiums, claims
    polizze, premi, sinistri = [], [], []
    codici = list(PRODOTTI)
    quote = [PRODOTTI[c]["quota"] for c in codici]
    id_pol = id_sin = 0
    for cliente in assicurati:
        id_cliente, id_agente, tipo_cliente = cliente[0], cliente[1], cliente[5]
        n_pol = 1 + poisson(rng, 1.0)  # mean 2 policies per client
        for _ in range(n_pol):
            id_pol += 1
            cod = rng.choices(codici, weights=quote)[0]
            prod = PRODOTTI[cod]
            inizio = today - timedelta(days=rng.randint(0, orizzonte))
            durata = rng.choice([5, 10, 15, 20]) if prod["tipo"] == "VITA" else 1
            fine = add_years(inizio, durata)
            importo = lognormal(rng, *prod["premio"])
            if tipo_cliente == "azienda":
                importo *= MOLT_AZIENDA[cod]
            importo = round(importo, 2)
            polizze.append((id_pol, id_agente, id_cliente, cod, inizio, fine, importo))

            # single premium, usually paid within ten days of the start;
            # some recent policies are still unpaid
            if (today - inizio).days < 20 and rng.random() < 0.3:
                pagamento = None
            else:
                pagamento = min(inizio + timedelta(days=rng.randint(0, 10)), today, fine)
            premi.append((id_pol, pagamento, importo))

            # claims: Poisson in the exposure actually elapsed
            fine_esposizione = min(fine, today)
            esposizione = (fine_esposizione - inizio).days
            for _ in range(poisson(rng, prod["freq"] * esposizione / 365)):
                id_sin += 1
                data_s = inizio + timedelta(days=rng.randint(0, esposizione))
                if prod["tipo"] == "VITA":
                    stima = importo * rng.uniform(1.0, 1.6)     # insured capital
                elif prod["tipo"] == "RCA":
                    stima = lognormal(rng, 1800, 1.0)
                else:
                    stima = min(2000 * rng.paretovariate(1.8), 500_000)  # heavy tail
                if tipo_cliente == "azienda" and prod["tipo"] != "VITA":
                    stima *= 3
                stima = round(stima, 2)
                data_liq = data_s + timedelta(days=7 + int(rng.expovariate(1 / prod["lag"])))
                if data_liq <= today:
                    stato = "liquidato"
                    liquidato = round(stima * rng.uniform(0.7, 1.05), 2)
                else:
                    stato = "perizia effettuata" if (today - data_s).days > 15 else "in elaborazione"
                    liquidato, data_liq = None, None
                descr = rng.choice(DESCRIZIONI[prod["tipo"]])
                sinistri.append((id_sin, id_pol, data_s, stima, liquidato, stato,
                                 descr, data_liq))

    # -------------------------------------------------------------- write
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", encoding="utf-8") as fh:
        fh.write(f"-- synthetic data: scale={scale}, seed={seed}, today={today}\n")
        fh.write("USE assicurazionidb;\nSET autocommit = 0;\n\n")
        w = SqlWriter(fh)
        w.insert("ufficio", ["id_ufficio", "nome", "tel", "cap", "via", "civico"], uffici)
        w.insert("agente", ["id_agente", "id_ufficio", "nome", "cognome", "tel", "mail"], agenti)
        w.insert("assicurato", ["id_cliente", "id_agente", "nome", "cognome", "sesso",
                                "tipo", "partita_iva", "CF"], assicurati)
        w.insert("dati", ["id_cliente", "mail", "tel", "cap", "via", "civico"], dati)
        w.insert("polizza", ["id_polizza", "id_agente", "id_cliente", "codice_prodotto",
                             "data_inizio", "data_fine", "importo_tot"], polizze)
        w.insert("premio", ["id_polizza", "data_pagamento", "importo"], premi)
        w.insert("sinistro", ["id_sinistro", "id_polizza", "data_sinistro", "importo_stimato",
                              "importo_liquidato", "stato", "descrizione",
                              "data_liquidazione"], sinistri)
        fh.write("COMMIT;\n")

    return {"ufficio": len(uffici), "agente": len(agenti), "assicurato": len(assicurati),
            "polizza": len(polizze), "premio": len(premi), "sinistro": len(sinistri)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--scale", type=float, default=1.0,
                        help="fraction of the report volumes (1.0 = 1500 agents, ~360k policies)")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--today", type=date.fromisoformat, default=date.today(),
                        help="reference date, YYYY-MM-DD (default: today)")
    parser.add_argument("--out", type=Path, default=Path("data/synthetic.sql"))
    args = parser.parse_args()

    counts = generate(args.scale, args.seed, args.today, args.out)
    print(f"wrote {args.out}: " + ", ".join(f"{k}={v}" for k, v in counts.items()))


if __name__ == "__main__":
    main()
