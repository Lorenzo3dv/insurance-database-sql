# Insurance Company Database (MySQL)

**Relational design, constraints, triggers, stored procedures and portfolio analytics for an insurance company**

Course project for *Basi di Dati* (Databases), BSc in Statistics and Computer Science for Business, Finance and Insurance, Università di Trieste, A.Y. 2024–2025. The full design report is in Italian: [report/progetto_basi.pdf](report/progetto_basi.pdf).

The database supports the day-to-day work of an insurance company: offices and agents, clients (people and companies), policies for three product lines (motor liability, life, natural catastrophe), single premiums and claims. On top of the course design, the repository adds a synthetic data generator at realistic volumes, actuarial-style analytics with window functions, and an automated test suite that runs against MySQL on every push.

![Logical schema](docs/figures/logical_schema.png)

---

## Design

The project follows the classic database design process, documented step by step in the report:

1. **Requirements and operations**: five operations with type (batch or interactive) and frequency, such as monthly policy-expiry checks, agent performance reviews and daily office profitability.
2. **Conceptual design**: [E-R diagram](docs/figures/er_diagram.png) with two generalisations (person/company client, product types), data dictionary and constraints that the diagram cannot express.
3. **Restructuring**: a table of volumes (150 offices, 1,500 agents, ~180k clients, ~360k policies) is used to decide, by counting accesses, to keep a redundant `polizza.id_agente`. Generalisations are collapsed into their parent, and client contact data is split into a separate table.
4. **Logical schema and normalisation**: 3NF, except for the deliberate redundancy, which a trigger keeps consistent.

## Implementation

| File | Content |
|---|---|
| [`sql/01_schema.sql`](sql/01_schema.sql) | Tables, keys and indexes. Single-row rules are `CHECK` constraints: date order, positive amounts, person vs company identifiers, claim status vs settlement fields. |
| [`sql/02_triggers.sql`](sql/02_triggers.sql) | Multi-table rules as `BEFORE INSERT/UPDATE` triggers that share validation procedures: the policy is sold by the client's agent, the premium equals the policy amount and is paid during its validity, the claim falls inside the coverage period. |
| [`sql/03_operations.sql`](sql/03_operations.sql) | The five operations as parameterised stored procedures and views. |
| [`sql/04_seed_demo.sql`](sql/04_seed_demo.sql) | A small hand-written dataset with dates relative to `CURDATE()`, so the time-window procedures always return rows. |
| [`sql/05_analytics.sql`](sql/05_analytics.sql) | Portfolio analytics with CTEs and window functions. |
| [`scripts/generate_data.py`](scripts/generate_data.py) | Synthetic data generator (standard library only). |
| [`tests/`](tests) | pytest suite that runs against a real MySQL server. |

A detail worth pointing out: in the office profitability view, premiums and claim payments are **aggregated per policy before joining**. Joining `premio` and `sinistro` directly repeats a policy's premium once for every claim on it and overstates income.

## Synthetic data

`generate_data.py` produces a dataset that matches the volumes in the report and satisfies every constraint and trigger, so it loads with the triggers on:

- product mix 45% motor / 40% life / 15% catastrophe; companies make up 35% of clients and insure larger risks;
- log-normal premiums; claim counts are Poisson in the exposure actually elapsed (about 7% of policies have a claim, as assumed in the report);
- log-normal motor severities and Pareto (heavy-tailed) catastrophe severities; life claims pay the insured capital;
- exponential settlement delays, so recent claims are still open or under appraisal.

## Analytics

[`sql/05_analytics.sql`](sql/05_analytics.sql) contains:

- **Loss ratio and claim frequency** by product and underwriting year;
- **top three agents of each office** (`RANK() OVER (PARTITION BY ...)`) with each agent's share of office premiums;
- **monthly premium income** with year-to-date running total, 3-month moving average and year-over-year growth (`LAG`);
- **claim settlement lag**: mean, median and 90th percentile computed with `ROW_NUMBER` / `COUNT` windows (MySQL has no `PERCENTILE_CONT`);
- **premium concentration** by client decile (`NTILE`);
- **open-claims backlog** by status and age, with the estimated reserve.

### Sample output (full-scale synthetic data)

Generated with `--scale 1 --seed 42 --today 2026-12-08`: 150 offices, 1,500 agents, 180,000 clients, 359,592 policies and 25,965 claims. Loading the data with all triggers on takes about 2.5 minutes, and the whole analytics script runs in about 10 seconds on a laptop.

Loss ratio and claim frequency by underwriting year (motor and catastrophe lines):

| Product | Year | Policies | Loss ratio | Claim frequency |
|---|---:|---:|---:|---:|
| Motor (RCA) | 2024 | 53,908 | 0.722 | 0.139 |
| Motor (RCA) | 2025 | 53,698 | 0.658 | 0.140 |
| Motor (RCA) | 2026 | 50,500 | 0.249 | 0.066 |
| Catastrophe | 2024 | 17,874 | 0.486 | 0.106 |
| Catastrophe | 2025 | 18,062 | 0.432 | 0.103 |
| Catastrophe | 2026 | 16,874 | 0.118 | 0.044 |

The 2026 underwriting year looks far more profitable only because it is **immature**: its policies have been exposed for a few months and many claims are still open, so paid losses lag behind. That is why an actuary would develop these figures (for example with chain-ladder) before comparing years. The life line is omitted from the table: with single premiums and payments only on death, its paid loss ratio stays near zero.

Days from claim to settlement:

| Product | Settled claims | Mean | Median | 90th percentile |
|---|---:|---:|---:|---:|
| Motor (RCA) | 17,734 | 49.4 | 36.0 | 105 |
| Life | 2,172 | 83.3 | 60.5 | 185 |
| Catastrophe | 4,004 | 108.4 | 79.0 | 245 |

The top 10% of clients pay about 50% of premiums, mostly because of large single-premium life policies held by companies.

## How to run

Requires MySQL ≥ 8.0.16 (for enforced `CHECK` constraints) and Python ≥ 3.9.

```bash
# schema, triggers, operations and demo data
for f in sql/01_schema.sql sql/02_triggers.sql sql/03_operations.sql sql/04_seed_demo.sql; do
  mysql -u root -p < "$f"
done

# or: synthetic data at 10% of the report volumes instead of the demo data
python scripts/generate_data.py --scale 0.1 --out data/synthetic.sql
mysql -u root -p < data/synthetic.sql
mysql -u root -p < sql/05_analytics.sql
```

```sql
CALL polizze_in_scadenza(NULL, NULL);   -- policies expiring next month, with client contacts
CALL uffici_vendite(NULL);              -- offices ranked by policies sold in the last 7 days
CALL val_agenti(NULL);                  -- agents by premiums collected in the last 30 days
SELECT * FROM gestione_tecnica ORDER BY differenza DESC;
SELECT * FROM polizze_negative ORDER BY differenza DESC;
```

### Tests

The suite rebuilds the database for each test, checks that every constraint and trigger rejects inconsistent data, verifies the five operations against hand-computed results on the demo data, and loads a synthetic dataset to cross-check the views and run the analytics. It runs on GitHub Actions with a `mysql:8.4` service container. To run it locally (with [uv](https://docs.astral.sh/uv/)):

```bash
MYSQL_PASSWORD=... uv run --group dev pytest -v
```

## Repository structure

```
sql/        schema, triggers, operations, demo data, analytics
scripts/    synthetic data generator
tests/      pytest suite (needs a MySQL server and the mysql client)
report/     LaTeX source and PDF of the design report (Italian)
docs/       E-R diagram and logical schema
```

Identifiers and comments in the SQL are in Italian, to match the report.

## License

MIT
