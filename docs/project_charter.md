# Project Charter: Commercial Intelligence System for Sterling Online Retail Ltd.

**Prepared by:** Data Analyst, Commercial Intelligence

**Sponsor:** Chief Commercial Officer

**Data:** UCI Online Retail II, 1,067,371 transaction lines, 1 Dec 2009 to 9 Dec 2011, GBP

> **Simulation notice.** Sterling Online Retail Ltd. is a fictional client created for this portfolio project. The transaction data is a real, publicly available dataset (UCI Online Retail II, CC BY 4.0). The management challenges, stakeholders and reporting problems described here are simulated and do not describe any real company engagement.

## 1. Business Background
Sterling Online Retail Ltd. is modelled as a UK-based online giftware retailer serving domestic consumers, international customers and wholesalers. It holds two years of transaction data but no consolidated view of commercial performance. In this scenario, teams report revenue and customer activity differently, so management has no single set of trusted figures.

## 2. Problem Statement
Management cannot currently establish where revenue comes from, whether customers return after a first purchase, which customers merit retention effort, or which indicators are reliable for routine reporting. Commercial effort is therefore allocated without consistent evidence.

## 3. Objectives

**Business objectives** (decisions to support, each with a measure)

| # | Objective | Measure |
|---|---|---|
| B1 | Identify where commercial effort should be concentrated | Share of net revenue by product, country and month; revenue share of the top 10% of products and customers |
| B2 | Establish whether customers are returning | Repeat-purchase rate; cohort retention at months 1, 3, 6 and 12 where observable |
| B3 | Prioritise customers for retention interventions | Customers and revenue share per RFM segment; count of high-value customers inactive at the reference date |
| B4 | Provide one trusted set of performance indicators | Number of KPIs documented and reconciled to source |

**Analytical objectives**
- Measure net revenue across the 24 complete calendar months (Dec 2009 to Nov 2011), and report Dec 2011 (9 days) separately as a partial month.
- Build monthly cohorts of first-observed customers, reporting retention only for periods with full follow-up.
- Segment customers using RFM, anchored to a documented reference date.
- Quantify the revenue and transactions that cannot be linked to a customer.

**Technical objectives**
- Build a documented, repeatable SQL pipeline from raw data to a star schema.
- Reconcile every cleaning stage to source by row count and revenue, logging each exclusion.
- Deliver a Power BI model whose measures match the KPI dictionary.

## 4. Stakeholders

| Role | Analytical need |
|---|---|
| Chief Commercial Officer (sponsor) | Revenue drivers and where to focus commercial effort |
| Marketing / CRM manager | Customer segments and inactive-customer lists for campaigns |
| Merchandising manager | Product revenue, seasonality and cancellation patterns |
| Finance controller | Revenue definitions that reconcile to source |
| Operations / customer service manager | Cancellation and return volumes and timing |

## 5. Scope
- Revenue analysis by product, country and month, including cancellation records
- Cohort retention and repeat-purchase behaviour
- RFM segmentation and inactivity analysis
- Data profiling, cleaning, modelling and quality documentation
- KPI dictionary and an interactive Power BI report

## 6. Out of Scope
- Profit and margin (no cost data)
- Marketing ROI and attribution (no spend data)
- Web traffic, conversion, demographics and inventory
- Predictive modelling or machine learning
- Measuring the impact of recommendations once implemented

## 7. Deliverables
- Charter, business questions document and KPI dictionary
- Data quality profile, cleaning log and reconciliation tables
- SQL scripts for staging, cleaning, modelling and analytics
- Star-schema model (fact and dimension tables)
- Python notebooks for exploration and segmentation
- Power BI report with documented DAX measures
- Management summary of findings and recommendations
- GitHub repository with README and setup instructions (the raw dataset is not stored in the repository)

## 8. Analytical Principles
These apply to every analysis and are specified in detail in the KPI dictionary.

- **Revenue.** Revenue is calculated as `Quantity × Price` using the transaction values recorded in the data. The dataset states that `Price` is the unit price in pounds sterling but does not state its tax or discount treatment, so revenue figures are not assumed to match accounting revenue. Invoices with a "C" prefix are treated as cancellation records; the data does not establish whether each corresponds to a physical product return.
- **Incomplete periods.** December 2011 contains nine days of data. It is shown separately and labelled "partial", and is excluded from month-on-month growth and complete-month trend comparisons. Any comparison involving it uses a like-for-like window (for example, 1 to 9 December in each year) or average daily revenue.
- **First-observed versus new customers.** Data begins on 1 Dec 2009, so a customer's first recorded purchase is not necessarily their first-ever purchase. Customers are called "first-observed" in the dataset. The Dec 2009 cohort is a baseline that includes existing customers, not an acquisition result. "New" is used only where the observation window makes it defensible.
- **Censoring in retention.** A retention period that has not yet been observed is reported as unavailable, never as zero. A customer only enters the denominator of a month-k retention figure if month k is fully observed (complete calendar months only).
- **Reference date for RFM and inactivity.** Recency, frequency and monetary values are measured relative to a documented reference date inside or immediately after the observation window (to be fixed during modelling), never relative to today. Segmentation thresholds are set later.

## 9. Success Criteria

| Criterion | Acceptance threshold |
|---|---|
| Business questions covered | 100% of business questions map to a KPI, an analysis and a deliverable |
| Source reconciliation | Row counts reconcile exactly to the 1,067,371 source rows; every excluded row has a documented reason code; 0 unexplained rows |
| Revenue reconciliation | Total line value reconciles between raw, cleaned and modelled layers within £0.01 once exclusions are itemised |
| SQL and Power BI consistency | Each KPI matches using identical filters, periods and rounding rules: exact for counts, within £0.01 for GBP totals |
| Limitations stated | Every finding has its limitation and decision implication |
| Reproducibility | Another analyst with the documented source download, the repository and the pinned software versions can rebuild the outputs and match the reconciliation tables |

## 10. Assumptions
- The UCI file is an accurate record of transactions in the dataset.
- Invoices beginning with "C" are cancellation records.
- Each `Customer ID` identifies one customer.
- Missing `Customer ID` records are analysed as a separate group, not imputed.
- A customer with no purchase between their last order and the reference date is treated as inactive, not confirmed churn.

## 11. Constraints
- No cost, marketing, traffic, demographic or inventory data
- No churn labels, so retention is inferred from purchase behaviour
- Tax and discount treatment of `Price` is not documented
- Records without `Customer ID` cannot be used in customer analysis
- Observation window limits history before Dec 2009 and follow-up after Dec 2011
- The raw workbook is not stored in GitHub, so reproducibility depends on the documented external source

## 12. Risks and Mitigation

| Risk | Mitigation |
|---|---|
| Partial Dec 2011 distorts trends | Label as partial; exclude from growth; use like-for-like windows |
| Left-boundary bias and right-censoring distort acquisition and retention | Use "first-observed"; treat Dec 2009 as baseline; show unobservable cells as unavailable |
| Missing `Customer ID` biases customer analysis | Report missing share; show identified and unidentified revenue separately |
| Cancellations distort revenue | Define net revenue once in the KPI dictionary; reconcile to source |
| Non-product lines inflate sales | Identify in profiling; classify and document treatment |
| Inactivity misread as churn | Label as "inactive"; state the reference date; avoid causal claims |
| Logic differs across SQL, Python and Power BI | Use the KPI dictionary as the single definition; apply the tolerance in section 9 |
| Project read as a real engagement | Simulation notice in charter and README |