"""
SQL Server connectivity and integration test.

Run from the project root:
    python src/test_connection.py
"""

import sys

import pandas as pd
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError

from db_connection import (
    DatabaseConfigError,
    DatabaseConnectionError,
    check_connection,
    explain_error,
    get_engine,
)


# ============================================================
# 1. Test Configuration
# ============================================================

EXPECTED_DB = "EcommerceAnalytics"

MIN_SQL_SERVER_MAJOR_VERSION = 15  # SQL Server 2019

REQUIRED_SCHEMAS = (
    "raw",
    "clean",
    "analytics",
)


# ============================================================
# 2. Execute Connectivity Tests
# ============================================================

def main() -> int:
    """Execute integration tests and return an exit code."""

    results = []
    engine = None

    def record(
        label: str,
        ok: bool,
        detail: str = ""
    ) -> None:
        """Record and display an individual test result."""

        status = "PASS" if ok else "FAIL"

        message = f"[{status}] {label}"

        if detail:
            message += f" ({detail})"

        print(message)

        results.append(ok)

    print("=" * 60)
    print("ECOMMERCE ANALYTICS - CONNECTIVITY TEST")
    print("=" * 60)
    print()

    try:

        # ----------------------------------------------------
        # Test 1: Establish connection
        # ----------------------------------------------------

        engine = get_engine()

        check_connection(engine)

        record("SQL Server connection", True)

        with engine.connect() as conn:

            # ------------------------------------------------
            # Test 2: Basic query execution
            # ------------------------------------------------

            query_result = conn.execute(
                text("SELECT 1 + 1")
            ).scalar()

            record(
                "SQL query execution",
                query_result == 2
            )

            # ------------------------------------------------
            # Test 3: SQL Server version
            # ------------------------------------------------

            version = conn.execute(
                text("SELECT @@VERSION")
            ).scalar().splitlines()[0]

            major_version = int(
                conn.execute(
                    text(
                        "SELECT SERVERPROPERTY('ProductMajorVersion')"
                    )
                ).scalar()
            )

            record(
                "Supported SQL Server version",
                major_version >= MIN_SQL_SERVER_MAJOR_VERSION,
                version
            )

            # ------------------------------------------------
            # Test 4: Database context
            # ------------------------------------------------

            database = conn.execute(
                text("SELECT DB_NAME()")
            ).scalar()

            record(
                f"Database: {EXPECTED_DB}",
                database == EXPECTED_DB
            )

            # ------------------------------------------------
            # Tests 5-7: Required schemas
            # ------------------------------------------------

            schema_query = text("""
                SELECT name
                FROM sys.schemas
                WHERE name IN ('raw', 'clean', 'analytics')
            """)

            found_schemas = {
                row[0]
                for row in conn.execute(schema_query)
            }

            for schema in REQUIRED_SCHEMAS:

                record(
                    f"Schema: {schema}",
                    schema in found_schemas
                )

            # ------------------------------------------------
            # Test 8: Pandas integration
            # ------------------------------------------------

            df = pd.read_sql(
                text("""
                    SELECT
                        name AS schema_name,
                        schema_id
                    FROM sys.schemas
                    WHERE name IN (
                        'raw', 'clean', 'analytics'
                    )
                    ORDER BY name
                """),
                conn
            )

            pandas_ok = (
                isinstance(df, pd.DataFrame)
                and len(df) == len(REQUIRED_SCHEMAS)
                and set(df["schema_name"]) == set(REQUIRED_SCHEMAS)
            )

            record("Pandas integration", pandas_ok)

    except (
        DatabaseConfigError,
        DatabaseConnectionError
    ) as exc:

        record("Database configuration or connection", False)
        print(f"       {exc}")

    except SQLAlchemyError as exc:

        record("Database operation", False)
        print(f"       {explain_error(exc)}")

    except Exception as exc:

        record(
            "Unexpected integration test error",
            False,
            type(exc).__name__
        )

    finally:

        # Release pooled database connections
        if engine is not None:
            engine.dispose()

    # --------------------------------------------------------
    # Test Summary
    # --------------------------------------------------------

    passed = results.count(True)
    failed = results.count(False)

    print()
    print("=" * 60)
    print(f"Tests executed : {len(results)}")
    print(f"Tests passed   : {passed}")
    print(f"Tests failed   : {failed}")
    print("=" * 60)

    if failed == 0 and passed == 8:

        print("RESULT: ALL CONNECTIVITY TESTS PASSED")

        return 0

    print("RESULT: CONNECTIVITY TESTS FAILED")

    return 1


# ============================================================
# 3. Script Entry Point
# ============================================================

if __name__ == "__main__":
    sys.exit(main())
