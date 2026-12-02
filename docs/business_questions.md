# Business Questions

All questions are observational: the data shows patterns in recorded transactions and cannot establish causes of customer behaviour.

**Conventions**
- **Reporting period:** Complete months are Dec 2009 to Nov 2011 (24 months). Dec 2011 holds 9 days only, is labelled "partial", and is compared only on a like-for-like basis (average daily revenue, or 1 to 9 Dec 2010 versus 1 to 9 Dec 2011).
- **Transaction:** A *transaction line* is one row of the dataset. An *order* is a distinct `Invoice`. Each question states which it uses.
- **Customer terminology:** A customer's first recorded purchase is "first-observed", not necessarily newly acquired, because data starts on 1 Dec 2009.
- **Objectives:** B1 concentrate commercial effort; B2 establish whether customers return; B3 prioritise customers for retention action; B4 provide one trusted set of indicators.

## Business Questions
| ID | Objective | Analytical area | Business question | Stakeholder | Decision supported | Priority |
|---|---|---|---|---|---|---|
| BQ01 | B1 | Revenue performance | How did net sales revenue vary across the 24 complete months, which months are seasonal peaks, and how does partial Dec 2011 compare on a like-for-like basis? | Chief Commercial Officer | Timing of stock, staffing and promotional effort | High |
| BQ02 | B1 | Revenue performance | Which components (number of purchasing customers, orders per customer, average order value) account for the change in gross sales revenue between periods, and how much does each contribute? | Chief Commercial Officer | Whether to prioritise customer base, purchase frequency or basket size in commercial planning | High |
| BQ03 | B1 | Revenue performance | What share of net revenue comes from the top 10% of identified customers, and how does cumulative revenue build across customer ranks? | Chief Commercial Officer | Whether to protect key accounts or broaden the customer base | High |
| BQ04 | B2 | Customer behaviour | How many first-observed customers appear each month, and how does the pattern look once the Dec 2009 baseline is set aside? | Marketing / CRM manager | Whether the entry of previously unobserved customers warrants further investigation | Medium |
| BQ05 | B2 | Customer behaviour | What share of purchasing customers order two or more times in a period (repeat purchase rate), and separately, what share of each fully observed first-observed cohort orders again in months 1, 3, 6 and 12? | Marketing / CRM manager | Whether to invest in post-purchase retention activity, and at what point after first purchase | High |
| BQ06 | B2 | Customer behaviour | How much of each complete month's gross sales revenue from identified customers comes from first-observed versus returning customers, classified at customer-month level? | Chief Commercial Officer | How far revenue relies on repeat versus first-observed customers | Medium |
| BQ07 | B3 | Customer behaviour | Which customers with high historical net value are inactive, measured by recency, order frequency and net monetary value against a documented reference date? | Marketing / CRM manager | Which customers to contact first in retention outreach | High |
| BQ08 | B1 | Product performance | Which products generate the most net revenue, and what share of net revenue do the top 10% of products account for? | Merchandising manager | Which lines to stock deeply and promote | High |
| BQ09 | B1 | Product performance | Which products show seasonal patterns in unit demand, and do these differ from their revenue patterns? | Merchandising manager | Purchasing and promotion calendar | Medium |
| BQ10 | B1 | Product performance | Which products have the highest cancellation exposure, measured separately by value and by quantity? | Merchandising manager | Which products to review for description, quality or supplier issues | Medium |
| BQ11 | B1 | Geographic performance | Which countries contribute the most net revenue and purchasing customers, and how does the UK compare with all other markets combined? | Chief Commercial Officer | Where to focus international commercial effort | High |
| BQ12 | B1 | Geographic performance | Do average order value and purchase frequency differ between UK and non-UK identified customers? | Chief Commercial Officer | Whether markets need different commercial approaches | Medium |
| BQ13 | B4 | Cancellations and transaction quality | What share of gross sales value is offset by cancellation records, by complete month and country? | Finance controller | Which revenue measure to report and how much historical cancellation exposure to flag | High |
| BQ14 | B4 | Cancellations and transaction quality | What proportion of transaction lines, orders and revenue is linked to a `Customer ID`? | Finance controller; Marketing / CRM manager | How far customer-level findings can be trusted, and whether to capture customer IDs at checkout | High |

## Measurement Notes, Mappings and Priority Justification
| ID | KPIs / metrics | Data can answer? | Priority justification | Measurement note |
|---|---|---|---|---|
| BQ01 | KPI02, KPI10, M16 | Yes (two seasons only, so peaks are indicative) | Revenue timing underpins every other decision | Complete months only; Dec 2011 shown separately |
| BQ02 | KPI01, KPI03, KPI04, KPI05, KPI12, M14, M15 | Yes, as descriptive decomposition | Explains the source of revenue change; shapes where effort goes | Uses gross revenue for identified customers so revenue = customers × orders per customer × AOV holds on one population. Describes arithmetic contribution, not causes |
| BQ03 | KPI02, KPI05, M01, M05 | Yes, for identified customers only | Dependency on few customers is a major commercial risk | Customers ranked by net revenue; tie handling documented; unidentified revenue excluded and reported |
| BQ04 | KPI05, KPI06 | Yes, except Dec 2009 baseline | Medium: informs, but the dataset cannot show why customers appeared | No claim about acquisition campaign effectiveness |
| BQ05 | KPI05, KPI08, KPI09 | Yes | Direct evidence on whether customers return (B2) | Two distinct metrics. Cohort cells without full follow-up are unavailable, not zero |
| BQ06 | KPI06, KPI07, M02 | Yes | Medium: useful context, depends on BQ04 and BQ05 | Customer-period classification (see decisions below) |
| BQ07 | KPI05, KPI12, M03, M04, M05 | Partly: shows inactivity, not confirmed churn | Only question that produces an action list for customers | Reference date and inactivity threshold documented; thresholds set after profiling |
| BQ08 | KPI02, M06 | Yes | Drives stocking and promotion | Net revenue by `StockCode`; non-product codes excluded |
| BQ09 | KPI02, KPI10, M07 | Yes (two seasons only) | Medium: refines timing but has lower impact than overall revenue | Unit demand and revenue are separate measures |
| BQ10 | KPI11, M08, M09 | Partly: no reason codes | Medium: product-level signal, but cancellations may not be returns | Value and quantity rates reported separately; not matched to original invoices |
| BQ11 | KPI02, KPI05 | Yes | Largest market-level decision | Customer counts from identified customers only |
| BQ12 | KPI04, KPI12, M15 | Yes | Medium: informative but secondary to market size | Frequency and AOV use the identified-customer population |
| BQ13 | KPI01, KPI02, KPI11, M10 | Yes, as historical exposure | Determines the reporting basis for all revenue figures (B4) | Describes historical cancellation exposure, not an accounting provision |
| BQ14 | KPI01, KPI03, M11, M12, M13 | Yes | Limits every customer finding, so it must be known first | Reported at line, order and revenue level; revenue share may exceed line share |

Questions that go beyond simple aggregation: BQ02 (decomposition), BQ03 (cumulative distribution and ranking), BQ05 (cohort analysis), BQ06 (customer classification), BQ07 (multi-measure segmentation).

## Questions Management May Ask That the Data Cannot Answer
- Which products or customers are most profitable? (No cost data.)
- Which marketing channel or campaign brought in each customer? (No marketing data.)
- Which customers were genuinely new to the business? (Data starts 1 Dec 2009.)
- Why did a customer leave, cancel or return an item? (Observational data, no reasons or churn labels.)
- Did a past intervention improve retention? (No intervention records.)