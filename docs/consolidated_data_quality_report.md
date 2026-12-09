# Data-Quality Findings and Cleaning Requirements

**Project:** E-commerce Commercial Intelligence

**Source:** [UCI Online Retail II (Chen, 2012)](https://doi.org/10.24432/C5CG6D), CC BY 4.0.

**Status:** Findings complete; rules proposed, not implemented.

## 1. Source validation

| Control | Result |
|---|---|
| Source reconciliation | 60/60 aggregates; 1,067,371 lineage keys; 8,538,968 field comparisons; no discrepancies reported |
| Raw baseline | 1,067,371 lines; 10,608,492 signed quantity; £19,287,250.5680 signed amount |
| Distinct identifiers | 53,628 invoices; 5,942 known customers; 5,305 stock codes; 43 country values |

See [exploratory profiling](exploratory_profiling_report.md) for commercial findings. Signed amount is not validated revenue.

## 2. Duplicate investigation

32,907 duplicate groups; 67,242 participating lines; 34,335 excess exact matches (3.2168%). Within-sheet excess: 6,865 + 5,268; additional cross-sheet excess: 22,202. All 22,202 cross-sheet groups fall within 1–9 Dec 2010.

| Scenario | Retained lines | Removed | Signed quantity | Signed amount | Change |
|---|---:|---:|---:|---:|---:|
| A — Raw | 1,067,371 | 0 | 10,608,492 | £19,287,250.5680 | 0% |
| B — Cross-sheet | 1,044,848 | 22,523 | 10,441,844 | £18,909,762.1180 | −1.9572% |
| C — Full exact | 1,033,036 | 34,335 | 10,409,779 | £18,855,533.6980 | −2.2384% |

**Proposed: B.** Preserve maximum per-sheet multiplicity; avoid removing a further 11,812 potentially legitimate repeated lines (signed amount £54,228.4200). Additional cross-sheet excess is not equivalent to Scenario B removals.

## 3. Transaction and relationship findings

| Finding | Evidence |
|---|---|
| Potential sales / cancellations | 1,041,670 / 19,493 lines; £20,972,594.5680 / −£1,527,041.4300 |
| Zero-price activity | 2,745 positive-quantity and 3,457 negative-quantity lines; all negative-quantity lines unidentified |
| Other anomalies | Five negative-price lines (`B`, bad debt); one positive-quantity cancellation (`M`, manual); zero zero-quantity lines |
| IQR outliers | Quantity >23.5 or price >£8.45: 192,091 lines (18.44%); £11,796,198.1100 (56.25% of potential sales amount) |
| Non-standard stock codes | 27 codes; 5,680 lines; −£110,168.4820 signed amount; format alone does not determine merchandise status |
| Invoice integrity | 53,545 single-timestamp invoices; 83 multiple timestamps on same date (maximum 9 minutes); no multiple-date invoices |
| Customer integrity | 44,876 identified / 8,752 unidentified invoices; no multiple-customer invoices or identified orphans; 13 customers associated with two countries |
| Cancellation matching | 15,815/19,493 matched lines (81.13%; 49.37% of absolute amount); 6,358 have multiple candidates; 749 lack IDs; 2,929 have no candidate |
| Candidate compatibility | 5,659 equal quantity; 9,826 potential partial; 330 insufficient; no quantity allocation |

Candidate matching uses non-null customer, exact stock code and price, and strictly earlier sale timestamp. Matches are not confirmed returns; derived-master integrity is internal only.

## 4. Proposed cleaning rules

| ID | Requirement |
|---|---|
| CR-01 | Preserve immutable raw data, source lineage, rule version and audit trail. |
| CR-02 | Apply Scenario B in the clean layer: exact eight-attribute grouping, NULL-aware and binary text keys; prefer larger worksheet count, deterministic worksheet/row-ID tie-break. Log excluded IDs. |
| CR-03 | Retain missing customer IDs as NULL; include eligible financial activity but exclude from person-level metrics. |
| CR-04 | Preserve original descriptions; choose canonical description by eligible non-null frequency with deterministic tie-break; flag conflicts/missing values. |
| CR-05 | Maintain reviewed exact stock-code mapping; separate postage, fees, discounts, bad debt, samples and vouchers; flag unresolved/manual codes. |
| CR-06 | Preserve zero-price, negative-price and sign/prefix anomalies as separately classified records; exclude from ordinary sales/cancellation KPIs. |
| CR-07 | Validate ordinary invoice formats and other prefixes; align with KPI dictionary before implementation. |
| CR-08 | Retain and flag outliers; document thresholds and population; reassess after cleaning. |
| CR-09 | Use exact invoice key and earliest retained timestamp; preserve line timestamps and integrity flags. |
| CR-10 | Map geography to controlled labels; retain original values and unknowns; no fixed customer-country assumption. |
| CR-11 | Flag incomplete periods; exclude partial Dec 2011 from full-month comparisons. |
| CR-12 | Preserve cancellation events independently; candidate matching remains exploratory; no confirmed return-rate KPI. |

**Product mapping candidates:** postage (`DOT`, `POST`); bad debt (`B`); discounts (`D`); fees (`AMAZONFEE`, `BANK CHARGES`, `CRUK`); samples (`S`); voucher-related (`gift_0001_*`); unresolved adjustments (`M`, `m`, `ADJUST`). Review merchandise-like and undescribed codes individually; do not infer eligibility from format.

## 5. KPI and model requirements

| Area | Requirement |
|---|---|
| Sales eligibility | Retained reviewed merchandise; eligible ordinary invoice; positive quantity and price |
| Cancellation eligibility | Retained reviewed merchandise; uppercase C; negative quantity, positive price; own event date |
| Financial KPIs | Gross eligible sales; net = gross less eligible cancellations; AOV = gross / distinct eligible sales invoices |
| Customer KPIs | Known eligible purchasing customers; first observed purchase, not acquisition; provisional recency date 10 Dec 2011; flag incomplete follow-up |
| Model grain | Retained line facts; unique invoice/customer/product keys; controlled date/geography dimensions; prevent join multiplication |

Confirm invoice-prefix rules, product eligibility and KPI definitions before implementation.

## 6. Phase 3 acceptance criteria

| Test | Target |
|---|---|
| Raw preservation | Unchanged baseline and unique source lineage |
| Scenario B (if approved) | 1,044,848 retained + 22,523 excluded; retained amount £18,909,762.1180; excluded amount £377,488.4500; quantity 10,441,844 retained |
| Identity preservation | 53,628 invoices; 5,942 known customers at deduplication checkpoint |
| Auditability | One disposition per raw ID; explicit categories, flags and eligibility for retained lines; unresolved cases quantified |
| Reconciliation | Four-decimal financial controls; retained/excluded and KPI bridges reconcile; reporting tolerance £0.01 |
| Model integrity | Unique keys, no identified orphans or unintended join multiplication |
| Reproducibility | Deterministic reruns; versioned mappings; independent SQL/manual KPI checks and later Power BI reconciliation |
| Publication | No credentials, local paths, names or individual transaction/customer extracts; source attribution retained |

**Evidence:** [Reconciliation notebook](../notebooks/02_source_database_reconciliation.ipynb) · [Reconciliation SQL](../sql/02_profiling/01_source_reconciliation.sql) · [Duplicates](../sql/02_profiling/03_duplicate_investigation.sql) · [Anomalies](../sql/02_profiling/04_transaction_anomaly_investigation.sql) · [Integrity](../sql/02_profiling/05_invoice_customer_integrity.sql).

**Next:** Approve rules, align KPI dictionary and implement the clean layer. Simulation targets are not achieved cleaning results; findings rely on submitted execution outputs, not independent retailer records.