# E-commerce Commercial Intelligence

End-to-end commercial analytics portfolio project using SQL Server, Python, Power BI and DAX to investigate revenue drivers, customer retention, segmentation and transaction quality.

**Status:** Phases 1–2 complete (9 December 2026). Next: data cleaning and transformation.

> **Case study:** Sterling Online Retail Ltd. is a fictional UK-based retailer. The dataset is real; the business context and stakeholder requirements are simulated.

## Business objectives

| Objective | Analytical focus |
|---|---|
| B1 — Commercial prioritisation | Revenue, products and geographical markets |
| B2 — Customer retention | Repeat purchases, lifecycle and cohorts |
| B3 — Customer segmentation | RFM, customer value and inactivity |
| B4 — Trusted reporting | KPI definitions, data quality and reconciliation |

Scope: 14 business questions, 12 core KPIs and 16 supporting metrics.

## Dataset

[UCI Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii) · 1 Dec 2009–9 Dec 2011 · GBP · CC BY 4.0.

| Raw-data metric | Value |
|---|---:|
| Transaction lines | 1,067,371 |
| Distinct invoices | 53,628 |
| Known customers | 5,942 |
| Stock codes | 5,305 |
| Country values | 43 |
| Signed line amount | £19,287,250.5680 |

Raw data is excluded from Git. See [dataset acquisition and verification](data/README.md).

## Findings to date

| Area | Finding |
|---|---|
| Source reconciliation | 60/60 aggregate checks and 8,538,968 field comparisons; no discrepancies reported |
| Duplicates | 34,335 excess exact matches; proposed cross-sheet treatment removes 22,523 lines |
| Customer coverage | 243,007 lines (22.77%) lack customer IDs |
| Commercial concentration | UK accounts for 84.94% of raw signed amount |
| Transaction anomalies | 6,202 zero-price lines; five negative-price lines |
| Statistical outliers | 18.44% of potential sales lines account for 56.25% of their signed amount |
| Cancellation matching | 81.13% of eligible cancellation lines have candidate sales, not confirmed original sales |

Signed line amounts are not validated revenue. Cleaning rules remain proposed; no source records have been removed.

## Architecture and technology

```text
UCI workbook → Python ingestion → SQL Server (EcommerceAnalytics)
                                  raw → clean → analytics
                                                  ├─ Python analytics
                                                  └─ Power BI / DAX
```

**Stack:** SQL Server 2019, T-SQL, Python 3.12, Pandas, NumPy, SQLAlchemy, pyodbc, Power BI, DAX and Git.

The raw layer is implemented. The clean and analytics layers and downstream analytical outputs are planned.

## Project roadmap

| Phase | Status |
|---|---|
| 1. Business requirements, environment and source inspection | Complete |
| 2. Data ingestion, reconciliation and SQL profiling | Complete |
| 3. Data cleaning, transformation and reconciliation | Next |
| 4. Dimensional modelling and SQL analytics | Planned |
| 5. Python customer analytics and retention | Planned |
| 6. Power BI semantic model and DAX | Planned |
| 7. Recommendations and portfolio presentation | Planned |

## Reproduce completed phases

**Prerequisites:** SQL Server 2019+, Python 3.12, Microsoft ODBC Driver 17 or 18, Git and a SQL client. Power BI Desktop is required for the planned reporting phase.

```powershell
git clone https://github.com/HildaN-DS/ecommerce-commercial-intelligence.git
cd ecommerce-commercial-intelligence
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
Copy-Item .env.example .env
```

1. Configure `.env` for your SQL Server instance using Windows Authentication.
2. Run `sql/01_setup/01_create_database.sql` and `sql/01_setup/02_create_raw_table.sql` in your SQL client.
3. Download the workbook as described in [Data Documentation](data/README.md); run the [source inspection notebook](notebooks/01_source_data_inspection.ipynb).
4. Verify the environment and ingest into an empty raw table:

   ```powershell
   python src/check_environment.py
   python -m pip check
   python src/test_connection.py
   python src/ingest_raw_data.py
   ```

5. Run the [reconciliation notebook](notebooks/02_source_database_reconciliation.ipynb) and the scripts in [`sql/02_profiling/`](sql/02_profiling/) in numerical order. Execute each complete SQL script in one session.

See [Environment Setup](docs/environment_setup.md) for configuration details. Never commit `.env` or raw data.

## Documentation

| Resource | Coverage |
|---|---|
| [Project charter](docs/project_charter.md) · [Business questions](docs/business_questions.md) | Scope and decision requirements |
| [KPI dictionary](docs/kpi_dictionary.md) | Metric definitions and validation |
| [Exploratory profiling](docs/exploratory_profiling_report.md) | Commercial patterns and limitations |
| [Data-quality findings](docs/consolidated_data_quality_report.md) | Evidence, proposed cleaning rules and acceptance criteria |

## Limitations

Missing customer IDs restrict customer analytics; cancellation matches do not establish returns. First observed purchase is not acquisition, inactivity is not confirmed churn, and December 2011 is partial. Costs and marketing data are unavailable; profitability and causal claims are out of scope.

## Skills demonstrated

Business requirements and KPI design; SQL database design, joins, CTEs, window functions, indexing and query optimisation; transactional Python ingestion; source-to-database reconciliation; statistical outlier detection; Git and reproducible documentation.

**Dataset citation:** Chen, D. (2012). *Online Retail II* [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D
