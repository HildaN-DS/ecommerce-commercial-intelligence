# Exploratory SQL Profiling

**Project:** E-commerce Commercial Intelligence

**Source:** [UCI Online Retail II (Chen, 2012)](https://doi.org/10.24432/C5CG6D) | [SQL analysis](../sql/02_profiling/02_exploratory_profiling.sql)

## 1. Dataset baseline

| Metric | Value |
|---|---:|
| Transaction lines | 1,067,371 |
| Distinct invoices / known customers | 53,628 / 5,942 |
| Distinct stock codes / country values | 5,305 / 43 |
| Signed quantity | 10,608,492 |
| Signed line amount | £19,287,250.5680 |
| Coverage | Dec 2009–9 Dec 2011; 24 complete months |

## 2. Key findings

| Domain | Evidence | Business implication |
|---|---|---|
| Seasonality | Activity rises Sep–Nov in both years; Nov 2011 peaks at 84,711 lines; Jan 2011 falls 45.93% MoM | Investigate seasonal demand after cleaning |
| Activity timing | Thursday: 203,149 lines; Monday: 2,011.53 lines per active day; 75.21% of lines recorded 11:00–16:59 | Explore resource planning |
| Transactions | 19,494 C-prefixed lines (1.83%); signed amount −£1,526,667.8600 | Separate cancellation activity |
| Invoice size | 4,425 invoices with 51+ lines account for 45.05% of lines; largest ten unidentified | Investigate large invoices |
| Customer coverage | 243,007 unidentified lines (22.77%); £2,638,958.1800 (13.68% of signed amount); monthly coverage 62.34–85.55% | Limit customer KPIs to eligible known customers |
| Customer concentration | 297 customers with 21+ non-C invoices (5.00%) contribute 46.72% of known-customer signed amount; top ten contribute 16.2529% | Investigate retention and concentration |
| Product concentration | Top 20 exact codes contribute 12.6964%; postage among leading codes | Separate merchandise and operational activity |
| Description quality | 4,382 missing descriptions; 1,232 codes with multiple non-null descriptions | Establish canonical descriptions |
| Pricing | 6,202 zero-price lines; five negative-price lines (−£158,676.1400); extreme positive prices | Investigate adjustments and outliers |
| Geography | UK: 91.94% of lines, 84.94% of signed amount; 98.77% of missing-ID lines | Prioritise UK customer identification |
| International | Australia (+£108,259.77) and France (+£72,111.71) lead absolute international increases; USA (23.55%) and Japan (16.67%) lead cancellation-line rates among markets with 100+ lines | Reassess after cleaning |

## 3. Comparative periods

| Metric | Dec 2009–Nov 2010 | Dec 2010–Nov 2011 | Change |
|---|---:|---:|---:|
| Transaction lines | 502,938 | 538,907 | +7.15% |
| Signed line amount | £9,161,996.1840 | £9,691,568.3740 | +5.78% |

## 4. Interpretation and follow-up

- Signed line amount = quantity × unit price; not validated revenue. Uppercase `C` indicates a cancellation prefix, not a confirmed return.
- December 2010 worksheet overlap may distort growth; exclude partial December 2011 from full-month comparisons.
- Invoice frequency is not retention; timestamp activity is not measured workload. Distinct counts across overlapping groups are non-additive.
- Follow-up investigations and proposed cleaning rules: [Phase 2 data-quality report](consolidated_data_quality_report.md).