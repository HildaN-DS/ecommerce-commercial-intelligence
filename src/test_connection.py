"""Connectivity test: run from the project root with  python src/test_connection.py"""
import sys

import pandas as pd
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError

from db_connection import (DatabaseConfigError, DatabaseConnectionError,
                           check_connection, get_engine)

EXPECTED_VERSION = "Microsoft SQL Server 2019"   # change if your server differs
EXPECTED_DB = "EcommerceAnalytics"               # compared with DB_NAME(), not the .env value
REQUIRED_SCHEMAS = ("raw", "clean", "analytics")

results = []


def record(label: str, ok: bool, detail: str = "") -> None:
    print(f"[{'PASS' if ok else 'FAIL'}] {label}" + (f" ({detail})" if detail else ""))
    results.append(ok)


def main() -> int:
    print("=" * 40)
    print("ECOMMERCE ANALYTICS — CONNECTIVITY TEST")
    print("=" * 40 + "\n")

    try:
        engine = get_engine()
        check_connection(engine)
    except (DatabaseConfigError, DatabaseConnectionError) as exc:
        record("SQL Server connection", False)
        print(f"        {exc}\n\nRESULT: CONNECTIVITY TESTS FAILED")
        return 1
    record("SQL Server connection", True)

    try:
        with engine.connect() as conn:
            record("SQL query execution", conn.execute(text("SELECT 1 + 1")).scalar() == 2)

            version = conn.execute(text("SELECT @@VERSION")).scalar().splitlines()[0]
            record("SQL Server version", EXPECTED_VERSION in version, version)

            db = conn.execute(text("SELECT DB_NAME()")).scalar()
            record(f"Database: {EXPECTED_DB}", db == EXPECTED_DB,
                   "" if db == EXPECTED_DB else f"connected to '{db}'")

            found = {row[0] for row in conn.execute(
                text("SELECT name FROM sys.schemas WHERE name IN ('raw', 'clean', 'analytics')"))}
            for schema in REQUIRED_SCHEMAS:
                record(f"Schema: {schema}", schema in found)

            df = pd.read_sql(text("SELECT name, schema_id FROM sys.schemas"), conn)
            record("Pandas integration", isinstance(df, pd.DataFrame) and not df.empty)
    except SQLAlchemyError as exc:
        record("Test queries", False, type(exc).__name__)

    failed = results.count(False)
    print("\nRESULT: " + ("ALL CONNECTIVITY TESTS PASSED" if not failed else f"{failed} TEST(S) FAILED"))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())