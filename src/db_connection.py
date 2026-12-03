"""
Reusable SQL Server connection module for EcommerceAnalytics.

Uses SQLAlchemy, pyodbc and Windows Authentication.
"""

import os
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL, Engine
from sqlalchemy.exc import SQLAlchemyError


# ============================================================
# 1. Configuration
# ============================================================

PROJECT_ROOT = Path(__file__).resolve().parents[1]

REQUIRED_VARS = (
    "DB_SERVER",
    "DB_NAME",
    "DB_DRIVER",
)


class DatabaseConfigError(Exception):
    """Raised when database configuration is missing or invalid."""


class DatabaseConnectionError(Exception):
    """Raised when a database connection fails."""


# ============================================================
# 2. Load and Validate Configuration
# ============================================================

def load_config() -> dict[str, str]:
    """Load and validate database environment variables."""

    load_dotenv(PROJECT_ROOT / ".env")

    config = {
        name: os.getenv(name, "").strip()
        for name in REQUIRED_VARS
    }

    missing = [
        name for name, value in config.items()
        if not value
    ]

    if missing:
        raise DatabaseConfigError(
            f"Missing settings: {', '.join(missing)}. "
            "Copy .env.example to .env and configure the values."
        )

    # Secure default: validate the server certificate
    trust = os.getenv(
        "DB_TRUST_SERVER_CERT", "no"
    ).strip().lower()

    if trust not in {"yes", "no"}:
        raise DatabaseConfigError(
            "DB_TRUST_SERVER_CERT must be 'yes' or 'no'."
        )

    config["DB_TRUST_SERVER_CERT"] = trust

    return config


# ============================================================
# 3. Create SQLAlchemy Engine
# ============================================================

def get_engine() -> Engine:
    """Create a reusable SQLAlchemy engine."""

    cfg = load_config()

    odbc = (
        f"DRIVER={{{cfg['DB_DRIVER']}}};"
        f"SERVER={cfg['DB_SERVER']};"
        f"DATABASE={cfg['DB_NAME']};"
        "Trusted_Connection=yes;"
        "Encrypt=yes;"
        f"TrustServerCertificate={cfg['DB_TRUST_SERVER_CERT']};"
    )

    url = URL.create(
        "mssql+pyodbc",
        query={"odbc_connect": odbc}
    )

    return create_engine(
        url,
        fast_executemany=True,
        pool_pre_ping=True,
        hide_parameters=True,
    )


# ============================================================
# 4. Safe Error Handling
# ============================================================

def explain_error(exc: Exception) -> str:
    """Translate common connection errors into safe diagnostics."""

    msg = str(exc).lower()

    if "data source name not found" in msg or "im002" in msg:
        return (
            "ODBC driver not found. Compare DB_DRIVER "
            "with the output of pyodbc.drivers()."
        )

    if "cannot open database" in msg:
        return (
            "The database does not exist or your Windows "
            "account does not have access."
        )

    if "login failed" in msg:
        return (
            "Authentication failed. Check your Windows "
            "account permissions in SQL Server."
        )

    if "certificate" in msg:
        return (
            "Server certificate validation failed. "
            "Verify the certificate configuration. "
            "For local development only, "
            "DB_TRUST_SERVER_CERT=yes may be used."
        )

    if (
        "server was not found" in msg
        or "08001" in msg
        or "timeout" in msg
    ):
        return (
            "Server unreachable. Verify DB_SERVER, "
            "the SQL Server instance and service status."
        )

    return f"Database operation failed ({type(exc).__name__})."


# ============================================================
# 5. Verify Database Connection
# ============================================================

def check_connection(engine: Engine) -> None:
    """Open a database connection and execute a test query."""

    try:
        with engine.connect() as conn:
            result = conn.execute(text("SELECT 1")).scalar()

            if result != 1:
                raise DatabaseConnectionError(
                    "Connection test returned an unexpected result."
                )

    except SQLAlchemyError as exc:
        raise DatabaseConnectionError(
            explain_error(exc)
        ) from None
