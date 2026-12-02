# KPI Dictionary

**KPI vs metric vs dimension.**

 A KPI evaluates performance against a business objective. A metric is a supporting measurement used in analysis. A dimension (country, product, month) categorises or filters measurements. Core KPIs are KPI01 to KPI12; supporting metrics are M01 onward.

## Global Definitions (apply to every KPI and metric)

| Term | Definition |
|---|---|
| Source fields | `Invoice`, `StockCode`, `Description`, `Quantity`, `InvoiceDate`, `Price`, `Customer ID`, `Country` |
| Transaction line | One row of the dataset |
| Line value | `Quantity × Price` in GBP, using the transaction values recorded in the data. The dataset does not state tax or discount treatment, so figures are not assumed to equal accounting revenue |
| Product line | A line with a real product `StockCode`. Non-product codes (postage, manual adjustments, fees, samples, tests, discounts) are identified in profiling, listed in the cleaning log and excluded from all KPIs |
| Sales line | Product line on an `Invoice` not starting with "C", with `Quantity > 0` and `Price > 0` |
| Cancellation line | Product line on an `Invoice` starting with "C", with `Quantity < 0` and `Price > 0`. Value is the absolute line value, which is valid only because the signs have been validated. It is a cancellation record, not assumed to be a physical return, and is not matched to a specific original order |
| Qualifying sales order | A distinct `Invoice` with at least one sales line. Payment and fulfilment status are not recorded, so this is a recorded sale, not a confirmed completed order |
| Identified customer | A record with a non-missing `Customer ID` |
| Complete month | Dec 2009 to Nov 2011. Dec 2011 (1 to 9 Dec) is partial |
| Complete quarter | Q1 2010 to Q3 2011. Q4 2009 (Dec only) and Q4 2011 are partial |
| Reference date | 10 Dec 2011 (provisional; confirm in modelling). Used for recency and inactivity, never today's date |
| Date of record | `InvoiceDate` converted to a calendar date. Cancellations are dated by their own date |
| Precision | Compute at full precision; round only for display. Reconciliation tolerance: exact for counts, £0.01 for GBP totals |
| Excluded and logged | Non-product lines and review classes R1 to R7 (below) are excluded from KPIs, retained in the staging table, and logged by reason with counts and values |

Population rule: order and revenue KPIs use **all records**; customer KPIs use **identified customers only**. Never mix the two in one ratio unless the KPI says so.

### Transaction Line Classification

| Combination (product lines) | Class | Treatment |
|---|---|---|
| Non-"C" invoice, `Quantity > 0`, `Price > 0` | Sales line | Counted in KPIs |
| "C" invoice, `Quantity < 0`, `Price > 0` | Cancellation line | Counted in cancellation measures |
| "C" invoice, `Quantity < 0`, `Price < 0` | Review R1: signed value positive | Excluded from KPIs, retained, investigated in profiling |
| "C" invoice, `Quantity > 0` | Review R2: sign conflict with prefix | As R1 |
| Non-"C" invoice, `Quantity < 0` | Review R3: negative quantity without "C" | As R1 |
| `Price = 0` | Review R4: zero price | As R1 |
| Non-"C" invoice, `Price < 0` | Review R5: negative price | As R1 |
| `Quantity = 0` | Review R6 | As R1 |
| Invoice prefix other than digits or "C" | Review R7 | As R1 |

Review records are never silently discarded. Profiling counts them, quantifies their signed and absolute value, and only then decides how each class is treated.

### Invoice Integrity Checks (to validate in SQL before the star schema)

The order-level KPIs assume the relationships below. They are unverified and are tested during profiling.

| Expected relationship | Validation | If violated |
|---|---|---|
| One invoice → one customer | Count invoices with more than one distinct `Customer ID` (NULL counted separately) | Report conflicting invoices; assignment rule decided after profiling |
| One invoice → one country | Count invoices with more than one distinct `Country` | As above |
| One invoice → one order date | Count invoices with more than one distinct `InvoiceDate` date | As above; until resolved, each invoice is assigned the date of its earliest line |
| One invoice → many product lines | Confirm transaction-line granularity (line count per invoice) | Fact table grain stays at line level |

KPI03, KPI05 and KPI12 and metric M12 are provisional until these checks pass.

---

## Core KPIs

### KPI01 — Gross Sales Revenue (Financial)
| Attribute | Specification |
|---|---|
| Business definition | Total value of recorded sales before deducting cancellation records |
| Business purpose | Shows demand as recorded at order time |
| Associated business questions | BQ02, BQ13, BQ14 |
| Calculation formula | Σ (`Quantity × Price`) over sales lines in the period |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Transaction line, aggregated by month, country or product |
| Required source fields | `Invoice`, `StockCode`, `Quantity`, `Price`, `InvoiceDate` (`Country` for splits) |
| Unit of measurement | GBP (£) |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | All sales lines, including those without `Customer ID`, all countries |
| Exclusion rules | Cancellation lines, non-product lines, review classes R1 to R7 |
| Time-window rules | Complete months for trends; Dec 2011 labelled partial |
| Edge-case handling | Lines with missing `Price` or `Quantity` excluded and logged. Exact-duplicate lines (identical `Invoice`, `StockCode`, `Quantity`, `Price`, `InvoiceDate`, `Customer ID`) are flagged as **suspected duplicates** and kept in all KPIs. Their count and financial impact are quantified in profiling. A line is a **confirmed duplicate** only with evidence beyond equality (for example a source line identifier or business confirmation). Without that evidence no deduplication is applied, and KPI01 is reported with a sensitivity range (with and without suspected duplicates) |
| Limitations | Tax and discount treatment unknown; some sales are later cancelled, so this overstates retained sales; suspected duplicates may be genuine repeat lines |
| Validation method | Reconcile raw, cleaned and modelled layers within £0.01; sum of monthly values equals the full-period total; recompute independently in SQL and Power BI |

### KPI02 — Net Sales Revenue (Financial)
| Attribute | Specification |
|---|---|
| Business definition | Gross sales revenue less the value of cancellation records in the same period |
| Business purpose | Primary revenue measure for performance and growth |
| Associated business questions | BQ01, BQ03, BQ08, BQ09, BQ11, BQ13 |
| Calculation formula | KPI01 − Σ \|`Quantity × Price`\| over cancellation lines in the period |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Transaction line, aggregated by month, country, product or customer |
| Required source fields | As KPI01, plus cancellation lines |
| Unit of measurement | GBP (£) |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | Cancellation lines (as classified above) deducted in the period of the cancellation date |
| Exclusion rules | As KPI01; non-product cancellation lines; review classes R1 to R7 |
| Time-window rules | Complete months for trends; Dec 2011 partial |
| Edge-case handling | Negative net revenue is reported as is and not floored; cancellations are not matched to original invoices |
| Limitations | Timing misaligns because sale and cancellation dates differ; month, product or country values can be low or negative; cancellations are not confirmed returns |
| Validation method | KPI02 = KPI01 × (1 − KPI11) when KPI01 > 0, undefined otherwise; totals reconcile to source within £0.01 |

### KPI03 — Total Qualifying Sales Orders (Transactional)
| Attribute | Specification |
|---|---|
| Business definition | Distinct invoices with at least one sales line |
| Business purpose | Order volume independent of size or customer |
| Associated business questions | BQ02, BQ14 |
| Calculation formula | Count of distinct `Invoice` among sales lines in the period |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Order (invoice) |
| Required source fields | `Invoice`, `StockCode`, `Quantity`, `Price`, `InvoiceDate` |
| Unit of measurement | Count of orders |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | Identified and unidentified customers; partly cancelled orders |
| Exclusion rules | "C" invoices; invoices with only non-product lines or only review-class lines |
| Time-window rules | Complete months for trends; Dec 2011 partial |
| Edge-case handling | Each invoice is assigned the date of its earliest line pending the one-invoice-one-date check; fully cancelled orders cannot be identified and stay counted |
| Limitations | A qualifying sales order is a recorded sale, not a confirmed completed order (no payment or fulfilment status); one purchase split across invoices counts as several orders |
| Validation method | Count equals distinct qualifying invoices in the cleaned sales-line table. Monthly counts sum to the full-period count only once the one-invoice-one-date check passes, or by construction when each invoice is assigned its earliest line date |

### KPI04 — Average Order Value (Financial)
| Attribute | Specification |
|---|---|
| Business definition | Average gross sales value of a qualifying sales order |
| Business purpose | Basket size, including the effect of wholesale-sized orders |
| Associated business questions | BQ02, BQ12 |
| Calculation formula | KPI01 ÷ KPI03 |
| Numerator | KPI01 |
| Denominator | KPI03 |
| Granularity | Order, aggregated by month, country or period |
| Required source fields | As KPI01 and KPI03 |
| Unit of measurement | GBP (£) per order |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | Numerator and denominator cover identical orders, including unidentified customers |
| Exclusion rules | As KPI01 and KPI03 |
| Time-window rules | Complete months for trends |
| Edge-case handling | Undefined (N/A) when KPI03 = 0 |
| Limitations | Uses gross value because orders are counted before cancellation; skewed by a few very large orders, so also review the median. Use M15 for identified customers only |
| Validation method | KPI04 × KPI03 = KPI01 |

### KPI05 — Unique Purchasing Customers (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Distinct identified customers with at least one qualifying sales order in the period |
| Business purpose | Size of the active customer base |
| Associated business questions | BQ02, BQ03, BQ04, BQ05, BQ11 |
| Calculation formula | Count of distinct `Customer ID` among sales lines in the period |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Customer |
| Required source fields | `Customer ID`, `Invoice`, `InvoiceDate`, plus sales-line filters |
| Unit of measurement | Count of customers |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | Identified customers with at least one qualifying sales order |
| Exclusion rules | Missing `Customer ID`; customers appearing only on cancellation or review-class lines |
| Time-window rules | Complete months for trends |
| Edge-case handling | One customer appearing in several countries is counted once overall and once per country; invoices with conflicting `Customer ID` values follow the rule set after the integrity check |
| Limitations | Understates true customers by the unidentified share; not additive across periods or countries; provisional until invoice integrity checks pass |
| Validation method | Full-period count equals distinct `Customer ID` in sales lines; KPI06 + KPI07 = KPI05 in every period |

### KPI06 — First-Observed Customers (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Identified customers whose first qualifying sales order in the dataset falls in the period |
| Business purpose | Shows the entry of previously unobserved customers; this is not proof of acquisition |
| Associated business questions | BQ04, BQ06 |
| Calculation formula | Count of customers whose earliest qualifying-order date lies within the period |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Customer |
| Required source fields | `Customer ID`, `Invoice`, `InvoiceDate`, plus sales-line filters |
| Unit of measurement | Count of customers |
| Reporting frequency | Monthly, quarterly |
| Inclusion rules | First order taken from qualifying sales orders across the whole dataset |
| Exclusion rules | Missing `Customer ID`; a first appearance on a cancellation line does not count |
| Time-window rules | Dec 2009 is a baseline (includes pre-existing customers), not an entry result; Dec 2011 is partial |
| Edge-case handling | A customer with two IDs appears twice; customers with identical first dates are all counted |
| Limitations | Left-boundary bias: first recorded purchase may not be the first-ever purchase. Do not infer campaign effectiveness |
| Validation method | Sum of KPI06 across all periods equals total distinct identified purchasing customers |

### KPI07 — Returning Customers (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Identified customers who ordered in the period and had a qualifying sales order before the period began |
| Business purpose | Reliance on customers with observed prior purchase history |
| Associated business questions | BQ06 |
| Calculation formula | Count of customers in KPI05 whose earliest qualifying-order date is before the period start |
| Numerator | N/A |
| Denominator | N/A |
| Granularity | Customer |
| Required source fields | As KPI06 |
| Unit of measurement | Count of customers |
| Reporting frequency | Monthly, quarterly |
| Inclusion rules | Any earlier qualifying sales order counts, however long ago |
| Exclusion rules | As KPI05 |
| Time-window rules | Dec 2009 has no returning customers by construction; Dec 2011 partial |
| Edge-case handling | Classification is made at customer-period level (see BQ06 decision) |
| Limitations | Customers who bought before Dec 2009 but not since are misclassified as first-observed |
| Validation method | KPI06 + KPI07 = KPI05 for every period |

### KPI08 — Repeat Purchase Rate (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Share of purchasing customers who placed two or more qualifying sales orders in the period |
| Business purpose | Shows how many active customers buy repeatedly within a period |
| Associated business questions | BQ05 |
| Calculation formula | Numerator ÷ denominator |
| Numerator | Identified customers with at least 2 distinct qualifying sales orders in the period |
| Denominator | KPI05 for the same period |
| Granularity | Customer |
| Required source fields | `Customer ID`, `Invoice`, `InvoiceDate`, plus sales-line filters |
| Unit of measurement | Percentage (%) |
| Reporting frequency | Monthly, quarterly, 12-month and full period. Whether monthly reporting is meaningful is decided after examining actual inter-purchase intervals |
| Inclusion rules | Identified customers with at least one qualifying sales order in the period |
| Exclusion rules | Missing `Customer ID` |
| Time-window rules | Compare only periods of equal length; Q4 2009 and Q4 2011 are partial |
| Edge-case handling | Undefined when KPI05 = 0; same-day invoices counted as separate orders and tested in a sensitivity check using distinct purchase dates |
| Limitations | Depends on period length; counts only orders within the period; split baskets inflate the rate. Different from cohort retention (KPI09) |
| Validation method | Numerator ≤ denominator; if the rate is above zero then KPI12 > 1 for the same period |

### KPI09 — Cohort Retention Rate (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Share of a first-observed monthly cohort that places a qualifying sales order in the calendar month k months after the cohort month |
| Business purpose | Shows whether first-observed customers return and how quickly activity lapses |
| Associated business questions | BQ05 |
| Calculation formula | Numerator ÷ denominator, reported for k = 1, 3, 6 and 12 |
| Numerator | Cohort customers with at least one qualifying sales order in month M+k |
| Denominator | Cohort size: customers with first qualifying sales order in month M (KPI06 for M) |
| Granularity | Customer × cohort month × k |
| Required source fields | `Customer ID`, `Invoice`, `InvoiceDate`, plus sales-line filters |
| Unit of measurement | Percentage (%) |
| Reporting frequency | Monthly cohorts, presented as a cohort matrix |
| Inclusion rules | Identified customers; cohort fixed by first qualifying order month |
| Exclusion rules | Missing `Customer ID`; cohorts where month M+k is not a fully observed month |
| Time-window rules | Eligible only if M+k is on or before Nov 2011: k=1 cohorts to Oct 2011; k=3 to Aug 2011; k=6 to May 2011; k=12 to Nov 2010. Dec 2011 is never used as a follow-up month. Dec 2009 cohort is a baseline |
| Edge-case handling | An unobservable cell is NULL ("unavailable"), never zero; M0 = 100% by construction |
| Limitations | Measures purchase activity, not loyalty or confirmed churn; skipped months count as not retained at that k; gift and wholesale buyers purchase irregularly; cancellation-only activity does not count |
| Validation method | Cohort sizes sum to total KPI06; M0 = 100%; no value reported outside the eligibility rule |

### KPI10 — Month-on-Month Revenue Growth (Financial)
| Attribute | Specification |
|---|---|
| Business definition | Percentage change in net sales revenue between consecutive complete months |
| Business purpose | Revenue momentum and month-to-month movement |
| Associated business questions | BQ01, BQ09 |
| Calculation formula | (Numerator − denominator) ÷ denominator |
| Numerator | KPI02 for the current month |
| Denominator | KPI02 for the previous complete month |
| Granularity | Month (also by country or product where stated) |
| Required source fields | As KPI02 |
| Unit of measurement | Percentage (%) |
| Reporting frequency | Monthly |
| Inclusion rules | Complete months only |
| Exclusion rules | Dec 2011 (partial); Dec 2009 has no previous month so growth is undefined, though it serves as the base for Jan 2010 |
| Time-window rules | Partial months are compared using M16 (average daily net revenue on calendar days) or a like-for-like window, never against a full month |
| Edge-case handling | Undefined (N/A) when the previous month's KPI02 ≤ 0 |
| Limitations | Seasonality is expected to affect month-to-month comparisons (a hypothesis to test, not an established finding); one month is not a trend; negative bases distort percentages |
| Validation method | Recompute from the monthly table. Chained growth validation (the product of (1 + growth) over a run equals last month ÷ first month) applies only to uninterrupted runs of consecutive months with defined growth rates |

### KPI11 — Revenue Cancellation Rate (Financial)
| Attribute | Specification |
|---|---|
| Business definition | Value of cancellation records as a share of gross sales revenue |
| Business purpose | Measures historical cancellation exposure and revenue leakage for finance |
| Associated business questions | BQ10, BQ13 |
| Calculation formula | Numerator ÷ denominator |
| Numerator | Σ \|`Quantity × Price`\| over cancellation lines in the period |
| Denominator | KPI01 for the same period and filters |
| Granularity | Transaction line, aggregated by month, country or product |
| Required source fields | As KPI01 and KPI02 |
| Unit of measurement | Percentage (%) |
| Reporting frequency | Monthly, quarterly, full period |
| Inclusion rules | All cancellation lines (as classified above), identified and unidentified |
| Exclusion rules | Non-product cancellation lines; review classes R1 to R7 |
| Time-window rules | Complete months for trends; Dec 2011 partial |
| Edge-case handling | Undefined when KPI01 ≤ 0; can exceed 100% in a month or product where cancellations date from earlier sales |
| Limitations | Value basis only (quantity and invoice-count bases are M09 and M10); not matched to original orders; not confirmed returns; not an accounting provision |
| Validation method | Equals 1 − KPI02 ÷ KPI01 when KPI01 > 0 |

### KPI12 — Purchase Frequency (Customer)
| Attribute | Specification |
|---|---|
| Business definition | Average number of qualifying sales orders per purchasing customer in the period |
| Business purpose | How often active customers buy |
| Associated business questions | BQ02, BQ07, BQ12 |
| Calculation formula | Numerator ÷ denominator |
| Numerator | Qualifying sales orders placed by identified customers in the period |
| Denominator | KPI05 for the same period |
| Granularity | Customer |
| Required source fields | `Customer ID`, `Invoice`, `InvoiceDate`, plus sales-line filters |
| Unit of measurement | Orders per customer |
| Reporting frequency | Quarterly, 12-month and full period |
| Inclusion rules | Numerator counts only orders with a `Customer ID`, matching the denominator |
| Exclusion rules | Orders with missing `Customer ID`, so the value is lower than KPI03 ÷ KPI05 |
| Time-window rules | Compare only equal-length complete periods |
| Edge-case handling | Undefined when KPI05 = 0 |
| Limitations | Depends on period length; skewed by a few frequent wholesale buyers, so also review the median; provisional until invoice integrity checks pass |
| Validation method | KPI05 × KPI12 equals identified qualifying sales orders; KPI05 × KPI12 × M15 = M14 |

---

## Supporting Metrics

| ID | Metric | Definition | Formula | Granularity | Question | Limitations |
|---|---|---|---|---|---|---|
| M01 | Top-decile customer revenue share | Share of identified-customer net revenue earned by the top 10% of customers | Net revenue of top 10% of customers by net revenue ÷ total net revenue of identified customers | Customer | BQ03 | Excludes unidentified revenue; negative net values complicate interpretation (see concentration rule below) |
| M02 | Lifecycle revenue share | Share of an identified month's gross sales revenue from first-observed versus returning customers | Gross sales revenue of each class ÷ identified gross sales revenue of the month; class set at customer-month level to match KPI06 and KPI07 | Customer × month | BQ06 | A first-observed customer's second order in the same month counts as first-observed revenue; Dec 2009 baseline |
| M03 | Customer recency | Days since a customer's last qualifying sales order | Reference date − date of last qualifying sales order | Customer | BQ07 | Depends on the reference date (10 Dec 2011, provisional); inactivity is not churn |
| M04 | Customer net monetary value | Net value a customer generated | Σ sales-line values − Σ \|cancellation-line values\| for the `Customer ID`, up to the reference date | Customer | BQ07 | Customer-level cancellations are attributed by `Customer ID` only, with no invoice matching; may be negative; history before Dec 2009 unseen |
| M05 | Customer qualifying-order count | Distinct qualifying sales orders per customer | Count of distinct `Invoice` per `Customer ID`, up to the reference date | Customer | BQ03, BQ07 | Split baskets inflate counts |
| M06 | Product revenue concentration | Share of net revenue earned by the top 10% of products | Net revenue of top 10% of `StockCode` ÷ total product net revenue | Product | BQ08 | Product codes may be reused or retired; cancellations not matched to sales; negative net values (see concentration rule below) |
| M07 | Product unit demand | Units sold per product | Σ `Quantity` over sales lines by `StockCode` and period | Product × month | BQ09 | Unit demand is not revenue; units of differing price and size are not comparable |
| M08 | Product cancellation value rate | Cancelled value as a share of sold value for a product | Σ \|cancellation line values\| ÷ Σ sales line values, by `StockCode` | Product | BQ10 | Unstable for low-volume products; not confirmed returns |
| M09 | Product cancellation quantity rate | Cancelled units as a share of units sold | Σ \|cancelled `Quantity`\| ÷ Σ sold `Quantity`, by `StockCode` | Product | BQ10 | As M08; can differ sharply from the value rate |
| M10 | Cancellation invoice rate | Qualifying cancellation invoices as a share of qualifying sales orders | Distinct invoices with at least one cancellation line (under the revised rule) ÷ KPI03 | Order | BQ13 | Counts events, not size; for operational monitoring; invoices containing only review-class lines are not counted |
| M11 | Customer ID line completeness | Share of analytically eligible product lines with a `Customer ID` | Eligible product lines (sales lines plus cancellation lines) with `Customer ID` ÷ all eligible product lines | Transaction line | BQ14 | Refers to eligible product lines, not all raw rows; raw-record completeness is reported separately in the data profile. Line share can understate or overstate the revenue impact (see M13) |
| M12 | Customer ID order completeness | Share of qualifying sales orders linked to a customer | Qualifying sales orders with `Customer ID` ÷ KPI03 | Order | BQ14 | Valid only where the one-invoice-one-customer check passes; invoices with conflicting IDs are reported separately |
| M13 | Revenue attribution completeness | Share of gross sales revenue linked to a customer | M14 ÷ KPI01. A net variant uses attributed net revenue ÷ KPI02 | Transaction line | BQ14 | Missing customer IDs limit attribution but do not make the recorded attributed revenue approximate. The net variant attributes only cancellation lines that carry an ID, and reports the unattributed cancellation value separately |
| M14 | Identified-customer gross revenue | Gross sales revenue from identified customers | Σ line value over sales lines with `Customer ID` | Transaction line | BQ02 | Excludes unidentified revenue |
| M15 | Identified-customer average order value | Average gross value of an identified customer's order | M14 ÷ identified qualifying sales orders | Order | BQ02, BQ12 | Differs from KPI04, which includes unidentified orders |
| M16 | Average daily net revenue | Net revenue per calendar day in the observation window of the period | KPI02 ÷ calendar days observed (Dec 2011 = 9 days, 1 to 9 Dec) | Month | BQ01 | Assumes no known coverage gaps; profiling must confirm no missing date ranges; weekday mix can differ between periods |
| M17 | Average net revenue per transaction-active day | Net revenue per day with at least one qualifying sales order | KPI02 ÷ days with at least one qualifying sales order | Month | BQ01 | Answers a different question from M16 and is not used to compare complete and partial periods |

### Provisional Rule for Concentration Metrics (M01, M06)
To be finalised during implementation. Concentration shares are reported only when total net revenue is positive. Entities are ranked by net revenue, with ties broken by identifier for reproducibility. The top decile contains `CEILING(0.10 × N)` entities. Entities with net revenue ≤ 0 stay in the ranking, and a sensitivity figure is reported using positive-net entities only. A share above 100% is flagged as an interpretive warning, not reported as a normal result.

**Revenue driver identity (descriptive, not causal).** For identified customers, M14 = KPI05 × KPI12 × M15. It describes how revenue changes arithmetically and does not show why customers behaved as they did.