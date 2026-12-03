# Environment Setup

Last verified: 3 Dec 2026

## Software versions
| Component | Version |
|---|---|
| Windows | Windows 11 25H2 |
| Git | 2.51.1.windows.1 |
| Python | 3.12.10 |
| SQL Server | Microsoft SQL Server 2019 (RTM), build 15.0.2000.5 (X64) |
| ODBC driver | ODBC Driver 17 for SQL Server |
| SQL Server Management Studio | 20.2.30.0 |
| Power BI Desktop | 2.156.951.0 |
| VS Code | 1.147.0 |

### Python packages (core dependencies)
| Package | Version | Purpose |
|---|---|---|
| pandas | 3.1.2 | Data manipulation |
| numpy | 2.5.5 | Numerical operations |
| openpyxl | 3.1.5 | Excel workbook ingestion |
| SQLAlchemy | 2.1.9 | Database connectivity |
| pyodbc | 5.5.0 | SQL Server connectivity |
| matplotlib | 3.11.2 | Visualisation |
| seaborn | 0.13.2 | Statistical visualisation |
| scikit-learn | 1.9.1 | Customer segmentation tools |
| jupyterlab | 4.6.6 | Interactive development |
| python-dotenv | 1.2.4 | Environment configuration |

All direct and transitive dependencies are pinned in `requirements.txt`.

### ODBC drivers detected
`pyodbc.drivers()` reports ODBC Driver 17 for SQL Server, SQL Server Native Client 11.0 and the legacy `SQL Server` driver, among others. This project uses **ODBC Driver 17 for SQL Server**.

## Python environment
1. Create the environment with Python 3.12: `py -3.12 -m venv .venv`
2. Activate it (PowerShell): `.venv\Scripts\Activate.ps1`
3. Upgrade pip: `python -m pip install --upgrade pip`
4. Install dependencies: `python -m pip install -r requirements.txt`
5. Confirm the version: `python --version` (expected 3.12.10)
6. Register the Jupyter kernel: `python -m ipykernel install --user --name ecommerce-ci --display-name "Python (ecommerce-ci)"`, then launch with `jupyter lab` and select the "Python (ecommerce-ci)" kernel.

## Database setup
SQL Server hosts the `EcommerceAnalytics` database with the schemas `raw`, `clean` and `analytics`. The connection uses Windows Authentication, so no username or password is stored in the project.

To create it on a new server, run `sql/01_setup/01_create_database.sql` in SSMS (connected to the target instance), which executes:

```sql
CREATE DATABASE EcommerceAnalytics;
GO
USE EcommerceAnalytics;
GO
CREATE SCHEMA raw;
GO
CREATE SCHEMA clean;
GO
CREATE SCHEMA analytics;
GO
```

Verify with: `SELECT name FROM sys.schemas WHERE name IN ('raw','clean','analytics');`

## Environment variables
1. Copy `.env.example` to `.env`.
2. Set the values (find your instance name with `Get-Service MSSQL*`):

| Variable | Purpose | Example (machine-specific) |
|---|---|---|
| `DB_SERVER` | SQL Server instance address | `localhost` (default instance) or `localhost\SQLEXPRESS` (named instance) |
| `DB_NAME` | Target database | `EcommerceAnalytics` |
| `DB_DRIVER` | Microsoft ODBC driver | `ODBC Driver 17 for SQL Server` |
| `DB_TRUST_SERVER_CERT` | Optional; trust the local server certificate | `yes` |

3. `.env` is git-ignored and must never be committed. Only `.env.example`, with placeholder values, is version controlled.

## Verification

Run the following commands from the project root
with the virtual environment active.

### 1. Python environment verification

```powershell
python src/check_environment.py
```

Verifies the project-specific virtual environment,
required Python packages and supported SQL Server
ODBC drivers.

### 2. Dependency compatibility

```powershell
python -m pip check
```

Expected result:

    No broken requirements found.

### 3. Database connectivity

```powershell
python src/test_connection.py
```

Verifies:

- SQL Server connectivity
- SQL query execution
- Supported SQL Server version
- Correct database context
- Required database schemas
- Pandas integration

Expected result:

    Tests executed : 8
    Tests passed   : 8
    Tests failed   : 0
    RESULT: ALL CONNECTIVITY TESTS PASSED

### Security note

The project uses Windows Authentication and encrypted
database communication.

DB_TRUST_SERVER_CERT=yes is permitted only for trusted
local development environments. Production environments
should use a properly validated server certificate.

The .env file must not be committed to version control.

## Connectivity test results
Run on: 3 Dec 2026 · Command: `python src\test_connection.py`

```text
========================================
ECOMMERCE ANALYTICS — CONNECTIVITY TEST
========================================

[PASS] SQL Server connection
[PASS] SQL query execution
[PASS] SQL Server version (Microsoft SQL Server 2019 (RTM) - 15.0.2000.5 (X64))
[PASS] Database: EcommerceAnalytics
[PASS] Schema: raw
[PASS] Schema: clean
[PASS] Schema: analytics
[PASS] Pandas integration

RESULT: ALL CONNECTIVITY TESTS PASSED
```

## Troubleshooting
| Symptom | Likely cause and fix |
|---|---|
| Driver not found | `DB_DRIVER` does not match a name in `pyodbc.drivers()` |
| Certificate error | Set `DB_TRUST_SERVER_CERT=yes` for local development |
| Cannot open database | Wrong `DB_NAME`, or the Windows account has no access |
| Server not found | Wrong `DB_SERVER` or instance name, or the SQL Server service is stopped |
| PowerShell blocks activation | Run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once |