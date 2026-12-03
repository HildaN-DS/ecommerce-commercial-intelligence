# E-commerce Commercial Intelligence

An end-to-end commercial analytics and business intelligence system using Microsoft SQL Server, Python, Power BI and DAX to analyse revenue performance, customer retention, customer segmentation and transaction quality.

**Project status:** Phase 1 completed — transitioning to SQL Server data ingestion and profiling.

> **Simulation notice:** Sterling Online Retail Ltd. is a fictional client created for this portfolio project. The transaction data is a real, publicly available dataset. The management challenges, stakeholders and reporting requirements are simulated and do not represent an actual company engagement.

## Business Problem

Management of a simulated UK-based online giftware retailer lacks a consolidated and reliable view of commercial performance. The project develops an analytical system to establish revenue drivers, evaluate customer purchasing behaviour, identify retention opportunities and provide consistent performance indicators for commercial decision-making.

## Business Objectives

| ID | Objective | Analytical focus |
|---|---|---|
| B1 | Identify where commercial effort should be concentrated | Revenue drivers, product performance and geographic markets |
| B2 | Establish whether customers are returning | Repeat purchases, customer lifecycle and cohort retention |
| B3 | Prioritise customers for retention interventions | RFM segmentation, customer value and inactivity |
| B4 | Establish trusted performance indicators | KPI standardisation, data quality and reconciliation |

The analytical requirements comprise 14 business questions, 12 core KPIs and 16 supporting metrics.

## Dataset

| Attribute | Description |
|---|---|
| Dataset | UCI Online Retail II |
| Industry | E-commerce and wholesale retail |
| Transaction lines | 1,067,371 |
| Source worksheets | 2 |
| Source variables | 8 |
| Observation period | 1 December 2009 – 9 December 2011 |
| Complete reporting months | 24 |
| Currency | GBP (£) |
| Licence | CC BY 4.0 |

**Source:** [UCI Machine Learning Repository — Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii)

**Citation:** Chen, D. (2012). Online Retail II [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D

The raw dataset is not stored in this repository. Download instructions, source information and file integrity verification are documented in [Data Documentation](data/README.md).

### Preliminary Data Inspection

The source workbook was inspected using Python and Pandas before database ingestion.

| Indicator | Preliminary result |
|---|---:|
| Year 2009–2010 transaction lines | 525,461 |
| Year 2010–2011 transaction lines | 541,910 |
| Combined transaction lines | 1,067,371 |
| Unexplained record count difference | 0 |
| Distinct customer identifiers | 5,942 |
| Missing customer IDs | 243,007 (22.77%) |
| Excess exact duplicate rows | 34,335 |
| Rows participating in duplicate groups | 67,242 |
| Negative quantity records | 22,950 |
| Cancellation-prefixed transaction lines | 19,494 |
| Zero-price records | 6,202 |
| Negative-price records | 5 |
| Distinct country values | 43 |

A potential cross-worksheet overlap was identified between 1 and 9 December 2010. The financial impact and appropriate treatment of suspected duplicates will be investigated during SQL profiling.

These are preliminary, uncleaned source-data measurements, not final commercial KPIs. No records have been removed or corrected.

Detailed methodology and observations: [Source Data Inspection Notebook](notebooks/01_source_data_inspection.ipynb).

## Technology Stack

| Technology | Application |
|---|---|
| Microsoft SQL Server 2019 | Central analytical database |
| T-SQL | Data profiling, transformation, modelling and commercial analytics |
| Python 3.12 | Data ingestion, exploratory analysis and independent validation |
| Pandas and NumPy | Data manipulation and customer analytics |
| SQLAlchemy and pyodbc | Database integration |
| Power BI | Interactive business intelligence reporting |
| DAX | Business measures and time intelligence |
| Git and GitHub | Version control and technical documentation |
| JupyterLab and VS Code | Analytical development |

## Solution Architecture

The system follows a layered analytical architecture within the `EcommerceAnalytics` SQL Server database.

    UCI Online Retail II
            |
            v
    Python Data Ingestion
            |
            v
    SQL Server: EcommerceAnalytics
        |
        +-- raw       Source transaction records
        |
        +-- clean     Validated and classified records
        |
        +-- analytics Fact tables, dimensions and views
            |
            +----------------------+
            |                      |
            v                      v
    Python Analytics       Power BI and DAX
    Customer Segmentation  Commercial Reporting
            |                      |
            +----------------------+
                       |
                       v
            Business Recommendations

The architecture preserves source records, supports auditable transformation rules and establishes a consistent foundation for reporting.

## Analytical Methodology

1. **Business understanding:** Define commercial objectives, stakeholder requirements, business questions and KPI specifications.
2. **Data ingestion and profiling:** Load source records into SQL Server and investigate completeness, duplicates and transaction anomalies.
3. **Data cleaning and reconciliation:** Apply documented transaction classification rules and reconcile record counts and financial values.
4. **Dimensional modelling:** Develop a star schema to support consistent and efficient analytical queries.
5. **Commercial analytics:** Analyse revenue trends, revenue concentration, product performance, customer cohorts and purchasing behaviour.
6. **Customer segmentation:** Develop RFM profiles and identify high-value inactive customers using historical reference dates.
7. **Business intelligence:** Develop an interactive Power BI report with validated DAX measures.
8. **Decision support:** Communicate findings, limitations and actionable commercial recommendations.

## Key Analytical Principles

- Preserve the original source dataset and maintain transaction-level lineage.
- Retain unidentified customer transactions in eligible revenue calculations while excluding them from customer-level measures.
- Distinguish transaction lines from qualifying sales orders.
- Treat cancellation records separately from qualifying sales.
- Investigate suspected duplicates before applying deduplication rules.
- Distinguish first-observed customers from genuinely acquired customers.
- Exclude unobservable cohort periods from retention calculations.
- Treat December 2011 as a partial reporting month.
- Reconcile analytical outputs across SQL Server, Python and Power BI.
- Distinguish observational findings from causal conclusions.

## Project Structure

| Directory | Purpose |
|---|---|
| `docs/` | Project charter, business questions, KPI dictionary and environment documentation |
| `data/` | Dataset provenance, acquisition and verification instructions |
| `data/raw/` | Original source dataset — excluded from Git |
| `data/processed/` | Generated data outputs — excluded from Git |
| `sql/01_setup/` | Database and schema configuration |
| `sql/02_profiling/` | SQL-based data-quality investigation |
| `sql/03_cleaning/` | Cleaning, classification and reconciliation |
| `sql/04_modelling/` | Dimensional modelling |
| `sql/05_analytics/` | Commercial analytical queries |
| `notebooks/` | Source inspection, exploration and customer analytics |
| `src/` | Reusable Python scripts and database connectivity |
| `powerbi/` | Power BI reports and semantic model documentation |
| `reports/` | Analytical findings and management recommendations |
| `tests/` | Data validation and reconciliation checks |
| `assets/` | Supporting screenshots and architecture diagrams |

## Project Roadmap

| Phase | Description | Status |
|---|---|---|
| 1 | Business understanding, environment setup and source inspection | Completed |
| 2 | Data ingestion and SQL profiling | Next |
| 3 | Data cleaning, transformation and reconciliation | Planned |
| 4 | Dimensional modelling and SQL analytics | Planned |
| 5 | Python customer analytics and retention | Planned |
| 6 | Power BI semantic modelling and DAX | Planned |
| 7 | Business recommendations and portfolio presentation | Planned |

### Completed Deliverables

- [x] Project charter
- [x] Business requirements and decision mapping
- [x] KPI dictionary and manual metric validation
- [x] GitHub repository configuration
- [x] SQL Server database and schema setup
- [x] Python virtual environment and dependency management
- [x] Reusable database connection module
- [x] Python–SQL Server integration testing
- [x] Power BI–SQL Server connectivity testing
- [x] Preliminary source data inspection
- [x] Source record count reconciliation
- [ ] Raw data ingestion pipeline
- [ ] SQL data-quality profiling
- [ ] Cleaned and reconciled analytical dataset
- [ ] Star-schema data model
- [ ] Commercial analytical queries
- [ ] Customer cohort and RFM analysis
- [ ] Interactive Power BI report
- [ ] Management summary and recommendations

## Reproducibility

### Prerequisites

- Microsoft SQL Server 2019 or newer
- SQL Server Management Studio or compatible SQL development tool
- Python 3.12
- Microsoft ODBC Driver 17 or 18 for SQL Server
- Power BI Desktop
- Git

### 1. Clone the Repository

```bash
git clone https://github.com/HildaN-DS/ecommerce-commercial-intelligence.git
cd ecommerce-commercial-intelligence
```

### 2. Configure the Python Environment

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
python -m pip install -r requirements.txt
```

### 3. Initialise SQL Server

Execute the following idempotent SQL script using SSMS or a compatible SQL client:

`sql/01_setup/01_create_database.sql`

This creates the `EcommerceAnalytics` database and the `raw`, `clean` and `analytics` schemas.

### 4. Configure Database Connectivity

Copy `.env.example` to `.env` and configure the local SQL Server instance, database name and ODBC driver.

The project uses Windows Authentication. Local configuration files are excluded from version control.

### 5. Verify the Environment

```powershell
python src/check_environment.py
python -m pip check
python src/test_connection.py
```

### 6. Acquire and Inspect the Dataset

Download the original workbook from the UCI repository and place it in `data/raw/`.

Open and execute:

`notebooks/01_source_data_inspection.ipynb`

Detailed configuration and troubleshooting instructions are available in [Environment Setup](docs/environment_setup.md).

Additional execution instructions will be added as subsequent project phases are implemented.

## Analytical Limitations

- Missing customer identifiers restrict customer-level analysis.
- Cancellation records cannot reliably be matched to original sales invoices without additional evidence.
- Product costs and operating expenses are unavailable; profitability cannot be established.
- Marketing expenditure, acquisition channels and campaign performance are unavailable.
- Customer inactivity does not establish confirmed churn.
- Historical observation boundaries limit customer acquisition and retention interpretation.
- The dataset covers only two years of complete reporting months, limiting conclusions about recurring seasonality.
- The observational dataset cannot establish causal relationships or the impact of proposed interventions.

## Project Documentation

| Document | Description |
|---|---|
| [Project Charter](docs/project_charter.md) | Business context, scope, objectives and acceptance criteria |
| [Business Questions](docs/business_questions.md) | Commercial requirements and stakeholder decision mapping |
| [KPI Dictionary](docs/kpi_dictionary.md) | Metric definitions, calculation rules and validation requirements |
| [Environment Setup](docs/environment_setup.md) | Technical configuration and connectivity testing |
| [Data Documentation](data/README.md) | Dataset acquisition, provenance and integrity verification |
| [Source Data Inspection](notebooks/01_source_data_inspection.ipynb) | Preliminary inspection and data-quality assessment |

## Skills Demonstrated

**Commercial analytics:** Business requirements analysis, KPI specification, analytical feasibility and stakeholder decision mapping.

**Data engineering:** Database configuration, layered data architecture, dependency management, database integration and source data verification.

**Programming:** Python, T-SQL, modular programming, exception handling and reusable analytical functions.

**Professional practice:** Git version control, technical documentation, reproducibility and data-quality assessment.

Additional analytical competencies will be documented as implementation progresses.