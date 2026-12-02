# E-commerce Commercial Intelligence

An end-to-end commercial analytics project using SQL Server, Python and Power BI to turn transaction data into trusted revenue, customer retention and cancellation insights for management.

> **Simulation notice.** Sterling Online Retail Ltd. is a fictional client created for this portfolio project. The transaction data is a real, public dataset. The management challenges, stakeholders and reporting problems described here are simulated and do not describe a real company engagement.

## Business Problem
Management of a UK-based online giftware retailer (simulated) lacks one reliable view of commercial performance. The project addresses four questions: where revenue comes from, whether customers return, which customers merit retention effort, and which indicators can be trusted for routine reporting.

## Business Objectives
- **B1:** Identify where commercial effort should be concentrated (revenue by product, country and month)
- **B2:** Establish whether customers are returning (repeat purchase and cohort retention)
- **B3:** Prioritise customers for retention action (RFM and inactivity)
- **B4:** Provide one trusted, documented set of performance indicators

## Dataset
- **Source:** [UCI Machine Learning Repository, Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii)
- **Citation:** Chen, D. (2012). Online Retail II [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D
- **Licence:** CC BY 4.0
- **Coverage:** 1,067,371 transaction lines, 1 Dec 2009 to 9 Dec 2011 (Dec 2011 is a partial month), GBP
- **Key limitations:** missing customer IDs, cancellation records, no cost, marketing, demographic or inventory data, and no churn labels. Retention is inferred from purchase behaviour.
- The raw file is **not stored in this repository**. See [data/README.md](data/README.md).

## Technology Stack
SQL Server (T-SQL) · Python · Power BI and DAX · Git and GitHub

## Analytical Approach
1. Define the business case, questions and KPIs
2. Profile and validate the raw data
3. Clean and reconcile each stage to source
4. Model the data as a star schema
5. Analyse revenue, cohorts, RFM and cancellations in SQL and Python
6. Build the Power BI report with documented DAX measures
7. Summarise findings, limitations and recommendations

## Project Structure
| Path | Purpose |
|---|---|
| `docs/` | Charter, business questions, KPI dictionary, environment setup |
| `data/` | Data documentation; raw and processed data are git-ignored |
| `sql/` | Staging, profiling, cleaning, modelling and analytics scripts |
| `notebooks/` | Python exploration and segmentation |
| `src/` | Reusable Python code |
| `powerbi/` | Power BI report |
| `reports/` | Management summary and outputs |
| `tests/` | Validation and reconciliation checks |
| `assets/` | Images and diagrams |

## Deliverables
Project charter, business questions, KPI dictionary, data quality profile and reconciliation, SQL pipeline, star-schema model, Python notebooks, Power BI report, management summary.


## Project Status
- [x] Phase 1: charter, business questions, KPI dictionary
- [ ] Repository and environment setup
- [ ] Data inspection and profiling
- [ ] Cleaning, modelling and analysis
- [ ] Power BI report and findings

## Reproducibility
Prerequisites, data download steps and run order will be added as the project develops. Raw data must be downloaded from the source above into `data/raw/`.

## Documentation
[Project charter](docs/project_charter.md) · [Business questions](docs/business_questions.md) · [KPI dictionary](docs/kpi_dictionary.md)