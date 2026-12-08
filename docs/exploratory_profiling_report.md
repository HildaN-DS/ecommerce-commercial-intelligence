# Exploratory SQL Profiling Report

**Project:** E-commerce Commercial Intelligence

**Case study:** Sterling Online Retail Ltd. (fictional client)

**Stage:** Phase 2 — Task 2.4

**Status:** Raw-data assessment; cleaning decisions pending

## 1. Executive summary

Exploratory profiling of 1,067,371 transaction lines identified £19.29 million in raw signed line amount. Activity increased between September and November in both years, and the United Kingdom accounted for 84.94% of signed financial value. Customer activity was concentrated among frequent customers: 5.00% of known customers contributed 46.72% of their combined signed line amount.

The principal risks to reliable commercial reporting are missing customer identifiers, potential duplicates, inconsistent product descriptions, extreme prices and non-standard transaction activity. These findings establish priorities for data cleaning before revenue, retention and product performance KPIs are published.

## 2. Scope and methodology

The analysis uses the UCI Online Retail II dataset ([Chen, 2012](https://doi.org/10.24432/C5CG6D)), covering 1 December 2009 to 9 December 2011. SQL Server queries were executed against `raw.retail_transactions` without altering source records.

The reproducible [SQL profiling script](../sql/02_profiling/02_exploratory_profiling.sql) uses CTEs, conditional aggregation, binary identifier grouping, window functions, rankings and decimal arithmetic.

- **Signed line amount:** quantity × unit price, summed across included raw records; not validated revenue.
- **Cancellation:** an invoice identifier beginning with uppercase `C`; not necessarily a physical return.
- **Reporting coverage:** 24 complete calendar months (December 2009–November 2011) and one partial month (December 2011).
- **Known customer:** a non-null customer identifier; not independently verified identity.

## 3. Dataset overview

| Control metric | Value |
|---|---:|
| Transaction lines | 1,067,371 |
| Distinct invoice identifiers | 53,628 |
| Distinct known customers | 5,942 |
| Distinct stock codes | 5,305 |
| Distinct country values | 43 |
| Total signed quantity | 10,608,492 |
| Raw signed line amount | £19,287,250.5680 |

The submitted execution results reconcile across the transaction, customer, product and geographical profiling sections. Distinct counts across overlapping categories are not necessarily additive.

## 4. Temporal analysis — Task 2.4A

| Indicator | Finding |
|---|---|
| Peak month by transaction lines | November 2011: 84,711 |
| Recurring activity pattern | Growth from September through November in both years |
| Largest full-month MoM decline | January 2011: −45.93% |
| Highest weekday volume | Thursday: 203,149 lines |
| Highest average per active weekday | Monday: 2,011.53 lines |
| Peak hour | 12:00–12:59: 159,846 lines |
| Activity from 11:00–16:59 | 802,811 lines (75.21%) |

These patterns support further investigation of seasonal resource planning. Invoice timestamps measure recorded transaction activity, not necessarily operational workload or customer visit times. December 2011 is excluded from full-month comparisons.

## 5. Transaction analysis — Task 2.4B

| Transaction classification | Lines | Share | Signed line amount |
|---|---:|---:|---:|
| Non-cancellation | 1,047,877 | 98.17% | £20,813,918.4280 |
| Cancellation | 19,494 | 1.83% | −£1,526,667.8600 |

Positive quantity and positive price account for 97.59% of lines. However, 6,202 lines have zero prices, five have negative prices (−£158,676.1400 in signed line amount), and one cancellation-prefixed line has positive quantity. All 3,457 negative-quantity non-cancellation lines have zero prices.

Medium-sized invoices (6–20 lines) are the most common category (29.86%). Very large invoices (51+ lines) represent only 8.25% of invoice identifiers but account for 480,861 lines (45.05%). All ten largest invoices lack customer IDs. Their composition requires investigation before interpreting them as genuine large orders.

## 6. Customer analysis — Task 2.4C

| Identification status | Lines | Share of lines | Signed line amount |
|---|---:|---:|---:|
| Known | 824,364 | 77.23% | £16,648,292.3880 |
| Unknown | 243,007 | 22.77% | £2,638,958.1800 |

Unidentified activity contributes 13.68% of total signed line amount. Monthly identification coverage ranges from 62.34% (January 2011) to 85.55% (October 2010), indicating variable coverage rather than consistent improvement.

| Non-cancellation invoice frequency | Customers | Share |
|---|---:|---:|
| Cancellation-only (0) | 61 | 1.03% |
| Single-invoice (1) | 1,626 | 27.36% |
| Low (2–5) | 2,454 | 41.30% |
| Medium (6–10) | 925 | 15.57% |
| High (11–20) | 579 | 9.74% |
| Very high (21+) | 297 | 5.00% |

Very-high-frequency customers contribute £7.78 million (46.72%) of known-customer signed line amount. The top ten customers contribute 16.2529% (£2.71 million). All invoices are either fully identified (44,876) or fully unidentified (8,752); no mixed or multiple-customer invoices were observed.

Frequency bands are exploratory, not validated retention segments. Unknown customer records must remain available for eligible financial analysis without being grouped as a synthetic individual customer.

## 7. Product analysis — Task 2.4D

The top 20 exact stock codes contribute £2,448,785.3300 (12.6964%) of raw signed line amount. The highest-ranked codes are `22423` (£327,813.65), `DOT` (£322,647.47) and `85123A` (£253,720.02).

| Description integrity | Stock codes | Share | Missing description lines |
|---|---:|---:|---:|
| Consistent | 2,102 | 39.62% | 0 |
| Multiple descriptions | 1,232 | 23.22% | 957 |
| Partially described | 1,616 | 30.46% | 3,062 |
| Undescribed | 355 | 6.69% | 363 |
| **Total** | **5,305** | **100%** | **4,382** |

Stock code formats comprise 3,590 numeric, 1,688 alphanumeric, 16 alphabetic and 11 other-format codes. Format alone does not establish merchandise status.

Extreme positive-price variability is evident in `BANK CHARGES` (£0.001–£18,910.69), `M` (£0.03–£38,970.00) and `84016` (£0.35–£1,157.15; median £0.42). Among codes with at least 100 lines, cancellation rates are highest for `D` (97.18%), `S` (97.12%) and `BANK CHARGES` (65.69%). Several `79323` variants also exhibit high rates.

Operational codes, possible adjustments and merchandise must be distinguished before product KPIs are developed. Extreme prices and cancellation rates require investigation, not automatic deletion.

## 8. Geographical analysis — Task 2.4E

| Market | Transaction lines | Signed line amount | Financial share |
|---|---:|---:|---:|
| Domestic (UK) | 981,330 | £16,382,583.8970 | 84.94% |
| International | 85,285 | £2,894,979.3510 | 15.01% |
| Unspecified | 756 | £9,687.3200 | 0.05% |

The UK accounts for 91.94% of transaction lines and 98.77% of all missing-customer-ID lines. The leading international country values are EIRE, Netherlands, Germany and France.

| Comparative indicator | Dec 2009–Nov 2010 | Dec 2010–Nov 2011 | Change |
|---|---:|---:|---:|
| Transaction lines | 502,938 | 538,907 | +7.15% |
| Signed line amount | £9,161,996.1840 | £9,691,568.3740 | +5.78% |

Australia (+£108,259.77) and France (+£72,111.71) recorded the largest absolute international increases. Norway's 12,266.18% increase reflects a very low starting value. Of 43 country values, 35 were continuing, three newly observed and five had no subsequent activity in the comparative periods.

Among markets with at least 100 lines, the USA (23.55%) and Japan (16.67%) have the highest cancellation-line rates. Hong Kong has no identified customer lines. All 53,628 invoice identifiers have one country value, while 13 known customers have two country values. Customer counts by country must therefore not be summed as unique customers.

## 9. Data-quality issue register

Severity denotes proposed analytical priority, not a confirmed business defect. The issues may overlap.

| ID | Observation and evidence | Business impact | Severity | Proposed action |
|---|---|---|---|---|
| DQ-001 | 243,007 missing customer IDs | Incomplete retention and segmentation | High | Preserve records; define eligibility |
| DQ-002 | 4,382 missing descriptions; 1,232 codes with multiple descriptions | Unreliable product labelling | High | Investigate canonical descriptions |
| DQ-003 | Potential duplicate lines and December 2010 worksheet overlap identified in earlier source inspection | Possible inflated metrics | High | Investigate within- and cross-sheet duplicates |
| DQ-004 | 6,202 zero-price lines; five negative-price lines | Revenue classification risk | High | Investigate adjustments and zero-price activity |
| DQ-005 | One positive-quantity cancellation; 3,457 negative-quantity non-cancellation lines | Incorrect sales/return classification | High | Establish transaction eligibility rules |
| DQ-006 | Extreme positive prices; operational-looking codes | Distorted merchandise metrics | High | Verify code meanings and price context |
| DQ-007 | 4,425 very large invoices; largest ten unidentified | Distorted order and customer metrics | High | Inspect invoice composition and duplication |
| DQ-008 | 756 unspecified-country lines; mixed country/territory/region labels | Inconsistent market reporting | Medium | Create controlled geographical mapping |
| DQ-009 | 13 customers associated with two countries | Double-counting risk | Medium | Validate associations; retain transaction geography |
| DQ-010 | December 2011 is partial; only one active Saturday observed | Misleading time comparisons | Medium | Flag coverage; investigate unusual activity |

## 10. Business recommendations

1. Prioritise customer identification in the domestic market and assess retention opportunities among frequent customers after eligibility rules are applied.
2. Use observed seasonal and hourly activity patterns to inform further operational planning.
3. Investigate international growth opportunities, particularly Australia and France, alongside high cancellation activity in the USA and Japan.
4. Establish a controlled product dimension and validated transaction classifications before publishing commercial dashboards.

## 11. Analytical limitations

- The raw dataset retains potential duplicates, cancellations, operational codes and anomalies; signed amounts are not validated revenue or profit.
- The previously identified worksheet overlap may distort December 2010 activity and comparative growth. Duplicate treatment remains unresolved.
- Missing IDs prevent complete customer-level analysis; observed invoice frequency is not a validated retention measure.
- Exact text comparisons intentionally preserve case and whitespace; standardisation may change product or geographical group counts.
- Price and cancellation ranking thresholds (20 positive-price lines and 100 total lines) are exploratory. Associations and unusual values do not establish causation or confirmed errors.
- Percentage totals may differ slightly from 100% due to rounding.

## 12. Next steps

Proceed to Task 2.5 (duplicate record investigation), followed by transaction anomaly investigation (2.6), invoice and customer integrity validation (2.7), and consolidated cleaning requirements (2.8). Preserve raw lineage and establish auditable, reconciled cleaning rules before constructing the analytical layer and validated KPIs.
