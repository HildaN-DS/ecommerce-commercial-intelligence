# E-commerce Commercial Intelligence

End-to-end commercial analytics portfolio project using SQL Server, Python, Power BI and DAX to investigate revenue, customer retention, segmentation and transaction quality.

**Status:** Phases 1–3 implemented and validated (11 December 2026). Next: dimensional modelling and advanced SQL analytics.

> **Case study:** Sterling Online Retail Ltd. is a fictional UK-based retailer. The dataset is real; business requirements are simulated.

## Business objectives

Revenue and market prioritisation; repeat purchasing and cohort retention; RFM segmentation; trusted KPI reporting. Scope: 14 business questions, 12 core KPIs and 16 supporting metrics.

## Dataset and validated results

[UCI Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii) · 1 Dec 2009–9 Dec 2011 · GBP · CC BY 4.0.

| Metric | Value |
|---|---:|
| Raw transaction lines | 1,067,371 |
| Cross-sheet duplicate exclusions | 22,523 |
| Retained transaction lines | 1,044,848 |
| Sales-eligible lines | 1,014,994 |
| Cancellation-eligible lines | 17,970 |
| Commercially ineligible lines | 11,884 |
| Identified purchasing customers | 5,852 |
| Gross merchandise revenue | £19,699,566.13 |
| Cancellation value | £719,642.66 |
| Net merchandise revenue | £18,979,923.47 |

Revenue figures cover the full dataset, including partial December 2011; they are validation benchmarks, not complete-month reporting KPIs.

## Data quality

- Complete audit coverage; retained source attributes match exactly.
- 374 unresolved product codes excluded from merchandise KPIs; 132,468 outliers flagged, not deleted.
- Eligibility implementation is transactional and idempotent; view safeguards passed rollback testing.
- All 12 validation controls passed; zero record, quantity or financial reconciliation differences.

[Cleaning methodology and validation evidence](docs/clean_layer_validation_report.md).

## Architecture and roadmap

```text
UCI workbook → Python ingestion → SQL Server
                                  raw → clean → analytics (planned)
                                                  ├─ Python analytics
                                                  └─ Power BI / DAX
```

**Implemented stack:** SQL Server 2019, T-SQL, Python 3.12, Pandas, NumPy, SQLAlchemy, pyodbc and Git. Power BI and DAX are planned.

| Phase | Status |
|---|---|
| 1. Requirements, environment and source inspection | Complete |
| 2. Ingestion, reconciliation and profiling | Complete |
| 3. Cleaning, transformation and validation | Complete |
| 4. Dimensional modelling and SQL analytics | Next |
| 5. Python customer analytics and retention | Planned |
| 6. Power BI semantic model and DAX | Planned |
| 7. Recommendations and portfolio presentation | Planned |

## Reproduce completed phases

Prerequisites: SQL Server 2019+, Python 3.12, Microsoft ODBC Driver 17 or 18, Git and a SQL client.

```powershell
git clone https://github.com/HildaN-DS/ecommerce-commercial-intelligence.git
cd ecommerce-commercial-intelligence
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
Copy-Item .env.example .env
```

1. Configure `.env` for Windows Authentication ([environment setup](docs/environment_setup.md)).
2. Run the database and raw-table scripts in [`sql/01_setup/`](sql/01_setup/) in order. Acquire the workbook ([data documentation](data/README.md)) and run the [source inspection notebook](notebooks/01_source_data_inspection.ipynb).
3. Run `python src/check_environment.py`, `python -m pip check`, `python src/test_connection.py` and `python src/ingest_raw_data.py` against an empty raw table.
4. Run the [reconciliation notebook](notebooks/02_source_database_reconciliation.ipynb) and [`sql/02_profiling/`](sql/02_profiling/) scripts in order.
5. Run [`sql/03_cleaning/`](sql/03_cleaning/) scripts in numerical order through `06_clean_layer_validation.sql`. Execute each complete script in a dedicated session. The rollback-based safeguard test belongs in a controlled development environment.

Never commit `.env` or raw data. Use a fresh database for full reproduction.

## Documentation

[Project charter](docs/project_charter.md) · [Business questions](docs/business_questions.md) · [KPI dictionary](docs/kpi_dictionary.md) · [Exploratory profiling](docs/exploratory_profiling_report.md) · [Data-quality findings](docs/consolidated_data_quality_report.md) · [Clean-layer validation](docs/clean_layer_validation_report.md).

## Limitations

Unknown customers limit customer analytics. Deduplication and product mapping are rule-based. Cancellations are not confirmed returns; first observed purchase is not acquisition; inactivity is not confirmed churn. Costs and marketing data are unavailable.

**Skills demonstrated:** KPI design, relational modelling, advanced T-SQL, transactional ingestion, query optimisation, data quality, statistical outlier detection and reproducible Git workflows.

**Dataset citation:** Chen, D. (2012). *Online Retail II* [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D
