"""Reusable SQL Server connection for the project (SQLAlchemy + pyodbc)."""
import os
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL, Engine
from sqlalchemy.exc import SQLAlchemyError

REQUIRED_VARS = ("DB_SERVER", "DB_NAME", "DB_DRIVER")
PROJECT_ROOT = Path(__file__).resolve().parents[1]  # works from any working directory


class DatabaseConfigError(Exception):
    """Raised when required configuration is missing."""


class DatabaseConnectionError(Exception):
    """Raised when the server cannot be reached; message never contains secrets."""


def load_config() -> dict:
    load_dotenv(PROJECT_ROOT / ".env")                 # reads .env into os.environ
    config = {name: os.getenv(name, "").strip() for name in REQUIRED_VARS}
    missing = [name for name, value in config.items() if not value]
    if missing:                                         # validate before connecting
        raise DatabaseConfigError(
            f"Missing settings: {', '.join(missing)}. Copy .env.example to .env and fill them in."
        )
    return config


def get_engine() -> Engine:
    """Build a SQLAlchemy engine. This does not open a connection yet."""
    cfg = load_config()
    trust = os.getenv("DB_TRUST_SERVER_CERT", "yes")
    odbc = (
        f"DRIVER={{{cfg['DB_DRIVER']}}};SERVER={cfg['DB_SERVER']};"
        f"DATABASE={cfg['DB_NAME']};Trusted_Connection=yes;TrustServerCertificate={trust};"
    )
    url = URL.create("mssql+pyodbc", query={"odbc_connect": odbc})
    return create_engine(url, fast_executemany=True)


def explain_error(exc: Exception) -> str:
    """Translate common failures into a hint, without echoing the raw message."""
    msg = str(exc).lower()
    if "data source name not found" in msg or "im002" in msg:
        return "ODBC driver not found. Compare DB_DRIVER with the output of pyodbc.drivers()."
    if "cannot open database" in msg:
        return "The database in DB_NAME does not exist or your Windows account cannot open it."
    if "login failed" in msg:
        return "Login failed. Check that your Windows account has a SQL Server login."
    if "certificate" in msg:
        return "Certificate not trusted. For local development set DB_TRUST_SERVER_CERT=yes."
    if "server was not found" in msg or "08001" in msg or "timeout" in msg:
        return "Server unreachable. Check DB_SERVER, the instance name and that SQL Server is running."
    return f"Connection failed ({type(exc).__name__})."


def check_connection(engine: Engine) -> None:
    """Open a connection and run SELECT 1, raising a clean error on failure."""
    try:
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
    except SQLAlchemyError as exc:
        raise DatabaseConnectionError(explain_error(exc)) from None  # hides the raw trace