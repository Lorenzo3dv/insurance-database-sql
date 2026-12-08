"""Test fixtures: each fixture rebuilds assicurazionidb from the SQL files.

Connection settings come from the environment (defaults match the CI
service container): MYSQL_HOST, MYSQL_PORT, MYSQL_USER, MYSQL_PASSWORD.
The `mysql` command-line client must be on PATH, because the scripts use
DELIMITER, which only the client understands.
"""

from __future__ import annotations

import os
import subprocess
import sys
from datetime import date
from pathlib import Path

import pymysql
import pytest

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "sql"

HOST = os.environ.get("MYSQL_HOST", "127.0.0.1")
PORT = int(os.environ.get("MYSQL_PORT", "3306"))
USER = os.environ.get("MYSQL_USER", "root")
PASSWORD = os.environ.get("MYSQL_PASSWORD", "")


def run_sql_file(path: Path) -> str:
    """Execute a .sql file with the mysql client and return its output."""
    cmd = ["mysql", f"--host={HOST}", f"--port={PORT}", f"--user={USER}",
           "--protocol=TCP", "--batch"]
    env = dict(os.environ, MYSQL_PWD=PASSWORD)
    with path.open("rb") as fh:
        res = subprocess.run(cmd, stdin=fh, capture_output=True, env=env)
    if res.returncode != 0:
        raise RuntimeError(f"{path.name} failed:\n{res.stderr.decode()}")
    return res.stdout.decode()


def connect() -> pymysql.connections.Connection:
    return pymysql.connect(host=HOST, port=PORT, user=USER, password=PASSWORD,
                           database="assicurazionidb", autocommit=True,
                           cursorclass=pymysql.cursors.DictCursor)


def build(*files: str) -> None:
    for f in ("01_schema.sql", "02_triggers.sql", "03_operations.sql", *files):
        run_sql_file(SQL / f)


@pytest.fixture
def demo():
    """Fresh database loaded with the hand-written demo data."""
    build("04_seed_demo.sql")
    conn = connect()
    yield conn
    conn.close()


@pytest.fixture(scope="module")
def synthetic(tmp_path_factory):
    """Database loaded with a small synthetic dataset (1% of full scale).

    Module scope: every fixture rebuilds the same database, so the tests
    using this one live in their own module.
    """
    sys.path.insert(0, str(ROOT / "scripts"))
    from generate_data import generate

    out = tmp_path_factory.mktemp("data") / "synthetic.sql"
    counts = generate(scale=0.01, seed=7, today=date.today(), out=out)
    build()
    run_sql_file(out)
    conn = connect()
    yield conn, counts
    conn.close()


def query(conn, sql: str, args=None) -> list[dict]:
    with conn.cursor() as cur:
        cur.execute(sql, args)
        return list(cur.fetchall())


def call(conn, proc: str, args) -> list[dict]:
    with conn.cursor() as cur:
        cur.callproc(proc, args)
        rows = list(cur.fetchall())
        while cur.nextset():
            pass
        return rows
