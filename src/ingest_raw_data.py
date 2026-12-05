"""Validate and load Online Retail II into the raw SQL Server staging table.

Usage:
    python src/ingest_raw_data.py --prepare-only
    python src/ingest_raw_data.py

Use --debug only for local troubleshooting; error details may contain private
paths, connection information or data values. The loader assumes one writer.
"""

import argparse
import hashlib
from decimal import Decimal
from functools import lru_cache
from pathlib import Path

import pandas as pd
from sqlalchemy import Numeric, text

from db_connection import get_engine


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SOURCE_FILE = PROJECT_ROOT / "data" / "raw" / "online_retail_II.xlsx"
EXPECTED_SHA256 = "bcbe73b35f5b7babf197fb0cb983a11f5d9ff929078d4aa53d171b1f2df2e980"
EXPECTED_DATABASE = "EcommerceAnalytics"
EXPECTED_SHEET_COUNTS = {"Year 2009-2010": 525_461, "Year 2010-2011": 541_910}
EXPECTED_RECORD_COUNT = 1_067_371
EXPECTED_MISSING_COUNTS = {"description": 4_382, "customer_id": 243_007}

COLUMN_MAP = {
    "Invoice": "invoice",
    "StockCode": "stock_code",
    "Description": "description",
    "Quantity": "quantity",
    "InvoiceDate": "invoice_date",
    "Price": "unit_price",
    "Customer ID": "customer_id",
    "Country": "country",
}
TEXT_LIMITS = {"invoice": 20, "stock_code": 20, "description": 100, "country": 50}
NULLABLE_COLUMNS = {"description", "customer_id"}
LINEAGE_COLUMNS = ["source_file", "source_sheet", "source_row_num"]
INT_MIN, INT_MAX = -2_147_483_648, 2_147_483_647
BATCH_SIZE = 5000


class ValidationError(ValueError):
    """Expected source validation failure with a publication-safe message."""


class IngestionError(RuntimeError):
    """Expected ingestion failure with a publication-safe message."""


def section(title: str) -> None:
    """Print a consistent progress heading."""
    print(f"\n{title}\n{'-' * 60}")


def compute_sha256(file_path: Path) -> str:
    """Calculate the workbook checksum without loading it into memory."""
    digest = hashlib.sha256()
    with file_path.open("rb") as file:
        for chunk in iter(lambda: file.read(8192), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_sheet_counts(counts: dict[str, int]) -> None:
    """Require the exact expected worksheet names and row counts."""
    if counts != EXPECTED_SHEET_COUNTS or sum(counts.values()) != EXPECTED_RECORD_COUNT:
        raise ValidationError("Worksheet names or record counts do not reconcile.")


def extract_worksheets() -> dict[str, pd.DataFrame]:
    """Verify the workbook and read source values without default NA tokens."""
    section("1. SOURCE DATA EXTRACTION")
    if not SOURCE_FILE.is_file():
        raise ValidationError("Source workbook not found in data/raw/.")
    if compute_sha256(SOURCE_FILE) != EXPECTED_SHA256:
        raise ValidationError("Source workbook checksum does not match the recorded checksum.")
    print("[PASS] Source file checksum verified")

    worksheets = {}
    with pd.ExcelFile(SOURCE_FILE) as workbook:
        if set(workbook.sheet_names) != set(EXPECTED_SHEET_COUNTS):
            raise ValidationError("Workbook contains unexpected worksheet names.")
        for sheet_name in workbook.sheet_names:
            worksheets[sheet_name] = pd.read_excel(
                workbook,
                sheet_name=sheet_name,
                keep_default_na=False,
                na_values=[""],
                dtype={name: "string" for name in COLUMN_MAP if COLUMN_MAP[name] in TEXT_LIMITS},
            )
            count = len(worksheets[sheet_name])
            if count != EXPECTED_SHEET_COUNTS[sheet_name]:
                raise ValidationError(f"{sheet_name}: unexpected row count ({count:,}).")
            print(f"[PASS] {sheet_name}: {count:,} records")

    validate_sheet_counts({name: len(df) for name, df in worksheets.items()})
    print(f"[PASS] Combined source records: {EXPECTED_RECORD_COUNT:,}")
    return worksheets


def validate_integer(series: pd.Series, label: str, nullable: bool = False) -> pd.Series:
    """Validate whole numbers and SQL Server INT range, retaining nulls if allowed."""
    numbers = pd.to_numeric(series, errors="raise")
    if not nullable and numbers.isna().any():
        raise ValidationError(f"{label}: missing integer values.")
    values = numbers.dropna()
    if not values.mod(1).eq(0).all():
        raise ValidationError(f"{label}: non-integer values.")
    if values.lt(INT_MIN).any() or values.gt(INT_MAX).any():
        raise ValidationError(f"{label}: values exceed SQL Server INT range.")
    return numbers.astype("Int64" if nullable else "int64")


@lru_cache(maxsize=4096)
def validate_price(value: str) -> Decimal:
    """Convert repeated prices once per cache entry, without rounding."""
    price = Decimal(value)
    if not price.is_finite():
        raise ValidationError("unit_price contains a non-finite value.")
    scale = max(0, -price.normalize().as_tuple().exponent)
    integer_digits = max(1, price.copy_abs().adjusted() + 1) if price else 1
    if integer_digits > 8 or scale > 4:
        raise ValidationError("unit_price contains a value outside DECIMAL(12,4).")
    return price


def validate_basic_types(df: pd.DataFrame, sheet_name: str) -> pd.DataFrame:
    """Validate required fields, text capacity, quantities and timestamp precision."""
    required = [name for name in COLUMN_MAP.values() if name not in NULLABLE_COLUMNS]
    missing = [name for name in required if df[name].isna().any()]
    if missing:
        raise ValidationError(f"{sheet_name}: missing values in required fields: {missing}")

    for column, limit in TEXT_LIMITS.items():
        df[column] = df[column].astype("string")
        # SQL Server NVARCHAR measures capacity in UTF-16 code units.
        length = df[column].str.encode("utf-16-le").str.len().div(2)
        if length.gt(limit).fillna(False).any():
            raise ValidationError(f"{sheet_name}: {column} exceeds NVARCHAR({limit}).")

    df["quantity"] = validate_integer(df["quantity"], f"{sheet_name}: quantity")
    dates = pd.to_datetime(df["invoice_date"], errors="raise")
    if dates.isna().any() or dates.dt.tz is not None:
        raise ValidationError(f"{sheet_name}: invalid or timezone-aware invoice dates.")
    if (dates.dt.microsecond.ne(0) | dates.dt.nanosecond.ne(0)).any():
        raise ValidationError(f"{sheet_name}: dates exceed DATETIME2(0) precision.")
    df["invoice_date"] = dates
    return df


def validate_special_types(df: pd.DataFrame, sheet_name: str) -> pd.DataFrame:
    """Preserve exact decimal prices and nullable integer customer identifiers."""
    if df["unit_price"].isna().any():
        raise ValidationError(f"{sheet_name}: missing unit_price values.")
    df["unit_price"] = [validate_price(str(value)) for value in df["unit_price"]]
    df["customer_id"] = validate_integer(
        df["customer_id"], f"{sheet_name}: customer_id", nullable=True
    )
    return df


def prepare_worksheets(worksheets: dict[str, pd.DataFrame]) -> dict[str, pd.DataFrame]:
    """Map fields and attach source lineage without cleaning business anomalies."""
    section("2. DATA PREPARATION")
    prepared = {}
    for sheet_name, source_df in worksheets.items():
        if list(source_df.columns) != list(COLUMN_MAP):
            raise ValidationError(f"{sheet_name}: unexpected source column structure.")
        df = source_df.rename(columns=COLUMN_MAP).copy()
        df["source_file"] = SOURCE_FILE.name
        df["source_sheet"] = sheet_name
        df["source_row_num"] = range(2, len(df) + 2)  # Excel row 1 is the header.
        df = validate_basic_types(df, sheet_name)
        df = validate_special_types(df, sheet_name)
        prepared[sheet_name] = df
        print(f"\n[PASS] Prepared {sheet_name}\nRecords: {len(df):,}")
        print(f"Excel data-row range: {df['source_row_num'].iloc[0]:,}–{df['source_row_num'].iloc[-1]:,}")
        print(f"Missing descriptions: {df['description'].isna().sum():,}")
        print(f"Missing customer IDs: {df['customer_id'].isna().sum():,}")
    return prepared


def validate_prepared_data(worksheets: dict[str, pd.DataFrame]) -> None:
    """Reconcile source counts, nulls and unique source locations before loading."""
    section("3. PREPARATION VALIDATION")
    validate_sheet_counts({name: len(df) for name, df in worksheets.items()})
    print(f"[PASS] Prepared records: {EXPECTED_RECORD_COUNT:,}")
    for column, expected in EXPECTED_MISSING_COUNTS.items():
        actual = sum(int(df[column].isna().sum()) for df in worksheets.values())
        if actual != expected:
            raise ValidationError(f"{column}: expected {expected:,} missing; found {actual:,}.")
        print(f"[PASS] Missing {column}: {actual:,}")

    for sheet_name, df in worksheets.items():
        if df[LINEAGE_COLUMNS].isna().any().any():
            raise ValidationError(f"{sheet_name}: missing source lineage metadata.")
        if df.duplicated(subset=LINEAGE_COLUMNS).any():
            raise ValidationError(f"{sheet_name}: duplicate source locations detected.")
    print("[PASS] Source lineage verified")
    print("[PASS] All preparation checks passed")


def verify_target(conn) -> None:
    """Reject an incorrect database, missing table or previously populated table."""
    if conn.execute(text("SELECT 1")).scalar_one() != 1:
        raise IngestionError("Database connectivity check failed.")
    print("[PASS] Database connectivity")
    if conn.execute(text("SELECT DB_NAME()")).scalar_one() != EXPECTED_DATABASE:
        raise IngestionError("Incorrect target database.")
    print("[PASS] Target database verified")
    if conn.execute(text("SELECT OBJECT_ID(N'raw.retail_transactions', N'U')")).scalar_one() is None:
        raise IngestionError("Target table raw.retail_transactions does not exist.")
    if conn.execute(text("SELECT COUNT_BIG(*) FROM raw.retail_transactions")).scalar_one() != 0:
        raise IngestionError("Target table is not empty. Ingestion stopped without inserting records.")
    print("[PASS] Target table exists and is empty")


def reconcile_loaded_data(conn) -> dict[str, int]:
    """Validate database record counts and lineage before the transaction commits."""
    rows = conn.execute(text("""
        SELECT source_sheet, COUNT_BIG(*) AS record_count
        FROM raw.retail_transactions
        GROUP BY source_sheet
    """)).all()
    counts = {row[0]: int(row[1]) for row in rows}
    validate_sheet_counts(counts)
    print("\n[PASS] Worksheet record counts reconcile")

    total = conn.execute(text("SELECT COUNT_BIG(*) FROM raw.retail_transactions")).scalar_one()
    if total != EXPECTED_RECORD_COUNT:
        raise IngestionError("Total database record count does not reconcile.")
    print("[PASS] Total record count reconciles")

    duplicates = conn.execute(text("""
        SELECT COUNT_BIG(*) FROM (
            SELECT source_file, source_sheet, source_row_num
            FROM raw.retail_transactions
            GROUP BY source_file, source_sheet, source_row_num
            HAVING COUNT_BIG(*) > 1
        ) AS duplicates
    """)).scalar_one()
    if duplicates != 0:
        raise IngestionError("Duplicate source locations detected.")
    print("[PASS] No duplicate source locations")

    missing = conn.execute(text("""
        SELECT COUNT_BIG(*) FROM raw.retail_transactions
        WHERE source_file IS NULL OR source_sheet IS NULL
           OR source_row_num IS NULL OR ingested_at IS NULL
    """)).scalar_one()
    if missing != 0:
        raise IngestionError("Missing source lineage or ingestion metadata.")
    print("[PASS] Source metadata is complete")
    return counts


def load_to_sql(worksheets: dict[str, pd.DataFrame]) -> None:
    """Insert both sheets atomically, rolling back on any pre-commit failure."""
    section("4. SQL SERVER INGESTION")
    validate_sheet_counts({name: len(df) for name, df in worksheets.items()})
    engine = get_engine()
    try:
        with engine.begin() as conn:
            verify_target(conn)
            for sheet_name, df in worksheets.items():
                print(f"\nLoading {sheet_name}...")
                df.to_sql(
                    name="retail_transactions",
                    con=conn,
                    schema="raw",
                    if_exists="append",
                    index=False,
                    chunksize=BATCH_SIZE,
                    method=None,
                    dtype={"unit_price": Numeric(12, 4)},
                )
                print(f"Rows submitted: {len(df):,}")
            counts = reconcile_loaded_data(conn)
        # Success is reported only after the transaction context commits.
        section("5. INGESTION SUMMARY")
        for sheet_name in EXPECTED_SHEET_COUNTS:
            print(f"{sheet_name}: {counts[sheet_name]:,}")
        print("-" * 60)
        print(f"Expected records:       {EXPECTED_RECORD_COUNT:,}")
        print(f"Database records:       {sum(counts.values()):,}")
        print(f"Unexplained difference: {EXPECTED_RECORD_COUNT - sum(counts.values()):,}")
        print("Duplicate locations:    0\nMissing metadata:       0")
        print("\nRESULT: INGESTION SUCCESSFUL")
    finally:
        engine.dispose()


def main() -> int:
    """Run the pipeline, optionally stopping before database access."""
    parser = argparse.ArgumentParser(description="Online Retail II raw data ingestion.")
    parser.add_argument("--prepare-only", action="store_true", help="Validate without SQL insertion.")
    parser.add_argument("--debug", action="store_true", help="Show private error details locally only.")
    args = parser.parse_args()
    print("=" * 60 + "\nECOMMERCE ANALYTICS - RAW DATA INGESTION\n" + "=" * 60)
    try:
        prepared = prepare_worksheets(extract_worksheets())
        validate_prepared_data(prepared)
        if args.prepare_only:
            print("\nRESULT: PREPARATION SUCCESSFUL\nNo records have been inserted into SQL Server.")
        else:
            load_to_sql(prepared)
        return 0
    except Exception as exc:
        print(f"\nRESULT: PROCESS FAILED\nError type: {type(exc).__name__}")
        if isinstance(exc, (ValidationError, IngestionError)) or args.debug:
            print(f"Details: {exc}")
        else:
            print("Details withheld for privacy. Use --debug for local troubleshooting only.")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
