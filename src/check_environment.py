"""
Environment Verification Script for EcommerceAnalytics.

Purpose:
    - Verify the project-specific Python virtual environment.
    - Validate required Python packages and their versions.
    - Identify supported Microsoft SQL Server ODBC drivers.
    - Report environment readiness before database connectivity testing.
"""

import sys
import importlib
import importlib.metadata
import platform
from pathlib import Path


# ============================================================================
# 1. Configuration
# ============================================================================

PROJECT_ROOT = Path(__file__).resolve().parents[1]
EXPECTED_VENV = PROJECT_ROOT / ".venv"

# Map package distribution names to their Python import names
REQUIRED_PACKAGES = {
    "pandas": "pandas",
    "numpy": "numpy",
    "openpyxl": "openpyxl",
    "pyodbc": "pyodbc",
    "sqlalchemy": "sqlalchemy",
    "python-dotenv": "dotenv",
    "matplotlib": "matplotlib",
    "seaborn": "seaborn",
    "scikit-learn": "sklearn",
    "jupyterlab": "jupyterlab",
}

# Supported SQL Server drivers for this project
SUPPORTED_ODBC_DRIVERS = {
    "ODBC Driver 17 for SQL Server",
    "ODBC Driver 18 for SQL Server",
}


# ============================================================================
# 2. Python Runtime Verification
# ============================================================================

def check_python_runtime() -> bool:
    """Verify that Python is running in the project's virtual environment."""

    print("1. PYTHON RUNTIME")
    print("-" * 60)

    print(f"Operating system : {platform.system()}")
    print(f"Python version   : {platform.python_version()}")
    print(f"Python executable: {sys.executable}")

    active_environment = Path(sys.prefix).resolve()

    in_venv = sys.prefix != sys.base_prefix

    correct_venv = (
        in_venv
        and active_environment == EXPECTED_VENV.resolve()
    )

    if correct_venv:
        print("[PASS] Project virtual environment is active.")

    elif in_venv:
        print("[FAIL] A different virtual environment is active.")
        print(f"Expected: {EXPECTED_VENV}")
        print(f"Actual  : {active_environment}")

    else:
        print("[FAIL] Python is running outside a virtual environment.")

    print()

    return correct_venv


# ============================================================================
# 3. Package Verification
# ============================================================================

def check_packages() -> list[str]:
    """Verify required package imports and distribution versions."""

    print("2. REQUIRED PYTHON PACKAGES")
    print("-" * 60)

    failed_packages = []

    for package_name, import_name in REQUIRED_PACKAGES.items():

        try:
            # Verify that the package can actually be imported
            importlib.import_module(import_name)

            # Retrieve the installed distribution version
            version = importlib.metadata.version(package_name)

            print(f"[PASS] {package_name:<16} v{version}")

        except importlib.metadata.PackageNotFoundError as error:

            print(f"[FAIL] {package_name:<16} Package metadata unavailable")
            print(f"       Details: {error}")

            failed_packages.append(package_name)

        except ModuleNotFoundError as error:

            print(f"[FAIL] {package_name:<16} Module not found")
            print(f"       Details: {error}")

            failed_packages.append(package_name)

        except ImportError as error:

            print(f"[FAIL] {package_name:<16} Import failed")
            print(f"       Details: {error}")

            failed_packages.append(package_name)

        except Exception as error:

            print(f"[FAIL] {package_name:<16} Unexpected error")
            print(f"       Details: {type(error).__name__}: {error}")

            failed_packages.append(package_name)

    passed_count = len(REQUIRED_PACKAGES) - len(failed_packages)

    print()
    print(f"Packages verified: {passed_count}/{len(REQUIRED_PACKAGES)}")
    print()

    return failed_packages


# ============================================================================
# 4. ODBC Driver Verification
# ============================================================================

def check_odbc_drivers() -> bool:
    """Identify supported Microsoft ODBC drivers for SQL Server."""

    print("3. ODBC DRIVERS")
    print("-" * 60)

    try:
        import pyodbc

        drivers = pyodbc.drivers()

    except Exception as error:

        print("[FAIL] Unable to retrieve installed ODBC drivers.")
        print(f"       Details: {type(error).__name__}: {error}")
        print()

        return False

    if not drivers:

        print("[FAIL] No ODBC drivers found.")
        print()

        return False

    print("Available ODBC drivers:")

    for driver in drivers:
        print(f" - {driver}")

    # Restrict verification to explicitly supported SQL Server drivers
    supported_drivers = [
        driver for driver in drivers
        if driver in SUPPORTED_ODBC_DRIVERS
    ]

    print()

    if supported_drivers:

        print("[PASS] Supported SQL Server ODBC driver(s) found:")

        for driver in supported_drivers:
            print(f" - {driver}")

        print()

        return True

    print("[FAIL] No supported SQL Server ODBC driver found.")
    print("       Install Microsoft ODBC Driver 17 or 18 for SQL Server.")
    print()

    return False


# ============================================================================
# 5. Overall Environment Assessment
# ============================================================================

def main() -> int:
    """Execute environment checks and return an appropriate exit code."""

    print("=" * 60)
    print("ECOMMERCE ANALYTICS - ENVIRONMENT VERIFICATION")
    print("=" * 60)
    print()

    correct_venv = check_python_runtime()

    failed_packages = check_packages()

    has_sql_driver = check_odbc_drivers()

    packages_ok = not failed_packages

    # All three conditions must be satisfied
    environment_ready = (
        correct_venv
        and packages_ok
        and has_sql_driver
    )

    print("4. ENVIRONMENT SUMMARY")
    print("-" * 60)

    checks = {
        "Project virtual environment": correct_venv,
        "Required Python packages": packages_ok,
        "Supported SQL Server ODBC driver": has_sql_driver,
    }

    for check_name, status in checks.items():
        result = "PASS" if status else "FAIL"
        print(f"[{result}] {check_name}")

    print()
    print("=" * 60)

    if environment_ready:

        print("RESULT: ALL ENVIRONMENT CHECKS PASSED")
        print()
        print("Python runtime, dependencies and ODBC drivers verified.")
        print("Database connectivity has not yet been tested.")
        print("=" * 60)

        return 0

    print("RESULT: ENVIRONMENT VERIFICATION FAILED")
    print()

    if not correct_venv:
        print("ACTION: Activate the project's .venv environment.")
        print(r"        .\.venv\Scripts\Activate.ps1")
        print()

    if failed_packages:
        print("ACTION: Investigate the following failed packages:")
        print(f"        {', '.join(failed_packages)}")
        print("        Verify dependencies using:")
        print("        python -m pip check")
        print()

    if not has_sql_driver:
        print("ACTION: Install or troubleshoot the Microsoft ODBC Driver")
        print("        for SQL Server.")
        print("        https://learn.microsoft.com/en-us/sql/connect/"
              "odbc/download-odbc-driver-for-sql-server")
        print()

    print("=" * 60)

    return 1


# ============================================================================
# 6. Script Entry Point
# ============================================================================

if __name__ == "__main__":
    sys.exit(main())
