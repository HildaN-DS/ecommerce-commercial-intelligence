# Clean-Layer Validation Report

**Project:** E-commerce Commercial Intelligence

**Phase:** 3 — Data Cleaning and Standardisation

**Status:** Technical validation passed

## 1. Objective and scope

Validate the integrity, reproducibility and analytical readiness of the clean transaction layer using the UCI Online Retail II dataset. The source covers 1 December 2009 to 9 December 2011. December 2011 is a partial reporting period and is excluded from complete-month comparisons, not from transaction eligibility.

The validation independently reconciles the raw, clean and audit tables and checks the analytical view against the approved cleaning and eligibility rules.

## 2. Cleaning decisions

| Area | Applied rule |
|---|---|
| Deduplication | Scenario B: retain the maximum within-sheet occurrence count for each exact transaction identity across the two worksheets. Preserve legitimate within-sheet multiplicity where possible. |
| Lineage | Preserve the raw layer; assign every raw record one audit disposition. Link excluded cross-sheet duplicates to retained exact matches. |
| Transaction classification | Derive categories from invoice prefix, quantity and unit price; preserve exceptional transactions for audit. |
| Product standardisation | Select the most frequent valid description among potential sales, falling back to retained records, with deterministic tie-breaking. Flag conflicts and unresolved mappings. |
| Country standardisation | Apply reviewed country and region mappings while retaining original country labels. |
| Outliers | Recompute quantity and price IQR thresholds on retained potential sales. Flag rather than remove outliers. |
| Eligibility | Require a valid invoice format, compatible transaction category, reviewed merchandise and country mappings, and matching mapping versions. Customer KPIs additionally require a known customer ID on an eligible sale. |
| Invoice timestamps | Preserve source line timestamps and expose the earliest retained timestamp per invoice. |

## 3. Raw-to-clean reconciliation

| Measure | Raw | Retained | Deduplication exclusions | Difference |
|---|---:|---:|---:|---:|
| Transaction records | 1,067,371 | 1,044,848 | 22,523 | 0 |
| Signed quantity | 10,608,492 | 10,441,844 | 166,648 | 0 |
| Signed amount (GBP) | 19,287,250.5680 | 18,909,762.1180 | 377,488.4500 | 0.0000 |

All 1,067,371 raw records have audit coverage. All 1,044,848 retained records match their original source attributes. No orphan identities, invalid duplicate references, reused duplicate targets or audit disposition violations were detected. Deduplication exclusions are distinct from commercial eligibility exclusions.

## 4. Transaction and mapping integrity

| Control | Validated result |
|---|---:|
| Distinct invoices | 53,628 |
| Invoices with multiple timestamps on the same date | 83 |
| Customer, country or calendar-date conflicts within invoices | 0 |
| Transaction category mismatches | 0 |
| Product codes | 5,305 |
| Reviewed merchandise codes | 4,908 |
| Reviewed non-merchandise codes | 23 |
| Unresolved product codes | 374 |
| Product description conflicts | 1,232 |
| Missing canonical descriptions | 355 |
| Reviewed country mappings | 43 |
| Product/country mapping mismatches | 0 |

### Outlier validation

Thresholds were independently recomputed using the 1.5 × IQR rule on 1,019,654 retained potential-sale records.

| Measure | Quantity | Unit price (GBP) |
|---|---:|---:|
| Q1 | 1 | 1.25 |
| Median | 3 | 2.10 |
| Q3 | 11 | 4.13 |
| IQR | 10 | 2.88 |
| Lower bound | -14 | -3.07 |
| Upper bound | 26 | 8.45 |

The retained dataset contains 53,032 quantity-only outliers, 78,838 price-only outliers and 598 outliers on both measures (132,468 distinct outlier records). No outlier flag mismatches or non-potential-sale records with non-null outlier flags were detected.

## 5. Analytical eligibility and commercial baseline

| Classification | Records | Signed amount (GBP) |
|---|---:|---:|
| Eligible sales — known customers | 788,113 | 17,123,635.9970 |
| Eligible sales — unknown customers | 226,881 | 2,575,930.1300 |
| Eligible cancellations | 17,970 | -719,642.6600 |
| Commercially ineligible | 11,884 | -70,161.3490 |
| **Total retained** | **1,044,848** | **18,909,762.1180** |

| Commercial metric | Validated value |
|---|---:|
| Gross merchandise revenue (GBP) | 19,699,566.1270 |
| Cancellation value (GBP, positive magnitude) | 719,642.6600 |
| Net merchandise revenue (GBP) | 18,979,923.4670 |
| Identified purchasing customers | 5,852 |

Net merchandise revenue equals gross merchandise revenue less eligible cancellation value. These are full-dataset validation benchmarks, including the partial December 2011 period, rather than complete-month reporting KPIs.

### Commercial exclusions

| Primary exclusion reason | Records | Signed amount (GBP) |
|---|---:|---:|
| Unresolved or unreviewed product mapping | 1,809 | -82,752.3500 |
| Non-merchandise product | 4,492 | 12,591.0010 |
| Ineligible transaction category | 5,583 | 0.0000 |
| **Total** | **11,884** | **-70,161.3490** |

Each excluded transaction has one primary reason under the approved priority hierarchy. No unexplained exclusions remain. All six A-prefixed invoices were identified as bad debt adjustments and excluded under the non-merchandise rule.

## 6. Quality assurance and reproducibility

The independent validation script returned 12 individual passing controls and an overall PASS across 12 result sets.

| Validation area | Status |
|---|---|
| Record, quantity and financial reconciliation | PASS |
| Lineage and source attribute preservation | PASS |
| Transaction categories, invoice integrity and outlier flags | PASS |
| Product and country mapping integrity | PASS |
| Analytical eligibility and commercial baseline | PASS |
| Analytical view integrity | PASS |

The analytical view contains 1,044,848 unique transaction identities, including 25,526 partial-period records. No value, eligibility, timestamp, lineage or mapping metadata mismatches were detected.

The eligibility implementation updated 1,044,848 records on its first run and zero on its second run, with unchanged reconciliation totals and no timestamp or attribute mismatches. The applied cleaning rule version is `P3.5-Eligibility-v1`; the audit version remains `P3.2-ScenarioB-v1`.

### Analytical view safeguard

The view enforces reviewed merchandise and country mappings and matching applied/current mapping versions. A rollback-based test using the United Kingdom mapping confirmed the following:

| Test | Result |
|---|---|
| Reviewed mapping with matching version preserves eligibility | PASS |
| Unreviewed country suppresses published eligibility | PASS |
| Country version mismatch suppresses published eligibility | PASS |
| Rollback restores the original mapping | PASS |

The negative-condition tests preserved all 959,983 UK view records and their stored eligibility counts while suppressing published eligibility. Regression validation passed after the view correction.

### Validation scripts

Run the cleaning scripts in their numbered order on the established raw dataset. The final validation and safeguard checks are:

- `sql/03_cleaning/05a_eligibility_investigation.sql` — eligibility and exclusion assessment.
- `sql/03_cleaning/05b_analytical_eligibility.sql` — transactional, idempotent eligibility implementation.
- `sql/03_cleaning/05c_analytical_view_safeguard.sql` — view migration.
- `sql/03_cleaning/06_clean_layer_validation.sql` — independent end-to-end validation.
- `test_analytical_view_safeguard.sql` — rollback-based safeguard test; recommended location: `sql/03_cleaning/tests/`.

Run validation in a dedicated development session. Shared locks may block concurrent writers. Run the safeguard test only in a controlled development environment; it temporarily changes mapping data inside a transaction and rolls back.

## 7. Limitations and analytical handover

- Exact cross-sheet duplicate detection cannot establish the original business intent of identical source lines; Scenario B is a conservative deduplication assumption.
- Product classification is rule-based, not verified against an authoritative product catalogue. Unresolved products remain excluded from merchandise KPIs.
- Unknown customer IDs remain eligible for financial metrics where applicable but are excluded from customer-level measures. First observed purchases do not establish true customer acquisition.
- Cancellation records represent recorded cancellation events, not independently confirmed physical returns. Revenue metrics do not establish accounting treatment of taxes or discounts.
- IQR outliers are statistical indicators, not proof of errors. December 2011 has incomplete calendar-month coverage.
- Validation establishes conformity to the agreed rules and dataset baseline; it does not certify source business accuracy or performance under production workloads.

**Conclusion:** The clean layer meets the tested acceptance criteria and is ready for Phase 4 — Advanced SQL and Commercial Analytics. Phase 3 publication remains subject to documentation updates and the final staged-content review.
