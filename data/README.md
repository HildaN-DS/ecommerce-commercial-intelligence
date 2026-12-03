# Data Documentation

## 1. Dataset Overview

This project uses the UCI Online Retail II dataset, containing
transaction records from a UK-based online retailer serving
domestic and international customers, including wholesalers.

| Attribute | Description |
|---|---|
| Dataset | Online Retail II |
| Source | UCI Machine Learning Repository |
| Original filename | `online_retail_II.xlsx` |
| Transaction lines | 1,067,371 |
| Worksheets | 2 |
| Source variables | 8 |
| Observation period | 1 December 2009 – 9 December 2011 |
| Complete reporting months | 24 |
| Currency | GBP (£) |
| Licence | CC BY 4.0 |

**Source:** [UCI Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii)

**Citation:** Chen, D. (2012). Online Retail II [Dataset].
UCI Machine Learning Repository.
https://doi.org/10.24432/C5CG6D

## 2. Data Acquisition

The raw dataset is not stored in this repository.

To reproduce the analysis:

1. Download the original workbook from the UCI repository.
2. Extract the workbook if supplied as a compressed archive.
3. Place `online_retail_II.xlsx` in `data/raw/`.
4. Do not rename, edit or manually clean the workbook.
5. Execute `notebooks/01_source_data_inspection.ipynb`
   to verify the source file and inspect its contents.

The expected directory structure is:

    data/
    ├── README.md
    ├── raw/
    │   └── online_retail_II.xlsx
    └── processed/

Both raw and processed data files are excluded from Git.
The original workbook must remain unchanged throughout
the project.

## 3. Source File Integrity

| Attribute | Value |
|---|---|
| Original filename | `online_retail_II.xlsx` |
| File size | [Insert verified file size] |
| Date downloaded | [Insert actual download date, if known] |
| Checksum algorithm | SHA-256 |
| SHA-256 checksum | [Insert checksum from inspection notebook] |

The SHA-256 checksum provides a reproducible fingerprint
for comparing subsequent copies of the workbook.

To verify the checksum independently using PowerShell,
run the following command from the project root:

```powershell
Get-FileHash -Path "data/raw/online_retail_II.xlsx" -Algorithm SHA256
```

The calculated hash should match the recorded checksum.

A matching checksum establishes file consistency with
the recorded copy, not independent source authenticity.

## 4. Workbook Structure and Record Reconciliation

The workbook contains two worksheets that must both be
loaded to cover the full observation period.

| Worksheet | Transaction lines |
|---|---:|
| Year 2009-2010 | 525,461 |
| Year 2010-2011 | 541,910 |
| **Combined records** | **1,067,371** |
| Published dataset count | 1,067,371 |
| **Unexplained difference** | **0** |

The source record counts reconcile exactly to the
published dataset count.

Preliminary inspection identified overlapping worksheet
date coverage between 1 and 9 December 2010.

Potential cross-worksheet duplicate records will be
investigated during SQL profiling before any deduplication
rules are implemented.

## 5. Source Data Dictionary

The following column names have been verified against
the original workbook.

| Source column | Business meaning | Preliminary logical type |
|---|---|---|
| `Invoice` | Invoice identifier; C prefix indicates cancellation | Alphanumeric identifier |
| `StockCode` | Product or operational transaction code | Alphanumeric identifier |
| `Description` | Product description or transaction adjustment note | Unicode text |
| `Quantity` | Signed quantity recorded per transaction line | Signed integer |
| `InvoiceDate` | Recorded transaction date and time | DateTime |
| `Price` | Recorded unit price in GBP | Exact decimal |
| `Customer ID` | Customer account identifier | Nullable identifier |
| `Country` | Country associated with the transaction | Unicode text |

### Column Naming Differences

Some workbook column names differ from those used in
the official UCI documentation.

| UCI documentation | Actual workbook |
|---|---|
| `InvoiceNo` | `Invoice` |
| `UnitPrice` | `Price` |
| `CustomerID` | `Customer ID` |

The raw ingestion process will preserve the source field
values. Any column naming standardisation will be documented.

Final SQL Server data types, field lengths, precision,
scale and nullability will be established during staging
table design.

## 6. Preliminary Data-Quality Findings

The source workbook was inspected using Python and Pandas
without modifying or removing any records.

| Quality indicator | Observed result |
|---|---:|
| Total transaction lines | 1,067,371 |
| Missing customer identifiers | 243,007 (22.77%) |
| Missing descriptions | 4,382 (0.41%) |
| Excess exact duplicate matches | 34,335 |
| Rows participating in duplicate groups | 67,242 |
| Excess exact matches within worksheets | 12,133 |
| Additional cross-worksheet excess matches | 22,202 |
| Negative quantity records | 22,950 |
| Zero quantity records | 0 |
| Cancellation-prefixed transaction lines | 19,494 |
| Zero-price records | 6,202 |
| Negative-price records | 5 |
| Distinct invoice identifiers | 53,628 |
| Distinct stock codes | 5,304 |
| Distinct customer identifiers | 5,942 |
| Distinct country values | 43 |

These figures are preliminary source-data indicators,
not validated commercial KPIs.

### Analytical Implications

- **Missing customer identifiers:** Limit customer-level
  retention, cohort and RFM analysis. Their contribution
  to revenue must be measured separately.

- **Suspected duplicates:** May affect revenue, quantities
  and other transaction-level measures. Exact equality
  does not independently establish erroneous duplication.

- **Cancellation records:** Require validation of invoice
  prefixes, quantity signs and price values. Cancellation
  records are not necessarily confirmed physical returns.

- **Non-positive prices:** Require investigation before
  determining analytical eligibility.

- **Non-product stock codes:** Postage, fees and other
  adjustments must be distinguished from product sales.

- **Overlapping worksheet coverage:** Requires investigation
  of cross-worksheet matches and their financial impact.

Detailed inspection methodology and results are available
in the [Source Data Inspection Notebook](../notebooks/01_source_data_inspection.ipynb).

## 7. Analytical Limitations

The following constraints apply to the dataset:

- Missing customer identifiers prevent complete
  customer-level attribution.
- Historical transactions before December 2009 are
  unavailable.
- The first observed purchase is not necessarily a
  customer's first-ever purchase.
- Customer inactivity does not establish confirmed churn.
- December 2011 contains only nine calendar days of
  observation and is treated as a partial reporting month.
- Recent customer cohorts have incomplete follow-up periods.
- Product costs and operating expenses are unavailable.
- Marketing expenditure, customer demographics, website
  traffic and inventory balances are unavailable.
- Tax and discount treatment of recorded prices is
  not documented.
- The dataset is observational and cannot establish
  causal relationships.

Detailed analytical rules are documented in the
[KPI Dictionary](../docs/kpi_dictionary.md).

## 8. Data Management and Processing

The project follows a three-layer SQL Server architecture.

| Schema | Responsibility |
|---|---|
| `raw` | Preserve all source transaction records and ingestion metadata |
| `clean` | Validate, standardise and classify transaction records |
| `analytics` | Store business-ready fact tables, dimensions and analytical views |

The following data management principles apply:

- Preserve all 1,067,371 source transaction lines during
  initial ingestion.
- Capture source worksheet names and original Excel row
  numbers for data lineage.
- Investigate data-quality anomalies before implementing
  cleaning rules.
- Document all analytical exclusions and their reasons.
- Reconcile record counts and monetary values across
  processing stages.
- Retain reproducible SQL and Python scripts in GitHub
  rather than generated data files.

## 9. Data Processing Status

- [x] Source dataset acquired
- [x] Workbook structure inspected
- [x] Worksheet compatibility assessed
- [x] Source record counts reconciled
- [x] Preliminary data dictionary developed
- [x] Preliminary data-quality indicators calculated
- [ ] Raw SQL Server staging table created
- [ ] Source records ingested into SQL Server
- [ ] SQL ingestion reconciled against source
- [ ] Detailed SQL data-quality profiling completed
- [ ] Cleaning and classification rules implemented
- [ ] Cleaned data reconciled
- [ ] Analytical data model developed

## 10. Related Documentation

- [Main Project README](../README.md)
- [Project Charter](../docs/project_charter.md)
- [Business Questions](../docs/business_questions.md)
- [KPI Dictionary](../docs/kpi_dictionary.md)
- [Environment Setup](../docs/environment_setup.md)
- [Source Data Inspection Notebook](../notebooks/01_source_data_inspection.ipynb)
